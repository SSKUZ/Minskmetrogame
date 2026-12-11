extends Node3D
## Facade for TZ67's existing adapter. No physics integration or traffic loop.
## The actual motion/player/navigation services must acknowledge their bindings.
const SpawnValidator = preload("res://integration/safe_spawn_validator.gd")
var spawn_validator: RefCounted = SpawnValidator.new()
var initial_player_spawn: Dictionary = {}
var actor: Node3D
var core: Node
var stream: RefCounted
var adapter: RefCounted
var passenger_adapter: RefCounted
var world: Dictionary = {}
var service_nodes: Dictionary = {}
var current_location := ""
var info: Node
var services_ready := false
var cab_runtime: Node:
    get: return actor.get("cab_runtime") as Node if is_instance_valid(actor) else null
var door_system: Node:
    get: return actor.get("door_system") as Node if is_instance_valid(actor) else null
var info_binding: Node:
    get: return actor.get("info_binding") as Node if is_instance_valid(actor) else null
var speed: float:
    get: return float(actor.get("speed")) if is_instance_valid(actor) else INF
var throttle: bool:
    get: return bool(actor.get("throttle")) if is_instance_valid(actor) else false
    set(value):
        if is_instance_valid(actor): actor.set("throttle", value)
var brake: bool:
    get: return bool(actor.get("brake")) if is_instance_valid(actor) else true
    set(value):
        if is_instance_valid(actor): actor.set("brake", value)

func initialize(session: Node, train: Node3D, spatial: RefCounted, contract: Dictionary, access: Dictionary) -> Dictionary:
    core = session
    actor = train
    stream = spatial
    world = contract.duplicate(true)
    current_location = str(world.get("start_location", ""))
    var initialize_services: Callable = world.get("initialize_services", Callable())
    if not initialize_services.is_valid(): return fail("WORLD_SERVICES_UNBOUND", "initialize_services")
    var supplied: Variant = await initialize_services.call({"world": get_parent(), "core": core, "train": actor,
        "module_access": access, "stream": stream, "binding_registry": world.get("binding_registry"), "spawn_validator": spawn_validator, "passenger_policy": "res://modules/line/platform_passenger_policy.json"})
    if not supplied is Dictionary or supplied.get("ready") != true: return fail("WORLD_SERVICES_NOT_READY", str(supplied))
    service_nodes = supplied
    if not is_instance_valid(cab_runtime) or not cab_runtime.has_method("bind_trip_direction"):
        return fail("V03_INTERFACE_MISSING", "cab_runtime")
    if not is_instance_valid(door_system) or not door_system.has_method("request_side"):
        return fail("DOOR_INTERFACE_MISSING", "request_side")
    for key in ["passengers", "player", "motion_owner"]:
        if not service_nodes.get(key) is Node or not is_instance_valid(service_nodes[key]): return fail("WORLD_SERVICE_MISSING", key)
    var duty: Object = service_nodes.get("duty_service") as Object
    if not is_instance_valid(duty) or not duty.has_method("present") or not duty.has_method("bind_session"):
        return fail("DUTY_SERVICE_MISSING", "Use the existing RefCounted station duty service")
    if service_nodes.get("platform_policy_bound") != true or service_nodes.get("native_train_motion_bound") != true:
        return fail("WORLD_SERVICE_NOT_CONFIRMED", "Both-platform policy and existing V106 route motion must be bound")
    var platform_bindings: Dictionary = stream.bind_native_platforms(service_nodes.passengers)
    if not platform_bindings.ready: return platform_bindings
    info = supplied.get("info") as Node
    if not is_instance_valid(info) or not info.has_method("set_route_context"): return fail("ANNOUNCER_INTERFACE_MISSING", "TZ54 INFO controller")
    var constants: Dictionary = core.get_script().get_script_constant_map()
    var script: Script = constants.get("ExistingAdapter") as Script
    var passengers_script: Script = constants.get("PassengerAdapter") as Script
    if script == null or passengers_script == null: return fail("TZ67_ADAPTER_MISSING", "Use the pinned core adapters")
    adapter = script.new()
    passenger_adapter = passengers_script.new()
    var context: Callable = world.get("ports", {}).get("passenger_context", Callable())
    if not context.is_valid(): return fail("NPC_CONTEXT_UNBOUND", "passenger_context")
    passenger_adapter.configure(core, service_nodes.passengers, context)
    var callbacks: Dictionary = world.get("ports", {}).duplicate()
    callbacks.sample = sample
    callbacks.traction_interlock = _traction_interlock
    callbacks.passengers = Callable(passenger_adapter, "command")
    # The V03 adapter calls this after assigning the leading cab, preserving trip.
    callbacks.player_mode = _player_mode
    callbacks.relocate = _relocate
    adapter.configure(core, self, service_nodes.get("legacy") as Node, service_nodes.passengers, callbacks)
    for method in ["set_route_context", "set_mode"]:
        if not info.has_method(method): return fail("ANNOUNCER_INTERFACE_MISSING", method)
    core.event.connect(_event)
    services_ready = true
    return {"ready": true, "ports": adapter.bindings(), "info": info, "error": null}

