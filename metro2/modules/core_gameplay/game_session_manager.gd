extends Node3D
## TZ67 integration entry point. Merely loading the module starts no simulation.
signal event(kind: String, data: Dictionary)
const RULES_PATH: String = "res://modules/core_gameplay/rules.json"
const Route = preload("res://modules/core_gameplay/train_route_controller.gd")
const Modes = preload("res://modules/core_gameplay/player_mode_manager.gd")
const Lifecycle = preload("res://modules/core_gameplay/train_lifecycle_manager.gd")
const Traffic = preload("res://modules/core_gameplay/virtual_traffic_controller.gd")
const Stop = preload("res://modules/core_gameplay/station_stop_controller.gd")
const Terminal = preload("res://modules/core_gameplay/terminal_station_controller.gd")
const Inspection = preload("res://modules/core_gameplay/train_inspection_controller.gd")
const Depot = preload("res://modules/core_gameplay/depot_operations_controller.gd")
const Clocks = preload("res://modules/core_gameplay/station_clock_controller.gd")
const Announcer = preload("res://modules/core_gameplay/announcer_coordinator.gd")
var route = Route.new()
var modes = Modes.new()
var lifecycle = Lifecycle.new()
var traffic = Traffic.new()
var stop = Stop.new()
var terminal = Terminal.new()
var inspection = Inspection.new()
var depot = Depot.new()
var clocks = Clocks.new()
var announcer = Announcer.new()
var rules: Dictionary = {}
var facts: Dictionary = {}
var ports: Dictionary = {}
var audio_ids: Dictionary = {}
var terminal_audio: Dictionary = {}
var state: String = "disconnected"
var now: float = 0.0
var wall_epoch: float = 0.0
var completed_trips: int = 0
var transfer_busy: bool = false
var transfer_kind: String = ""
var transfer_stage: String = ""
var continuation: Dictionary = {}
var master: float = -1.0
var _clock_second: int = -1
var _initialized: bool = false
const Hud = preload("res://modules/core_gameplay/gameplay_hud.gd")
const ExistingAdapter = preload("res://modules/core_gameplay/adapters/existing_systems_adapter.gd")
const InspectionPresenter = preload("res://modules/core_gameplay/adapters/inspection_presenter.gd")
const Displays = preload("res://modules/core_gameplay/adapters/station_display_adapter.gd")
const PassengerAdapter = preload("res://modules/core_gameplay/adapters/passenger_adapter.gd")
func attach_hud() -> CanvasLayer:
    var hud = Hud.new()
    add_child(hud)
    hud.configure(self)
    return hud
var _tail_tokens: Dictionary = {}
func _ready() -> void:
    initialize()
    set_physics_process(false)
    # Viewer only: this text is deliberately explicit about integration status.
    if not bool(get_meta("embedded", false)):
        var label: Label3D = Label3D.new()
        label.text = "ТЗ №67 · Игровая логика\nНезависимый модуль. Линия не подключена."
        label.font_size = 40
        label.position = Vector3(0, 2, 0)
        label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
        add_child(label)
func initialize() -> void:
    if _initialized: return
    rules = JSON.parse_string(FileAccess.get_file_as_string(RULES_PATH))
    for component in [route, modes, lifecycle, traffic, stop, terminal, inspection, depot, clocks, announcer]: component.configure(self)
    process_priority = 5
    wall_epoch = Time.get_unix_time_from_system()
    # Wall display uses local civil time; elapsed clocks stay monotonic.
    wall_epoch += float(Time.get_time_zone_from_system().bias) * 60.0
    _initialized = true
func configure_interfaces(bindings: Dictionary, station_audio_ids: Dictionary, verified_terminal_events: Dictionary, overrides: Dictionary = {}) -> bool:
    initialize()
    if state not in ["disconnected", "ended"]: return false
    var candidate: Dictionary = rules.duplicate(true)
    candidate.merge(overrides, true)
    if int(candidate.get("maximum_physical_trains", 0)) != 1 or int(candidate.get("cars", 0)) != 4: return false
    if float(candidate.get("interval_seconds", 0)) <= 0 or candidate.stations.size() != 15: return false
    if candidate.virtual_segment_seconds.size() != candidate.stations.size() - 1: return false
    for span in candidate.virtual_segment_seconds:
        if float(span) <= 0: return false
    for name in ["sample", "claim_control", "release_control", "drive", "doors", "passengers", "player_mode", "prepare_spawn", "relocate", "depot_route", "prepare_continuation", "fade", "evict", "inspection", "departure_lock"]:
        var callback = bindings.get(name, null)
        if not callback is Callable: return false
        if not callback.is_valid(): return false
    rules = candidate
    ports = bindings.duplicate()
    audio_ids = station_audio_ids.duplicate()
    terminal_audio = verified_terminal_events.duplicate()
    return true
func port(name: String, data: Dictionary = {}) -> bool:
    var callback: Callable = ports.get(name, Callable())
    if not callback.is_valid(): return false
    return callback.call(data) == true
