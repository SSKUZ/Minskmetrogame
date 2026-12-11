extends RefCounted
## Runtime-only native physics query. Never run by resource preparation or Work.
const UNRESOLVED := "UNRESOLVED"
const PENDING := "PENDING_VALIDATION"
const VALIDATED := "VALIDATED"
const UNSAFE := "UNSAFE"
# Existing player_controller.gd::spawn_at adds this authored floor clearance.
const NATIVE_FLOOR_LIFT_M := 0.04
var records: Dictionary = {}

func pending(id: String, kind: String, source: Dictionary) -> Dictionary:
    var result := {"module_id": id, "spawn_type": kind, "validation_status": PENDING,
        "source_marker": source.duplicate(true), "ready": false, "error": null}
    records[id + ":" + kind] = result
    return result

func validate_player(request: Dictionary) -> Dictionary:
    var id: String = str(request.get("module_id", ""))
    var kind: String = str(request.get("spawn_type", "player_passenger"))
    var source: Dictionary = request.get("source_marker", {})
    var result := pending(id, kind, source)
    var owner: Node3D = request.get("owner") as Node3D
    var marker: Node3D = request.get("marker") as Node3D
    var player: CharacterBody3D = request.get("player") as CharacterBody3D
    if not _source(source) or not is_instance_valid(owner) or not is_instance_valid(marker) or not owner.is_ancestor_of(marker):
        return _fail(result, UNRESOLVED, "SPAWN_MARKER_UNCONFIRMED", id)
    if not is_instance_valid(player) or not player.is_inside_tree() or not owner.is_inside_tree():
        return _fail(result, UNRESOLVED, "PLAYER_COLLISION_UNAVAILABLE", id)
    if not _rigid(owner.global_transform.basis): return _fail(result, UNRESOLVED, "SPAWN_OWNER_FRAME_INVALID", id)
    var collider: CollisionShape3D = player.get("capsule") as CollisionShape3D
    if collider == null or not collider.shape is CapsuleShape3D: return _fail(result, UNRESOLVED, "PLAYER_CAPSULE_UNAVAILABLE", id)
    if typeof(request.get("local_bounds")) != TYPE_AABB or typeof(request.get("look_basis")) != TYPE_BASIS:
        return _fail(result, UNRESOLVED, "SPAWN_BOUNDS_OR_VIEW_UNCONFIRMED", id)
    var bounds: AABB = request.local_bounds
    var basis: Basis = request.look_basis
    if not _rigid(basis) or basis.y.dot(Vector3.UP) < 1.0 - 0.0001:
        return _fail(result, UNSAFE, "SPAWN_LOOK_INVALID", id)
    var capsule: CapsuleShape3D = collider.shape
    var radius: float = capsule.radius + player.safe_margin
    var candidate: Vector3 = marker.global_position
    var local: Vector3 = owner.to_local(candidate)
    # The approved walk/cab volume is narrower than the physical platform;
    # shrinking it by the ACTUAL capsule radius protects both track edges.
    if not _inside(bounds, local, radius): return _fail(result, UNSAFE, "SPAWN_AT_PLATFORM_EDGE", id)
    for obstacle in request.get("obstacles", []):
        if not obstacle is Rect2: return _fail(result, UNRESOLVED, "SPAWN_OBSTACLES_INVALID", id)
        if obstacle.grow(radius).has_point(Vector2(local.x, local.z)):
            return _fail(result, UNSAFE, "SPAWN_BLOCKED_BY_EQUIPMENT", id)
    # Allow actual collision bodies created during world initialization to enter
    # the physics space. This is not a timer or a fabricated loading percentage.
    _keep_query_statics(owner)
    await owner.get_tree().physics_frame
    if not is_instance_valid(owner) or not is_instance_valid(marker) or not is_instance_valid(player):
        return _fail(result, UNRESOLVED, "SPAWN_CONTEXT_LOST", id)
    if not marker.global_position.is_equal_approx(candidate): return _fail(result, UNRESOLVED, "SPAWN_MARKER_MOVED", id)
    var physics := owner.get_world_3d().direct_space_state
    var ray := PhysicsRayQueryParameters3D.create(candidate + Vector3.UP * capsule.height,
        candidate - Vector3.UP * player.floor_snap_length, player.collision_mask, [player.get_rid()])
    ray.hit_from_inside = true
    var hit: Dictionary = physics.intersect_ray(ray)
    if hit.is_empty(): return _fail(result, UNSAFE, "SPAWN_FLOOR_MISSING", id)
    var floor_node: Node = hit.get("collider") as Node
    if not is_instance_valid(floor_node) or not owner.is_ancestor_of(floor_node):
        return _fail(result, UNSAFE, "SPAWN_FLOOR_WRONG_OWNER", id)
    if floor_node.has_meta("metro_electric"): return _fail(result, UNSAFE, "SPAWN_ON_ELECTRIC_TRACK", id)
    var normal: Vector3 = hit.normal
    if normal.dot(Vector3.UP) < cos(player.floor_max_angle): return _fail(result, UNSAFE, "SPAWN_FLOOR_TOO_STEEP", id)
    var floor_point: Vector3 = hit.position
    var floor_local: Vector3 = owner.to_local(floor_point)
    if absf(floor_point.y - candidate.y) > player.floor_snap_length or not _inside(bounds, floor_local, radius):
        return _fail(result, UNSAFE, "SPAWN_OUTSIDE_WALKABLE_FLOOR", id)
    var body_pose := Transform3D(basis, floor_point + Vector3.UP * NATIVE_FLOOR_LIFT_M)
    var query := PhysicsShapeQueryParameters3D.new()
    query.shape = capsule
    query.transform = body_pose * collider.transform
    query.collision_mask = player.collision_mask
    query.exclude = [player.get_rid()]
    query.margin = player.safe_margin
    if not physics.intersect_shape(query, 1).is_empty(): return _fail(result, UNSAFE, "SPAWN_CAPSULE_OBSTRUCTED", id)
    # The exact validated pose is handed to the native placement adapter. No
    # fallback point, coordinate search or train relocation occurs here.
    result.validation_status = VALIDATED
    result.transform = body_pose
    result.native_spawn_anchor = floor_point
    result.marker_transform = marker.global_transform
    result.owner_instance_id = owner.get_instance_id()
    result.player_instance_id = player.get_instance_id()
    result.physics_frame = Engine.get_physics_frames()
    result.ready = true
    return result

