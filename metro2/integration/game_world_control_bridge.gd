extends Node
## Native ownership/interlock adapter. No speed integration, route simulation,
## train instantiation, new timetable, door mechanism or world-position writer.
const InfoPort = preload("res://integration/game_world_info_port.gd")
var original_info: Node
var info_port: Node
var core: Node
var actor: Node3D
var legacy: Node
var player: CharacterBody3D
var spatial: RefCounted
var validator: RefCounted
var owned := false
var locked := true
var prepared := false
var depot_target: Dictionary = {}
var depot_id := ""

func prepare(context: Dictionary, inventory: Dictionary) -> Dictionary:
    core = context.core
    actor = context.train
    spatial = context.stream
    legacy = inventory.get("legacy") as Node
    player = inventory.get("player") as CharacterBody3D
    validator = context.get("spawn_validator")
    if inventory.get("motion_owner") != actor: return fail("MOTION_OWNER_CONFLICT", "The existing V106 actor must remain the only physical writer")
    # The standalone V106 preview has no full-route path. Do not silently run
    # its straight preview physics as a fully connected line controller.
    if not _has(actor, "line") or not _has(actor, "service_ready"):
        return fail("NATIVE_ROUTE_CONTROLLER_UNBOUND", "Bind the existing resolved LineTrain controller, not the standalone preview")
    var line: Node3D = actor.get("line") as Node3D
    if not is_instance_valid(line) or line.get("path") == null: return fail("NATIVE_ROUTE_PATH_MISSING", "line.path")
    if not actor.global_transform.is_equal_approx(Transform3D.IDENTITY) or not line.global_transform.is_equal_approx(Transform3D.IDENTITY):
        return fail("NATIVE_ROUTE_FRAME_UNSUPPORTED", "The existing LineTrain path is world-aligned; no universal rotation/sign correction is inferred")
    if not is_instance_valid(legacy) or not is_instance_valid(player) or legacy.get("player") != player or legacy.get("train") != actor:
        return fail("NATIVE_PLAYER_SERVICE_UNBOUND", "Use the existing walking/cab service on this exact actor")
    for method in ["occupy_driver", "leave_driver", "_legacy_ui"]:
        if not legacy.has_method(method): return fail("NATIVE_ROLE_INTERFACE_MISSING", method)
    # The existing controller consumes these actual services every physics tick.
    for field in ["tunnels", "streamer", "passengers", "stations", "station_sound_origin", "layout", "_stream_status"]:
        if not _has(line, field) or line.get(field) == null: return fail("NATIVE_ROUTE_SERVICE_MISSING", field)
    var path_binding := bind_native_path(line)
    if not path_binding.ready: return path_binding
    if absf(float(actor.speed)) > float(core.rules.stopped_mps): return fail("MOTION_HANDOFF_REQUIRES_STOP", "initial ownership")
    original_info = actor.info_binding
    original_info.set_physics_process(false)
    original_info.set_process(false)
    info_port = InfoPort.new()
    info_port.original = original_info
    info_port.core = core
    actor.add_child(info_port)
    actor.info_binding = info_port
    actor.service_ready = false
    actor.set_physics_process(false)
    process_priority = core.process_priority + 1
    actor.process_priority = process_priority + 1
    set_physics_process(true)
    if not core.event.is_connected(_trip_event): core.event.connect(_trip_event)
    prepared = true
    return {"ready": true, "controller": actor, "physics": "existing_native", "error": null}

func claim(_data: Dictionary) -> bool:
    if not prepared or owned: return false
    var current: Node = actor.get_meta("cab_trip_session", null) as Node
    if is_instance_valid(current) and current != core: return false
    actor.set_meta("cab_trip_session", core)
    owned = true
    locked = true
    actor.service_ready = true
    actor.set_physics_process(true)
    return true

func release(_data: Dictionary = {}) -> bool:
    locked = true
    if not is_instance_valid(actor): return true
    actor.cab_runtime.command("master", -1.0)
    if actor.get_meta("cab_trip_session", null) == core: actor.remove_meta("cab_trip_session")
    # Teardown never re-enables the old terminal-reversal/timetable owners.
    actor.service_ready = false
    actor.set_physics_process(false)
    if is_instance_valid(original_info): actor.info_binding = original_info
    if is_instance_valid(info_port): info_port.queue_free()
    if is_instance_valid(core) and core.event.is_connected(_trip_event): core.event.disconnect(_trip_event)
    owned = false
    return true

func traction(data: Dictionary) -> bool:
    if not prepared or not is_instance_valid(actor): return false
    locked = bool(data.get("locked", true)) or not actor.door_system.can_move()
    return true

func _physics_process(_delta: float) -> void:
    # Run after TZ67 and before the EXISTING actor physics, so GUI cab input
    # cannot override an interlock between the two callbacks. Braking still
    # ramps through cab_v37.physics_inputs; speed/position are never clamped.
    if owned and is_instance_valid(actor) and (locked or not actor.door_system.can_move()):
        actor.throttle = false
        actor.cab_runtime.command("master", -1.0)