func validate_player_start(selection: Dictionary, station_id: String, direction: int) -> Dictionary:
    var player: CharacterBody3D = service_nodes.get("player") as CharacterBody3D
    if not is_instance_valid(player): return fail("NATIVE_PLAYER_UNAVAILABLE", station_id)
    var mode: String = str(selection.get("mode", ""))
    var request := {"module_id": station_id, "spawn_type": "player_" + mode, "player": player}
    if mode == "passenger":
        if not stream.held.has(station_id): return fail("STATION_INSTANCE_MISSING", station_id)
        var station: Node3D = stream.held[station_id].result.instance as Node3D
        var marker: Node3D = station.get_node_or_null("PassengerAnchors/PlatformCentre") as Node3D
        var selector: Dictionary = stream.preflight(station_id, direction, native_basis())
        if not selector.ready: return selector
        var binding: Dictionary = stream.locations[station_id].get("boarding_by_track", {}).get(str(int(selector.query.track_id)), {})
        if binding.is_empty(): return fail("PLAYER_WAITING_AREA_UNCONFIRMED", station_id)
        var walk: Rect2 = binding.waiting_walk
        var obstacles: Array = []
        for values in binding.navigation.obstacles: obstacles.append(Rect2(float(values[0]), float(values[1]), float(values[2]), float(values[3])))
        request.owner = station
        if marker == null:
            var legacy: Node = service_nodes.get("legacy") as Node
            if not is_instance_valid(legacy): return fail("PLAYER_SPAWN_SERVICE_UNBOUND", station_id)
            var station_record: Dictionary = legacy.line._record(station_id)
            var point: Vector3 = legacy.platform_spawn(int(station_record.index))
            if not point.is_finite(): return fail("PLAYER_PLATFORM_SPAWN_UNRESOLVED", station_id)
            marker = Marker3D.new()
            station.add_child(marker)
            marker.global_position = point
            marker.set_meta("native_navigation_anchor",true)
        request.marker = marker
        request.local_bounds = AABB(Vector3(walk.position.x, binding.bounds.position.y, walk.position.y), Vector3(walk.size.x, 0, walk.size.y))
        request.obstacles = obstacles
        request.look_basis = marker.global_transform.basis if marker != null else Basis.IDENTITY
        var source: Dictionary = stream.binding_registry.registry.locations[station_id]
        request.source_marker = {"commit": source.source_commit, "path": station.scene_file_path, "anchor": "/PassengerAnchors/PlatformCentre"}
        if marker.has_meta("native_navigation_anchor"):
            request.source_marker = {"commit":"40fa188132484db90cce6a7163077f98d5e2fad6", "path":"metro2/modules/gameplay/gameplay_service.gd", "anchor":"/platform_spawn", "derived_station_source":source.source_commit}
    elif mode == "driver":
        var source: Script = load("res://modules/gameplay/cab_access.gd") as Script
        if source == null: return fail("CAB_ACCESS_SOURCE_MISSING", "cab_access.gd")
        var access: RefCounted = source.new()
        var points: Array = access.prepare_points(actor.get("train") as Node3D)
        var selected: Dictionary = {}
        for point in points:
            if point.car == cab_runtime.get("active_head"): selected = point
        if selected.is_empty() or (selected.get("driving_workplace") != true and not (selected.car.is_ancestor_of(cab_runtime) and bool(cab_runtime.get("ready_for_play")))):
            return fail("SAFE_DRIVER_WORKPLACE_UNRESOLVED", "The active cab requires an authored driving workplace and native clearance")
        request.owner = selected.car
        request.marker = selected.interior
        request.local_bounds = selected.zone
        request.look_basis = selected.interior.global_transform.basis
        var origin: Dictionary = {}
        for record in stream.binding_registry.registry.spawns:
            if record.module_id == "v106" and int(record.get("car_number", 0)) == int(selected.number): origin = record.source_marker
        if origin.is_empty(): return fail("CAB_SPAWN_PROVENANCE_MISSING", str(selected.number))
        request.source_marker = origin.duplicate(true)
    else:
        return fail("PLAYER_MODE_INVALID", mode)
    initial_player_spawn = await spawn_validator.validate_player(request)
    return initial_player_spawn

