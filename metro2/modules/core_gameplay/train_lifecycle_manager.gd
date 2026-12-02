extends "res://modules/core_gameplay/component.gd"
var train: Node3D
var state: String = "unbound"
var pending_call: Dictionary = {}
func bind_existing(actor: Node3D) -> bool:
    if not is_instance_valid(actor): return false
    if is_instance_valid(train): return train == actor
    train = actor # A strong scene reference; never instantiate, free or reload it.
    state = "idle"
    return true
func reusable() -> bool:
    var f: Dictionary = session.facts
    return (is_instance_valid(train) and session.modes.mode == "passenger"
        and not bool(f.get("player_aboard", true)) and not bool(f.get("player_driving", true))
        and bool(f.get("whole_consist_hidden", false)) and bool(f.get("doors_closed", false))
        and bool(f.get("doorways_clear", false)) and not bool(f.get("exchange_active", true))
        and not session.inspection.active() and not session.terminal.active and not session.transfer_busy)
func plan(call: Dictionary) -> bool:
    if not reusable() or not pending_call.is_empty(): return false
    pending_call = call.duplicate(true)
    if not session.port("prepare_spawn", pending_call):
        pending_call.clear()
        return false
    return true
func update() -> void:
    if pending_call.is_empty(): return
    if session.now > float(pending_call.arrival_at):
        pending_call.clear()
        return
    if not reusable(): return
    # Spawn evidence is tied to this exact slot, route and current observation.
    var spawn: Dictionary = session.facts.get("spawn", {})
    if spawn.get("trip_id", "") != pending_call.id or not bool(spawn.get("safe", false)): return
    if not bool(spawn.get("hidden", false)) or not bool(spawn.get("ready", false)): return
    var travel: float = float(spawn.get("travel_seconds", -1))
    if travel < 0: return
    if session.now < float(pending_call.arrival_at) - travel: return
    if session.now > float(pending_call.arrival_at):
        pending_call.clear()
        return
    var call: Dictionary = pending_call.duplicate(true)
    if not session.port("relocate", {"trip":call,"spawn":spawn.duplicate(true),"under_fade":false}): return
    session.route.create_trip(int(call.direction), str(call.station), str(call.id))
    session.traffic.reserve(call)
    pending_call.clear()
    state = "approaching"
    session.stop.begin()
    event("physical_trip_assigned", session.route.trip)
func retire() -> bool:
    if not reusable(): return false
    session.traffic.last_physical_direction = int(session.route.trip.get("direction", 1))
    session.traffic.release(str(session.route.trip.get("id", "")))
    state = "idle"
    return true
