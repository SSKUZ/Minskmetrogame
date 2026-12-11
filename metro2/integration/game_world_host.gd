extends Node3D
## Composition host for the existing LinePath/LineTrain/TZ67, not a simulator.
## Resource leases precede every factory; movement remains in native LineTrain.
const PROFILE := "res://integration/full_line_profile.json"
var coordinator: RefCounted
var entry: Node3D
var profile: Dictionary
var layout: Dictionary
var path: RefCounted
var stations: Array = []
var train: Node3D
var passengers: Node3D
var gameplay: Node
var streamer: Node
var tunnels: Array = []
var station_sound_origin: Marker3D
var _stream_status: Label
var _stream_retry: Button
var ready_for_service := false
var core: Node
var spatial: RefCounted
var facade: Node3D
var factory_scene: PackedScene
var connector_scene: PackedScene
var common_leases: Array = []
var budgets: Dictionary = {}
var connectors: Dictionary = {}
var tail_side: Dictionary = {}
var tail_sample_frame := -1
var tail_sample: Dictionary = {}
var spawn_evidence: Dictionary = {}
var spawn_busy := false
var screen_opaque := false
var control: Node
var fade_layer: CanvasLayer
var fade_rect: ColorRect
var observed_speed := 0.0
var observed_acceleration := 0.0
var waiting_officers: Dictionary = {}

func prepare(owner_entry: Node3D, bindings: RefCounted, contract: Dictionary, selection: Dictionary) -> Dictionary:
    entry = owner_entry
    coordinator = bindings
    profile = JSON.parse_string(FileAccess.get_file_as_string(PROFILE))
    if profile.get("format") != "metro2.line-assembly/1": return failure("LINE_PROFILE_INVALID", PROFILE)
    layout = profile.layout.duplicate(true)
    # Catalog leases do not instantiate previews, trains, stations or NPC worlds.
    for id in ["v106", "passenger_npc_viewer", "tunnel_16m", "tunnel_connector"]:
        var lease: Dictionary = await bindings.acquire_resources(id)
        if not lease.ready: return lease
        common_leases.append(lease.release.owner_token)
    factory_scene = load("res://modules/tunnels/tunnel_section_16m.tscn") as PackedScene
    connector_scene = load("res://modules/tunnel_connector/connector.tscn") as PackedScene
    if factory_scene == null or connector_scene == null: return failure("TUNNEL_RESOURCE_UNPREPARED", "TZ69 and TZ75.4 required")
    var path_script: Script = load("res://integration/native_line_path.gd")
    if path_script == null: return failure("LINE_PATH_RESOURCE_MISSING", "Existing source required")
    path = path_script.new()
    var audio: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://audio/data/route_stations.json"))
    var aliases: Dictionary = audio.get("module_ids", {})
    var identifiers: Array = []
    for id in layout.station_module_ids:
        var audio_id: String = str(id)
        for key in aliases:
            if str(aliases[key]) == id: audio_id = str(key)
        identifiers.append(audio_id)
    if not path.configure_route(layout, {"station_ids": identifiers}): return failure("LINE_PATH_CONFIGURATION_FAILED", "15 stations")
    stations = path.stations
    station_sound_origin = Marker3D.new()
    add_child(station_sound_origin)
    _stream_status = Label.new()
    add_child(_stream_status)
    _stream_retry = Button.new()
    add_child(_stream_retry)
    var hosts: Dictionary = {"v106": {"factory": create_train, "initialize": initialize_train}}
    for id in layout.station_module_ids:
        hosts[id] = {"factory": create_station, "prepare": prepare_station, "readiness_probe": station_ready, "release": release_station}
    for id in ["depot", "depot_malinovka"]: hosts[id] = {"prepare": prepare_depot, "readiness_probe": depot_ready}
    hosts.tunnel_16m = {"factory": create_tunnel, "readiness_probe": tunnel_ready}
    for id in hosts:
        var installed: Dictionary = bindings.bind_host(str(id), hosts[id])
        if not installed.ready: return installed
    var world: Dictionary = _world_bindings(contract, selection)
    return {"ready": true, "world_bindings": world, "error": null}

func create_train(_resource: Resource, _descriptor: Dictionary, context: Dictionary) -> Node:
    if is_instance_valid(train): return null
    var parent: Node3D = context.parent
    if get_parent() != parent: reparent(parent, true)
    var script: Script = load("res://modules/line/line_train.gd")
    if script == null: return null
    train = script.new()
    train.line = self
    return train