func native_basis() -> Basis:
    var root: Node3D = actor.get("train") as Node3D if is_instance_valid(actor) else null
    return root.global_transform.basis if is_instance_valid(root) else Basis(Vector3.ZERO, Vector3.ZERO, Vector3.ZERO)

func engine_direction_for_core(direction: int) -> int:
    if direction not in [-1, 1] or current_location.is_empty(): return 0
    var checked: Dictionary = stream.preflight(current_location, direction, native_basis())
    if not checked.ready: return 0
    var query: Dictionary = checked.query
    # Transform the declared core-positive world axis into the real native train
    # frame. Neither a route sign nor a station rotation is universally negated.
    var axis: Vector3 = query.trip_positive_world
    var dot: float = (-native_basis().z).dot(axis * float(direction))
    if absf(absf(dot) - 1.0) > 0.0001: return 0
    var assigned: int = 1 if dot > 0 else -1
    if assigned != int(query.assigned_cab_direction): return 0
    query.train_basis_station = query.station_to_world.basis.inverse() * native_basis()
    query.trip_positive_in_station = query.station_to_world.basis.inverse() * axis
    var valid: Dictionary = stream.stops.validate_stop_binding(query)
    return assigned if valid.ready else 0

func assigned_cab_direction() -> int:
    return engine_direction_for_core(int(core.route.trip.get("direction", 0))) if is_instance_valid(core) else 0

func select_assigned_cab(control_transfer: bool = false) -> bool:
    var assigned := assigned_cab_direction()
    return assigned in [-1, 1] and is_instance_valid(cab_runtime) and cab_runtime.bind_trip_direction(assigned, control_transfer)

func sample() -> Dictionary:
    var callback: Callable = world.get("ports", {}).get("sample", Callable())
    if not callback.is_valid(): return {}
    var supplied: Variant = callback.call()
    if not supplied is Dictionary: return {}
    var facts: Dictionary = supplied.duplicate(true)
    current_location = str(facts.get("station", current_location))
    if is_instance_valid(core) and not core.route.trip.is_empty():
        current_location = str(core.route.trip.station)
        var pose: Dictionary = stream.coordinates(current_location, int(core.route.trip.direction), native_basis())
        if not pose.ready:
            core.event.emit("integration_blocked", {"reason": str(pose.error)})
            return {}
        var section: Dictionary = physical_route_facts(pose)
        facts.physical_route = section
        if not section.ready:
            facts.route_ready = false
            facts.distance_to_stop_m = INF
            core.port("departure_lock", {"locked": true})
            core.event.emit("integration_blocked", {"reason": str(section.error)})
            return facts
        facts.merge(section.facts, true)
        facts.stop_binding = pose
        # Keep core's logical track separate from the selected physical rail.
        facts.physical_track_id = pose.track_id
        facts.track = int(core.route.trip.track)
        var query: Dictionary = stream.preflight(current_location, int(core.route.trip.direction), native_basis()).query
        if int(query.get("trip_track", 0)) != int(core.route.trip.track):
            core.event.emit("integration_blocked", {"reason": "Logical/physical track mapping is not confirmed"})
            return {}
        if bool(facts.get("at_station", false)) and absf(speed) <= float(core.rules.stopped_mps):
            var actual_root: Node3D = actor.get("train") as Node3D
            var actual_local: Transform3D = query.station_to_world.affine_inverse() * actual_root.global_transform
            var expected_local: Transform3D = query.station_to_world.affine_inverse() * pose.train_alignment
            if absf(actual_local.origin.x - expected_local.origin.x) > 0.0001 or absf(actual_local.origin.y - expected_local.origin.y) > 0.0001 or not actual_local.basis.is_equal_approx(expected_local.basis):
                core.event.emit("integration_blocked", {"reason": "Actual train is not aligned with the selected physical track"})
                return {}
            var binding: Dictionary = stream.locations[current_location].boarding_by_track[str(int(pose.track_id))]
            var approaches: Dictionary = stream.binding_registry.bind_doors(binding, service_nodes.passengers, actor.get("train") as Node3D, query.station_to_world)
            if not approaches.ready:
                core.event.emit("integration_blocked", {"reason": str(approaches.error)})
                return {}
            facts.boarding_binding = approaches.binding
        # Real platform side is derived by V05, not from travel-direction sign.
        if pose.has("platform_side"): facts.platform_side = pose.platform_side
        else: facts.erase("platform_side")
    facts.route_ready = bool(facts.get("route_ready", false)) and stream.window_ready(str(core.route.trip.get("station", "")))
    if passenger_adapter != null: facts.merge(passenger_adapter.evidence(), true)
    return facts

