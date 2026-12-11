extends Node3D
## One host for menu -> resource leases -> coordinates -> existing TZ67.
## configure() accepts an ACTUAL TZ90.3.3 platform receipt and source-backed world
## bindings. No published viewer, legacy FullLine or fallback spawn is used.
const Loader = preload("res://integration/unified_module_loader.gd")
const Bindings = preload("res://integration/module_bindings.gd")
const Stream = preload("res://integration/game_world_stream.gd")
const Runtime = preload("res://integration/game_world_runtime.gd")
const SpatialBindings = preload("res://integration/game_world_binding_resolver.gd")
const ServiceBindings = preload("res://integration/game_world_service_bindings.gd")
const CONTRACT := "res://integration/game_world_contract.json"
signal startup_state_changed(state: String)
signal startup_failed(diagnostic: Dictionary)
signal world_ready(context: Dictionary)
signal session_ended
@export_file("*.json") var receipt_path := ""
@export var web_resource_base_url := ""
var state := "UNCONFIGURED"
var last_error: Dictionary = {}
var loader: Node
var bindings: RefCounted
var stream: RefCounted
var runtime: Node3D
var menu: Node
var core: Node
var world: Node3D
var _world_bindings: Dictionary = {}
var _spatial_bindings: RefCounted = SpatialBindings.new()
var _service_bindings: RefCounted = ServiceBindings.new()
var _contract: Dictionary = {}
var _leases: Array = []
var _menu_lease := ""
var _busy := false
var _completed := 0
var _total := 0
var _selection: Dictionary = {}
var _stream_pending := ""
var _streaming := false
var _native_host: Node3D

func _ready() -> void:
    # Native/WEB assemblers may configure in code instead. An absent receipt is
    # an explicit integration state, never permission to trust loose old files.
    if receipt_path.is_empty():
        _state("AWAITING_ASSEMBLY_RECEIPT")
        return
    var actual: Variant = JSON.parse_string(FileAccess.get_file_as_string(receipt_path))
    if not actual is Dictionary:
        _diagnose("ASSEMBLY_RECEIPT_MISSING", receipt_path)
        return
    var configured := configure(actual)
    if configured.ready: await start_menu()

func configure(actual_receipt: Dictionary, world_bindings: Dictionary = {}, host_bindings: Dictionary = {}) -> Dictionary:
    if is_instance_valid(loader): return failure("ENTRY_ALREADY_CONFIGURED", "End and release this entry before reconfiguration")
    if not is_inside_tree(): return failure("ENTRY_NOT_IN_TREE", "Add the entry scene before configure")
    var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(CONTRACT))
    if not parsed is Dictionary: return failure("WORLD_CONTRACT_MISSING", CONTRACT)
    _contract = parsed
    if actual_receipt.is_empty(): return failure("ASSEMBLY_RECEIPT_REQUIRED", "Use the successful TZ90.3.3 platform index")
    var wired: Dictionary = _wire_bindings(world_bindings)
    if not wired.ready: return wired
    loader = Loader.new()
    loader.name = "UnifiedModuleLoader"
    add_child(loader)
    loader.overall_progress.connect(_progress)
    bindings = Bindings.new()
    var configured: Dictionary = bindings.install(loader, actual_receipt, host_bindings, web_resource_base_url)
    if not configured.ready:
        loader.queue_free()
        loader = null
        return configured
    _state("CONFIGURED")
    return {"ready": true, "world_ready": false, "error": null}

func bind_world(world_bindings: Dictionary) -> Dictionary:
    if _busy or is_instance_valid(world) or not state in ["CONFIGURED", "MENU", "FAILED"]:
        return failure("ENTRY_BUSY", state)
    var wired: Dictionary = _wire_bindings(world_bindings)
    if not wired.ready: return wired
    return {"ready": true, "world_ready": false, "error": null}

func _wire_bindings(input: Dictionary) -> Dictionary:
    var spatial: Dictionary = _spatial_bindings.apply(input)
    if not spatial.ready: return spatial
    var services: Dictionary = _service_bindings.install(spatial.world_bindings)
    if not services.ready: return services
    _world_bindings = services.world_bindings
    return {"ready": true, "error": null}