func initialize_train(actor: Node, context: Dictionary) -> Dictionary:
    if actor != train: return failure("SECOND_TRAIN_REJECTED", "one V106")
    var passengers_script: Script = load("res://modules/line/line_passengers.gd")
    var legacy_script: Script = load("res://integration/gameplay_service_bridge.gd")
    var streamer_script: Script = load("res://integration/native_station_service_view.gd")
    if passengers_script == null or legacy_script == null or streamer_script == null: return failure("NATIVE_SERVICE_SOURCE_MISSING", "passenger/walking/streaming source closure")
    passengers = passengers_script.new()
    add_child(passengers)
    passengers.initialize_line(self, train)
    streamer = streamer_script.new()
    add_child(streamer)
    streamer.configure(self, null)
    gameplay = legacy_script.new()
    add_child(gameplay)
    gameplay.initialize(self)
    gameplay._ensure_player()
    var announcer: Node = actor.info_binding.audio.info.announcer
    var routes: Dictionary = announcer.route_events.duplicate()
    for id in profile.audio_extensions:
        for phase in profile.audio_extensions[id]:
            var event_id: String = str(profile.audio_extensions[id][phase])
            if not announcer.bank.has_event(event_id): return failure("AUDIO_EVENT_UNPREPARED", event_id)
            for direction in ["forward", "reverse"]: routes[id + "|" + phase + "|" + direction] = event_id
    announcer.configure_routes(routes)
    await gameplay._geometry.prepare_train(gameplay)
    _keep_staging_statics(train.train)
    # Actual objects are supplied just before service initialization, not dummy
    # nodes captured before the native four-car constructor finishes.
    return {"ready": true, "readiness": {"services": false, "gameplay": false}, "interfaces": context.prepared_interfaces, "error": null}

func create_station(resource: Resource, _descriptor: Dictionary, context: Dictionary) -> Node:
    var scene := resource as PackedScene
    if scene == null: return null
    var node: Node3D = scene.instantiate()
    var id: String = str(context.module_id)
    var script: Script = load("res://modules/line/build_budget.gd")
    var budget: RefCounted = script.new(context.parent, 2000)
    budget.register_source(node)
    node.set_meta("metro_line_work", budget)
    budgets[node.get_instance_id()] = budget
    var datum: Dictionary = layout.station_datums[id]
    for property in node.get_property_list():
        if str(property.name) == "track_min_z": node.set("track_min_z", datum.low_local_z)
        if str(property.name) == "track_max_z": node.set("track_max_z", datum.high_local_z)
    return node

func prepare_station(node: Node, context: Dictionary) -> Dictionary:
    var budget: RefCounted = budgets.get(node.get_instance_id())
    var deadline: int = Time.get_ticks_msec() + 180000
    var has_static_state := false
    for property in node.get_property_list():
        if str(property.name) == "static_ready": has_static_state = true
    while (budget != null and not budget.pending.is_empty()) or (has_static_state and not bool(node.get("static_ready"))):
        if has_static_state and bool(node.get("static_failed")): return failure("STATION_CONSTRUCTION_FAILED",str(node.get("static_error")))
        if Time.get_ticks_msec() > deadline: return failure("STATION_CONSTRUCTION_TIMEOUT", str(context.module_id))
        await get_tree().process_frame
    var id: String = str(context.module_id)
    var record: Dictionary = _record(id)
    node.global_transform = Transform3D(Basis.IDENTITY, Vector3(0, 0, float(record.root_z)))
    var binding: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://modules/stations/" + id + "/tunnel_connections.json"))
    if binding.get("standard") != "MetroTunnelConnector/1": return failure("STATION_CONNECTOR_BINDING_MISSING", id)
    var connector: Node3D = connector_scene.instantiate()
    node.add_child(connector)
    # Connector's existing reversible-cut implementation checks visibility.
    # The approved loading canvas covers construction; simulation stays disabled.
    var construction_world: Node3D = entry.world
    var previous_visibility: bool = construction_world.visible
    construction_world.visible = true
    var prepared: bool = await connector.prepare(node, binding, factory_scene)
    construction_world.visible = previous_visibility
    if not prepared: return failure("STATION_CONNECTOR_PREPARATION_FAILED", str(connector.error_message))
    connectors[id] = connector
    var walking: RefCounted = load("res://modules/gameplay/walk_lite.gd").new()
    var floor_data: Dictionary = await walking.describe_station(node)
    var navigation_data: Dictionary = floor_data.get("navigation", {})
    var navigation: RefCounted = load("res://scripts/passengers/passenger_navigation.gd").new()
    if not navigation.read_prepared(navigation_data, node.global_transform): return failure("PLATFORM_NAVIGATION_MISSING", id)
    if not walking.verify_floor(floor_data): return failure("STATION_WALKING_FLOOR_UNCONFIRMED", id)
    node.set_meta("metro_walk_lite_data", floor_data)
    node.set_meta("metro_platform_navigation", navigation_data)
    await passengers.add_platform(record, node)
    if not passengers.platform_navigation_ready(int(record.index)) or not passengers.platform_ready(int(record.index)):
        return failure("NPC_NAVIGATION_NOT_READY", str(passengers.platform_error(int(record.index))))
    var centre: Vector2 = navigation.platform.get_center()
    var point: Vector3 = navigation.free_point(Vector3(centre.x, navigation.height, centre.y))
    if not await walking.prepare_region(node, point, float(gameplay.rules.startup.local_radius)): return failure("STATION_COLLISION_PREPARATION_FAILED", walking.error_message)
    var duty_ready: Dictionary = _waiting_officer(id, node, navigation)
    if not duty_ready.ready: return duty_ready
    _keep_staging_statics(node)
    streamer.attach_instance(int(record.index), node)
    if budget != null: budget.release_sources()
    node.set_meta("native_world_bounds", _module_bounds(node))
    node.set_meta("native_station_ready", true)
    return {"ready": true, "error": null}

