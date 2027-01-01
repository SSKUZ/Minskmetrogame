extends MeshInstance3D
## Live planar reflections using each module's original optical parameters.
const Feeds = preload("res://integration/render_feed_budget.gd")
const MIRROR_LAYER := 1 << 19
const DECOR_LAYER := 1 << 18
const STATION_OCCLUSION_LAYER := 1 << 16
const LOOK_AWAY_GRACE_MS := 280
@export var activation_distance_m := 5.0
@export var release_distance_m := 7.0
@export var useful_reflection_depth_m := 96.0

var _view: SubViewport
var _camera: Camera3D
var _material: StandardMaterial3D
var _elapsed := 0.0
var _has_frame := false
var _frustum_signature := Vector4.ZERO
var _data: Dictionary
var _glass: StandardMaterial3D
var _live := false
var _visible_ms := 0
var _generation := 0
var _role := ""
var _distance := INF
var _surface_bounds: AABB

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
        _glass=_material.duplicate() as StandardMaterial3D
        _glass.albedo_color=Color("c3cacc")
        _glass.albedo_texture=Feeds.mirror_placeholder()
        _glass.metallic=.18
        _glass.roughness=.54
        _glass.shading_mode=BaseMaterial3D.SHADING_MODE_UNSHADED
        material_override=_glass
        _surface_bounds=get_aabb()

func _feed_surface_visible(camera: Camera3D) -> bool:
    return Feeds.visible_surface(camera,self)

func _process(delta: float) -> void:
    _elapsed+=delta
    var decorative: bool = _data.get("decorative",false)
    if _elapsed < (0.50 if decorative else 0.1667): return
    _elapsed=0.0
    var viewer := get_viewport().get_camera_3d()
    if decorative:
        if viewer==null or viewer.global_position.distance_squared_to(global_position)>=32.0*32.0: return
        if not Feeds.nearest_reflector(self,viewer,_data.group): return
        if _view==null: _create_reflection(_data.get("pixels",Vector2i(192,512)))
        _update_reflection(viewer,true)
        return
    var role:=Feeds.mirror_context(viewer)
    if role.is_empty():
        _deactivate("view_unavailable")
        return
    var eye:=viewer.global_position
    var centre:=to_global(_surface_bounds.get_center())
    var at:=to_local(eye).clamp(_surface_bounds.position,_surface_bounds.end)
    _distance=eye.distance_to(to_global(at))
    if _live and _role!=role: _deactivate("mode_changed")
    if _distance>(release_distance_m if _live else activation_distance_m):
        _deactivate("distance")
        return
    var now:=Time.get_ticks_msec()
    if not _visible_from(viewer) or not _unoccluded(eye,centre):
        if _live and now-_visible_ms>=LOOK_AWAY_GRACE_MS: _deactivate("out_of_view_or_occluded")
        return
    _visible_ms=now
    if not _live:
        if _view==null: _create_reflection(_data.get("pixels",Vector2i(192,512)))
        _live=true
        _role=role
        _camera.make_current()
        Feeds.mirror_state(self,_view,"station_mirror",true,"visible_in_range",role,_distance)
    _update_reflection(viewer,false)

func _visible_from(viewer: Camera3D) -> bool:
    return to_local(viewer.global_position).z>.06 and _feed_surface_visible(viewer)

func _unoccluded(eye: Vector3, centre: Vector3) -> bool:
    # Run only for in-range, front-facing mirrors in the current frustum. Stop
    # just before the glass so its own housing cannot block the sightline.
    var query:=PhysicsRayQueryParameters3D.create(eye,centre.move_toward(eye,.045),STATION_OCCLUSION_LAYER)
    return get_world_3d().direct_space_state.intersect_ray(query).is_empty()

func _update_reflection(viewer: Camera3D, decorative: bool) -> void:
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
    var depth: float=140.0 if decorative else useful_reflection_depth_m
    var far := distance+depth if portal_clip else maxf(near+1.0,depth)
    if _frustum_signature!=frustum or _camera.far!=far:
        _camera.set_frustum(frustum.x,offset,near,far)
        _frustum_signature=frustum
    if decorative:
        if not _has_frame: _bind_image(true)
        Feeds.request(self,_view,"decorative_reflection",_required.bind(viewer))
        return
    var first:=_first_draw.bind(viewer,_generation) if not _has_frame else Callable()
    Feeds.request(self,_view,"station_mirror",_required.bind(viewer),first)

func _required(viewer: Camera3D) -> bool:
    if not is_instance_valid(viewer) or get_viewport().get_camera_3d()!=viewer: return false
    if _data.get("decorative",false): return Feeds.nearest_reflector(self,viewer,_data.group)
    if not _live or Feeds.mirror_context(viewer)!=_role or not _visible_from(viewer): return false
    var eye:=viewer.global_position
    var at:=to_local(eye).clamp(_surface_bounds.position,_surface_bounds.end)
    return (eye.distance_squared_to(to_global(at))<=release_distance_m*release_distance_m
            and Time.get_ticks_msec()-_visible_ms<LOOK_AWAY_GRACE_MS)

func _first_draw(viewer: Camera3D, generation: int) -> void:
    var dispatched:=Time.get_ticks_usec()
    await RenderingServer.frame_post_draw
    if not is_inside_tree() or generation!=_generation or not _required(viewer): return
    _bind_image(false)
    material_override=_material
    Feeds.mirror_first_frame(self,"station_mirror",dispatched,_role)

func _deactivate(reason: String) -> void:
    if not _live: return
    _live=false
    _generation+=1
    _has_frame=false
    material_override=_glass
    _camera.clear_current(false)
    Feeds.mirror_state(self,_view,"station_mirror",false,reason,_role,_distance)

func _notification(what: int) -> void:
    if what==NOTIFICATION_PAUSED: _deactivate("paused")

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
