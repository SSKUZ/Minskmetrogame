extends "res://modules/core_gameplay/component.gd"
var phase: String = "idle"
var since: float = 0.0
var warning_at: float = -1.0
var exchange_started: bool = false
var departing: Dictionary = {}
func begin() -> void:
    phase = "approach"
    since = session.now
    warning_at = -1.0
    exchange_started = false
func brake_demand(distance: float, speed: float) -> float:
    var limit: float = minf(float(session.rules.cruise_mps), sqrt(maxf(0, 2.0 * float(session.rules.braking_mps2) * maxf(0, distance - 0.15))))
    return clampf((limit - speed) * 0.6, -1.0, 1.0)
func motion_interlock() -> bool:
    var f: Dictionary = session.facts
    return (bool(f.get("doors_closed", false)) and bool(f.get("doorways_clear", false))
        and bool(f.get("cab_closed", false)) and bool(f.get("route_ready", false))
        and int(f.get("track", 0)) == int(session.route.trip.get("track", -1))
        and not bool(f.get("emergency", true)))
func update(delta: float) -> void:
    if phase == "idle" or session.route.trip.is_empty(): return
    var f: Dictionary = session.facts
    var speed: float = absf(float(f.get("speed_mps", INF)))
    var distance: float = float(f.get("distance_to_stop_m", INF))
    var auto: bool = session.modes.mode == "passenger"
    if phase == "approach":
        if not bool(f.get("route_ready", false)) or int(f.get("track", 0)) != int(session.route.trip.track):
            session.drive(-1.0, delta)
            return
        if auto: session.drive(brake_demand(distance, speed), delta)
        if distance < -float(session.rules.stop_tolerance_m):
            session.drive(-1.0, delta)
            event("stop_overrun", {"station":session.route.trip.station})
            phase = "blocked"
            return
        if speed > float(session.rules.stopped_mps) or absf(distance) > float(session.rules.stop_tolerance_m): return
        if str(f.get("station", "")) != str(session.route.trip.station) or not bool(f.get("at_station", false)): return
        session.route.arrive(str(f.station))
        phase = "opening"
        session.lifecycle.state = "at_station"
        event("station_arrived", session.route.trip)
    if phase == "blocked":
        session.drive(-1.0, delta)
        return
    if phase == "opening":
        session.drive(-1.0, delta)
        session.port("doors", {"open":true,"track":session.route.trip.track})
        if not bool(f.get("doors_open", false)): return
        if session.route.terminal():
            phase = "terminal"
            session.terminal.begin()
            return
        if not exchange_started:
            exchange_started = session.port("passengers", {"action":"exchange","boarding":true,"station":session.route.trip.station})
            if not exchange_started: return
        phase = "dwell"
        since = session.now
    if phase == "dwell":
        session.drive(-1.0, delta)
        if session.now - since < float(session.rules.dwell_seconds): return
        if bool(f.get("exchange_active", true)) or not bool(f.get("doorways_clear", false)): return
        if not session.port("passengers", {"action":"close_boarding","boarding":false}): return
        phase = "warning"
        warning_at = -1.0
    if phase == "warning":
        session.drive(-1.0, delta)
        if not session.announcer.warning_heard(): return
        if warning_at < 0: warning_at = session.now
        if session.now - warning_at < float(session.rules.warning_seconds): return
        if not bool(f.get("doorways_clear", false)):
            warning_at = -1.0
            return
        if session.port("doors", {"open":false}): phase = "closing"
    if phase == "closing":
        session.drive(-1.0, delta)
        if not bool(f.get("doorways_clear", false)):
            session.port("doors", {"open":true})
            phase = "dwell"
            since = session.now
            return
        if not motion_interlock(): return
        departing = {"station":session.route.trip.station,"direction":session.route.trip.direction,"trip_id":session.route.trip.id}
        if not session.route.advance(): return
        phase = "running"
        session.lifecycle.state = "running"
        event("station_departing", departing)
    if phase == "running":
        if not motion_interlock():
            session.drive(-1.0, delta)
            return
        if auto: session.drive(brake_demand(distance, speed), delta)
        phase = "approach"
func retry_stop() -> bool:
    if phase != "blocked" or absf(float(session.facts.get("speed_mps", INF))) > float(session.rules.stopped_mps): return false
    begin()
    return true
