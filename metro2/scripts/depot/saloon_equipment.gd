extends Node3D
const Feeds = preload("res://integration/render_feed_budget.gd")
## Shared passenger ticker and ceiling CCTV mounts. No train control or physics.
var _game: Node3D
var _train: Node3D
var _cars: Dictionary = {}
var _view: SubViewport
var _ticker: Control
var _labels: Array[Label] = []
var _message := ""
var _span := 512.0
var _scroll := 0.0
var _tick := 0.0
var _material: StandardMaterial3D
var _car_children:=-1
var _hidden_housing: Node3D
var _finish_recipe: Dictionary

func initialize(game: Node3D,train: Node3D) -> void:
    _game=game
    _train=train
    _finish_recipe=JSON.parse_string(FileAccess.get_file_as_string("res://modules/trains/v106/visual_finish.json"))
    _view=SubViewport.new()
    _view.name="PassengerInformationTexture"
    _view.size=Vector2i(512,64)
    _view.disable_3d=true
    _view.render_target_update_mode=SubViewport.UPDATE_DISABLED
    add_child(_view)
    var backing := ColorRect.new()
    backing.color=Color("#020803")
    backing.size=Vector2(512,64)
    _view.add_child(backing)
    _ticker=Control.new()
    _ticker.size=Vector2(512,64)
    _ticker.clip_contents=true
    _view.add_child(_ticker)
    for i in range(2):
        var label := Label.new()
        label.add_theme_font_size_override("font_size",30)
        label.add_theme_color_override("font_color",Color("#58ed78"))
        label.add_theme_color_override("font_shadow_color",Color("#155e25"))
        label.add_theme_constant_override("shadow_offset_x",1)
        label.add_theme_constant_override("shadow_offset_y",1)
        label.position.y=10
        label.mouse_filter=Control.MOUSE_FILTER_IGNORE
        _ticker.add_child(label)
        _labels.append(label)
    _material=StandardMaterial3D.new()
    _material.shading_mode=BaseMaterial3D.SHADING_MODE_UNSHADED
    _material.albedo_texture=_view.get_texture()
    _material.texture_filter=BaseMaterial3D.TEXTURE_FILTER_LINEAR
    _install_cars()

func _install_cars() -> void:
    if _train.get_child_count()==_car_children: return
    _car_children=_train.get_child_count()
    for node in _train.get_children():
        if node is Node3D and str(node.name).begins_with("OriginalV106Car"):
            _install_car(node as Node3D)

func camera_mount(car: Node3D) -> Node3D:
    _install_car(car)
    return _cars[car].mount as Node3D

func _poster_bounds(car: Node3D,body: AABB) -> AABB:
    var chosen := AABB()
    var best := -INF
    for node in car.find_children("*","MeshInstance3D",true,false):
        var mesh := node as MeshInstance3D
        if mesh.mesh == null or not mesh.is_visible_in_tree(): continue
        var bounds: AABB=car.global_transform.affine_inverse()*mesh.global_transform*mesh.get_aabb()
        var center := bounds.get_center()
        # Only a textured transverse passenger poster, never side windows/doors.
        if bounds.size.x < 0.65 or bounds.size.x > 2.25 or bounds.size.y < 0.4 or bounds.size.y > 1.5: continue
        if bounds.size.z > 0.10 or center.y < 1.8 or center.y > 3.05: continue
        if absf(center.x-body.get_center().x) > 0.7: continue
        var textured := false
        var named := str(mesh.name).to_lower().contains("goodmix")
        for surface in range(mesh.mesh.get_surface_count()):
            var material := mesh.get_active_material(surface) as BaseMaterial3D
            if material != null and material.albedo_texture != null:
                textured=true
                var description := (material.resource_name+material.albedo_texture.resource_path).to_lower()
                named=named or description.contains("goodmix")
        if not textured: continue
        # Prefer the front passenger bulkhead; named original poster wins outright.
        var score := (100.0 if named else 0.0)+bounds.size.x*2.0-center.z*0.02
        if score > best:
            best=score
            chosen=bounds
    if best == -INF:
        # Original head cab ends at -7.4 m; other cars use their model-local bounds.
        var front := maxf(body.position.z+0.25,-7.25) if str(car.name) == "OriginalV106Car01" else body.position.z+0.28
        chosen=AABB(Vector3(body.get_center().x-0.62,2.0,front),Vector3(1.24,0.78,0.025))
    return chosen

