extends MeshInstance3D
## Blue end panel: one small real planar reflection, at most two updates/second.
## Reflect the viewer eye and use an off-axis frustum through the physical mirror.
const MIRROR_LAYER := 1 << 18
var _view: SubViewport
var _camera: Camera3D
var _material: StandardMaterial3D
var _elapsed := 0.0
var _has_frame := false

func _ready() -> void:
    add_to_group("petrovshchina_end_reflection")
    layers=MIRROR_LAYER
    cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
    _material=StandardMaterial3D.new()
    _material.albedo_color=Color("#657e91")
    _material.metallic=.35;_material.roughness=.17
    set_surface_override_material(0,_material) # Preserve the second, dark joint surface.

func _process(delta: float) -> void:
    _elapsed+=delta
    if _elapsed<0.5:return
    _elapsed=0.0
    var viewer := get_viewport().get_camera_3d()
    if viewer==null:return
    var eye := viewer.global_position
    var closest: Node3D=null
    var nearest := 32.0*32.0
    for item in get_tree().get_nodes_in_group("petrovshchina_end_reflection"):
        var candidate := item as Node3D
        if not candidate.is_visible_in_tree():continue
        if (eye-candidate.global_position).dot(candidate.global_basis.z)<0.10:continue
        if viewer.is_position_behind(candidate.global_position):continue
        var d := eye.distance_squared_to(candidate.global_position)
        if d<nearest:nearest=d;closest=candidate
    if closest!=self:return
    if _view==null:_create_reflection(viewer)
    var local_eye := to_local(eye)
    var distance := maxf(0.10,local_eye.z)
    _camera.global_transform=Transform3D(global_basis*Basis(Vector3.UP,PI),to_global(Vector3(local_eye.x,local_eye.y,-local_eye.z)))
    var size: Vector2=get_meta("mirror_size",Vector2(17.2,1.77))
    # Clip at the physical mirror plane, excluding the portal behind the virtual eye.
    var near := distance+0.02
    _camera.set_frustum(size.y*near/distance,Vector2(local_eye.x,-local_eye.y)*near/distance,near,distance+140.0)
    _view.render_target_update_mode=SubViewport.UPDATE_ONCE
    if not _has_frame:
        _material.emission_enabled=true
        _material.emission_texture=_view.get_texture()
        _material.emission=Color(.32,.40,.65);_material.emission_energy_multiplier=.35
        _material.uv1_scale=Vector3(-1,1,1)
        _material.uv1_offset=Vector3(1,0,0)
        _has_frame=true

func _create_reflection(viewer: Camera3D) -> void:
    _view=SubViewport.new()
    _view.name="NearestMirrorReflection"
    _view.size=Vector2i(480,50)
    _view.world_3d=get_viewport().world_3d
    _view.handle_input_locally=false
    _view.render_target_update_mode=SubViewport.UPDATE_DISABLED
    add_child(_view)
    _camera=Camera3D.new()
    _camera.keep_aspect=Camera3D.KEEP_HEIGHT
    _camera.cull_mask=viewer.cull_mask & ~(MIRROR_LAYER | (1 << 19))
    _camera.environment=viewer.environment
    _view.add_child(_camera)
    _camera.current=true