func matches(result: Dictionary, player: CharacterBody3D) -> bool:
    var cached: Dictionary = records.get(str(result.get("module_id", "")) + ":" + str(result.get("spawn_type", "")), {})
    if cached != result or Engine.get_physics_frames() - int(result.get("physics_frame", -2)) > 1: return false
    return result.get("validation_status") == VALIDATED and result.get("ready") == true and is_instance_valid(player) and int(result.get("player_instance_id", 0)) == player.get_instance_id() and typeof(result.get("transform")) == TYPE_TRANSFORM3D

func _inside(bounds: AABB, point: Vector3, radius: float) -> bool:
    return bounds.size.x > radius * 2 and bounds.size.z > radius * 2 and point.x > bounds.position.x + radius and point.x < bounds.end.x - radius and point.z > bounds.position.z + radius and point.z < bounds.end.z - radius

func _rigid(basis: Basis) -> bool:
    for v in [basis.x, basis.y, basis.z]:
        if not v.is_finite(): return false
    return absf(basis.determinant() - 1.0) <= 0.0001 and basis.is_equal_approx(basis.orthonormalized())

func _source(source: Dictionary) -> bool:
    var commit: String = str(source.get("commit", ""))
    return commit.length() == 40 and commit.is_valid_hex_number(false) and not str(source.get("path", "")).is_empty() and not str(source.get("anchor", "")).is_empty()

