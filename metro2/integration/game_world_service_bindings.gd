extends RefCounted
## Resolves existing objects, never constructs substitute movement/NPC services.
const NativeControl = preload("res://integration/game_world_control_bridge.gd")
var control: Node
var native_control_required := true
var world: Dictionary = {}
var inventory: Dictionary = {}
var active: Dictionary = {}
var session: Node
var actor: Node3D
var spatial: RefCounted
var owns_duty := false

func install(input: Dictionary) -> Dictionary:
    world = input.duplicate(true)
    if not world.get("service_nodes", {}) is Dictionary or not world.get("ports", {}) is Dictionary:
        return fail("WORLD_SERVICE_BINDINGS_INVALID", "service_nodes/ports")
    inventory = world.get("service_nodes", {}).duplicate()
    if inventory.is_empty(): return {"ready": true, "world_bindings": world, "error": null}
    # Explicit custom hosts remain authoritative; never silently replace them.
    if world.get("initialize_services", Callable()).is_valid(): return {"ready": true, "world_bindings": world, "error": null}
    var existing_ports: Dictionary = world.get("ports", {})
    var provided_control := 0
    for key in ["exclusive_control", "release_exclusive_control", "traction_interlock", "player_mode"]:
        if existing_ports.get(key, Callable()).is_valid(): provided_control += 1
    if provided_control not in [0, 4]: return fail("CONTROL_PORT_SET_INCOMPLETE", "Bind one complete ownership/interlock/role set")
    native_control_required = provided_control == 0
    control = NativeControl.new() if native_control_required else null
    var supplied_motion: Callable = world.get("prepare_motion", Callable())
    if supplied_motion.is_valid(): inventory.motion_provider = supplied_motion
    world.prepare_motion = prepare_native_motion
    world.initialize_services = initialize
    world.startup_ready = startup_ready
    world.shutdown_services = shutdown
    world.update_world_services = update
    var ports: Dictionary = world.get("ports", {}).duplicate()
    if native_control_required:
        var native_ports := {"exclusive_control": Callable(control, "claim"), "release_exclusive_control": Callable(control, "release"),
            "traction_interlock": Callable(control, "traction"), "player_mode": Callable(control, "player_mode"), "depot_route": Callable(control, "depot_route")}
        for key in native_ports:
            if not ports.get(key, Callable()).is_valid(): ports[key] = native_ports[key]
    if not ports.get("inspection", Callable()).is_valid(): ports.inspection = inspection
    var sample: Callable = ports.get("sample", Callable())
    if sample.is_valid():
        inventory.sample_provider = sample
        ports.sample = sample_with_duty
    var release_gate: Callable = ports.get("can_release_location", Callable())
    if release_gate.is_valid():
        inventory.release_gate = release_gate
        ports.can_release_location = can_release_location
    var role: Callable = ports.get("player_mode", Callable())
    if role.is_valid() and role.get_method() == "switch_role":
        return fail("ROLE_PORT_RECURSION", "Legacy switch_role already delegates to TZ67; bind the native placement/ownership port")
    world.ports = ports
    return {"ready": true, "world_bindings": world, "error": null}

func prepare_native_motion(context: Dictionary, nodes: Dictionary) -> Dictionary:
    var supplied: Callable = inventory.get("motion_provider", Callable())
    if supplied.is_valid():
        var result: Variant = await supplied.call(context, nodes)
        if not result is Dictionary or result.get("ready") != true: return fail("NATIVE_MOTION_PREPARATION_FAILED", str(result))
        if not native_control_required: return result
    elif not native_control_required:
        return fail("NATIVE_MOTION_BINDING_UNRESOLVED", "Custom control ports need an actual motion provider")
    if not is_instance_valid(control): return fail("NATIVE_CONTROL_BRIDGE_MISSING", "ownership")
    if control.get_parent() == null: context.world.add_child(control)
    return control.prepare(context, nodes)