func _install_car(car: Node3D) -> void:
    if _cars.has(car): return
    var body: AABB=_game.call("_get_model_bounds",car)
    var poster := _poster_bounds(car,body)
    var sign_z := 1.0 if poster.get_center().z < body.get_center().z else -1.0
    var center_x := body.get_center().x
    var recipe := _finish_recipe
    var faces: Array[Node3D]=[]
    var black := StandardMaterial3D.new()
    black.albedo_color=Color("#111815");black.roughness=0.75
    for location in recipe.information_boards[str(car.name)]:
        var normal_z = float(location.normal_z)
        var panel_pos = Vector3(center_x,float(recipe.board_y_m),float(location.z))
        var casing := BoxMesh.new()
        casing.size=Vector3(float(recipe.board_width_m)+0.055,0.21,0.065)*0.49;casing.material=black
        var board := MeshInstance3D.new();board.name="PassengerInformationCase"
        board.mesh=casing;board.position=panel_pos;board.layers=17;car.add_child(board)
        var face := MeshInstance3D.new();face.name="GreenPassengerTicker"
        var quad := QuadMesh.new();quad.size=Vector2(float(recipe.board_width_m),0.155)*0.49;quad.material=_material
        face.mesh=quad;face.position=panel_pos+Vector3(0,0,normal_z*0.034*0.49)
        face.rotation.y=0.0 if normal_z>0.0 else PI;face.layers=17
        face.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF;car.add_child(face);faces.append(face)
    var mount := Node3D.new()
    mount.name="SaloonCeilingCameraAnchor"
    # Right upper corner marked by the user, slightly inside the passenger volume.
    var right_x := minf(body.end.x-0.28,center_x+1.03)
    mount.position=Vector3(right_x,3.01,poster.get_center().z+sign_z*0.48)
    car.add_child(mount)
    var look := Vector3(center_x,1.95,poster.get_center().z+sign_z*8.0)
    mount.look_at(car.to_global(look),car.global_basis.y.normalized())
    var housing := Node3D.new()
    housing.name="SaloonCeilingDomeCamera"
    housing.position=mount.position+Vector3(0,0.10,0)
    car.add_child(housing)
    var white := StandardMaterial3D.new()
    white.albedo_color=Color("#d1d5cf")
    white.roughness=0.5
    var foot := CylinderMesh.new()
    foot.top_radius=0.105; foot.bottom_radius=0.105
    foot.height=0.025; foot.radial_segments=16; foot.material=white
    _mesh(housing,foot,Vector3(0,0.032,0))
    var dome := SphereMesh.new()
    dome.radius=0.085; dome.height=0.105
    dome.radial_segments=16; dome.rings=8; dome.material=black
    _mesh(housing,dome,Vector3(0,-0.022,0))
    var lens := SphereMesh.new()
    lens.radius=0.025; lens.height=0.05
    lens.radial_segments=12; lens.rings=6
    var glass := StandardMaterial3D.new()
    glass.albedo_color=Color("#1c3941"); glass.metallic=0.45; glass.roughness=0.18
    lens.material=glass
    var lens_node := _mesh(housing,lens,Vector3(0,-0.04,sign_z*0.064))
    _cars[car]={"mount":mount,"housing":housing,"lens":lens_node,"face":faces[0],"faces":faces}

func _mesh(parent: Node3D,mesh: Mesh,pos: Vector3) -> MeshInstance3D:
    var instance := MeshInstance3D.new()
    instance.mesh=mesh
    instance.position=pos
    instance.layers=17
    parent.add_child(instance)
    return instance

func _process(delta: float) -> void:
    if not is_instance_valid(_game) or not is_instance_valid(_view): return
    # Fourth original car is attached asynchronously by the existing scene.
    _install_cars()
    var viewer := get_viewport().get_camera_3d()
    if viewer==null or not _train.is_visible_in_tree(): return
    _update_camera_housing(viewer)
    _tick+=delta
    if _tick<.05: return
    var elapsed := _tick
    _tick=0.0
    var eye := viewer.global_position
    for entry in _cars.values():
        var face: MeshInstance3D = entry.face
        if eye.distance_squared_to(face.global_position)<10000.0:
            _scroll+=elapsed*43.0
            break
    if not _ticker_visible(viewer): return
    var information: Dictionary=_game.call("passenger_information")
    var message := "Наст. ст. "+str(information.get("next_station_be",""))
    if message != _message:
        _message=message
        _scroll=0.0
        var font := ThemeDB.fallback_font
        _span=maxf(512.0,font.get_string_size(_message,HORIZONTAL_ALIGNMENT_LEFT,-1,30).x+90.0)
        for label in _labels: label.text=_message
    var offset := fposmod(_scroll,_span)
    for i in range(_labels.size()): _labels[i].position.x=-offset+float(i)*_span
    Feeds.request(self,_view,"passenger_ticker",_ticker_visible.bind(viewer))



func _update_camera_housing(viewer: Camera3D) -> void:
    var selected: Node3D
    if str(_game.get("camera_mode"))=="salon":
        for entry in _cars.values():
            var mount: Node3D = entry.mount
            if viewer.global_position.distance_squared_to(mount.global_position)<0.16:
                selected=entry.housing
                break
    if selected==_hidden_housing: return
    if is_instance_valid(_hidden_housing): _hidden_housing.show()
    _hidden_housing=selected
    if is_instance_valid(_hidden_housing): _hidden_housing.hide()

func _ticker_visible(viewer: Camera3D) -> bool:
    if not is_instance_valid(viewer) or get_viewport().get_camera_3d()!=viewer: return false
    if not is_instance_valid(_train) or not _train.is_visible_in_tree(): return false
    var eye := viewer.global_position
    for entry in _cars.values():
        for surface in entry.faces:
            var offset: Vector3 = eye-surface.global_position
            # The QuadMesh material is one-sided, including when seen through
            # a carriage window. A back-facing display cannot show this feed.
            if (offset.length_squared()<10000.0 and offset.dot(surface.global_basis.z)>0.0
                    and Feeds.visible_surface(viewer,surface)): return true
    return false