func _process(delta: float) -> void:
    if not services_ready: return
    var update: Callable = world.get("update_world_services", Callable())
    if update.is_valid(): update.call(delta)

func _relocate(data: Dictionary) -> bool:
    var trip: Dictionary = data.get("trip", {})
    var supplied: Dictionary = data.get("spawn", {})
    var location: String = str(supplied.get("location_id", ""))
    var direction: int = int(trip.get("direction", 0))
    var pose: Dictionary = stream.coordinates(location, direction, native_basis(), true)
    if not pose.ready or absf(speed) > float(core.rules.stopped_mps): return false
    var callback: Callable = world.get("ports", {}).get("relocate", Callable())
    if not callback.is_valid(): return false
    var request := data.duplicate(true)
    request.verified_spawn = pose
    if callback.call(request) != true: return false
    var native_root: Node3D = actor.get("train") as Node3D
    if native_root == null or not native_root.global_transform.is_equal_approx(pose.train_alignment):
        core.event.emit("integration_blocked", {"reason": "Relocation differs from the verified V05 spawn"})
        return false
    current_location = location
    var assigned: int = int(pose.assigned_cab_direction)
    if not cab_runtime.bind_trip_direction(assigned, false):
        core.event.emit("integration_blocked", {"reason": "Cab assignment after safe relocation was rejected"})
        return false
    return true

func _traction_interlock(data: Dictionary) -> bool:
    var callback: Callable = world.get("ports", {}).get("traction_interlock", Callable())
    if not callback.is_valid(): return false
    var effective: Dictionary = data.duplicate()
    if not stream.window_ready(str(core.route.trip.get("station", ""))): effective.locked = true
    if adapter != null: adapter.locked = bool(effective.get("locked", true))
    if not bool(effective.get("locked", true)):
        var direction := assigned_cab_direction()
        if direction == 0 or int(cab_runtime.get("active_trip_direction")) != direction:
            callback.call({"locked": true})
            return false
    return callback.call(effective) == true

func _player_mode(data: Dictionary) -> bool:
    var callback: Callable = world.get("ports", {}).get("player_mode", Callable())
    if not callback.is_valid(): return false
    var request := data.duplicate(true)
    request.binding_registry = world.get("binding_registry")
    request.resolve_player_spawn = world.get("resolve_player_spawn", Callable())
    if bool(request.get("initial", false)):
        if not spawn_validator.matches(initial_player_spawn, service_nodes.player): return false
        var options: Dictionary = request.get("options", {}).duplicate(true)
        options.player_spawn = initial_player_spawn
        request.options = options
    return callback.call(request) == true

func _event(kind: String, data: Dictionary) -> void:
    if kind == "physical_trip_assigned":
        current_location = str(data.get("station", ""))
        if not select_assigned_cab(false):
            core.set_physics_process(false)
            core.port("departure_lock", {"locked": true})
            core.event.emit("integration_blocked", {"reason": "V03 trip assignment rejected"})

func shutdown() -> Dictionary:
    if is_instance_valid(core):
        core.set_physics_process(false)
        core.port("departure_lock", {"locked": true})
        if adapter != null and not adapter.release_control(): return fail("CONTROL_RELEASE_REJECTED", "Current owner must stop safely")
        if core.event.is_connected(_event): core.event.disconnect(_event)
    var cleanup: Callable = world.get("shutdown_services", Callable())
    if cleanup.is_valid(): await cleanup.call(service_nodes)
    services_ready = false
    return {"ready": true, "error": null}

func fail(code: String, message: String) -> Dictionary:
    return {"ready": false, "error": {"code": code, "message": message}}