func station_ready(node: Node, _context: Dictionary) -> Dictionary:
    return {"ready": node.get_meta("native_station_ready", false) == true, "error": null}

func depot_ready(node: Node, _context: Dictionary) -> Dictionary:
    var meshes: Array = node.find_children("*", "MeshInstance3D", true, false)
    return {"ready": node.get_meta("native_depot_ready",false) == true and not meshes.is_empty(), "error": null}

func release_station(node: Node) -> void:
    for id in waiting_officers.keys():
        if not is_instance_valid(waiting_officers[id]) or waiting_officers[id].get_parent() == node:
            waiting_officers.erase(id)
    for record in stations:
        if station_instance(int(record.index)) == node:
            passengers.remove_platform(int(record.index))
            streamer.detach_instance(int(record.index), node)
            connectors.erase(str(record.module_id))
    budgets.erase(node.get_instance_id())

func create_tunnel(_resource: Resource, _descriptor: Dictionary, context: Dictionary) -> Node:
    var segment: Dictionary = context.parameters.get("native_segment", {})
    if segment.is_empty(): return null
    var provider: Node3D = factory_scene.instantiate()
    provider.call("_prepare_bank")
    var root := Node3D.new()
    root.name = "NativeTunnel_" + str(segment.id)
    var low: float = float(segment.low)
    var high: float = float(segment.high)
    var endpoints: Array = context.parameters.get("endpoints", [])
    if endpoints.size() != 2:
        root.free()
        provider.free()
        return null
    var ends: Dictionary = _tunnel_ends(endpoints, low, high)
    if ends.is_empty():
        root.free()
        provider.free()
        return null
    low = float(ends.low)
    high = float(ends.high)
    # Keep station transforms, stops and source bend amplitude. Only the free
    # curve interval ends at the actual connector tangent points.
    for span in path.spans:
        if is_equal_approx(float(span.low),float(segment.low)) and is_equal_approx(float(span.high),float(segment.high)):
            span.low = low
            span.high = high
    var count := 0
    for track_x in [0.992, -11.732]:
        var z: float = low
        while z < high - 0.0001:
            var length_m: float = minf(16.0, high - z)
            var frames: Array = []
            var steps: int = ceili(length_m / 2.0)
            for i in range(steps + 1):
                var distance_m: float = length_m * float(i) / float(steps)
                frames.append({"s": distance_m, "pose": path.frame_at(z + distance_m, track_x)})
            var section: Node3D = provider.call("make_section", length_m, "C", frames)
            if section == null:
                root.free()
                provider.free()
                return null
            root.add_child(section)
            count += 1
            z += length_m
    provider.free()
    _keep_staging_statics(root)
    root.set_meta("native_tunnel_sections", count)
    root.set_meta("native_tunnel_ready", count > 0)
    return root

func tunnel_ready(node: Node, _context: Dictionary) -> Dictionary:
    return {"ready": bool(node.get_meta("native_tunnel_ready", false)), "error": null}

func motion_ready(context: Dictionary, _nodes: Dictionary) -> Dictionary:
    core = context.core
    spatial = context.stream
    tunnels = [spatial] # Compatibility port; native LineTrain stays the writer.
    facade = entry.runtime
    gameplay.world_runtime = facade
    gameplay._cab_ready = true
    return control.prepare(context, _nodes)

func confirm(context: Dictionary, _services: Dictionary = {}) -> Dictionary:
    return {"ready": core == context.core and gameplay.player.active and gameplay.running and spatial.window_ready(str(core.route.trip.station)), "error": null}

func station_instance(index: int) -> Node3D:
    return streamer.station(index) if is_instance_valid(streamer) else null

func prepare_station_service(index: int, station: Node3D) -> void:
    if is_instance_valid(passengers): passengers.add_platform(stations[index], station)

func _start_service_if_ready() -> void:
    pass # TZ67 exclusive ownership, never the legacy automatic/timetable owner.

func _record(id: String) -> Dictionary:
    for record in stations:
        if str(record.module_id) == id: return record
    return {}

func failure(code: String, message: String) -> Dictionary:
    return {"ready": false, "error": {"code": code, "message": message}}

