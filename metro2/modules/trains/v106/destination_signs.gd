extends Node
## Existing livery board only. Reads the cab reverser; never drives the train.
const Feeds = preload("res://integration/render_feed_budget.gd")
const LAYOUT := "res://modules/trains/v106/destination_signs.json"
var _game: Node3D
var _layout: Dictionary
var _boards: Array[Dictionary] = []
var _direction := 1
var _clock := 0.0
var _dirty: Dictionary = {}

func initialize(game: Node3D,train: Node3D) -> void:
    _game=game
    _layout=JSON.parse_string(FileAccess.get_file_as_string(LAYOUT))
    for id in _layout.head_cars:
        var car = train.get_node_or_null(str(id)) as Node3D
        if car==null:continue
        var fascia = car.find_child("fascia",true,false) as Node3D
        if fascia==null:continue
        _install(car,fascia.get_parent() as Node3D)
    _read_direction()
    _refresh()

func _install(car: Node3D,frame: Node3D) -> void:
    var record: Dictionary=_layout.original_board
    var center = Vector3(float(record.center[0]),float(record.center[1]),float(record.center[2]))
    var size = Vector3(float(record.size[0]),float(record.size[1]),float(record.size[2]))
    var tolerance = float(record.tolerance_m)
    var board: MeshInstance3D
    for node in frame.find_children("*","MeshInstance3D",true,false):
        var source = node as MeshInstance3D
        if source.mesh==null or not source.is_visible_in_tree():continue
        var box: AABB=frame.global_transform.affine_inverse()*source.global_transform*source.get_aabb()
        if box.get_center().distance_to(center)<tolerance and box.size.distance_to(size)<tolerance:
            board=source
            break
    if board==null:
        push_warning("V106 destination board not found on "+str(car.name))
        return
    var view = SubViewport.new()
    view.name=str(car.name)+"DestinationTexture"
    view.size=Vector2i(int(_layout.texture_size_px[0]),int(_layout.texture_size_px[1]))
    view.disable_3d=true
    view.render_target_update_mode=SubViewport.UPDATE_DISABLED
    add_child(view)
    var background = ColorRect.new()
    background.color=Color(str(_layout.background_srgb))
    background.size=Vector2(view.size)
    view.add_child(background)
    var text = Label.new()
    text.size=Vector2(view.size)
    text.horizontal_alignment=HORIZONTAL_ALIGNMENT_CENTER
    text.vertical_alignment=VERTICAL_ALIGNMENT_CENTER
    text.add_theme_font_size_override("font_size",74)
    text.add_theme_color_override("font_color",Color(str(_layout.text_srgb)))
    text.mouse_filter=Control.MOUSE_FILTER_IGNORE
    view.add_child(text)
    var paint = StandardMaterial3D.new()
    paint.resource_name="AmberDestinationDisplay"
    paint.shading_mode=BaseMaterial3D.SHADING_MODE_UNSHADED
    paint.albedo_texture=view.get_texture()
    paint.emission_enabled=true
    paint.emission=Color.WHITE
    paint.emission_texture=view.get_texture()
    paint.emission_energy_multiplier=1.0
    paint.cull_mode=BaseMaterial3D.CULL_DISABLED
    paint.texture_filter=BaseMaterial3D.TEXTURE_FILTER_LINEAR
    paint.texture_repeat=false
    # PlaneGeometry faces inward in the source GLB. Author explicit exterior
    # UVs instead of showing the lettering mirrored on its back face.
    var replacement = ArrayMesh.new()
    var to_frame = frame.global_transform.affine_inverse()*board.global_transform
    for surface in range(board.mesh.get_surface_count()):
        var arrays: Array=board.mesh.surface_get_arrays(surface).duplicate(true)
        var vertices: PackedVector3Array=arrays[Mesh.ARRAY_VERTEX]
        var uv = PackedVector2Array()
        for vertex in vertices:
            var point: Vector3=to_frame*vertex
            uv.append(Vector2(0.5-(point.x-center.x)/size.x,0.5-(point.y-center.y)/size.y))
        arrays[Mesh.ARRAY_TEX_UV]=uv
        replacement.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays)
        replacement.surface_set_material(replacement.get_surface_count()-1,paint)
    board.mesh=replacement
    board.material_override=paint
    board.layers|=17
    board.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
    board.set_meta("portable_destination_layout",LAYOUT)
    _boards.append({"label":text,"viewport":view,"surface":board,"rear":str(car.name)=="OriginalV106Car04"})

func _read_direction() -> void:
    if not is_instance_valid(_game):return
    var cab = _game.get("cab_runtime") as Node
    if is_instance_valid(cab):
        var selected = int(cab.get("direction"))
        if selected!=0:set_route_direction(selected)

func set_route_direction(direction: int) -> void:
    if direction==0:return
    var selected = 1 if direction>0 else -1
    if selected==_direction:return
    _direction=selected
    _refresh()

func _refresh() -> void:
    for board in _boards:
        var towards_malinovka = _direction>0
        if bool(board.rear):towards_malinovka=not towards_malinovka
        var terminal = str(_layout.positive_cab_direction if towards_malinovka else _layout.negative_cab_direction)
        (board.label as Label).text=str(_layout.terminals[terminal])
        _dirty[board.viewport]=board.get("surface")
    _submit_visible()

func _submit_visible() -> void:
    if _dirty.is_empty(): return
    var viewer := get_viewport().get_camera_3d()
    if viewer==null: return
    for view in _dirty.keys():
        var surface := _dirty[view] as MeshInstance3D
        if is_instance_valid(surface) and not Feeds.visible_surface(viewer,surface): continue
        # A pause or a camera change can cancel a queued update. Retain the
        # texture's dirty state until the render budget accepts the request.
        Feeds.request(self,view,"destination_sign",_board_visible.bind(viewer,surface),_board_draw_granted.bind(view))

func _board_draw_granted(view: SubViewport) -> void:
    _dirty.erase(view)

func _board_visible(viewer: Camera3D, surface: MeshInstance3D) -> bool:
    if not is_instance_valid(viewer) or get_viewport().get_camera_3d()!=viewer: return false
    return not is_instance_valid(surface) or Feeds.visible_surface(viewer,surface)

func _process(delta: float) -> void:
    _clock+=delta
    if _clock<0.1:return
    _clock=0.0
    _read_direction()
    _submit_visible()
