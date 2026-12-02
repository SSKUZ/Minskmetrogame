extends "res://modules/core_gameplay/component.gd"
var active: bool = false
var phase: String = "idle"
var permission: bool = false
func begin() -> void:
    active = true
    phase = "alighting"
    revoke()
    session.inspection.reset()
    session.port("passengers", {"action":"terminal","boarding":false,"station":session.route.trip.station})
    event("terminal_arrived", session.route.trip)
func revoke() -> void:
    if permission: event("depot_permission", {"allowed":false})
    permission = false
func update(delta: float) -> void:
    if not active: return
    var f: Dictionary = session.facts
    var stopped: bool = absf(float(f.get("speed_mps", INF))) <= float(session.rules.stopped_mps)
    var occupied: bool = bool(f.get("player_in_saloon", true))
    if phase != "departed" and (occupied or not bool(f.get("alighting_complete", false))): revoke()
    if phase == "departed": return
    session.drive(-1.0, delta)
    if phase == "alighting":
        session.port("doors", {"open":true,"track":session.route.trip.track})
        if not stopped or not bool(f.get("doors_open", false)): return
        if not session.announcer.terminal_heard or not bool(f.get("alighting_complete", false)): return
        session.inspection.begin()
        phase = "inspection"
    if phase in ["inspection", "closing"]:
        session.inspection.update(delta)
        if not session.inspection.cleared or occupied or session.transfer_busy:
            phase = "inspection"
            session.port("doors", {"open":true,"track":session.route.trip.track})
            return
        if not permission:
            permission = true
            event("depot_permission", {"allowed":true,"text":"РАЗРЕШЕНО СЛЕДОВАНИЕ В ДЕПО"})
        if not bool(f.get("doorways_clear", false)): return
        # Driver confirms doors/departure through the same interlock; auto requests it.
        if session.modes.mode == "passenger": session.port("doors", {"open":false})
        phase = "closing"
        if not session.stop.motion_interlock(): return
        if session.modes.mode == "driver" and not bool(f.get("driver_departure_requested", false)): return
        if session.depot.begin(str(session.rules.depots[str(session.route.trip.station)])):
            phase = "departed"
            session.route.trip.state = "to_depot"
            session.stop.phase = "idle"
            event("depot_departing", session.route.trip)
