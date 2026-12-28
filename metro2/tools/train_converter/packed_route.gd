extends "res://platforms/android_first_station/route_train.gd"
## Runtime entry point of the prepared variant. Native RouteTrain still owns
## physics and post-mount services; its original car constructor is bypassed.
const PackedV106 = preload("res://tools/train_converter/packed_runtime.gd")
@export var prepared_consist: PackedScene
@export var prepared_source_key := ""

func _mount_consist() -> void:
    var started := Time.get_ticks_usec()
    set_meta("train_variant","optimized_pending")
    var result: Dictionary
    if prepared_consist == null:
        result = {"ready":false,"error":"V106_PREPARED_SCENE_MISSING"}
    else:
        result = PackedV106.mount(self,prepared_consist,prepared_source_key)
    result["mount_us"] = Time.get_ticks_usec()-started
    set_meta("train_prepared_installation",result)
    if not result.ready:
        _packed_failure(str(result.error))
        return
    call_deferred("_activate_prepared")

func _activate_prepared() -> void:
    _make_route_input()
    cab_runtime.make_screen_controls(_ui_layer)
    get_node("TrainInteriorLighting").call("bind_controls",_ui_layer)
    destination_signs.call("_refresh")
    door_system.ready_count.emit(door_system.leaves.size())
    consist_ready.emit()
    _install_inspection_ui()
    _set_camera_mode("cabin")
    set_physics_process(true)
    _finish_route_attachment(true)
    if not failure.is_empty() or not assembled:
        _packed_failure(failure if not failure.is_empty() else "V106_PREPARED_ACTIVATION_FAILED")
        return
    set_meta("train_variant","optimized")

func _packed_failure(reason: String) -> void:
    failure = reason
    var install: Dictionary = get_meta("train_prepared_installation",{})
    install.merge({"ready":false,"error":reason,"first_conflict":reason,
        "source_key":prepared_source_key,"retained_chunks":0},true)
    set_meta("train_prepared_installation",install)
    set_meta("train_variant","optimized_failed")
    set_physics_process(false)
    push_warning(reason)

func _get_model_bounds(root: Node3D) -> AABB:
    if root == train:
        var bounds := AABB()
        var first := true
        var inverse := train.global_transform.affine_inverse()
        for child in train.get_children():
            if not child.has_meta("v106_bound_support"): continue
            var pose: Transform3D = inverse * child.global_transform
            for point in child.get_meta("v106_bound_support"):
                var vertex: Vector3 = pose * point
                bounds = AABB(vertex,Vector3.ZERO) if first else bounds.expand(vertex)
                first = false
        return _train_bounds if first else bounds
    if root.has_meta("v106_model_bounds"): return root.get_meta("v106_model_bounds")
    return super._get_model_bounds(root)

func _configure_tunnel() -> void:
    if failure.is_empty(): super._configure_tunnel()

func _update_camera() -> void:
    if failure.is_empty(): super._update_camera()

func _physics_process(delta: float) -> void:
    if is_instance_valid(door_system): door_system.wake_from_targets()
    super._physics_process(delta)