func physical_route_facts(stop: Dictionary) -> Dictionary:
    # Read the existing native path; do not integrate distance, speed or time.
    var line: Node3D = actor.get("line") as Node3D
    if not is_instance_valid(line) or line.get("path") == null:
        return fail("NATIVE_ROUTE_CONTROLLER_UNBOUND", current_location)
    var direction: int = int(core.route.trip.direction)
    var index: int = stream.route.find(current_location)
    if index < 0: return fail("PHYSICAL_STATION_UNKNOWN", current_location)
    var record: Dictionary = {}
    for item in line.path.stations:
        if str(item.module_id) == current_location: record = item
    if record.is_empty(): return fail("NATIVE_ROUTE_STATION_MISSING", current_location)
    var root: Node3D = actor.get("train") as Node3D
    if not is_instance_valid(root): return fail("TRAIN_ROOT_MISSING", current_location)
    var target: Transform3D = stop.train_alignment
    var native_z: float = float(actor.get("distance"))
    if not is_finite(native_z): return fail("NATIVE_PROGRESS_INVALID", current_location)
    # Existing LineTrain advances this native path parameter. The stop target
    # is the V05 native-root alignment, NOT the old universal stop_local_z.
    record.stop_z = target.origin.z
    var sign_z: float = float((stop.arrival_direction_world as Vector3).z)
    if absf(absf(sign_z) - 1.0) > 0.0001: return fail("NATIVE_DIRECTION_FRAME_UNSUPPORTED", current_location)
    var remaining: float = (target.origin.z - native_z) * sign_z
    var point: Vector3 = line.path.position_at(native_z, float(actor.get("track_x")))
    var expected_x: float = target.origin.x
    if absf(float(actor.get("track_x")) - expected_x) > 0.0001:
        return fail("NATIVE_PHYSICAL_TRACK_CONFLICT", str(stop.track_id))
    if stream.native_route_context.get("mode") == "assembled_full_line":
        return _assembled_route_facts(stop, record, native_z, remaining, point, index, direction)
    var section_id := "station:" + current_location
    var on_confirmed_path := false
    for station in line.path.stations:
        var id: String = str(station.module_id)
        if spatial_location_confirmed(id) and native_z >= float(station.low) and native_z <= float(station.high):
            on_confirmed_path = true
            section_id = "station:" + id
    # Every intervening span must have a confirmed registry entry AND a live
    # tunnel lease. Coordinate recipes alone never prove tunnel readiness.
    for span in line.path.spans:
        if native_z <= float(span.high) and native_z >= float(span.low):
            var a: String = str(span.get("high_portal", {}).get("module_id", ""))
            var b: String = str(span.get("low_portal", {}).get("module_id", ""))
            if a.is_empty() or b.is_empty():
                if a.is_empty() and b == "uruchye" and _native_uruchye_connection(line, native_z):
                    on_confirmed_path = true
                    section_id = "depot__uruchye"
                    continue
                return fail("DEPOT_PHYSICAL_CONNECTION_UNCONFIRMED", a + " -> " + b)
            var link: Dictionary = {}
            for candidate in stream.binding_registry.registry.segments:
                if candidate.from == a and candidate.to == b: link = candidate
            if link.get("validation_status") != "CONFIRMED": return fail("PHYSICAL_SECTION_UNCONFIRMED", a + " -> " + b)
            var resident := false
            for lease in stream.held.values():
                var endpoints: Array = lease.get("endpoints", [])
                if a in endpoints and b in endpoints: resident = true
            if not resident: return fail("TUNNEL_NOT_READY", str(link.id))
            section_id = str(link.id)
            on_confirmed_path = true
    if not on_confirmed_path and _native_uruchye_connection(line, native_z):
        section_id = "depot__uruchye"
        on_confirmed_path = true
    if not on_confirmed_path: return fail("PHYSICAL_PATH_GAP", str(native_z))
    var nearest: Dictionary = line.path.nearest_station(native_z)
    var at_station: bool = str(nearest.get("module_id", "")) == current_location and native_z >= float(record.low) and native_z <= float(record.high)
    var allowed: bool = stream.window_ready(current_location) and actor.door_system.can_move() and int(cab_runtime.active_trip_direction) == int(stop.assigned_cab_direction)
    return {"ready": true, "error": null, "facts": {"distance_to_stop_m": remaining,
        "distance_domain": "native_path_parameter_metres", "physical_section": section_id,
        "target_station": current_location, "current_station": str(nearest.get("module_id", "")),
        "next_station": _next_station(index, direction) if at_station else current_location,
        "physical_track_id": stop.track_id, "arrival_direction_world": stop.arrival_direction_world,
        "path_point_world": point, "stop_marker": stop.source_marker,
        "tunnel_ready": true, "departure_allowed": allowed,
        "at_station": at_station, "station": current_location if at_station else str(nearest.get("module_id", ""))}}

func _next_station(index: int, direction: int) -> String:
    # Public route is Uruchye -> Malinovka; core+ is the opposite order.
    var next: int = index - direction
    return str(stream.route[next]) if next >= 0 and next < stream.route.size() else ""