func _world_bindings(contract: Dictionary, selection: Dictionary) -> Dictionary:
    var snapshot: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://integration/station_stop_bindings.json"))
    var roots: Dictionary = {}
    var frames: Dictionary = {}
    for record in stations:
        var id: String = str(record.module_id)
        var frame := Transform3D(Basis.IDENTITY, Vector3(0, 0, float(record.root_z)))
        frames[id] = frame
        roots[id] = {"station_to_world": frame, "validation_status": "PROJECT" if id in profile.project_station_ids else "AUTHORED_WEB", "source_marker": snapshot.stations[id].source}
    var mal: Dictionary = _record("malinovka")
    var depot_basis := Basis(Vector3.UP, PI)
    var exit_world := Vector3(0.992, 0, float(mal.low) - 26.0 - 16.0 - float(profile.depot_malinovka.project_clearance_m))
    var depot_frame := Transform3D(depot_basis, exit_world - depot_basis * Vector3(0.992, 0, -32))
    path.depot_merge_high = float(mal.low) - 26.0 - 16.0
    path.depot_merge_low = exit_world.z
    path.depot_track_shift = 0.992 - (-11.732)
    path.lower_z = depot_frame.origin.z - 144.0 - 80.72875107237697
    path.spans[-1].low = path.lower_z
    var root_offset: float = float(snapshot.train_reference.body_offset_m[1])
    for depot_id in ["depot", "depot_malinovka"]:
        var frame: Transform3D = Transform3D.IDENTITY if depot_id == "depot" else depot_frame
        var z: float = 430.0 if depot_id == "depot" else (depot_frame * Vector3(0.992, 0, 124.0 - 10.055000305175781)).z
        var location := {"station_to_world": frame, "trip_positive_world": Vector3.BACK, "arrivals": {}, "spawns": [], "depot_stops": [], "source_marker": {"commit": "40fa188132484db90cce6a7163077f98d5e2fad6", "path": "metro2/modules/line/line_train.gd", "anchor": "/_ready/spawn_z"}, "validation_status": "PROJECT" if depot_id == "depot_malinovka" else "AUTHORED_WEB"}
        if depot_id == "depot_malinovka":
            location.source_marker = {"commit":"7a00a0d4e01cc7860ea1a25268052f18e36018df", "path":"metro2/modules/depots/depot_malinovka/depot_malinovka.gd", "anchor":"/depot track entry and stop markers", "project_recipe":"res://integration/full_line_profile.json#/depot_malinovka"}
        for direction in [-1, 1]:
            var assigned: int = -direction # Explicit world +Z / native -Z boundary.
            var track: int = 1 if depot_id == "depot" else 2
            var track_x: float = 0.992 if track == 1 else -11.732
            var pose := Transform3D(Basis.IDENTITY, Vector3(track_x, root_offset, z))
            var leading: float = -10.055000305175781 if assigned == 1 else 70.67375076720118
            var physical: int = int(signf((frame.basis.inverse() * Vector3(0, 0, direction)).z))
            var selector := {"track_id": track, "trip_track": 1 if direction == 1 else 2, "physical_direction": physical, "assigned_cab_direction": assigned, "active_cab": "OriginalV106Car01" if assigned == 1 else "OriginalV106Car04"}
            location.arrivals[str(direction)] = selector
            var candidate: Dictionary = selector.duplicate()
            candidate.merge({"coordinate_space": "station_local", "reference": "native_train_root", "local_pose": frame.affine_inverse() * pose, "source_marker": location.source_marker, "safe": false, "validation_status": "PENDING_VALIDATION"}, true)
            location.spawns.append(candidate)
            var stop: Dictionary = selector.duplicate()
            var rail: Vector3 = path.position_at(z + leading, track_x)
            var anchor := Transform3D(Basis.IDENTITY, rail - pose.origin)
            stop.merge({"coordinate_space": "station_local", "local_pose": frame.affine_inverse() * (pose * anchor), "native_train_anchor": anchor, "source_marker": location.source_marker}, true)
            location.depot_stops.append(stop)
        roots[depot_id] = location
    var segments: Array = []
    for i in range(stations.size() - 1):
        var a: Dictionary = stations[i]
        var b: Dictionary = stations[i + 1]
        segments.append({"id": str(a.module_id) + "__" + str(b.module_id), "from": a.module_id, "to": b.module_id, "module_id": "tunnel_16m", "source_marker": {"commit": "4889e2ccf741c3362b20f77b6671a1c78f5063dd", "path": "metro2/modules/line/line_path.gd", "anchor": "/frame_at"}, "validation_status": "PROJECT" if i >= 9 else "AUTHORED_WEB", "native_segment": {"id": str(a.module_id) + "__" + str(b.module_id), "high": float(a.low), "low": float(b.high)}, "parameters": {}})
    for depot_id in ["depot", "depot_malinovka"]:
        var station_id: String = "uruchye" if depot_id == "depot" else "malinovka"
        var station: Dictionary = _record(station_id)
        var edge: float = float(station.high) if depot_id == "depot" else float(station.low)
        var entry_z: float = 96.0 if depot_id == "depot" else (depot_frame * Vector3(0.992,0,-32)).z
        segments.append({"id": depot_id + "__" + station_id, "from": depot_id, "to": station_id, "module_id": "tunnel_16m", "validation_status": "PROJECT" if depot_id == "depot_malinovka" else "AUTHORED_WEB", "source_marker": roots[depot_id].source_marker,
            "native_segment": {"id": depot_id + "__" + station_id, "low": minf(edge,entry_z), "high": maxf(edge,entry_z)}, "parameters": {}})
    control = load("res://integration/game_world_control_bridge.gd").new()
    add_child(control)
    var ports := {"exclusive_control": Callable(control,"claim"), "release_exclusive_control": Callable(control,"release"), "traction_interlock": Callable(control,"traction"), "player_mode": Callable(control,"player_mode"), "depot_route": Callable(control,"depot_route"), "sample": sample, "prepare_spawn": prepare_spawn, "relocate": relocate,
        "prepare_continuation": prepare_spawn, "fade": fade, "evict": evict,
        "passenger_context": passenger_context, "occupied_locations": occupied_locations,
        "can_release_location": can_release_location, "inspection": inspection}
    var initial: Dictionary = {}
    for id in contract.route: initial[id] = 1 if id == "malinovka" else -1
    initial.depot = -1
    initial.depot_malinovka = 1
    var events: Dictionary = profile.terminal_events.duplicate()
    return {"locations": roots, "segments": segments, "native_train_basis": Basis.IDENTITY,
        "initial_directions": initial, "initial_train_location": "depot" if selection.mode == "passenger" else str(selection.place_id),
        "station_audio_ids": _audio_ids(), "terminal_events": events,
        "native_route_context": {"mode": "assembled_full_line", "line": self, "station_ids": layout.station_module_ids, "station_frames": frames, "layout_source": {"commit": "4889e2ccf741c3362b20f77b6671a1c78f5063dd", "path": "metro2/modules/line/route_layout.json", "anchor": "/station_datums"}},
        "ports": ports, "service_nodes": {}, "prepare_motion": motion_ready,
        "confirm_world_services": confirm, "release_world_services": release_services,
        "initialize_services": initialize_services, "startup_ready": startup_ready,
        "shutdown_services": shutdown_services, "update_world_services": update_services}