func audio_station(id: String) -> String:
    return str(audio_ids.get(id, ""))
func start_session(train: Node3D, info: Node, options: Dictionary) -> bool:
    if state not in ["disconnected", "ended"] or ports.is_empty(): return false
    var mode: String = str(options.get("mode", "passenger"))
    var station: String = str(options.get("station", ""))
    var direction: int = int(options.get("direction", 1))
    if mode not in ["driver", "passenger"] or station not in rules.stations or direction not in [-1, 1]: return false
    if not lifecycle.bind_existing(train) or not announcer.bind_existing(info): return false
    if not port("departure_lock", {"locked":true}): return false
    # Explicit exclusive handoff: old automatic/timetable owners cannot run beside this module.
    if not port("claim_control", {"mode":mode}): return false
    # Preserve the session timebase and platform departure history on reuse.
    traffic.epoch = now
    _clock_second = -1
    traffic.records.clear()
    traffic.reserved.clear()
    facts = {}
    modes.mode = mode
    announcer.set_mode(mode)
    terminal.active = false
    terminal.revoke()
    inspection.reset()
    depot.active = false
    lifecycle.pending_call.clear()
    stop.phase = "idle"
    _tail_tokens.clear()
    if not route.create_trip(direction, station):
        port("release_control")
        return false
    if mode == "driver":
        # Integration supplies the existing start depot / station and safe cab spawn.
        if not port("player_mode", {"mode":mode,"initial":true,"options":options}):
            port("release_control")
            return false
        lifecycle.state = "approaching"
        stop.begin()
    else:
        lifecycle.state = "idle"
        if not port("player_mode", {"mode":mode,"initial":true,"options":options}):
            port("release_control")
            return false
    state = "running"
    set_physics_process(true)
    event.emit("session_started", snapshot())
    return true
func _physics_process(delta: float) -> void:
    if state not in ["running", "trip_complete"]: return
    # One fresh world sample per physics tick. Missing evidence always closes interlocks.
    var sampler: Callable = ports.get("sample", Callable())
    var sampled = sampler.call() if sampler.is_valid() else null
    if not sampled is Dictionary:
        facts = {}
        port("departure_lock", {"locked":true})
        drive(-1.0, delta)
        return
    facts = sampled.duplicate(true)
    if not is_finite(float(facts.get("speed_mps", INF))):
        port("departure_lock", {"locked":true})
        drive(-1.0, delta)
        return
    now += delta
    _observe_tail()
    traffic.update()
    _update_transfer()
    announcer.update()
    if not terminal.active and route.terminal():
        port("inspection", {"stage":"waiting","car":0,"visual":true})
    var lock: bool = transfer_busy or not stop.motion_interlock()
    if terminal.active and not terminal.permission: lock = true
    if lifecycle.state in ["idle", "depot_complete", "prepared"]: lock = true
    if not port("departure_lock", {"locked":lock}):
        drive(-1.0, delta)
        event.emit("integration_blocked", {"reason":"Traction interlock did not acknowledge ownership"})
        return
    if lock: drive(-1.0, delta)
    if not transfer_busy and state == "running":
        if depot.active: depot.update(delta)
        elif terminal.active: terminal.update(delta)
        elif lifecycle.state not in ["idle", "depot_complete", "prepared"]: stop.update(delta)
        _virtual_dispatch()
    if int(now) != _clock_second:
        _clock_second = int(now)
        event.emit("station_clocks", {"now":now,"departures":clocks.departures.duplicate(true)})
func _virtual_dispatch() -> void:
    if modes.mode != "passenger" or terminal.active or depot.active: return
    if bool(facts.get("player_aboard", true)): return
    if lifecycle.state not in ["idle", "prepared", "depot_complete"] and lifecycle.reusable():
        if lifecycle.retire(): stop.phase = "idle"
    if lifecycle.state not in ["idle", "prepared", "depot_complete"]: return
    if lifecycle.pending_call.is_empty():
        var station: String = str(facts.get("player_station", ""))
        if station in rules.stations:
            var call: Dictionary = traffic.next_call(station)
            if not call.is_empty(): lifecycle.plan(call)
    # Moving to another station cancels only the physical reservation, not the global clock/parity.
    if not lifecycle.pending_call.is_empty() and lifecycle.pending_call.station != str(facts.get("player_station", "")):
        lifecycle.pending_call.clear()
    lifecycle.update()
func station_claimed(station: String) -> bool:
    return lifecycle.state not in ["idle", "unbound", "prepared", "depot_complete"] and str(facts.get("station", "")) == station
func drive(demand: float, delta: float) -> void:
    if not is_finite(demand): demand = -1.0
    master = move_toward(master, clampf(demand, -1.0, 1.0), maxf(0, delta) * 1.5)
    port("drive", {"master":master,"brake_override":demand < 0,"direction":route.trip.get("direction", 1)})