func start_menu() -> Dictionary:
    if _busy or state != "CONFIGURED": return failure("ENTRY_BUSY", state)
    _busy = true
    var result: Dictionary = await bindings.load_module("startup_main_menu", self, {"defer_startup": true})
    _busy = false
    if not result.ready: return _diagnose_result(result)
    menu = result.instance
    _menu_lease = str(result.release.owner_token)
    menu.set_launch_handler(apply_start_selection)
    menu.finish_startup()
    _state("MENU")
    return {"ready": true, "error": null}

func startup_ready() -> bool:
    return state == "PLAYING" and is_instance_valid(core) and core.state == "running" and is_instance_valid(runtime) and runtime.services_ready

func apply_start_selection(selection: Dictionary) -> Dictionary:
    if is_instance_valid(world): return failure("PREVIOUS_WORLD_RETAINED", "Release the existing control owner before retrying")
    if _busy or not state in ["MENU", "FAILED"]: return failure("ENTRY_BUSY", state)
    _busy = true
    _selection = selection.duplicate(true)
    _completed = 0
    _total = 0
    last_error.clear()
    _state("RESOLVING")
    if not _world_bindings.get("initialize_services", Callable()).is_valid():
        _native_host = load("res://integration/game_world_host.gd").new()
        _native_host.name = "NativeLineCompositionHost"
        add_child(_native_host)
        var assembled: Dictionary = await _native_host.prepare(self, bindings, _contract, selection)
        if not assembled.ready: return await _abort(assembled)
        var wired: Dictionary = _wire_bindings(assembled.world_bindings)
        if not wired.ready: return await _abort(wired)
    var checked := _preflight_selection(selection)
    if not checked.ready: return await _abort(checked)
    # All hidden staging children inherit DISABLED until the final ownership ACK.
    world = Node3D.new()
    world.name = "MetroGameWorld"
    world.visible = false
    world.process_mode = Node.PROCESS_MODE_DISABLED
    add_child(world)
    stream = Stream.new()
    stream.configure(bindings, world, _contract.route, _world_bindings)
    var station: String = checked.station
    var location: String = checked.location
    var direction: int = checked.direction
    var native_basis: Basis = _world_bindings.native_train_basis
    # Source-backed native-root spawn is mandatory. Collision clearance is
    # checked against all four loaded cars below; a rail marker is insufficient.
    var spawn: Dictionary = stream.spawn_candidate(location, direction, native_basis)
    if not spawn.ready: return await _abort(spawn)
    for id in stream.window_ids(station):
        var stop: Dictionary = stream.coordinates(str(id), direction, native_basis, false, false)
        if not stop.ready: return await _abort(stop)
    _state("LOADING")
    _total = 5 # resource catalogs, core scene, train scene, spatial window, service/ownership readiness
    var acquired: Dictionary = await bindings.acquire_resources("passenger_npc_viewer")
    if not _hold(acquired): return await _abort(acquired)
    _complete("Каталог NPC подготовлен")
    var loaded_core: Dictionary = await bindings.load_module("core_gameplay", world)
    if not _hold(loaded_core): return await _abort(loaded_core)
    core = loaded_core.instance
    # The core's route is authoritative for traffic; it is the reverse of the
    # owner-facing station order, as explicitly recorded in the coordinate contract.
    var expected: Array = _contract.route.duplicate()
    expected.reverse()
    if core.rules.stations != expected or core.rules.depots != _contract.depots:
        return await _abort(failure("TZ67_ROUTE_CONTRACT_CONFLICT", "Preserve the authored core direction domain"))
    _complete("ТЗ №67 загружена; симуляция остановлена")
    var train_result: Dictionary = await bindings.load_module("v106", world, {"control_contract": {"owner": "core_gameplay"}})
    if not _hold(train_result): return await _abort(train_result)
    var actor: Node3D = train_result.instance as Node3D
    if actor == null: return await _abort(failure("TRAIN_INSTANCE_INVALID", "v106"))
    var native_root: Node3D = actor.get("train") as Node3D
    if native_root == null: return await _abort(failure("TRAIN_ROOT_MISSING", "PlayerTrainPlacement"))
    var cab: Node = actor.get("cab_runtime") as Node
    if not is_instance_valid(cab) or not cab.has_method("bind_trip_direction") or not cab.bind_trip_direction(int(spawn.assigned_cab_direction), false):
        return await _abort(failure("V03_ASSIGNMENT_REJECTED", location))
    _complete("Четырёхвагонный V106 подготовлен")
    var window: Dictionary = await stream.prepare_window(station, [location], direction, native_basis)
    if not window.ready: return await _abort(window)
    _complete("Активный участок подготовлен")
    _state("INITIALIZING")
    runtime = Runtime.new()
    # Stage initial placement only in the hidden, disabled construction world.
    # Reuse native car/bogie positioning before measuring the REAL envelopes;
    # no gameplay, ownership handoff or visible session starts on an unsafe pose.
    if not actor.has_method("_place_consist"):
        return await _abort(failure("NATIVE_ROUTE_CONTROLLER_UNBOUND", location))
    native_root.global_transform = spawn.train_alignment
    actor.set("distance", spawn.train_alignment.origin.z)
    actor.set("track_x", spawn.train_alignment.origin.x)
    actor.set("_posed_distance", NAN)
    actor.call("_place_consist")
    runtime.name = "TZ67ExistingSystemsBridge"
    world.add_child(runtime)
    var context: Dictionary = _world_bindings.duplicate(true)
    context.start_location = location
    var services: Dictionary = await runtime.initialize(core, actor, stream, context, bindings.module_access())
    if not services.ready: return await _abort(services)
    if not _validate_audio(services.info): return await _abort(failure("ANNOUNCER_BINDINGS_UNCONFIRMED", "Announcements for every active physical station and terminal are required"))
    var audio_ids: Dictionary = _world_bindings.station_audio_ids
    var events: Dictionary = _world_bindings.terminal_events
    var timetable: Dictionary = runtime.timetable_overrides(_contract)
    if not timetable.ready: return await _abort(timetable)
    core.set_meta("physical_segment_timing", timetable.segments)
    if not core.configure_interfaces(services.ports, audio_ids, events, timetable.overrides):
        return await _abort(failure("TZ67_CONFIGURATION_REJECTED", "Required world ports did not agree"))
    var safe_train: Dictionary = await runtime.validate_train_start(actor, stream, location, spawn)
    if not safe_train.ready: return await _abort(safe_train)
    spawn.runtime_safety = safe_train
    spawn.validation_status = "VALIDATED"
    spawn.ready_contracts.SpawnPose = true
    var safe_player: Dictionary = await runtime.validate_player_start(selection, station, direction)
    if not safe_player.ready: return await _abort(safe_player)
    core.event.connect(_core_event)
    var options := {"mode": str(selection.mode), "station": station, "direction": direction,
        "depot": location if selection.mode == "driver" else "", "spawn": spawn,
        "selection": selection.duplicate(true), "player_spawn": safe_player}
    if not core.start_session(runtime, services.info, options):
        return await _abort(failure("TZ67_SESSION_REJECTED", "Player placement or exclusive control was not acknowledged"))
    if not runtime.select_assigned_cab(false): return await _abort(failure("V03_ASSIGNMENT_REJECTED", location))
    # Parent remains disabled, so start_session cannot move the train behind the
    # loading canvas. This callback confirms actual player/motion/NPC readiness.
    var probe: Callable = _world_bindings.get("startup_ready", Callable())
    var evidence: Variant = await probe.call({"core": core, "runtime": runtime, "stream": stream, "spawn": spawn})
    if not evidence is Dictionary or evidence.get("ready") != true:
        return await _abort(failure("WORLD_READINESS_NOT_CONFIRMED", str(evidence)))
    _complete("Игровые системы и управление готовы")
    if is_instance_valid(menu): await menu.world_load_finished()
    world.visible = true
    world.process_mode = Node.PROCESS_MODE_INHERIT
    core.attach_hud()
    _busy = false
    _state("PLAYING")
    world_ready.emit({"selection": _selection, "core": core, "runtime": runtime, "module_access": bindings.module_access()})
    return {"ready": true, "error": null}