func _audio_ids() -> Dictionary:
    var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://audio/data/route_stations.json"))
    var result: Dictionary = {}
    for key in data.get("module_ids", {}): result[str(data.module_ids[key])] = str(key)
    for id in profile.audio_extensions: result[id] = id
    return result

func initialize_services(context: Dictionary) -> Dictionary:
    # Install the existing service binder only after native construction.
    var source: RefCounted = load("res://integration/game_world_service_bindings.gd").new()
    var supplied: Dictionary = entry._world_bindings.duplicate(true)
    supplied.erase("initialize_services")
    supplied.service_nodes = {"passengers": passengers, "player": gameplay.player, "motion_owner": train, "legacy": gameplay}
    var installed: Dictionary = source.install(supplied)
    if not installed.ready: return installed
    set_meta("service_binder", source)
    installed.world_bindings.update_world_services = update_services
    entry._world_bindings = installed.world_bindings
    var runtime: Node3D = entry.runtime
    runtime.world = installed.world_bindings.duplicate(true)
    return await source.initialize(context)

func startup_ready(context: Dictionary) -> Dictionary:
    var source: RefCounted = get_meta("service_binder", null)
    return await source.startup_ready(context) if source != null else failure("SERVICE_BINDER_MISSING", "startup")

func update_services(delta: float) -> void:
    if is_instance_valid(train) and delta > 0.0:
        observed_acceleration = (float(train.speed) - observed_speed) / delta
        observed_speed = float(train.speed)
    for id in waiting_officers:
        var officer: Node3D = waiting_officers[id]
        if is_instance_valid(officer): officer.animate(minf(delta,0.08))
    var source: RefCounted = get_meta("service_binder", null)
    if source != null: source.update(delta)
    if is_instance_valid(gameplay) and gameplay.running and is_instance_valid(facade):
        gameplay._geometry.update_doors(gameplay)
        gameplay._near_clock -= delta
        if gameplay._near_clock <= 0.0:
            gameplay._near_clock = float(gameplay.rules.startup.refresh_seconds)
            gameplay.request_walk_area()

func release_services(_data: Dictionary = {}) -> bool:
    return true # Core/stream perform the actual per-instance lease release.

func shutdown_services(_data: Dictionary = {}) -> void:
    var source: RefCounted = get_meta("service_binder", null)
    if source != null: await source.shutdown({})