func _observe_tail() -> void:
    # Actual departure sensor must report whole tail crossing, once per trip/station.
    var tail: Dictionary = facts.get("tail_crossing", {})
    if not bool(tail.get("crossed", false)): return
    if str(tail.get("trip_id", "")) != str(route.trip.get("id", "")): return
    if int(tail.get("direction", 0)) != int(route.trip.get("direction", 0)): return
    var station: String = str(tail.get("station", ""))
    var token: String = "%s:%s" % [tail.trip_id, station]
    if _tail_tokens.has(token): return
    if _tail_tokens.size() >= 64: _tail_tokens.erase(_tail_tokens.keys()[0])
    _tail_tokens[token] = true
    clocks.tail_cleared(station, int(tail.direction), str(tail.trip_id), now)
    event.emit("tail_cleared", tail)
func begin_eviction() -> bool:
    if transfer_busy or not bool(facts.get("safe_platform_ready", false)): return false
    transfer_busy = true
    transfer_kind = "eviction"
    transfer_stage = "fade_out"
    if not port("fade", {"opaque":true,"kind":"eviction"}):
        transfer_busy = false
        return false
    return true
func continue_driver() -> bool:
    if state != "trip_complete" or transfer_busy or modes.mode != "driver": return false
    var opposite: int = -int(route.trip.direction)
    var origin: String = str(rules.stations[0] if opposite == 1 else rules.stations[-1])
    continuation = {"direction":opposite,"station":origin,"depot":rules.depots[origin],"mode":"driver"}
    if not port("prepare_continuation", continuation): return false
    transfer_busy = true
    transfer_kind = "continuation"
    transfer_stage = "fade_out"
    if not port("fade", {"opaque":true,"kind":"continuation"}):
        transfer_busy = false
        return false
    return true
func _update_transfer() -> void:
    if not transfer_busy: return
    if transfer_stage == "fade_out":
        if not bool(facts.get("screen_opaque", false)): return
        if transfer_kind == "eviction":
            if not bool(facts.get("safe_platform_ready", false)): return
            if not port("evict", {"station":route.trip.station}): return
        else:
            var spawn: Dictionary = facts.get("continuation_spawn", {})
            if not bool(spawn.get("ready", false)) or not bool(spawn.get("safe", false)): return
            if int(spawn.get("direction", 0)) != int(continuation.direction) or str(spawn.get("depot", "")) != str(continuation.depot): return
            if not port("relocate", {"under_fade":true,"trip":continuation,"spawn":spawn}): return
            route.create_trip(int(continuation.direction), str(continuation.station))
            terminal.active = false
            terminal.phase = "idle"
            terminal.revoke()
            inspection.reset()
            depot.active = false
            lifecycle.state = "approaching"
            stop.begin()
            state = "running"
        transfer_stage = "verify_move"
    elif transfer_stage == "verify_move":
        if transfer_kind == "eviction" and (bool(facts.get("player_aboard", true)) or not bool(facts.get("player_on_safe_platform", false))): return
        if transfer_kind == "continuation" and not bool(facts.get("continuation_placed", false)): return
        if port("fade", {"opaque":false,"kind":transfer_kind}): transfer_stage = "fade_in"
    elif transfer_stage == "fade_in":
        if not bool(facts.get("screen_clear", false)): return
        transfer_busy = false
        event.emit("transfer_complete", {"kind":transfer_kind})
        transfer_kind = ""
        transfer_stage = ""
func choose_mode() -> bool:
    if state != "trip_complete" or transfer_busy: return false
    event.emit("mode_selection_requested", {"reuse_train":true,"trip":route.trip.duplicate(true)})
    return true
func resume_as_passenger() -> bool:
    if state != "trip_complete" or transfer_busy: return false
    if not port("player_mode", {"mode":"passenger","from_depot":true,"safe_terminal":route.trip.station}): return false
    modes.mode = "passenger"
    announcer.set_mode("passenger")
    state = "running"
    lifecycle.state = "depot_complete"
    event.emit("player_mode_changed", {"mode":"passenger"})
    return true
func end_session() -> bool:
    if transfer_busy: return false
    port("departure_lock", {"locked":true})
    if not port("release_control"): return false
    state = "ended"
    set_physics_process(false)
    event.emit("session_ended", {"completed_trips":completed_trips})
    return true
func snapshot() -> Dictionary:
    return {"schema":1,"state":state,"now":now,"wall_epoch":wall_epoch,"mode":modes.mode,
        "trip":route.trip.duplicate(true),"train_state":lifecycle.state,"inspection":inspection.snapshot(),
        "permission":terminal.permission,"completed_trips":completed_trips,"departures":clocks.departures.duplicate(true),
        "stop_phase":stop.phase,"terminal_phase":terminal.phase,"depot_id":depot.depot_id,
        "virtual_calls":traffic.records.duplicate(true),"last_physical_direction":traffic.last_physical_direction,
        "transfer":{"busy":transfer_busy,"kind":transfer_kind,"stage":transfer_stage}}