func _preflight_selection(selection: Dictionary) -> Dictionary:
    var mode: String = str(selection.get("mode", ""))
    var place: String = str(selection.get("place_id", ""))
    if not mode in ["driver", "passenger"]: return failure("MODE_UNSUPPORTED", mode)
    var station := place
    var location := str(_world_bindings.get("initial_train_location", place))
    if mode == "driver":
        station = str(_contract.depot_stations.get(place, ""))
        if station.is_empty(): return failure("DEPOT_NOT_FOUND", place)
    elif not place in _contract.route:
        return failure("STATION_NOT_FOUND", place)
    for key in ["initialize_services", "shutdown_services", "startup_ready"]:
        var callback: Variant = _world_bindings.get(key)
        if not callback is Callable or not callback.is_valid(): return failure("WORLD_BINDING_MISSING", key)
    if typeof(_world_bindings.get("native_train_basis")) != TYPE_BASIS: return failure("TRAIN_BASIS_UNCONFIRMED", "Unchanged native consist basis required")
    var direction: int = int(_world_bindings.get("initial_directions", {}).get(place, 0))
    if not direction in [-1, 1]: return failure("TRIP_DIRECTION_UNCONFIRMED", place)
    var physical_order: Array = _world_bindings.get("native_route_context", {}).get("station_ids", _contract.route)
    var station_index: int = physical_order.find(station)
    if station_index < 0: return failure("PHYSICAL_ROUTE_UNAVAILABLE", station)
    var required: Array = []
    for i in range(maxi(0, station_index - 1), mini(physical_order.size(), station_index + 2)): required.append(physical_order[i])
    for i in range(required.size() - 1):
        var links := 0
        for segment in _world_bindings.get("segments", []):
            if not segment is Dictionary: return failure("TUNNEL_BINDING_INVALID", "segment")
            if segment.get("from") == required[i] and segment.get("to") == required[i + 1]: links += 1
        if links != 1: return failure("TUNNEL_LINK_UNCONFIRMED", str(required[i]) + " -> " + str(required[i + 1]))
    if not location in required: required.append(location)
    for id in required:
        var binding: Dictionary = _world_bindings.get("locations", {}).get(id, {})
        if typeof(binding.get("station_to_world")) != TYPE_TRANSFORM3D: return failure("LOCATION_FRAME_UNCONFIRMED", str(id))
    # The existing adapter supplies traction, doors, control ownership and NPC
    # exchange. These remaining ports belong to actual world/player providers.
    for key in _contract.required_world_ports:
        var callback: Variant = _world_bindings.get("ports", {}).get(key)
        if not callback is Callable or not callback.is_valid(): return failure("WORLD_PORT_UNBOUND", str(key))
    return {"ready": true, "station": station, "location": location, "direction": direction, "error": null}