func initialize(context: Dictionary) -> Dictionary:
    session = context.core
    actor = context.train
    spatial = context.stream
    active = inventory.duplicate()
    for key in ["passengers", "player", "motion_owner"]:
        if not active.get(key) is Node or not is_instance_valid(active[key]): return fail("WORLD_SERVICE_MISSING", key)
    var cab: Node = actor.get("cab_runtime") as Node
    var doors: Node = actor.get("door_system") as Node
    var route_info: Node = actor.get("info_binding") as Node
    if not is_instance_valid(cab) or not cab.has_method("bind_trip_direction"): return fail("V03_INTERFACE_MISSING", "cab")
    if not is_instance_valid(doors) or not doors.has_method("request_side") or not bool(doors.get("validated")): return fail("DOOR_SYSTEM_UNREADY", "V33/V106")
    if not is_instance_valid(route_info): return fail("ANNOUNCER_INTERFACE_MISSING", "info_binding")
    var audio: Node = route_info.get("audio") as Node
    if not is_instance_valid(audio): return fail("ANNOUNCER_INTERFACE_MISSING", "existing audio system")
    active.info = audio.get("info")
    if not active.info is Node or not active.info.has_method("set_route_context"): return fail("ANNOUNCER_INTERFACE_MISSING", "existing INFO controller")
    # Reuse an already bound duty service. Otherwise instantiate the pinned
    # RefCounted implementation once, retaining it for the complete session.
    var duty: Object = active.get("duty_service") as Object
    if duty == null: duty = session.get_meta("station_duty_service", null) as Object
    if duty == null:
        var path := "res://scripts/passengers/station_duty_service.gd"
        var source: Script = load(path) as Script
        if source == null: return fail("DUTY_SERVICE_RESOURCE_MISSING", path)
        duty = source.new()
        duty.configure(active.passengers)
        owns_duty = true
    if not duty.has_method("bind_session") or not duty.has_method("present"): return fail("DUTY_SERVICE_INTERFACE_INVALID", "RefCounted service")
    duty.bind_session(session)
    active.duty_service = duty
    var motion: Callable = world.get("prepare_motion", Callable())
    if not motion.is_valid(): return fail("NATIVE_MOTION_BINDING_UNRESOLVED", "Prepare the existing controller against the confirmed route")
    var prepared: Variant = await motion.call(context, active)
    if not prepared is Dictionary or prepared.get("ready") != true: return fail("NATIVE_MOTION_BINDING_UNRESOLVED", str(prepared))
    var manager: Node = active.passengers
    for method in ["open_boarding_window", "close_boarding_window", "update_service", "doors_clear", "platform_ready", "_waiting_directions"]:
        if not manager.has_method(method): return fail("PASSENGER_SERVICE_INTERFACE_MISSING", method)
    # Verify the bound policy through the actual existing manager, not a flag.
    var policy: Variant = manager.get("_platform_policy")
    if not policy is Dictionary or policy != context.binding_registry.registry.passenger_policy.data:
        return fail("PASSENGER_POLICY_VERSION_CONFLICT", "Use d658508 with independent intermediate platforms")
    active.platform_policy_bound = true
    active.native_train_motion_bound = true
    active.ready = true
    return active

func startup_ready(context: Dictionary) -> Dictionary:
    if active.get("ready") != true: return fail("WORLD_SERVICES_UNREADY", "initialize_services")
    if not is_instance_valid(actor) or not bool(actor.cab_runtime.get("ready_for_play")) or not bool(actor.door_system.get("validated")):
        return fail("TRAIN_SERVICE_UNREADY", "cab or doors")
    var direction: int = int(context.core.route.trip.direction)
    var assigned: int = int(actor.cab_runtime.get("active_trip_direction"))
    if assigned != context.runtime.engine_direction_for_core(direction): return fail("V03_ASSIGNMENT_MISMATCH", "active trip")
    var registered: Dictionary = bind_duty_platforms()
    if not registered.ready: return registered
    var station: String = str(session.route.trip.station)
    var duty: Object = active.get("duty_service") as Object
    if session.rules.depots.has(station):
        if not duty.terminals.has(station) or not is_instance_valid(duty.terminals[station].actor): return fail("DUTY_ACTOR_UNREADY", station)
    var confirmer: Callable = world.get("confirm_world_services", Callable())
    if not confirmer.is_valid(): return fail("PLAYER_AND_ROUTE_READINESS_UNRESOLVED", "confirm_world_services")
    var result: Variant = await confirmer.call(context, active)
    if not result is Dictionary or result.get("ready") != true: return fail("PLAYER_AND_ROUTE_READINESS_UNRESOLVED", str(result))
    return {"ready": true, "error": null}

