extends "res://modules/core_gameplay/component.gd"
var mode: String = "passenger"
func request(next_mode: String) -> bool:
    if session.state != "running": return false
    if next_mode not in ["driver", "passenger"] or next_mode == mode: return next_mode == mode
    var f: Dictionary = session.facts
    if session.transfer_busy or session.lifecycle.state in ["unbound", "prepared", "depot_complete"]: return false
    if next_mode == "driver":
        if session.inspection.active() or session.terminal.active: return false
        if not bool(f.get("same_train", false)) or not bool(f.get("at_cab_access", false)): return false
        if absf(float(f.get("speed_mps", INF))) > float(session.rules.stopped_mps): return false
        if not bool(f.get("at_station", false)) and not bool(f.get("at_depot", false)): return false
    # Caller connects the existing walking/cab access flow here; it must ACK.
    if not session.port("player_mode", {"mode":next_mode,"trip":session.route.trip.duplicate(true)}): return false
    mode = next_mode
    session.announcer.set_mode(mode)
    event("player_mode_changed", {"mode":mode,"trip_id":session.route.trip.get("id", "")})
    return true