func validate_train_start(train: Node3D, spatial: RefCounted, location: String, spawn: Dictionary) -> Dictionary:
    # A source-confirmed SpawnPose is still not evidence of collision clearance.
    # Do not derive a root pose from an ambiguous depot rail/head marker.
    var line: Node3D = train.get("line") as Node3D
    if not is_instance_valid(line) or line.get("path") == null:
        return fail("NATIVE_ROUTE_CONTROLLER_UNBOUND", location)
    var target: Transform3D = spawn.train_alignment
    var rail: Transform3D = line.path.frame_at(target.origin.z, float(train.get("track_x")))
    var reference: Dictionary = spatial.binding_registry.stops.train_reference
    var values: Array = reference.body_offset_m
    var offset := Vector3(float(values[0]), float(values[1]), float(values[2]))
    var path_source := {"commit": "4889e2ccf741c3362b20f77b6671a1c78f5063dd", "path": "metro2/modules/line/line_path.gd", "anchor": "/frame_at"}
    var lift_source := {"commit": str(reference.source_commit), "path": "metro2/scripts/v106_four_cars_preview.gd", "anchor": "/_ready"}
    var native_frames: Dictionary = {}
    # Native LineTrain positions each car/bogie along the rail in WORLD space.
    # Its PlayerTrainPlacement root does not itself follow depot ramp height.
    # Compare the real source car poses instead of adding 6 m to the root.
    var records: Array = train.get("_pose_cars")
    if records.size() != 4: return fail("NATIVE_CAR_RAIL_BINDING_MISSING", location)
    for record in records:
        var front: Vector3 = line.path.frame_at(float(train.distance) + float(record.front), float(train.track_x)).origin
        var rear: Vector3 = line.path.frame_at(float(train.distance) + float(record.rear), float(train.track_x)).origin
        var tangent: Vector3 = (rear - front).normalized()
        var right: Vector3 = Vector3.UP.cross(tangent).normalized()
        var basis: Basis = Basis(right, tangent.cross(right).normalized(), tangent) * record.basis
        var centre: Vector3 = front.lerp(rear, float(record.balance)) + Vector3(record.centre.x, record.centre.y + offset.y, 0)
        native_frames[str(record.node.name)] = Transform3D(basis, centre - basis * record.model_centre)
    var axis: Vector3 = spawn.get("arrival_direction_world", Vector3.ZERO)
    if not spatial.held.has(location): return fail("TRAIN_SPAWN_ENVIRONMENT_MISSING", location)
    var environment: Node3D = spatial.held[location].result.instance as Node3D
    var checked: Dictionary = await spawn_validator.validate_train({"module_id": location,
        "actor": train, "root": train.get("train"), "environment": environment, "source_marker": spawn.source_marker,
        "transform": target, "rail_pose": rail, "body_offset": offset, "rail_source": path_source,
        "offset_source": lift_source, "native_car_frames": native_frames, "assigned_cab_direction": spawn.assigned_cab_direction,
        "departure_axis": axis})
    return checked

