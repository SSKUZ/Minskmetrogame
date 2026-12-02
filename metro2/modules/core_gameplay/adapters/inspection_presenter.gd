extends RefCounted
## TZ68 physical presentation lives in the existing passenger manager.
## This adapter keeps TZ67's port/evidence contract; no inspection state machine.
var core: Node
var done_token: String = ""
var near_player: bool = false

func configure(session: Node) -> void:
    core = session

func present(data: Dictionary) -> bool:
    var service = _service()
    if service == null: return false
    return service.present(data)

func evidence() -> Dictionary:
    var service = _service()
    if service == null: return {"inspector_at_player":false,"inspector_stage_done":"","inspector_observed":true}
    var result: Dictionary = service.evidence()
    near_player = bool(result.get("inspector_at_player",false))
    done_token = str(result.get("inspector_stage_done",""))
    return result

func _service():
    if not is_instance_valid(core): return null
    return core.get_meta("station_duty_service",null)