func sample() -> Dictionary:
    if not is_instance_valid(train) or not is_instance_valid(gameplay): return {}
    var nearest: Dictionary = path.nearest_station(float(train.distance))
    var player: CharacterBody3D = gameplay.player
    var player_station: Dictionary = path.nearest_station(player.global_position.z)
    var train_bounds: AABB = _actual_train_bounds()
    var hidden: bool = _outside_view(train_bounds, train.camera)
    var safe: bool = is_instance_valid(streamer.station(int(player_station.index))) and passengers.platform_navigation_ready(int(player_station.index))
    var at_cab: bool = player.aboard == train.cab_runtime.active_head and player.global_position.distance_to(train.cab_runtime.to_global(Vector3(-0.55, 0.08, 2.12))) < 1.15
    var result := {"station": str(nearest.module_id), "player_station": str(player_station.module_id),
        "speed_mps": float(train.speed), "at_station": path.in_station(float(train.distance)),
        "route_ready": spatial != null and spatial.window_ready(str(core.route.trip.get("station", nearest.module_id))),
        "cab_closed": _cab_closed(), "emergency": bool(train.cab_runtime.get("emergency")),
        "doorways_clear": passengers.doors_clear(), "exchange_active": not passengers.complete(),
        "player_aboard": is_instance_valid(player.aboard), "player_in_saloon": is_instance_valid(player.aboard) and not gameplay.driver_seated,
        "player_driving": gameplay.driver_seated, "same_train": is_instance_valid(player.aboard),
        "at_cab_access": at_cab, "whole_consist_hidden": hidden,
        "safe_platform_ready": safe, "player_on_safe_platform": safe and not is_instance_valid(player.aboard),
        "screen_opaque": screen_opaque, "screen_clear": not screen_opaque,
        "spawn": spawn_evidence, "continuation_spawn": spawn_evidence,
        "continuation_placed": spawn_evidence.get("placed", false)}
    var physics_frame: int = Engine.get_physics_frames()
    if is_instance_valid(core) and not core.route.trip.is_empty() and tail_sample_frame != physics_frame:
        tail_sample_frame = physics_frame
        tail_sample.clear()
        var direction: int = int(core.route.trip.direction)
        var tail_z: float = train_bounds.end.z if direction == -1 else train_bounds.position.z
        for record in stations:
            var id: String = str(record.module_id)
            if not spatial.locations.has(id): continue
            var binding: Dictionary = spatial.coordinates(id,direction,facade.native_basis(),false,false)
            if not binding.ready: continue
            var clock_z: float = NAN
            var snapshot: Dictionary = spatial.stops.stations.get(id,{})
            for stop in snapshot.get("markers",{}).get("stops",[]):
                if int(stop.track) != int(binding.track_id) or not stop.has("clock_position_m"): continue
                var value: Array = stop.clock_position_m
                clock_z = (spatial.locations[id].station_to_world * Vector3(float(value[0]),float(value[1]),float(value[2]))).z
            if not is_finite(clock_z):
                var station: Node3D = station_instance(int(record.index))
                if station != null:
                    var clock_name: String = "Track"+str(binding.track_id)+"Portal"+("1" if direction == -1 else "2")+"Clock"
                    var clock: Node3D = station.find_child(clock_name,true,false) as Node3D
                    if clock != null: clock_z = clock.global_position.z
            if not is_finite(clock_z): continue # No guessed clock crossing plane.
            var key: String = str(core.route.trip.id)+":"+id
            var signed: float = (tail_z-clock_z)*float(direction)
            if tail_side.has(key) and float(tail_side[key]) < 0 and signed >= 0:
                tail_sample = {"crossed":true,"trip_id":str(core.route.trip.id),"direction":direction,"station":id}
                var station: Node3D = station_instance(int(record.index))
                if station != null:
                    for equipment in station.find_children("*","Node3D",true,false):
                        if equipment.has_method("record_departure"): equipment.record_departure(int(binding.track_id))
            tail_side[key] = signed
    if tail_sample_frame == physics_frame and not tail_sample.is_empty(): result.tail_crossing = tail_sample.duplicate()
    if is_instance_valid(control): result.merge(control.depot_evidence(), true)
    return result

func _outside_view(bounds: AABB, camera: Camera3D) -> bool:
    if not is_instance_valid(camera): return false
    for plane in camera.get_frustum():
        var all_outside := true
        for i in range(8):
            if plane.distance_to(bounds.get_endpoint(i)) <= 0: all_outside = false
        if all_outside: return true
    return false

func passenger_context() -> Dictionary:
    var record: Dictionary = path.nearest_station(float(train.distance))
    return {"station_record": record, "speed_mps": float(train.speed), "acceleration_mps2": observed_acceleration,
        "platform_navigation_ready": passengers.platform_navigation_ready(int(record.index))}