func timetable_overrides(contract: Dictionary) -> Dictionary:
    var timing: Dictionary = contract.get("travel_time_contract", {})
    var model: Dictionary = timing.get("estimator", {})
    for key in ["maximum_speed_mps", "traction_acceleration_mps2", "service_brake_deceleration_mps2", "traction_weakening_fraction"]:
        if not model.has(key) or not is_finite(float(model[key])) or float(model[key]) <= 0:
            return fail("TRAVEL_TIME_PARAMETERS_UNCONFIRMED", key)
    var cap: float = minf(float(model.maximum_speed_mps), float(core.rules.cruise_mps))
    var accel: float = float(model.traction_acceleration_mps2)
    var braking: float = minf(float(model.service_brake_deceleration_mps2), float(core.rules.braking_mps2))
    var weakening: float = float(model.traction_weakening_fraction) / float(model.maximum_speed_mps)
    if cap <= 0 or braking <= 0 or weakening * cap >= 1:
        return fail("TRAVEL_TIME_PARAMETERS_INVALID", "native acceleration/cruise/braking")
    var seconds: Array = core.rules.virtual_segment_seconds.duplicate()
    var evidence: Array = []
    for i in range(core.rules.stations.size() - 1):
        var a: String = str(core.rules.stations[i])
        var b: String = str(core.rules.stations[i + 1])
        var link: Dictionary = {}
        var available: Array = stream.segments if stream.native_route_context.get("mode") == "assembled_full_line" else stream.binding_registry.registry.segments
        for item in available:
            if (item.from == a and item.to == b) or (item.from == b and item.to == a): link = item
        if (link.get("validation_status") != "CONFIRMED" and not (stream.native_route_context.get("mode") == "assembled_full_line" and link.has("native_segment"))) or not stream.locations.has(a) or not stream.locations.has(b):
            evidence.append({"from": a, "to": b, "physical_seconds": null, "validation_status": "UNRESOLVED", "virtual_default_retained": true})
            continue
        var longest := 0.0
        var distances: Array = []
        for direction in [-1, 1]:
            var from_pose: Dictionary = stream.coordinates(a, direction, native_basis(), false, false)
            var to_pose: Dictionary = stream.coordinates(b, direction, native_basis(), false, false)
            if not from_pose.ready or not to_pose.ready: return fail("TRAVEL_TIME_STOP_BINDING_INVALID", a + " -> " + b)
            var distance: float = absf(to_pose.train_alignment.origin.z - from_pose.train_alignment.origin.z)
            if not is_finite(distance) or distance <= 0: return fail("TRAVEL_TIME_DISTANCE_INVALID", str(link.id))
            # Analytic integral of the existing native speed weakening law at
            # nominal adhesion. This estimates time; it never drives the train.
            var low := 0.0
            var high := cap
            for iteration in range(32):
                var peak: float = (low + high) * 0.5
                var t_acc: float = -log(1.0 - weakening * peak) / (accel * weakening)
                var ramp_distance: float = (t_acc - peak / accel) / weakening + peak * peak / (2.0 * braking)
                if ramp_distance > distance: high = peak
                else: low = peak
            var peak: float = low
            if peak <= 0: return fail("TRAVEL_TIME_ESTIMATE_INVALID", str(link.id))
            var accelerate_seconds: float = -log(1.0 - weakening * peak) / (accel * weakening)
            var ramp_distance: float = (accelerate_seconds - peak / accel) / weakening + peak * peak / (2.0 * braking)
            var estimate: float = accelerate_seconds + peak / braking + maxf(0.0, distance - ramp_distance) / peak
            longest = maxf(longest, estimate)
            distances.append({"trip_direction": direction, "native_parameter_distance_m": distance, "estimated_seconds": estimate})
        seconds[i] = maxf(float(timing.target_seconds[0]), longest)
        evidence.append({"from": a, "to": b, "seconds": seconds[i], "directions": distances,
            "validation_status": "ESTIMATED_NOT_MEASURED", "long_span": float(seconds[i]) > float(timing.target_seconds[1])})
    return {"ready": true, "overrides": {"virtual_segment_seconds": seconds}, "segments": evidence, "error": null}

func spatial_location_confirmed(id: String) -> bool:
    return stream.locations.has(id) and stream.binding_registry.registry.locations.get(id, {}).get("validation_status") == "CONFIRMED"

func _native_uruchye_connection(line: Node3D, native_z: float) -> bool:
    # Preserve the authored Uruchye ramp (route_profile.gd), not a newly
    # extrapolated station/depot socket. Malinovka has no corresponding source.
    if not spatial_location_confirmed("uruchye") or not spatial_location_confirmed("depot") or not stream.held.has("depot"): return false
    if line.path.stations.is_empty() or str(line.path.stations[0].module_id) != "uruchye": return false
    var constants: Dictionary = line.path.get_script().get_script_constant_map()
    if not constants.has("DEPOT_STOP") or not is_finite(float(constants.DEPOT_STOP)): return false
    if native_z < float(line.path.stations[0].high) or native_z > float(constants.DEPOT_STOP): return false
    if line.tunnels.size() != 2: return false
    for tunnel in line.tunnels:
        if not is_instance_valid(tunnel) or tunnel.get("base_ready") != true: return false
    return true

