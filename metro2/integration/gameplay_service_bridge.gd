extends "res://modules/gameplay/gameplay_service.gd"
## Keep native walking/cab/seat/interaction controls and override only recovery.
var world_runtime: Node3D

func respawn(message: String) -> void:
    if direct_driver or _respawning: return
    if not is_instance_valid(world_runtime):
        _start_failed("Нет подключённой службы безопасного восстановления")
        return
    _respawning = true
    player.active = false
    var result: Dictionary = await world_runtime.recover_player(str(line.stations[_safe_station].module_id))
    _respawning = false
    if not result.ready:
        if is_instance_valid(world_runtime.core): world_runtime.core.event.emit("integration_blocked", {"reason":str(result.error)})
        else: _start_failed(str(result.error))
    else: ui.notice(message)

func walk_action() -> void:
    var session: Node = train.get_meta("cab_trip_session",null) as Node
    if is_instance_valid(session):
        session.modes.request("passenger" if session.modes.mode == "driver" else "driver")
        return
    super.walk_action()

func _set_automatic(enabled: bool) -> void:
    var session: Node = train.get_meta("cab_trip_session",null) as Node
    if is_instance_valid(session):
        automatic.disable()
        return
    super._set_automatic(enabled)