func player_mode(data: Dictionary) -> bool:
    if not owned or not is_instance_valid(legacy) or not is_instance_valid(player): return false
    var mode: String = str(data.get("mode", ""))
    if mode not in ["driver", "passenger"]: return false
    var trip: Dictionary = core.route.trip.duplicate(true)
    var pose: Transform3D = actor.train.global_transform
    var door_targets: Dictionary = actor.door_system.side_targets.duplicate()
    var initial: bool = bool(data.get("initial", false))
    var old_role: String = str(legacy.role)
    if initial:
        var proof: Dictionary = data.get("options", {}).get("player_spawn", {})
        if validator == null or not validator.matches(proof, player): return false
        # Native spawn_at owns its authored 4 cm floor lift.
        player.global_basis = Basis.IDENTITY
        player.spawn_at(proof.native_spawn_anchor)
        player.yaw = proof.transform.basis.get_euler().y
        player.pitch = proof.transform.basis.get_euler().x
        player.call("_eye_pose")
        if not player.global_position.is_equal_approx(proof.transform.origin): return false
    if mode == "passenger" and not _assign_trip(true): return false
    legacy.running = true
    legacy.direct_driver = false
    legacy.role = mode
    if mode == "driver":
        if not actor.select_assigned_cab(true): return _reject_role(old_role)
        var head: Node3D = actor.cab_runtime.active_head as Node3D
        if initial: player.attach_car(head)
        if player.aboard != head: return _reject_role(old_role)
        legacy.occupy_driver()
        if not bool(legacy.driver_seated): return _reject_role(old_role)
    else:
        if not initial: legacy.leave_driver(true)
        legacy.driver_seated = false
        legacy.call("_legacy_ui", false)
        if not actor.activate_character_view(player.eye): return _reject_role(old_role)
    actor.info_binding.passenger_mode = mode == "passenger"
    # No new trip, reversor assignment or train relocation is part of a role switch.
    if core.route.trip != trip or actor.train.global_transform != pose or actor.door_system.side_targets != door_targets:
        return _reject_role(old_role)
    return true

func _assign_trip(automatic: bool) -> bool:
    var facade: Node = core.lifecycle.train as Node
    if not is_instance_valid(facade) or not facade.has_method("engine_direction_for_core"): return false
    var assigned: int = int(facade.engine_direction_for_core(int(core.route.trip.get("direction", 0))))
    if assigned not in [-1, 1]: return false
    if automatic and int(actor.cab_runtime.direction) != assigned and absf(float(actor.speed)) > float(core.rules.stopped_mps): return false
    if not actor.cab_runtime.bind_trip_direction(assigned, false): return false
    # An explicit automatic trip command may set its reversor while stopped.
    # A role switch to driver never modifies the player's reversor setting.
    if automatic: actor.cab_runtime.direction = assigned
    return true

func _trip_event(kind: String, _data: Dictionary) -> void:
    if kind != "trip_changed" or not owned: return
    if not _assign_trip(core.modes.mode == "passenger"):
        locked = true
        core.event.emit("integration_blocked", {"reason": "Trip/cab direction handoff requires a confirmed stopped binding"})

func depot_route(data: Dictionary) -> bool:
    if not owned: return false
    var id: String = str(data.get("depot", ""))
    var trip: Dictionary = data.get("trip", {})
    if not spatial.held.has(id): return _depot_error("DEPOT_INSTANCE_UNREADY", id)
    var pose: Dictionary = spatial.coordinates(id, int(trip.get("direction", 0)), actor.train.global_transform.basis, false, false)
    if not pose.ready: return _depot_error("DEPOT_BINDING_UNRESOLVED", str(pose.error))
    if int(core.facts.get("npc_aboard", -1)) != 0 or bool(core.facts.get("player_in_saloon", true)):
        return _depot_error("DEPOT_CLEARANCE_NOT_CONFIRMED", id)
    var depot: Node = spatial.held[id].result.instance
    if depot.has_method("arm_terminal_arrival"):
        if not owned: return _depot_error("DEPOT_CONTROL_OWNER_MISSING", id)
        var marker: Node3D = actor.train.get_node_or_null("CoreDepotLeadingAnchor") as Node3D
        if marker == null:
            marker = Marker3D.new()
            marker.name = "CoreDepotLeadingAnchor"
            actor.train.add_child(marker)
        marker.transform = pose.native_train_anchor
        if depot.arm_terminal_arrival(marker, int(core.facts.npc_aboard), true) != true: return _depot_error("DEPOT_CONTROLLER_REJECTED", id)
    depot_id = id
    depot_target = pose
    return true

func depot_evidence() -> Dictionary:
    if depot_target.is_empty() or not is_instance_valid(actor): return {}
    var delta: Vector3 = depot_target.train_alignment.origin - actor.train.global_position
    var direction: Vector3 = depot_target.arrival_direction_world
    var distance: float = delta.dot(direction)
    var lateral: Vector3 = delta - direction * distance
    var at_depot: bool = absf(distance) <= float(core.rules.stop_tolerance_m) and lateral.length() <= 0.0001
    return {"depot": depot_id, "depot_distance_m": distance, "at_depot": at_depot}