func _validate_audio(info: Node) -> bool:
    var ids: Dictionary = _world_bindings.get("station_audio_ids", {})
    var terminal: Dictionary = _world_bindings.get("terminal_events", {})
    var active: Array = _world_bindings.get("native_route_context", {}).get("station_ids", _contract.route)
    for id in active:
        if str(ids.get(id, "")).is_empty(): return false
    var announcer: Node = info.get("announcer") as Node
    if not is_instance_valid(announcer) or announcer.get("bank") == null: return false
    for id in _contract.depots:
        if not id in active: continue
        var event: String = str(terminal.get(id, ""))
        if event.is_empty() or not announcer.bank.has_event(event): return false
    return true

func _hold(result: Dictionary) -> bool:
    if not result.get("ready", false): return false
    _leases.append(str(result.release.owner_token))
    return true

func _progress(sample: Dictionary) -> void:
    if not _busy or not is_instance_valid(menu): return
    var current: Dictionary = sample.get("current", {})
    var message: String = str(current.get("module_id", "")) + ": " + str(current.get("stage", state))
    # Operation counts and byte/resource samples are kept distinct. Unknown
    # procedural work is indeterminate; no timer or guessed duration is used.
    if sample.get("indeterminate_stage", true) or _total == 0:
        menu.world_load_progress(0.0, 0.0, message)
    else:
        var done: float = float(sample.get("completed", 0))
        var total: float = float(sample.get("total", 0))
        menu.world_load_progress(float(_completed) + (done / total if total > 0 else 0.0), float(_total), message)

func _complete(message: String) -> void:
    _completed += 1
    if is_instance_valid(menu): menu.world_load_progress(float(_completed), float(_total), message)

func _core_event(kind: String, data: Dictionary) -> void:
    if kind == "integration_blocked":
        _stream_pending = ""
        call_deferred("_runtime_failure", data)
    elif kind in ["trip_changed", "physical_trip_assigned", "station_arrived", "tail_cleared"]:
        # Providers can also request_window() before an approach enters range.
        var station: String = str(data.get("station", ""))
        if station in _contract.route: request_window(station)

func request_window(station: String) -> void:
    if state != "PLAYING" or not station in _contract.route: return
    _stream_pending = station
    if not _streaming: _drain_windows()