func occupied_locations() -> Dictionary:
    var facts: Dictionary = sample()
    var player_id: String = str(facts.get("player_station", ""))
    var train_id: String = str(facts.get("station", ""))
    var player_ids: Array = [player_id]
    var train_ids: Array = [train_id]
    if spatial != null:
        var body_bounds: AABB = _actual_train_bounds()
        for id in spatial.held:
            var node: Node3D = spatial.held[id].result.get("instance") as Node3D
            if node == null or not node.has_meta("native_world_bounds"): continue
            var bounds: AABB = node.get_meta("native_world_bounds")
            if bounds.has_point(gameplay.player.global_position) and not id in player_ids: player_ids.append(id)
            if bounds.intersects(body_bounds) and not id in train_ids: train_ids.append(id)
    return {"ready": not player_id.is_empty() and not train_id.is_empty(), "player_locations": player_ids,
        "train_locations": train_ids, "exchange_locations": train_ids.duplicate() if bool(facts.get("exchange_active", true)) else []}

func can_release_location(ids: Array) -> bool:
    var occupied: Dictionary = occupied_locations()
    for id in ids:
        if id in occupied.player_locations or id in occupied.train_locations or id in occupied.exchange_locations: return false
    return occupied.ready

func fade(data: Dictionary) -> bool:
    if fade_rect == null:
        fade_layer = CanvasLayer.new()
        fade_layer.layer = 100
        add_child(fade_layer)
        fade_rect = ColorRect.new()
        fade_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
        fade_rect.color = Color.BLACK
        fade_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
        fade_layer.add_child(fade_rect)
    screen_opaque = bool(data.get("opaque", false))
    fade_rect.visible = screen_opaque
    return true

func evict(data: Dictionary) -> bool:
    if not screen_opaque or not is_instance_valid(facade): return false
    if not spawn_busy:
        spawn_busy = true
        _evict_async(str(data.get("station", "")))
    return not is_instance_valid(gameplay.player.aboard) and not spawn_busy

func _evict_async(id: String) -> void:
    var result: Dictionary = await facade.recover_player(id)
    spawn_busy = false
    if not result.ready: core.event.emit("integration_blocked", {"reason": str(result.error)})

func prepare_spawn(data: Dictionary) -> bool:
    if not is_instance_valid(facade) or spawn_busy: return spawn_busy
    spawn_evidence = {"trip_id": str(data.get("id", "")), "ready": false, "safe": false}
    spawn_busy = true
    _prepare_spawn_async(data.duplicate(true))
    return true

func _prepare_spawn_async(data: Dictionary) -> void:
    var id: String = str(data.get("station", ""))
    var direction: int = int(data.get("direction", 0))
    while spatial._busy: await get_tree().process_frame
    var occupancy: Dictionary = occupied_locations()
    var protected: Array = occupancy.player_locations + occupancy.train_locations + occupancy.exchange_locations
    var loaded: Dictionary = await spatial.prepare_window(id, protected, direction, facade.native_basis())
    if not loaded.ready:
        spawn_busy = false
        core.event.emit("integration_blocked", {"reason": str(loaded.error)})
        return
    var pose: Dictionary = spatial.coordinates(id, direction, facade.native_basis(), false, false)
    if not pose.ready:
        spawn_busy = false
        return
    # Reuse only under TZ67's unchanged visibility/occupancy/inspection guards.
    if not core.lifecycle.reusable() or not _outside_view(pose.train_alignment * train._train_bounds, train.camera):
        spawn_busy = false
        return
    var checked: Dictionary = await facade.validate_hidden_train_pose(id, pose)
    spawn_busy = false
    if not checked.ready: return
    spawn_evidence = {"trip_id": str(data.id), "location_id": id, "ready": true, "safe": true,
        "hidden": true, "travel_seconds": float(core.rules.virtual_segment_seconds[mini(int(_record(id).index),13)]),
        "pose": pose, "physics_proof": checked}

func relocate(data: Dictionary) -> bool:
    if not spawn_evidence.get("ready", false) or not is_instance_valid(train): return false
    if bool(core.facts.get("player_aboard",true)) or bool(core.facts.get("player_driving",true)) or bool(core.facts.get("exchange_active",true)): return false
    if not core.lifecycle.reusable(): return false
    if absf(float(train.speed)) > float(core.rules.stopped_mps): return false
    var proof: Dictionary = spawn_evidence.get("physics_proof", {})
    if Engine.get_physics_frames() - int(proof.get("physics_frame",-2)) > 1:
        if not spawn_busy:
            spawn_busy = true
            _prepare_spawn_async(data.get("trip",{}).duplicate(true))
        return false
    var pose: Dictionary = data.verified_spawn
    if not _outside_view(pose.train_alignment * train._train_bounds, train.camera) and not screen_opaque: return false
    train.train.global_transform = pose.train_alignment
    train.distance = pose.train_alignment.origin.z
    train.track_x = pose.train_alignment.origin.x
    train.set("_posed_distance",NAN)
    train._place_consist()
    spawn_evidence.placed = true
    return true

