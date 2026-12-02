extends "res://modules/core_gameplay/component.gd"
var active: bool = false
var depot_id: String = ""
func begin(id: String) -> bool:
    if not session.terminal.permission or bool(session.facts.get("player_in_saloon", true)): return false
    if not session.port("depot_route", {"depot":id,"trip":session.route.trip.duplicate(true)}): return false
    depot_id = id
    active = true
    session.lifecycle.state = "to_depot"
    return true
func update(delta: float) -> void:
    if not active: return
    var f: Dictionary = session.facts
    if bool(f.get("player_in_saloon", true)):
        session.drive(-1.0, delta)
        session.terminal.phase = "inspection"
        session.terminal.revoke()
        active = false
        return
    if not session.stop.motion_interlock():
        session.drive(-1.0, delta)
        return
    var distance: float = float(f.get("depot_distance_m", INF))
    var speed: float = absf(float(f.get("speed_mps", INF)))
    if session.modes.mode == "passenger": session.drive(session.stop.brake_demand(distance, speed), delta)
    if str(f.get("depot", "")) != depot_id or not bool(f.get("at_depot", false)) or speed > float(session.rules.stopped_mps): return
    session.drive(-1.0, delta)
    active = false
    session.terminal.active = false
    session.terminal.revoke()
    session.lifecycle.state = "depot_complete"
    session.route.trip.state = "completed"
    session.completed_trips += 1
    event("trip_completed", session.route.trip)
    if session.modes.mode == "driver":
        session.state = "trip_complete"
        event("completion_menu", {"actions":["continue_driver", "choose_mode", "end_game"]})
    else:
        session.lifecycle.retire()