func _drain_windows() -> void:
    _streaming = true
    while not _stream_pending.is_empty() and state == "PLAYING":
        var station := _stream_pending
        _stream_pending = ""
        var occupancy: Callable = _world_bindings.get("ports", {}).get("occupied_locations", Callable())
        var occupied: Variant = occupancy.call() if occupancy.is_valid() else null
        if not occupied is Dictionary or occupied.get("ready") != true or not occupied.get("player_locations") is Array or not occupied.get("train_locations") is Array or not occupied.get("exchange_locations") is Array or occupied.player_locations.is_empty() or occupied.train_locations.is_empty():
            _streaming = false
            await _runtime_failure({"reason": "OCCUPANCY_UNCONFIRMED"})
            return
        var result: Dictionary = await stream.prepare_window(station, occupied.player_locations + occupied.train_locations + occupied.exchange_locations, int(core.route.trip.direction), runtime.native_basis())
        if not result.ready:
            _streaming = false
            await _runtime_failure(result.error)
            return
    _streaming = false

func _runtime_failure(reason: Dictionary) -> void:
    if state in ["STOPPING", "FAILED"]: return
    _state("STOPPING")
    if is_instance_valid(core):
        core.set_physics_process(false)
        core.port("departure_lock", {"locked": true})
    await _abort(failure("RUNTIME_INTEGRATION_BLOCKED", str(reason)))
    if is_instance_valid(menu) and not is_instance_valid(world): menu.call("_return_from_loading")

func _abort(result: Dictionary) -> Dictionary:
    var cleanup: Dictionary = await _release_world()
    _busy = false
    if not cleanup.ready: result = cleanup
    _diagnose_result(result)
    if is_instance_valid(menu): menu.world_load_failed(str(last_error.get("code", "ERROR")) + ": " + str(last_error.get("message", "")))
    return result

func _release_world() -> Dictionary:
    _stream_pending = ""
    while _streaming: await get_tree().process_frame
    if is_instance_valid(world): world.process_mode = Node.PROCESS_MODE_DISABLED
    if is_instance_valid(runtime):
        var stopped: Dictionary = await runtime.shutdown()
        if not stopped.ready: return stopped
    if is_instance_valid(core) and core.event.is_connected(_core_event): core.event.disconnect(_core_event)
    if stream != null: await stream.shutdown()
    var reverse: Array = _leases.duplicate()
    reverse.reverse()
    for token in reverse: await bindings.release_module(str(token))
    _leases.clear()
    if is_instance_valid(_native_host):
        await _native_host.dispose()
        _native_host.queue_free()
    _native_host = null
    if is_instance_valid(world): world.queue_free()
    world = null
    core = null
    runtime = null
    stream = null
    return {"ready": true, "error": null}

func end_session() -> Dictionary:
    if _busy: return failure("ENTRY_BUSY", state)
    _busy = true
    _state("STOPPING")
    var released: Dictionary = await _release_world()
    _busy = false
    if not released.ready: return _diagnose_result(released)
    if is_instance_valid(menu): menu.call("_return_from_loading")
    _state("MENU")
    session_ended.emit()
    return {"ready": true, "error": null}

func shutdown() -> Dictionary:
    var ended: Dictionary = await end_session()
    if not ended.ready: return ended
    if not _menu_lease.is_empty(): await bindings.release_module(_menu_lease)
    _menu_lease = ""
    if bindings != null: await bindings.shutdown()
    if is_instance_valid(loader): loader.queue_free()
    loader = null
    _service_bindings.dispose()
    _world_bindings.clear()
    _state("UNCONFIGURED")
    return {"ready": true, "error": null}

func _diagnose_result(result: Dictionary) -> Dictionary:
    var error: Dictionary = result.get("error", {})
    _diagnose(str(error.get("code", "STARTUP_FAILED")), str(error.get("message", "")))
    return result

func _diagnose(code: String, message: String) -> void:
    last_error = {"code": code, "message": message, "stage": state, "selection": _selection.duplicate(true), "unix_time": Time.get_unix_time_from_system()}
    _state("FAILED")
    var file := FileAccess.open("user://metro2-world-startup-error.json", FileAccess.WRITE)
    if file != null: file.store_string(JSON.stringify(last_error))
    startup_failed.emit(last_error.duplicate(true))

func _state(value: String) -> void:
    state = value
    startup_state_changed.emit(value)

func failure(code: String, message: String) -> Dictionary:
    return {"ready": false, "error": {"code": code, "message": message}}
