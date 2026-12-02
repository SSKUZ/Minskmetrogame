extends RefCounted
## Reuses the existing manager, seat reservations, doors, paths and animations.
var core: Node
var manager: Node
var context: Callable
var terminal_mode: bool = false
var close_requested: bool = false
var active: bool = false
var _visit: String = ""
func configure(session: Node, existing_manager: Node, station_context: Callable, player: Node3D = null) -> void:
    core = session
    manager = existing_manager
    context = station_context
    if manager.has_method("bind_duty_session"): manager.bind_duty_session(session, player)
func command(data: Dictionary) -> bool:
    if not is_instance_valid(manager) or not context.is_valid(): return false
    var action: String = str(data.get("action", ""))
    if action in ["exchange", "terminal"]:
        var visit: String = core.route.visit_id()
        if _visit != visit:
            _visit = visit
            close_requested = false
            manager.open_boarding_window()
        terminal_mode = action == "terminal"
        active = true
        frame()
        return true
    if action == "close_boarding":
        if not manager.doors_clear(): return false
        close_requested = true
        manager.close_boarding_window()
        return true
    return false
func frame() -> void:
    if not active or not is_instance_valid(manager) or not context.is_valid(): return
    var supplied = context.call()
    if not supplied is Dictionary: return
    var record: Dictionary = supplied.get("station_record", {})
    if record.is_empty(): return
    manager.update_service(record, float(supplied.get("speed_mps", 0)), float(supplied.get("acceleration_mps2", 0)))
    if terminal_mode:
        # Stop new assignments but keep exit motion enabled through the same doors.
        manager.close_boarding_window()
        manager.boarding.cancel_waiters()
        var open: bool = bool(core.facts.get("doors_open", false))
        manager.exchange_enabled = open and bool(supplied.get("platform_navigation_ready", false))
        if manager.exchange_enabled: manager.request_alight()
    elif close_requested:
        manager.close_boarding_window()
func evidence() -> Dictionary:
    frame()
    if not is_instance_valid(manager): return {}
    var onboard: int = 0
    for person in manager.agents:
        if person.space == "train": onboard += 1
    return {"exchange_active":active and not manager.complete(),
        "alighting_complete":terminal_mode and onboard == 0 and manager.doors_clear(),
        "npc_aboard":onboard}