func inspection(data: Dictionary) -> bool:
    var duty: Object = active.get("duty_service") as Object
    return is_instance_valid(duty) and duty.present(data) == true

func sample_with_duty() -> Dictionary:
    var original: Callable = input_sample()
    var facts: Variant = original.call() if original.is_valid() else null
    if not facts is Dictionary: return {}
    var result: Dictionary = facts.duplicate(true)
    if is_instance_valid(control): result.merge(control.depot_evidence(), true)
    var duty: Object = active.get("duty_service") as Object
    if is_instance_valid(duty): result.merge(duty.evidence(), true)
    return result

func bind_duty_platforms() -> Dictionary:
    var manager: Node = active.get("passengers") as Node
    var duty: Object = active.get("duty_service") as Object
    if not is_instance_valid(manager) or not is_instance_valid(duty): return fail("DUTY_SERVICE_UNREADY", "platforms")
    var line: Node = manager.get("_line") as Node
    if not is_instance_valid(line): return fail("NPC_WORLD_CONTEXT_MISSING", "platforms")
    for id in spatial.held:
        if not id in spatial.route: continue
        for record in line.stations:
            if str(record.module_id) != id: continue
            var index: int = int(record.index)
            if not manager.platform_ready(index): return fail("PASSENGER_PLATFORM_UNREADY", str(id))
            var policy: Dictionary = world.binding_registry.registry.passenger_policy.data
            var expected: Array = [int(policy.terminal_departure_directions[id])] if policy.terminal_departure_directions.has(id) else policy.intermediate_directions
            if manager.call("_waiting_directions", index) != expected: return fail("PASSENGER_PLATFORM_POLICY_MISMATCH", str(id))
            if owns_duty: duty.add_platform(record, spatial.held[id].result.instance, manager.get("_platforms")[index].navigation)
    return {"ready": true, "error": null}

func can_release_location(ids: Array) -> bool:
    var original: Callable = inventory.get("release_gate", Callable())
    if not original.is_valid() or original.call(ids) != true: return false
    var duty: Object = active.get("duty_service") as Object
    if is_instance_valid(duty):
        for id in ids:
            if duty.terminals.has(id) and not duty.can_unload(int(duty.terminals[id].index)): return false
        if owns_duty:
            for id in ids:
                if duty.terminals.has(id): duty.remove_platform(int(duty.terminals[id].index))
    return true

func update(delta: float) -> void:
    var duty: Object = active.get("duty_service") as Object
    if owns_duty and is_instance_valid(duty):
        if not bind_duty_platforms().ready: return
        duty.update(delta)

func dispose() -> void:
    world.clear()
    inventory.clear()
    active.clear()

func input_sample() -> Callable:
    return inventory.get("sample_provider", Callable())

func shutdown(_services: Dictionary) -> void:
    # The existing passenger/world owner must stop updating the duty service
    # before release. Disconnect only our own binding, never another owner's.
    var release: Callable = world.get("release_world_services", Callable())
    if release.is_valid(): await release.call(active)
    var duty: Object = active.get("duty_service") as Object
    if owns_duty and is_instance_valid(duty) and is_instance_valid(session):
        if session.event.is_connected(Callable(duty, "_on_event")): session.event.disconnect(Callable(duty, "_on_event"))
        if session.get_meta("station_duty_service", null) == duty: session.remove_meta("station_duty_service")
    active.clear()
    owns_duty = false
    if is_instance_valid(control): control.queue_free()
    control = null

func fail(code: String, message: String) -> Dictionary:
    return {"ready": false, "error": {"code": code, "message": message}}
