extends MeshInstance3D
## Live planar reflections using each module's original optical parameters.
const Feeds = preload("res://integration/render_feed_budget.gd")
const MIRROR_LAYER := 1 << 19
const DECOR_LAYER := 1 << 18

var _view: SubViewport
var _camera: Camera3D
var _material: StandardMaterial3D
var _elapsed := 0.0
var _has_frame := false
var _frustum_signature := Vector4.ZERO
var _data: Dictionary

func _profile() -> Dictionary:
    return {"group":&"station_driver_mirrors"}

func _ready() -> void:
    _data = _profile()
    var decorative: bool = _data.get("decorative",false)
    add_to_group(_data.group)
    layers = DECOR_LAYER if decorative else MIRROR_LAYER
    cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
    _material = StandardMaterial3D.new()
    if decorative:
        _material.albedo_color=Color("#657e91")
        _material.metallic=.35
        _material.roughness=.17
        set_surface_override_material(0,_material)
    else:
        _material.albedo_color=Color("#a7b4b3")
        _material.metallic=.8
        _material.roughness=.08
        material_override=_material

func _feed_surface_visible(camera: Camera3D) -> bool:
    return Feeds.visible_surface(camera,self)

func _process(delta: float) -> void:
    _elapsed+=delta
    var decorative: bool = _data.get("decorative",false)
    if _elapsed < (0.50 if decorative else 0.1667): return
    _elapsed=0.0
    var viewer := get_viewport().get_camera_3d()
    if viewer==null or viewer.global_position.distance_squared_to(global_position)>=32.0*32.0: return
    if not Feeds.nearest_reflector(self,viewer,_data.group): return
    if _view==null: _create_reflection(_data.get("pixels",Vector2i(192,512)))
    var local_eye := to_local(viewer.global_position)
    var distance := maxf(0.10,local_eye.z)
    var excluded := (DECOR_LAYER | MIRROR_LAYER) if decorative else MIRROR_LAYER
    var mask := viewer.cull_mask & ~excluded
    if _camera.cull_mask!=mask: _camera.cull_mask=mask
    if _camera.environment!=viewer.environment: _camera.environment=viewer.environment
    var pose := Transform3D(global_basis*Basis(Vector3.UP,PI),to_global(Vector3(local_eye.x,local_eye.y,-local_eye.z)))
    if _camera.global_transform!=pose: _camera.global_transform=pose
    var size: Vector2=get_meta("mirror_size",_data.get("dimensions",Vector2(0.55,1.53)))
    var portal_clip: bool = _data.get("portal_clip",false)
    var near := distance+(0.020 if portal_clip else 0.012)
    var offset := Vector2(local_eye.x,-local_eye.y)*near/distance
    var frustum := Vector4(size.y*near/distance,offset.x,offset.y,near)
    var far := distance+140.0 if portal_clip else 140.0
    if _frustum_signature!=frustum or _camera.far!=far:
        _camera.set_frustum(frustum.x,offset,near,far)
        _frustum_signature=frustum
    if not _has_frame: _bind_image(decorative)
    Feeds.request(self,_view,"decorative_reflection" if decorative else "station_mirror",_required.bind(viewer))

func _required(viewer: Camera3D) -> bool:
    return (is_instance_valid(viewer) and get_viewport().get_camera_3d()==viewer
            and Feeds.nearest_reflector(self,viewer,_data.group))

func _bind_image(decorative: bool) -> void:
    if decorative:
        _material.emission_enabled=true
        _material.emission_texture=_view.get_texture()
        _material.emission=Color(.32,.40,.65)
        _material.emission_energy_multiplier=.35
    else:
        _material.albedo_texture=_view.get_texture()
        _material.albedo_color=Color(.91,.96,.94)
        _material.shading_mode=BaseMaterial3D.SHADING_MODE_UNSHADED
    _material.uv1_scale=Vector3(-1,1,1)
    _material.uv1_offset=Vector3(1,0,0)
    _has_frame=true

func _create_reflection(pixels: Vector2i) -> void:
    _view=SubViewport.new()
    _view.name="NearestMirrorReflection"
    _view.size=pixels
    _view.world_3d=get_world_3d()
    _view.handle_input_locally=false
    _view.render_target_update_mode=SubViewport.UPDATE_DISABLED
    add_child(_view)
    _camera=Camera3D.new()
    _camera.keep_aspect=Camera3D.KEEP_HEIGHT
    _view.add_child(_camera)
    _camera.current=true