func _depot_error(code: String, message: String) -> bool:
    locked = true
    core.event.emit("integration_blocked", {"reason": code + ": " + message})
    return false

func _reject_role(previous: String) -> bool:
    legacy.role = previous
    locked = true
    return false

func _has(object: Object, property: String) -> bool:
    if not is_instance_valid(object): return false
    for item in object.get_property_list():
        if str(item.name) == property: return true
    return false

func fail(code: String, message: String) -> Dictionary:
    return {"ready": false, "error": {"code": code, "message": message}}

func bind_native_path(line: Node3D) -> Dictionary:
    # Adapt data consumed by the SAME LinePath/LineTrain. Never instantiate
    # FullLine, invent a continuation, or create a parallel curve follower.
    var registry: Dictionary = spatial.binding_registry.registry
    if spatial.native_route_context.get("mode") in ["existing_authored_web", "assembled_full_line"]:
        # The source already supplies placement/projection/curvature. Preserve
        # that mechanism instead of rewriting its datums to a newer registry.
        for record in line.path.stations:
            var id: String = str(record.module_id)
            if not spatial.locations.has(id): return fail("NATIVE_ROUTE_DATUM_MISSING", id)
            var expected: Transform3D = spatial.locations[id].station_to_world
            if not is_equal_approx(float(record.root_z), expected.origin.z): return fail("NATIVE_ROUTE_DATUM_CONFLICT", id)
            if spatial.held.has(id) and line.station_instance(int(record.index)) != spatial.held[id].result.instance:
                return fail("NATIVE_STATION_LEASE_CONFLICT", id + ": one native station instance is required")
        return {"ready": true, "bound_station_count": line.path.stations.size(), "complete_line": false, "error": null}
    var replacements: Dictionary = {}
    for record in line.path.stations:
        var id: String = str(record.module_id)
        if not spatial.locations.has(id):
            if spatial.held.has(id): return fail("ROUTE_LOCATION_UNCONFIRMED", id)
            continue
        var frame: Variant = spatial.locations[id].get("station_to_world")
        if not frame is Transform3D or not frame.basis.is_equal_approx(Basis.IDENTITY):
            return fail("NATIVE_ROUTE_FRAME_UNSUPPORTED", id)
        var sockets: Dictionary = registry.locations[id].get("tunnel_sockets", {})
        if sockets.get("validation_status") != "CONFIRMED": return fail("ROUTE_SOCKET_UNCONFIRMED", id)
        var low := INF
        var high := -INF
        var tracks: Dictionary = {}
        for socket in sockets.get("records", []):
            var position: Array = socket.record.position
            var z: float = (frame * Vector3(float(position[0]), float(position[1]), float(position[2]))).z
            if not is_finite(z): return fail("ROUTE_SOCKET_INVALID", id)
            low = minf(low, z)
            high = maxf(high, z)
            tracks[int(socket.track_id)] = true
        if low >= high or tracks.size() != 2: return fail("ROUTE_SOCKET_PAIR_MISSING", id)
        var value: Dictionary = record.duplicate(true)
        value.root_z = frame.origin.z
        value.low = low
        value.high = high
        # stop_z is assigned from V05 for the actual trip/cab in route_facts.
        replacements[id] = value
        if spatial.held.has(id):
            var index: int = int(record.index)
            var native: Node3D = line.station_instance(index)
            var held: Node3D = spatial.held[id].result.instance
            if native != held or not native.global_transform.is_equal_approx(frame):
                return fail("NATIVE_STATION_LEASE_CONFLICT", id + ": bind the existing streamer to the same module lease")
    # Validate all changed portal pairs before mutating any native route data.
    var span_updates: Array = []
    for span in line.path.spans:
        var from_id: String = str(span.get("high_portal", {}).get("module_id", ""))
        var to_id: String = str(span.get("low_portal", {}).get("module_id", ""))
        if from_id.is_empty() or to_id.is_empty(): continue # retain authored depot ramp
        if not replacements.has(from_id) or not replacements.has(to_id): continue
        var confirmed: Dictionary = {}
        for link in registry.segments:
            if link.from == from_id and link.to == to_id: confirmed = link
        if confirmed.get("validation_status") != "CONFIRMED" or confirmed.get("socket_pairs", []).size() != 2:
            return fail("PHYSICAL_SECTION_UNCONFIRMED", from_id + " -> " + to_id)
        var high: float = replacements[from_id].low
        var low: float = replacements[to_id].high
        if high <= low or absf(high - low - float(confirmed.projected_span_m)) > 0.0001:
            return fail("PHYSICAL_SECTION_DATUM_CONFLICT", str(confirmed.id))
        if absf(float(span.bend_m) - float(confirmed.bend_m)) > 0.0001:
            return fail("NATIVE_CURVE_VERSION_CONFLICT", str(confirmed.id))
        span_updates.append({"span": span, "high": high, "low": low})
    for record in line.path.stations:
        if replacements.has(str(record.module_id)): record.merge(replacements[str(record.module_id)], true)
    for update in span_updates:
        update.span.high = update.high
        update.span.low = update.low
    return {"ready": true, "bound_station_count": replacements.size(), "complete_line": false, "error": null}