func _fail(result: Dictionary, status: String, code: String, message: String) -> Dictionary:
    result.validation_status = status
    result.ready = false
    result.error = {"code": code, "message": message}
    return result

func validate_train(request: Dictionary) -> Dictionary:
    var id: String = str(request.get("module_id", ""))
    var result := pending(id, "train", request.get("source_marker", {}))
    var actor: Node3D = request.get("actor") as Node3D
    var root: Node3D = request.get("root") as Node3D
    var marker_source: Dictionary = request.get("source_marker", {})
    if not _source(marker_source) or not is_instance_valid(actor) or not is_instance_valid(root) or not actor.is_ancestor_of(root):
        return _fail(result, UNRESOLVED, "TRAIN_SPAWN_SOURCE_MISSING", id)
    if not root.is_inside_tree() or not actor.has_method("_get_model_bounds"):
        return _fail(result, UNRESOLVED, "TRAIN_ENVELOPE_UNAVAILABLE", id)
    if typeof(request.get("transform")) != TYPE_TRANSFORM3D or typeof(request.get("rail_pose")) != TYPE_TRANSFORM3D or typeof(request.get("body_offset")) != TYPE_VECTOR3:
        return _fail(result, UNRESOLVED, "TRAIN_RAIL_BINDING_MISSING", id)
    var target: Transform3D = request.transform
    var rail: Transform3D = request.rail_pose
    var offset: Vector3 = request.body_offset
    if not _rigid(target.basis) or not _rigid(rail.basis) or not target.origin.is_finite() or not offset.is_finite():
        return _fail(result, UNRESOLVED, "TRAIN_FRAME_INVALID", id)
    # The rail frame and native body lift have separate source provenance.
    if not _source(request.get("rail_source", {})) or not _source(request.get("offset_source", {})):
        return _fail(result, UNRESOLVED, "TRAIN_ALIGNMENT_SOURCE_MISSING", id)
    var native_frames: Dictionary = request.get("native_car_frames", {})
    if native_frames.is_empty():
        if not target.basis.is_equal_approx(rail.basis) or not target.origin.is_equal_approx(rail * offset):
            return _fail(result, UNSAFE, "TRAIN_NOT_ALIGNED_WITH_EXIT_TRACK", id)
    elif native_frames.size() != 4 or (not bool(request.get("virtual_native_pose",false)) and not root.global_transform.is_equal_approx(target)):
        return _fail(result, UNRESOLVED, "NATIVE_TRAIN_POSE_NOT_APPLIED", id)
    var assigned: int = int(request.get("assigned_cab_direction", 0))
    var direction: Vector3 = request.get("departure_axis", Vector3.ZERO)
    var cab: Node = actor.get("cab_runtime") as Node
    if assigned not in [-1, 1] or not direction.is_normalized() or absf((-target.basis.z * float(assigned)).dot(direction) - 1.0) > 0.0001:
        return _fail(result, UNRESOLVED, "TRAIN_DEPARTURE_DIRECTION_UNCONFIRMED", id)
    if not is_instance_valid(cab) or int(cab.get("active_trip_direction")) != assigned:
        return _fail(result, UNRESOLVED, "TRAIN_LEADING_CAB_UNASSIGNED", id)
    var head: Node3D = cab.get("active_head") as Node3D
    var expected_head := "OriginalV106Car01" if assigned == 1 else "OriginalV106Car04"
    if not is_instance_valid(head) or str(head.name) != expected_head or not root.is_ancestor_of(head):
        return _fail(result, UNRESOLVED, "TRAIN_LEADING_CAB_CONFLICT", id)
    var environment: Node3D = request.get("environment") as Node3D
    if not is_instance_valid(environment) or not environment.is_inside_tree() or _environment_shapes(environment) == 0:
        return _fail(result, UNRESOLVED, "TRAIN_SPAWN_COLLISION_GEOMETRY_MISSING", id)
    var cars: Array = []
    var original: Transform3D = root.global_transform
    for number in range(1, 5):
        var car: Node3D = root.get_node_or_null("OriginalV106Car%02d" % number) as Node3D
        if car == null: return _fail(result, UNRESOLVED, "FOUR_CAR_ENVELOPE_INCOMPLETE", str(number))
        if not native_frames.is_empty():
            var expected: Variant = native_frames.get(str(car.name))
            if not expected is Transform3D or not _rigid(expected.basis) or (not bool(request.get("virtual_native_pose",false)) and not car.global_transform.is_equal_approx(expected)):
                return _fail(result, UNSAFE, "CAR_NOT_ALIGNED_WITH_NATIVE_RAIL", str(car.name))
        var bounds: Variant = actor.call("_get_model_bounds", car)
        if not bounds is AABB or not bounds.position.is_finite() or not bounds.size.is_finite() or bounds.size.x <= 0 or bounds.size.y <= 0 or bounds.size.z <= 0:
            return _fail(result, UNRESOLVED, "CAR_ENVELOPE_INVALID", str(number))
        cars.append({"node": car, "bounds": bounds, "local_pose": original.affine_inverse() * car.global_transform})
    var excluded: Array[RID] = []
    _train_rids(actor, excluded)
    _keep_query_statics(root)
    if is_instance_valid(environment): _keep_query_statics(environment)
    await root.get_tree().physics_frame
    if not is_instance_valid(root) or not root.global_transform.is_equal_approx(original):
        return _fail(result, UNRESOLVED, "TRAIN_MOVED_DURING_VALIDATION", id)
    if not is_instance_valid(cab) or int(cab.get("active_trip_direction")) != assigned:
        return _fail(result, UNRESOLVED, "TRAIN_CAB_CHANGED_DURING_VALIDATION", id)
    var physics := root.get_world_3d().direct_space_state
    for car in cars:
        if not is_instance_valid(car.node) or not (original.affine_inverse() * car.node.global_transform).is_equal_approx(car.local_pose):
            return _fail(result, UNRESOLVED, "TRAIN_ENVELOPE_CHANGED", id)
        var shape := BoxShape3D.new()
        shape.size = car.bounds.size
        var query := PhysicsShapeQueryParameters3D.new()
        query.shape = shape
        var car_pose: Transform3D = native_frames[str(car.node.name)] if bool(request.get("virtual_native_pose",false)) else target * car.local_pose
        query.transform = car_pose * Transform3D(Basis.IDENTITY, car.bounds.get_center())
        query.collision_mask = 0xFFFFFFFF
        query.exclude = excluded
        query.margin = 0.0 # never shrink real vehicle dimensions to hide a hit
        var hits: Array = physics.intersect_shape(query, 1)
        if not hits.is_empty(): return _fail(result, UNSAFE, "TRAIN_ENVELOPE_OBSTRUCTED", str(car.node.name))
    result.validation_status = VALIDATED
    result.transform = target
    result.ready = true
    result.physics_frame = Engine.get_physics_frames()
    result.train_instance_id = root.get_instance_id()
    result.checked_car_count = cars.size()
    result.collision_policy = "conservative_actual_model_bounds; no rail/floor contacts silently excluded"
    return result

func _train_rids(node: Node, result: Array[RID]) -> void:
    if node is CollisionObject3D: result.append((node as CollisionObject3D).get_rid())
    for child in node.get_children(): _train_rids(child, result)

func _environment_shapes(node: Node) -> int:
    var count := 0
    if node is CollisionShape3D:
        var collider := node as CollisionShape3D
        var body := collider.get_parent() as PhysicsBody3D
        if collider.shape != null and not collider.disabled and body != null and body.collision_layer != 0: count += 1
    for child in node.get_children(): count += _environment_shapes(child)
    return count

func _keep_query_statics(root: Node) -> void:
    if root is StaticBody3D: root.disable_mode = CollisionObject3D.DISABLE_MODE_KEEP_ACTIVE
    for child in root.get_children(): _keep_query_statics(child)
