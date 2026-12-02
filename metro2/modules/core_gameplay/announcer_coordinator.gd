extends "res://modules/core_gameplay/component.gd"
## Uses the bound TZ54 controller/announcer; owns no AudioStreamPlayer.
var info: Node
var mode: String = "passenger"
var terminal_heard: bool = false
var terminal_event: String = ""
var terminal_visit: String = ""
var warning_event: String = ""
var warning_confirmed: bool = false
var warning_visit: String = ""
func bind_existing(controller: Node) -> bool:
    if not is_instance_valid(controller) or not controller.has_method("set_route_context"): return false
    if not is_instance_valid(controller.announcer) or controller.announcer.bank == null: return false
    if is_instance_valid(info) and info.departure_started.is_connected(_departure):
        info.departure_started.disconnect(_departure)
    info = controller
    info.departure_started.connect(_departure)
    return true
func reset() -> void:
    terminal_heard = false
    terminal_event = ""
    terminal_visit = ""
    if is_instance_valid(info):
        info.set_route_context("", "", "forward", "core:reset")
        info.announcer.clear_pending()
    warning_event = ""
    warning_confirmed = false
    warning_visit = ""
func _departure(event_id: String, _seconds: float) -> void:
    warning_event = event_id
    warning_visit = session.route.visit_id()
    warning_confirmed = false
func set_mode(value: String) -> void:
    mode = value
    if is_instance_valid(info): info.set_mode("manual" if mode == "driver" else "auto")
func update() -> void:
    if not is_instance_valid(info) or session.route.trip.is_empty(): return
    if warning_event != "" and warning_visit == session.route.visit_id():
        warning_confirmed = warning_confirmed or info.announcer.has_audio_started(warning_event)
    var trip: Dictionary = session.route.trip
    var f: Dictionary = session.facts
    # Keep the departed visit alive for its single service notice. Change audio
    # context only when the next approach actually begins, as in TZ54/61.
    if str(info.visit_id) != session.route.visit_id() and str(info.visit_id) not in ["", "core:reset"] and session.stop.phase in ["approach", "running"] and float(f.get("distance_to_stop_m", 0)) > float(session.rules.approach_announcement_m):
        info.update_train_state(false, false, false, bool(f.get("doors_closed", false)))
        set_mode(session.modes.mode)
        if session.modes.mode == "passenger": info.on_auto_service()
        return
    var terminal: bool = session.route.terminal()
    var current: String = session.audio_station(str(trip.station))
    var following: String = "" if terminal else session.audio_station(str(trip.next_station))
    info.set_route_context(current, following, str(session.rules.directions[str(trip.direction)].audio), session.route.visit_id())
    set_mode(session.modes.mode)
    var stopped: bool = absf(float(f.get("speed_mps", INF))) <= float(session.rules.stopped_mps)
    var approach: bool = session.stop.phase == "approach" and float(f.get("distance_to_stop_m", INF)) < float(session.rules.approach_announcement_m)
    info.update_train_state(approach, stopped and bool(f.get("at_station", false)), bool(f.get("doors_open", false)), bool(f.get("doors_closed", false)))
    if terminal:
        # Terminal recording is a separate verified binding, never next_station.
        if bool(f.get("doors_open", false)) and stopped:
            if session.modes.mode == "passenger": play_terminal()
            if terminal_event != "" and info.announcer.has_audio_started(terminal_event): terminal_heard = true
        return
    if session.modes.mode == "passenger":
        if approach: info.on_auto_approach()
        if session.stop.phase == "warning": info.on_auto_departure()
        if session.stop.phase == "running": info.on_auto_service()
func play_terminal() -> bool:
    if not is_instance_valid(info) or not session.route.terminal(): return false
    if not bool(session.facts.get("doors_open", false)): return false
    if terminal_visit == session.route.visit_id(): return true
    var id: String = str(session.terminal_audio.get(str(session.route.trip.station), ""))
    if id == "" or not is_instance_valid(info.announcer) or info.announcer.bank == null: return false
    if info.announcer.is_busy() or not info.announcer.bank.has_event(id): return false
    info.announcer.manual_play(id)
    if info.announcer.current_event() != id: return false
    terminal_visit = session.route.visit_id()
    terminal_event = id
    event("terminal_announcement", {"event_id":id,"visit":terminal_visit})
    return true
func press_info() -> String:
    if not is_instance_valid(info): return "Информатор не подключён"
    if session.modes.mode != "driver": return "INFO управляется автоматически"
    if session.route.terminal():
        return "Объявление конечной" if play_terminal() else "Нет доступной записи конечной"
    return info.press_info()
func warning_heard() -> bool:
    if not is_instance_valid(info) or not is_instance_valid(info.announcer): return false
    # The existing controller emits/sets this only for the actual recorded warning.
    return warning_confirmed and warning_visit == session.route.visit_id()