func _assembled_route_facts(stop: Dictionary, record: Dictionary, native_z: float, remaining: float, point: Vector3, index: int, direction: int) -> Dictionary:
    var active := ""
    var host: Node3D = stream.native_route_context.line
    for station in host.stations:
        if native_z >= float(station.low) and native_z <= float(station.high): active = "station:" + str(station.module_id)
    for link in stream.segments:
        var span: Dictionary = link.get("native_segment", {})
        if span.is_empty() or native_z < float(span.low) or native_z > float(span.high): continue
        var key: String = "segment:" + str(link.id)
        if not stream.held.has(key): return fail("TUNNEL_NOT_READY", str(link.id))
        active = str(link.id)
    if active.is_empty() and native_z > float(host.stations[0].high) and stream.held.has("depot"): active = "depot__uruchye"
    if active.is_empty() and native_z < float(host.stations[-1].low) and stream.held.has("depot_malinovka"): active = "malinovka__depot"
    if active.is_empty(): return fail("PHYSICAL_PATH_GAP", str(native_z))
    var at_station: bool = native_z >= float(record.low) and native_z <= float(record.high)
    return {"ready": true, "error": null, "facts": {"distance_to_stop_m": remaining,
        "distance_domain": "native_path_parameter_metres", "physical_section": active,
        "target_station": current_location, "next_station": _next_station(index,direction),
        "physical_track_id": stop.track_id, "arrival_direction_world": stop.arrival_direction_world,
        "path_point_world": point, "stop_marker": stop.source_marker,
        "tunnel_ready": true, "at_station": at_station,
        "station": current_location if at_station else str(host.path.nearest_station(native_z).module_id),
        "spatial_validation": "PROJECT" if current_location in host.profile.project_station_ids else "AUTHORED_WEB"}}

func recover_player(id: String) -> Dictionary:
    var native: Node = service_nodes.get("legacy") as Node
    if not is_instance_valid(native): return fail("NATIVE_PLAYER_UNAVAILABLE", id)
    var checked: Dictionary = await validate_player_start({"mode":"passenger"}, id, int(core.route.trip.get("direction",1)))
    if not checked.ready: return checked
    if not spawn_validator.matches(checked, native.player): return fail("SPAWN_VALIDATION_EXPIRED", id)
    native.interaction.release_seat()
    native.player.seated = false
    if is_instance_valid(native.player.aboard): native.player.attach_car(null)
    native.player.spawn_at(checked.native_spawn_anchor)
    native.player.global_basis = checked.transform.basis
    native.player.eye.position.y = float(native.rules.walking.eye_height)
    native.train.activate_character_view(native.player.eye)
    native._safe_station = int(native.line._record(id).index)
    return {"ready": true, "error": null}

func validate_hidden_train_pose(id: String, pose: Dictionary) -> Dictionary:
    if not core.lifecycle.reusable(): return fail("TZ67_RELOCATION_GUARD", id)
    var assigned: int = int(pose.assigned_cab_direction)
    var previous_assignment: int = int(actor.cab_runtime.active_trip_direction)
    if not actor.cab_runtime.bind_trip_direction(assigned, false): return fail("V03_ASSIGNMENT_REJECTED", id)
    var host: Node3D = stream.native_route_context.line
    var root: Node3D = actor.train
    var z: float = pose.train_alignment.origin.z
    var track_x: float = pose.train_alignment.origin.x
    var expected_frames: Dictionary = {}
    for record in actor._pose_cars:
        var front: Vector3 = host.path.frame_at(z+float(record.front), track_x).origin
        var rear: Vector3 = host.path.frame_at(z+float(record.rear), track_x).origin
        var tangent: Vector3 = (rear-front).normalized()
        var right: Vector3 = Vector3.UP.cross(tangent).normalized()
        var basis: Basis = Basis(right,tangent.cross(right).normalized(),tangent)*record.basis
        var centre: Vector3 = front.lerp(rear,float(record.balance))+Vector3(record.centre.x,record.centre.y+0.22,0)
        expected_frames[str(record.node.name)] = Transform3D(basis,centre-basis*record.model_centre)
    var proof: Dictionary = await spawn_validator.validate_train({"module_id": id,"actor":actor,"root":root,
        "source_marker":pose.source_marker,"transform":pose.train_alignment,"rail_pose":host.path.frame_at(z,track_x),
        "body_offset":Vector3(0,0.22,0),"rail_source":pose.source_marker,"offset_source":pose.source_marker,
        "native_car_frames":expected_frames,"virtual_native_pose":true,"environment":stream.held[id].result.instance,
        "assigned_cab_direction":assigned,"departure_axis":pose.arrival_direction_world})
    if not proof.ready:
        actor.cab_runtime.bind_trip_direction(previous_assignment,false)
        return proof
    var selector: Dictionary = stream.preflight(id, int(pose.trip_direction), native_basis()).query
    selector.merge({"coordinate_space":"station_local","local_pose":selector.station_to_world.affine_inverse()*pose.train_alignment,
        "reference":"native_train_root","source_marker":pose.source_marker,"safe":true,
        "safe_evidence_id":"runtime:"+str(proof.physics_frame)},true)
    var registered: Dictionary = stream.stops.register_spawn_binding(id,selector)
    if not registered.ready: return registered
    return proof
