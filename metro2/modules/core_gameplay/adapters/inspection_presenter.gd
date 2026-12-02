extends RefCounted
## Caller provides temporary/final actor and station-authored world waypoints.
## No NPC model is manufactured here. Logical progress belongs to core.inspection.
var actor: Node3D
var core: Node
var paths: Dictionary = {}
var waiting: Dictionary = {}
var navigate_to_player: Callable
var done_token: String = ""
var near_player: bool = false
var _last_token: String = ""
var _path: Array = []
var _progress: float = 0.0
var _was_visual: bool = false
var walk_mps: float = 1.2
func configure(session: Node, npc: Node3D, stage_paths: Dictionary, terminal_waiting_positions: Dictionary, player_navigation: Callable) -> void:
    core = session
    actor = npc
    paths = stage_paths.duplicate(true)
    waiting = terminal_waiting_positions.duplicate(true)
    navigate_to_player = player_navigation
func present(data: Dictionary) -> bool:
    if not is_instance_valid(actor): return false
    var station: String = str(core.route.trip.get("station", ""))
    var stage: String = str(data.get("stage", "waiting"))
    var visual: bool = bool(data.get("visual", true))
    actor.visible = visual
    if stage == "waiting":
        if not waiting.has(station): return false
        actor.global_position = waiting[station]
        return true
    var token: String = str(data.get("token", ""))
    if stage in ["warning", "eviction", "complete"]:
        near_player = stage == "warning"
        return true
    if token != _last_token:
        _last_token = token
        done_token = ""
        near_player = false
        _progress = 0.0
        if stage == "approach_player":
            if not navigate_to_player.is_valid(): return false
            var result = navigate_to_player.call(actor.global_position)
            if not result is Array or result.is_empty(): return false
            _path = result.duplicate()
        else:
            var key: String = "%s:%d:%s" % [station, int(data.get("car", 0)), stage]
            _path = paths.get(key, []).duplicate()
    if _path.is_empty(): return false
    var length: float = _length(_path)
    if not visual or not _was_visual:
        # Reconstruct the current pose after cab compression, without restarting.
        _progress = minf(length, float(data.get("elapsed", 0)) * walk_mps)
    else:
        _progress = minf(length, _progress + core.get_physics_process_delta_time() * walk_mps)
    _was_visual = visual
    _pose(_path, _progress)
    if _progress >= length:
        if stage == "approach_player":
            # Replan at the endpoint if the player moved to another car.
            var latest = navigate_to_player.call(actor.global_position)
            if not latest is Array or latest.is_empty(): return false
            if _length(latest) > 1.0:
                _path = latest.duplicate()
                _progress = 0.0
                return true
            near_player = true
        done_token = token
    return true
func evidence() -> Dictionary:
    return {"inspector_at_player":near_player,"inspector_stage_done":done_token}
func _length(points: Array) -> float:
    var total: float = 0.0
    for i in range(1, points.size()):
        var point: Vector3 = points[i]
        total += point.distance_to(points[i - 1])
    return total
func _pose(points: Array, distance: float) -> void:
    for i in range(1, points.size()):
        var a: Vector3 = points[i - 1]
        var b: Vector3 = points[i]
        var span: float = a.distance_to(b)
        if distance <= span:
            actor.global_position = a.lerp(b, distance / maxf(0.001, span))
            if a.distance_squared_to(b) > 0.001:
                actor.rotation.y = atan2(b.x - a.x, b.z - a.z)
            return
        distance -= span
    actor.global_position = points[-1]
