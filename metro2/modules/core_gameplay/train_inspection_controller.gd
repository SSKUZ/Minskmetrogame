extends "res://modules/core_gameplay/component.gd"
var stage: String = "waiting"
var car: int = 0
var elapsed: float = 0.0
var resume_stage: String = ""
var resume_elapsed: float = 0.0
var warned_at: float = -1.0
var cleared: bool = false
var evicting: bool = false
func active() -> bool:
    return stage not in ["waiting", "complete"]
func reset() -> void:
    stage = "waiting"
    car = 0
    elapsed = 0.0
    warned_at = -1.0
    cleared = false
    evicting = false
func begin() -> void:
    if stage != "waiting": return
    stage = "enter"
    car = 0
    elapsed = 0.0
    event("inspection_started", snapshot())
func snapshot() -> Dictionary:
    return {"stage":stage,"car":car,"elapsed":elapsed,"resume_stage":resume_stage,
        "resume_elapsed":resume_elapsed,"warning_left":maxf(0, float(session.rules.eviction_seconds) - (session.now - warned_at)) if warned_at >= 0 else -1,
        "cleared":cleared,"visual":session.modes.mode != "driver" or bool(session.facts.get("inspector_observed", true))}
func update(delta: float) -> void:
    var occupied: bool = bool(session.facts.get("player_in_saloon", true))
    # Re-entry revokes permission even after all four cars were inspected.
    if occupied and stage != "waiting" and stage not in ["approach_player", "warning", "eviction"]:
        resume_stage = stage
        resume_elapsed = elapsed
        stage = "approach_player"
        elapsed = 0.0
        cleared = false
        session.terminal.revoke()
        event("inspection_occupant", snapshot())
    if stage == "waiting": return
    if stage == "approach_player":
        if not occupied:
            _resume()
        elif bool(session.facts.get("inspector_at_player", false)):
            stage = "warning"
            warned_at = session.now
            event("inspection_warning", {"text":"Конечная станция. Пожалуйста, покиньте вагон","seconds":session.rules.eviction_seconds})
        _present()
        return
    if stage == "warning":
        if not occupied:
            _resume()
        elif session.now - warned_at >= float(session.rules.eviction_seconds):
            if not evicting:
                evicting = session.begin_eviction()
                if evicting: stage = "eviction"
        _present()
        return
    if stage == "eviction":
        if not occupied and not session.transfer_busy:
            evicting = false
            _resume()
        _present()
        return
    if stage == "complete": return
    if not bool(session.facts.get("doors_open", false)) or not bool(session.facts.get("alighting_complete", false)): return
    elapsed += delta
    var seconds: float = float(session.rules.inspection_stage_seconds.get(stage, 0))
    # In passenger view both authored time and real waypoint arrival are required.
    var visual: bool = session.modes.mode != "driver" or bool(session.facts.get("inspector_observed", true))
    var token: String = "%s:%d:%s" % [session.route.visit_id(), car, stage]
    var reached: bool = str(session.facts.get("inspector_stage_done", "")) == token
    if elapsed >= seconds and (not visual or reached):
        elapsed = 0.0
        match stage:
            "enter": stage = "inspect"
            "inspect": stage = "exit"
            "exit": stage = "transfer" if car < int(session.rules.cars) - 1 else "signal"
            "transfer":
                car += 1
                stage = "enter"
            "signal":
                stage = "complete"
                cleared = true
                event("inspection_complete", snapshot())
        event("inspection_stage", snapshot())
    _present()
func _resume() -> void:
    stage = resume_stage if resume_stage != "" else "enter"
    elapsed = resume_elapsed
    resume_stage = ""
    warned_at = -1.0
    cleared = stage == "complete"
    event("inspection_warning_cleared")
func _present() -> void:
    var data: Dictionary = snapshot()
    data["token"] = "%s:%d:%s" % [session.route.visit_id(), car, stage]
    session.port("inspection", data)