func dispose() -> void:
    for token in common_leases: await coordinator.release_module(str(token))
    common_leases.clear()

func prepare_depot(node: Node, context: Dictionary) -> Dictionary:
    var deadline: int = Time.get_ticks_msec()+180000
    while node.has_signal("module_prepared") and not bool(node.get_meta("metro2_initialization_complete",false)):
        if Time.get_ticks_msec() > deadline: return failure("DEPOT_CONSTRUCTION_TIMEOUT",str(context.module_id))
        await get_tree().process_frame
    var binding: Dictionary = context.parameters.get("world_binding",{})
    if not binding.get("station_to_world") is Transform3D: return failure("DEPOT_TRANSFORM_MISSING",str(context.module_id))
    node.global_transform = binding.station_to_world
    await load("res://modules/gameplay/world_geometry.gd").new().prepare(node,false,true)
    if not node.has_meta("metro_walk_collision"): return failure("DEPOT_COLLISION_UNPREPARED",str(context.module_id))
    node.set_meta("native_world_bounds",_module_bounds(node))
    _keep_staging_statics(node)
    node.set_meta("native_depot_ready",true)
    return {"ready":true,"error":null}

func _module_bounds(root: Node3D) -> AABB:
    var result := AABB()
    var found := false
    for node in root.find_children("*","GeometryInstance3D",true,false):
        var bounds := AABB()
        if node is MeshInstance3D and node.mesh != null: bounds = node.get_aabb()
        elif node is MultiMeshInstance3D and node.multimesh != null: bounds = node.get_aabb()
        else: continue
        var world_bounds: AABB = node.global_transform * bounds
        result = result.merge(world_bounds) if found else world_bounds
        found = true
    return result

func _actual_train_bounds() -> AABB:
    var result := AABB()
    var found := false
    for record in train._pose_cars:
        var bounds: AABB = train._pose_cache[record.node]
        var world_bounds: AABB = record.node.global_transform*bounds
        result = result.merge(world_bounds) if found else world_bounds
        found = true
    return result

func _tunnel_ends(endpoints: Array, low: float, high: float) -> Dictionary:
    for id in endpoints:
        if not connectors.has(str(id)): continue # The actual depot entry is the other endpoint.
        var connector: Node3D = connectors[str(id)]
        var record: Dictionary = _record(str(id))
        var north: bool = is_equal_approx(float(record.low), low) or is_equal_approx(float(record.low), high)
        var side: String = "North" if north else "South"
        var values: Array = []
        for track in [1,2]:
            var marker: Node3D = connector.get_node_or_null("Connections/Track"+str(track)+side+"Tunnel") as Node3D
            if marker == null: return {}
            values.append((marker.global_transform * Vector3(0,0,16.0)).z)
        if not is_equal_approx(float(values[0]),float(values[1])): return {}
        if north: high = minf(high,float(values[0]))
        else: low = maxf(low,float(values[0]))
    if high <= low: return {}
    return {"low": low, "high": high}

func _cab_closed() -> bool:
    if not is_instance_valid(train.cab_runtime) or not bool(train.cab_runtime.ready_for_play): return false
    # Pinned player_interaction.gd::close_cab_for_departure owns the original
    # static side-door contract. Do not equate asset readiness with closure.
    return is_instance_valid(gameplay.interaction) and gameplay.interaction.has_method("close_cab_for_departure") and gameplay.interaction.close_cab_for_departure() == true

func inspection(data: Dictionary) -> bool:
    var source: RefCounted = get_meta("service_binder",null)
    return source != null and source.inspection(data) == true

func _waiting_officer(id: String, root: Node3D, navigation: RefCounted) -> Dictionary:
    if id in ["uruchye","malinovka"] or waiting_officers.has(id): return {"ready":true,"error":null}
    var service: RefCounted = load("res://scripts/passengers/station_duty_service.gd").new()
    var point: Vector3 = service.call("_mirror_wait",root,navigation,id)
    if not point.is_finite(): return failure("DUTY_WAITING_POINT_UNRESOLVED",id)
    var officer: Node3D = load("res://scripts/passengers/station_duty_officer.gd").new()
    root.add_child(officer)
    officer.initialize_duty(id)
    if not is_instance_valid(officer.visual):
        officer.queue_free()
        return failure("DUTY_MODEL_UNPREPARED",id)
    officer.navigation = navigation
    officer.state = "stationDutyOfficer"
    officer.global_position = point
    waiting_officers[id] = officer
    return {"ready":true,"error":null}

func _keep_staging_statics(root: Node) -> void:
    # PROCESS_MODE_DISABLED stops gameplay during loading. Godot otherwise
    # removes collision objects from physics space with their disabled parents.
    # Retain only static collision bodies; never wake players or rigid bodies.
    if root is StaticBody3D: root.disable_mode = CollisionObject3D.DISABLE_MODE_KEEP_ACTIVE
    for child in root.get_children(): _keep_staging_statics(child)
