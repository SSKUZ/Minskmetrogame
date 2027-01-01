extends Node3D
signal master_interaction_changed(held: bool)
signal audio_control_used(id: String, phase: String)
## Runtime bindings for the confirmed cab-r2.1 source entry; complete fresh Three.js export.
## Control IDs, positions and handle animation follow js/cab/CabControls.js.
const Feeds = preload("res://integration/render_feed_budget.gd")
const CAB_SCENE = preload("res://assets/cab_r21/cab_r21.glb")
const CAB_MATERIAL = preload("res://scripts/cab_r36_material.gdshader")
const POSITION := Vector3(0,0.8975,-10.15)
const EYE := Vector3(0.0,1.82,2.235)
const MIRROR_USEFUL_RANGE_M := 96.0
const CONTROL_IDS := ["cabLight","headlights","sandLeft","sandRight","wiperLeft","wiperRight","lampTest","reset","ars","open","close","doorBlock","mode","reserve","master","brake1","brake2","ept","release","service","emergency","horn","brake","volume","info","radioTalk","radioReset","radioCall","radioLine","radioClear","radioPgs","radioDsp","radioReserve","carriage","platform","forward","mirrorLeft","mirrorRight","heatLeft","heatRight"]
const CONTROL_TITLES := {"cabLight": "Освещение кабины", "headlights": "Фары", "sandLeft": "Песок слева", "sandRight": "Песок справа", "wiperLeft": "Левый дворник", "wiperRight": "Правый дворник", "lampTest": "Проверка ламп", "reset": "Сброс", "ars": "Контроль скорости АРС", "open": "Открыть выбранную сторону", "close": "Закрыть двери", "doorBlock": "Блокировка открывания дверей", "mode": "Поддержание скорости", "reserve": "Резервная тяга", "master": "Контроллер: нейтраль", "brake1": "Тормозной кран 1", "brake2": "Тормозной кран 2", "ept": "Электропневматический тормоз", "release": "Отпуск тормоза", "service": "Служебный тормоз", "emergency": "Экстренный тормоз", "horn": "Звуковой сигнал", "brake": "Тормозной кран", "volume": "Громкость", "info": "Информатор INFO", "radioTalk": "Радио: передача", "radioReset": "Радио: сброс", "radioCall": "Радио: вызов", "radioLine": "Радио: линейный канал", "radioClear": "Радио: отбой", "radioPgs": "Радио: ПГС", "radioDsp": "Радио: ДСП", "radioReserve": "Радио: резервный канал", "carriage": "Камера: салон", "platform": "Камера: платформа", "forward": "Камера: путь", "mirrorLeft": "Левое зеркало", "mirrorRight": "Правое зеркало", "heatLeft": "Обогрев левого стекла", "heatRight": "Обогрев правого стекла"}
const ROTARIES := ["cabLight","headlights","wiperLeft","wiperRight","mode","reserve","brake1","brake2","ept","volume","mirrorLeft","mirrorRight","heatLeft","heatRight"]
const PICK_MASK := 1 << 12
var game: Node3D
var doors: Node
var model: Node3D
var controls: Dictionary = {}
var moving: Dictionary = {}
var bases: Dictionary = {}
var switches := {"cabLight":true,"headlights":true,"wiperLeft":false,"wiperRight":false,"ars":false,"doorBlock":false,"mode":false,"reserve":false,"ept":true,"mirrorLeft":true,"mirrorRight":true,"heatLeft":false,"heatRight":false}
var controller_notch := 0
var controller_value := 0.0
var _lever_axis := Vector2.UP
var _lever_forward_pixels := 100.0
var _lever_brake_pixels := 65.0
var brake_demand := 0.0
var applied_brake := 0.0
var direction := 1
var door_side := -1
var lamp_test := false
var emergency := false
var horn_active := false
var radio_tx := false
var sand_left := false
var sand_right := false
var target_speed := 8.33
var traction_actual := 0.0
var voltage_kv := 0.75
var current_ka := 0.0
var line_pressure := 5.0
var cylinder_pressure := 0.0
var window_temperature := Vector2(8,8)
var volume := 0.6
var radio_channel := "ЛИНИЯ"
var radio_call := false
var ready_for_play := false
var cleanup_ready := false
var notice := "Пульт готов · W/S: контроллер · Пробел: тормоз"
var clock := 0.0
var _active := ""
var _pointer := -2
var _drag_origin := Vector2.ZERO
var _dragged := false
var _lever_start := 0.0
var _source_recipe: Dictionary = {}
var _source_enabled: Dictionary = {}
var _cab_materials: Array[ShaderMaterial] = []
var _material_light_state := -1.0
var _cab_light: SpotLight3D
var _cab_fill: OmniLight3D
var _cab_light_button: Button
var _horn: AudioStreamPlayer
var _radio: AudioStreamPlayer
var _radio_readout: Label3D
var _readout: Label3D
var _speed_segments: Array[MeshInstance3D] = []
var _pilot_materials: Array[BaseMaterial3D] = []
var _pilot_colors: Array[Color] = []
var _gauge_needles: Array[Node3D] = []
var _mirrors: Array[Dictionary] = []
var _monitor: Dictionary = {}
var _monitor_mode := "carriage"
var _video_clock := 0.0
var driver_mirror_view: Callable
var _lamp_materials: Array[BaseMaterial3D] = []
var _instrument_model: Node3D
var _speed_on_display:=-1
var _pilot_pattern:=-1

const SPEED_BITS := [0x3f,0x06,0x5b,0x4f,0x66,0x6d,0x7d,0x07,0x7f,0x6f]
var _visual_model: Node3D
var _wipers: Array[Node3D] = []
var _rotary_bases: Dictionary = {}
var _headlight_owner: Node3D
var _headlights_applied:=-1
var _headlights: Array[Node] = []
var _applied_volume := NAN
var _radio_display_channel := ""
var _radio_display_mode := -1
var _speed_materials: Array[BaseMaterial3D] = []

func initialize(owner_game: Node3D, lead: Node3D, door_system: Node) -> void:
    game = owner_game
    doors = door_system
    position = POSITION
    active_head = lead
    active_trip_direction = 1
    _hide_old_interior(lead)
    preload("res://scripts/cab_view_cleanup_v37.gd").apply(lead)
    model = CAB_SCENE.instantiate() as Node3D
    model.name = "OriginalCab81_717_R21"
    add_child(model)
    _fit_cab_to_v106()
    _source_recipe = JSON.parse_string(FileAccess.get_file_as_string("res://assets/cab_r21/cab_r21.json"))
    for entry in _source_recipe.controls:
        _source_enabled[entry.id] = entry.enabled
    # These switches drive the existing per-window temperature and power model.
    for id in ["heatLeft","heatRight"]: _source_enabled[id] = true
    var console := model.find_child("CabConsole",true,false) as Node3D
    console.position.z -= 0.22
    model.find_child("CabCCTV",true,false).hide()
    _layout_driver_console()
    for root in model.get_children():
        if root is Node3D and absf(absf(root.position.x)-1.268) < 0.01:
            root.hide()
    for mesh in model.find_children("*","MeshInstance3D",true,false):
        (mesh as MeshInstance3D).layers = 2
    for id in CONTROL_IDS:
        var node := model.find_child("Moving_master" if id == "master" else "Control_"+id,true,false) as Node3D
        var handle := model.find_child("Moving_"+id,true,false) as Node3D
        if node == null or handle == null:
            push_error("Original cab control missing: "+id)
            continue
        controls[id] = node
        moving[id] = handle
        bases[id] = handle.transform
        if node.is_visible_in_tree(): _add_pick_volume(node,id)
    _bind_instruments()
    _install_audio()
    _install_video(lead)
    _cab_light = model.find_child("OriginalCabCeilingSpot",true,false) as SpotLight3D
    _cab_fill = model.find_child("OriginalCabFill",true,false) as OmniLight3D
    _cab_light.light_energy = 2.4
    _cab_light.light_color = Color(1.0,0.97,0.93)
    _cab_light.spot_range = 5.4
    _cab_light.spot_angle = 57.6
    _cab_light.spot_angle_attenuation = 1.2
    _cab_light.shadow_enabled = true
    _cab_light.light_cull_mask = 2
    _cab_light.layers = _cab_light.light_cull_mask
    _cab_light.look_at(model.to_global(Vector3(0.18,0.98,1.25)),Vector3.UP)
    _cab_fill.light_energy = 0.45
    _cab_fill.light_color = Color(0.96,0.98,1.0)
    _cab_fill.omni_range = 3.8
    _cab_fill.light_cull_mask = 2
    _cab_fill.layers = _cab_fill.light_cull_mask
    _install_original_materials()
    # Both local lamps affect only cabin layer 2, never tunnel layer 1 or glass.
    for child in lead.find_children("*","MeshInstance3D",true,false):
        var instance := child as MeshInstance3D
        if not model.is_ancestor_of(instance):
            var box := lead.global_transform.affine_inverse()*instance.global_transform*instance.get_aabb()
            if box.end.z < -6.4:
                instance.layers |= 2
    _restore_neutral_glazing(lead)
    _apply_cab_light()
    for lamp in lead.find_children("headlamp-*","Node3D",true,false):
        for child in lamp.find_children("*","MeshInstance3D",true,false):
            var instance := child as MeshInstance3D
            for surface in range(instance.mesh.get_surface_count()):
                var material := instance.get_active_material(surface) as BaseMaterial3D
                if material != null and material.emission_enabled and not _lamp_materials.has(material):
                    _lamp_materials.append(material)
    var banner := lead.find_child("goodmix-duo-cab-bulkhead-banner",true,false) as Node3D
    cleanup_ready = banner != null and banner.is_visible_in_tree() and _mirrors.size() == 4 and not model.find_child("LiveRearMonitor",true,false).is_visible_in_tree()
    ready_for_play = controls.size() == CONTROL_IDS.size()
    print("CAB_V39_R2_READY version=cab-r2.1 controls=",controls.size())

func _layout_driver_console() -> void:
    var left := model.find_child("Control_mirrorLeft",true,false) as Node3D
    var radio := model.find_child("RadioConsole",true,false) as Node3D
    var upper := model.find_child("InstrumentBinnacle",true,false) as Node3D
    var deck := model.find_child("SlopingControlDeck",true,false) as Node3D
    if left == null or radio == null or upper == null or deck == null:
        push_error("Driver console layout attachment missing")
        return
    var auxiliary := left.get_parent().get_parent() as Node3D
    # Both complete plates go into the unused lower area of the white wiper
    # panel, as marked: mirrors above, heaters below. Labels and picks follow.
    auxiliary.reparent(deck,false)
    auxiliary.transform = Transform3D(Basis.from_scale(Vector3.ONE*0.76),Vector3(-0.50,0.040,0.030))
    auxiliary.show()
    # Continue the white deck's slope towards the windscreen. The lower edge
    # of the instrument face meets the deck instead of forming an upright wall.
    upper.position.y = 1.14
    upper.position.z += 0.04
    upper.rotation.x = deck.rotation.x
    # Extend only the original grey housing to form a left telephone bay.
    # Speed display, gauges and their individual faces retain their dimensions.
    for child in upper.get_children():
        if child is MeshInstance3D:
            var housing := child as MeshInstance3D
            var bounds := housing.get_aabb()
            if bounds.size.x > 1.70 and bounds.size.y > 0.37:
                housing.scale.x *= (bounds.size.x+0.32)/bounds.size.x
                housing.position.x -= 0.16
    # The handset, speaker, keys and labels form one flush assembly with the
    # instrument face; its cable now runs inside the shared housing.
    radio.reparent(upper,false)
    radio.position = Vector3(-1.015,0.0,0.020)
    radio.rotation = Vector3.ZERO
    radio.scale = Vector3.ONE*0.56
    for child in radio.get_children():
        if child is MeshInstance3D:
            var cable := child as MeshInstance3D
            if (cable.transform*cable.get_aabb()).position.y < -0.30: cable.hide()

func _fit_cab_to_v106() -> void:
    var shell := model.find_child("CabInteriorShell",true,false) as Node3D
    if shell == null: return
    # Reuse the V106 shell, glass and advertised rear partition. Keep the
    # original console plus its seat and floor; hide only duplicate lining.
    for child in shell.get_children():
        if not child is Node3D: continue
        var item := child as Node3D
        if item.position.z > 2.35 and item.position.z < 2.9 and item.position.y < 1.0 and absf(item.position.x) < 0.01:
            item.position += Vector3(-0.55,0,-0.40)
            continue
        if item is MeshInstance3D:
            var a := item.transform*(item as MeshInstance3D).get_aabb()
            if a.end.y < 0.08 and a.size.x > 2.4:
                item.position.y += 0.020
                item.position.z = 1.37
                item.scale.z *= 0.64
                continue
        # The exported floor-rib group has identity position and many children.
        var ribs := false
        for descendant in item.find_children("*","MeshInstance3D",true,false):
            var a: AABB = model.global_transform.affine_inverse()*descendant.global_transform*(descendant as MeshInstance3D).get_aabb()
            if a.end.y < 0.08 and a.size.x > 2.4:
                ribs = true
                if a.get_center().z > 2.40: descendant.hide()
                else: descendant.position.y += 0.020
        if not ribs: item.hide()

func _decode_image(encoded: String) -> Image:
    var image := Image.new()
    var error := image.load_png_from_buffer(Marshalls.base64_to_raw(encoded))
    if error != OK: push_error("Original cab texture decoding failed")
    return image

func _channel(index: int) -> Vector4:
    var channels := [Vector4(1,0,0,0),Vector4(0,1,0,0),Vector4(0,0,1,0),Vector4(0,0,0,1),Vector4(0.333333,0.333333,0.333333,0)]
    return channels[clampi(index,0,4)]

func _install_original_materials() -> void:
    var cube := Cubemap.new()
    var faces: Array[Image] = []
    for encoded in _source_recipe.environment_faces:
        var image := _decode_image(encoded)
        image.generate_mipmaps()
        faces.append(image)
    cube.create_from_images(faces)
    var bumps: Dictionary = {}
    for id in _source_recipe.bumps:
        var image := _decode_image(_source_recipe.bumps[id])
        image.generate_mipmaps()
        bumps[id] = ImageTexture.create_from_image(image)
    var shared: Dictionary = {}
    for child in model.find_children("*","MeshInstance3D",true,false):
        var mesh := child as MeshInstance3D
        for surface in range(mesh.mesh.get_surface_count()):
            var original := mesh.get_active_material(surface) as BaseMaterial3D
            if original == null or not _source_recipe.materials.has(original.resource_name): continue
            if not shared.has(original):
                var recipe: Dictionary = _source_recipe.materials[original.resource_name]
                var material := ShaderMaterial.new()
                material.shader = CAB_MATERIAL
                material.set_shader_parameter("base_color",original.albedo_color)
                material.set_shader_parameter("neutral_finish",0.85 if original.resource_name in ["cab_panel","cab_ivory"] else 0.0)
                material.set_shader_parameter("original_roughness",original.roughness)
                material.set_shader_parameter("original_metallic",original.metallic)
                material.set_shader_parameter("original_specular",original.metallic_specular)
                material.set_shader_parameter("original_clearcoat",original.clearcoat if original.clearcoat_enabled else 0.0)
                material.set_shader_parameter("original_clearcoat_roughness",original.clearcoat_roughness)
                material.set_shader_parameter("has_color_map",original.albedo_texture != null)
                material.set_shader_parameter("color_map",original.albedo_texture)
                material.set_shader_parameter("has_roughness_map",original.roughness_texture != null)
                material.set_shader_parameter("roughness_map",original.roughness_texture)
                material.set_shader_parameter("roughness_channel",_channel(original.roughness_texture_channel))
                material.set_shader_parameter("has_metallic_map",original.metallic_texture != null)
                material.set_shader_parameter("metallic_map",original.metallic_texture)
                material.set_shader_parameter("metallic_channel",_channel(original.metallic_texture_channel))
                material.set_shader_parameter("cab_environment",cube)
                material.set_shader_parameter("env_intensity",recipe.env_intensity)
                if recipe.has("bump"):
                    material.set_shader_parameter("has_height_map",true)
                    material.set_shader_parameter("height_map",bumps[recipe.bump])
                    material.set_shader_parameter("bump_scale",recipe.bump_scale)
                shared[original] = material
                _cab_materials.append(material)
            mesh.set_surface_override_material(surface,shared[original])
    print("CAB_R21_SURFACES restored=",_cab_materials.size()," original_environment_faces=",faces.size())

func _restore_neutral_glazing(lead: Node3D) -> void:
    var neutral: Dictionary = {}
    for child in lead.find_children("*","MeshInstance3D",true,false):
        var mesh := child as MeshInstance3D
        var in_original := model.is_ancestor_of(mesh)
        var bounds := lead.global_transform.affine_inverse()*mesh.global_transform*mesh.get_aabb()
        if not in_original and (bounds.get_center().z > -6.4 or bounds.get_center().y < 2.0): continue
        for surface in range(mesh.mesh.get_surface_count()):
            var source := mesh.get_active_material(surface) as BaseMaterial3D
            if source == null or source.transparency != BaseMaterial3D.TRANSPARENCY_ALPHA: continue
            # Original lettering/decals have textures and must remain untouched.
            if source.albedo_texture != null or source.albedo_color.a > 0.5: continue
            if not neutral.has(source):
                var glass := source.duplicate() as BaseMaterial3D
                # Remove the fixed bright unlit/reflection veil. The same neutral
                # transmission applies from every camera, with no exposure change.
                glass.albedo_color = Color(0,0,0,0.018)
                glass.emission_enabled = false
                glass.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
                glass.metallic = 0.0
                glass.metallic_specular = 0.0
                glass.refraction_enabled = false
                neutral[source] = glass
            mesh.set_surface_override_material(surface,neutral[source])
            mesh.layers = 4

func _apply_cab_light() -> void:
    var enabled: bool = switches.cabLight
    if is_instance_valid(_cab_light) and _cab_light.visible!=enabled: _cab_light.visible=enabled
    if is_instance_valid(_cab_fill) and _cab_fill.visible!=enabled: _cab_fill.visible=enabled
    var state := 1.0 if enabled else 0.0
    if state != _material_light_state:
        _material_light_state = state
        for material in _cab_materials:
            material.set_shader_parameter("cab_light_on",state)
    if is_instance_valid(_cab_light_button):
        var label := "СВЕТ КАБИНЫ: "+("ВКЛ." if enabled else "ВЫКЛ.")
        if _cab_light_button.text!=label: _cab_light_button.text=label
        if _cab_light_button.button_pressed!=enabled: _cab_light_button.set_pressed_no_signal(enabled)

func _hide_old_interior(lead: Node3D) -> void:
    for child in lead.find_children("*","MeshInstance3D",true,false):
        var mesh := child as MeshInstance3D
        var bounds := lead.global_transform.affine_inverse()*mesh.global_transform*mesh.get_aabb()
        if mesh.has_meta("passenger_door_livery"): continue
        if str(mesh.name).begins_with("goodmix-duo-"):
            mesh.show()
            continue
        if bounds.position.z > -7.80 and bounds.end.z < -7.45 and bounds.size.x > 2.3 and bounds.size.y > 1.5:
            mesh.show() # Original rear partition, behind the driver's eye.
            continue
        var blue_shell := false
        for surface in range(mesh.mesh.get_surface_count()):
            var mat := mesh.get_active_material(surface) as BaseMaterial3D
            if mat != null and mat.albedo_color.b > mat.albedo_color.r*1.6 and mat.albedo_color.g > mat.albedo_color.r*1.3:
                blue_shell = true
        if blue_shell:
            mesh.show() # Keep V106's original blue shell/doors, never repaint them.
            continue
        if bounds.position.z > -9.6 and bounds.end.z < -6.4 and bounds.position.y > 0.87 and bounds.end.y < 3.7 and bounds.position.x > -1.39 and bounds.end.x < 1.39:
            if absf(bounds.get_center().x) > 1.25 and bounds.size.y > 0.5: continue
            mesh.hide()

var active_head: Node3D
var active_trip_direction: int = 1

func bind_trip_direction(travel_direction: int, control_transfer: bool = false) -> bool:
    # Engine +1 travels toward decreasing route Z (Malinovka), -1 toward Uruchye.
    # This is an assigned trip direction, never a velocity sign.
    if travel_direction not in [-1,1] or not ready_for_play: return false
    var consist: Node3D = game.get("train") as Node3D
    var car: Node3D = consist.get_node_or_null("OriginalV106Car01" if travel_direction==1 else "OriginalV106Car04") as Node3D
    if car == null: return false
    if active_head==car: return true
    if absf(float(game.get("speed")))>.05: return false
    if game.has_method("driver_has_control") and game.driver_has_control() and not control_transfer: return false
    var frame: Node3D = car
    if travel_direction==-1:
        # Same authored reversed/translated frame already used by _install_video.
        var housing: Node3D = car.find_child("mirror-right",true,false) as Node3D
        if housing==null or not housing.get_parent() is Node3D: return false
        frame = housing.get_parent() as Node3D
    var anchor: Node3D = frame.get_node_or_null("ActiveCabMount") as Node3D
    if anchor == null:
        anchor = Marker3D.new()
        anchor.name = "ActiveCabMount"
        anchor.position = POSITION
        anchor.set_meta("functional_point",{"kind":"cab_mount","car":str(car.name),"units":"metres","trip_direction":travel_direction})
        frame.add_child(anchor)
    cancel_interaction()
    reparent(anchor,false)
    transform = Transform3D.IDENTITY
    active_head = car
    active_trip_direction = travel_direction
    game.set_meta("active_cab",{"car":str(car.name),"direction":travel_direction,"mount":str(anchor.get_path())})
    return true

func eye_in_train() -> Vector3:
    return (game.get("train") as Node3D).to_local(to_global(EYE))

func _add_pick_volume(root: Node3D, id: String) -> void:
    var box := AABB()
    var found := false
    var meshes: Array[Node] = root.find_children("*","MeshInstance3D",true,false)
    if root is MeshInstance3D:
        meshes.append(root)
    for child in meshes:
        var mesh := child as MeshInstance3D
        var bounds := root.global_transform.affine_inverse()*mesh.global_transform*mesh.get_aabb()
        box = box.merge(bounds) if found else bounds
        found = true
    var body := StaticBody3D.new()
    body.collision_layer = PICK_MASK
    body.collision_mask = 0
    body.set_meta("cab_control",id)
    root.add_child(body)
    var collision := CollisionShape3D.new()
    var shape := BoxShape3D.new()
    shape.size = Vector3(maxf(box.size.x,0.065),maxf(box.size.y,0.065),maxf(box.size.z,0.055))
    collision.shape = shape
    collision.position = box.get_center()
    body.add_child(collision)

func _master_hit(point: Vector2, camera: Camera3D) -> bool:
    if not moving.has("master"): return false
    var handle := moving["master"] as Node3D
    if not handle.is_visible_in_tree(): return false
    var low := Vector2(INF,INF)
    var high := Vector2(-INF,-INF)
    var found := false
    for child in handle.find_children("*","MeshInstance3D",true,false):
        var mesh := child as MeshInstance3D
        if not mesh.is_visible_in_tree(): continue
        var box := mesh.get_aabb()
        for corner in range(8):
            var vertex := box.position+Vector3(box.size.x if (corner & 1) != 0 else 0.0,box.size.y if (corner & 2) != 0 else 0.0,box.size.z if (corner & 4) != 0 else 0.0)
            var world := mesh.to_global(vertex)
            if camera.is_position_behind(world): continue
            var pixel := camera.unproject_position(world)
            low = low.min(pixel)
            high = high.max(pixel)
            found = true
    return found and Rect2(low,high-low).grow(16.0).has_point(point)

func handle_input(event: InputEvent, camera: Camera3D) -> bool:
    if game.has_method("driver_has_control") and not game.call("driver_has_control"):
        return false
    if event is InputEventKey and event.pressed and not event.echo and event.physical_keycode in [KEY_C,KEY_V,KEY_HOME,KEY_END]:
        command({KEY_C:"carriage",KEY_V:"platform",KEY_HOME:"forward",KEY_END:"desk"}[event.physical_keycode])
        return true
    if str(game.get("camera_mode")) != "cabin":
        return false
    if event is InputEventKey and event.pressed and not event.echo:
        var keys := {KEY_W:"tractionUp",KEY_S:"tractionDown",KEY_N:"release",KEY_B:"service",KEY_SPACE:"emergency",KEY_O:"openRight" if event.shift_pressed else "openLeft",KEY_P:"close",KEY_F:"headlights",KEY_L:"cabLight",KEY_H:"horn",KEY_R:"reverse",KEY_I:"info",KEY_T:"lampTest",KEY_C:"carriage",KEY_V:"platform",KEY_HOME:"forward",KEY_END:"desk"}
        if keys.has(event.physical_keycode):
            command(keys[event.physical_keycode])
            return true
    if event is InputEventKey and not event.pressed and event.physical_keycode in [KEY_H,KEY_T]:
        command("horn" if event.physical_keycode == KEY_H else "lampTest",0.0,"release")
        return true
    var press := false
    var release := false
    var point := Vector2.ZERO
    var relative := Vector2.ZERO
    var pointer := -2
    if event is InputEventScreenTouch:
        press = event.pressed
        release = not event.pressed
        point = event.position
        pointer = event.index
    elif event is InputEventScreenDrag:
        point = event.position
        relative = event.relative
        pointer = event.index
    elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
        press = event.pressed
        release = not event.pressed
        point = event.position
        pointer = -1
    elif event is InputEventMouseMotion:
        point = event.position
        relative = event.relative
        pointer = -1
    else:
        return false
    if press:
        if not _active.is_empty(): return true
        if _screen_pointer_reserved(point): return false
        if _master_hit(point,camera):
            _active = "master"
        else:
            var start := camera.project_ray_origin(point)
            var ray := PhysicsRayQueryParameters3D.create(start,start+camera.project_ray_normal(point)*5.0,PICK_MASK)
            var hit := get_world_3d().direct_space_state.intersect_ray(ray)
            if hit.is_empty(): return false
            var body := hit["collider"] as Node
            _active = str(body.get_meta("cab_control",""))
        _pointer = pointer
        _drag_origin = point
        _dragged = false
        _lever_start = controller_value if _active == "master" else brake_demand
        if _active == "master":
            master_interaction_changed.emit(true)
            var handle := moving["master"] as Node3D
            var base: Transform3D = bases["master"]
            var parent := handle.get_parent() as Node3D
            var neutral := base.origin
            neutral.y = -0.079
            var forward := neutral+Vector3(0,0.249,0)
            var back := neutral-Vector3(0,0.079,0)
            var center := camera.unproject_position(parent.to_global(neutral))
            var front := camera.unproject_position(parent.to_global(forward))
            var rear := camera.unproject_position(parent.to_global(back))
            _lever_axis = (front-rear).normalized()
            _lever_forward_pixels = maxf(25.0,absf((front-center).dot(_lever_axis)))
            _lever_brake_pixels = maxf(18.0,absf((center-rear).dot(_lever_axis)))
        if _active not in ["master","brake","brake1","brake2"]:
            command(_active)
        return true
    if _active.is_empty() or pointer != _pointer:
        return false
    if release:
        # Preserve tap interaction for brake controls; master changes only by dragging.
        if not _dragged and _active in ["brake","brake1","brake2"]:
            command(_active,1.0)
        var was_master := _active == "master"
        command(_active,0.0,"release")
        _active = ""
        _pointer = -2
        if was_master: master_interaction_changed.emit(false)
        return true
    if relative != Vector2.ZERO and _active in ["master","brake","brake1","brake2"]:
        if _dragged or point.distance_to(_drag_origin) > 8.0:
            _dragged = true
            if _active == "master":
                var origin := _lever_start*(_lever_forward_pixels if _lever_start >= 0.0 else _lever_brake_pixels)
                var travel := origin+(point-_drag_origin).dot(_lever_axis)
                var value := travel/(_lever_forward_pixels if travel >= 0.0 else _lever_brake_pixels)
                command("master",clampf(value,-1.0,1.0))
            else:
                var travel := (_drag_origin.y-point.y)*0.008
                command(_active,clampf(_lever_start-travel,0.0,1.0))
    return true

func command(id: String, value: float = 0.0, phase: String = "press") -> void:
    var release := phase == "release"
    var binding: Node = game.get("info_binding")
    if game.has_method("driver_has_control") and not game.call("driver_has_control") and not (is_instance_valid(binding) and bool(binding.get("applying_auto_input"))):
        notice = "Для управления займите рабочее место машиниста"
        return
    if id == "info":
        if not release:
            notice = str(binding.call("press_info")) if is_instance_valid(binding) else "INFO: контроллер маршрута не подключён"
        return
    if id == "mode" and is_instance_valid(binding):
        if not release:
            notice = "Выбор автоматики: кнопка РЕЖИМ ПАССАЖИРА"
        return
    if is_instance_valid(binding) and bool(binding.get("passenger_mode")) and not bool(binding.get("applying_auto_input")):
        if id in ["master", "tractionUp", "tractionDown", "brake", "brake1", "brake2", "release", "service", "open", "openLeft", "openRight", "close", "reverse", "mode", "reserve"]:
            if not release:
                notice = "Управление поездом: режим пассажира"
            return
    if _source_enabled.has(id) and not bool(_source_enabled[id]):
        if not release: notice = CONTROL_TITLES[id]+" · система не моделируется"
        return
    match id:
        "master":
            if not release:
                controller_value = 0.0 if absf(value) < 0.035 else clampf(value,-1.0,1.0)
                controller_notch = clampi(roundi(controller_value*5.0),-5,5)
                brake_demand = maxf(0.0,-controller_value)
                if controller_value >= 0.0:
                    emergency = false
        "tractionUp":
            controller_notch = mini(5,controller_notch+1)
            if controller_notch >= 0:
                brake_demand = 0.0
                emergency = false
        "tractionDown":
            controller_notch = maxi(-5,controller_notch-1)
            brake_demand = maxf(0.0,-float(controller_notch)/5.0)
        "brake","brake1","brake2":
            if not release:
                brake_demand = clampf(value,0.0,1.0)
                controller_notch = 0
                emergency = false
        "release":
            if not release:
                controller_notch = 0
                brake_demand = 0.0
                emergency = false
        "service":
            if not release:
                controller_notch = 0
                brake_demand = 0.5
        "emergency":
            if not release:
                controller_notch = 0
                brake_demand = 1.0
                emergency = true
        "reverse":
            if not release:
                if float(game.get("speed")) <= 0.05 and controller_notch == 0:
                    direction = 0 if direction == 1 else -1 if direction == 0 else 1
                else:
                    notice = "Реверсор: сначала остановка и нейтраль контроллера"
        "open","openLeft","openRight":
            if not release:
                if id != "open": door_side = -1 if id == "openLeft" else 1
                if switches.doorBlock:
                    notice = "Открытие дверей заблокировано"
                elif not bool(doors.call("request_side",door_side,float(game.get("speed")))):
                    notice = "Двери: открытие разрешено только на остановке"
        "close":
            if not release: doors.call("request_close")
        "lampTest": lamp_test = not release
        "reset":
            if not release:
                lamp_test = false
                if float(game.get("speed")) <= 0.05: emergency = false
                notice = "Проверка приборов сброшена"
        "horn":
            horn_active = not release
            if horn_active: _horn.play()
            else: _horn.stop()
        "sandLeft": sand_left = not release
        "sandRight": sand_right = not release
        "volume":
            if not release: volume = 0.0 if volume >= 0.99 else minf(1.0,volume+0.25)
        "radioTalk":
            radio_tx = not release
            if not release:
                notice = "Игровая радиопередача · "+radio_channel
                if _radio.stream != null: _radio.play()
        "radioReset","radioClear":
            if not release:
                radio_tx = false
                radio_call = false
                notice = "Радиоканал сброшен"
        "radioCall":
            if not release:
                radio_call = not radio_call
                if _radio.stream != null: _radio.play()
        "radioLine","radioPgs","radioDsp","radioReserve":
            if not release:
                radio_channel = {"radioLine":"ЛИНИЯ","radioPgs":"ПГС","radioDsp":"ДСП","radioReserve":"РЕЗЕРВ"}[id]
                notice = "Выбран канал "+radio_channel
        "carriage":
            if not release:
                _monitor_mode = id
                game.call("_set_camera_mode","salon")
        "forward","desk":
            if not release:
                _monitor_mode = "forward"
                game.call("_set_camera_mode","cabin")
                game.set("orbit_pitch",0.49 if id == "desk" else 0.03)
                game.call("_update_camera")
        "platform":
            if not release:
                if not is_instance_valid(game.get("_station")):
                    notice = "Камера платформы: станция не подключена"
                else: _monitor_mode = id
        _:
            if switches.has(id) and not release:
                switches[id] = not switches[id]
                if id == "mode": target_speed = maxf(8.33,float(game.get("speed")))
                if id == "doorBlock" and switches.doorBlock: doors.call("request_close")
                if id in ["mirrorLeft","mirrorRight","heatLeft","heatRight"]:
                    notice = CONTROL_TITLES[id]+": "+("ВКЛ." if switches[id] else "ВЫКЛ.")
    if not release and id in ["tractionUp","tractionDown","brake","brake1","brake2","release","service","emergency"]:
        controller_value = -brake_demand if brake_demand > 0.0 else float(controller_notch)/5.0
    if not release and moving.has(id):
        moving[id].set_meta("pressed_until",clock+0.16)

    audio_control_used.emit(id,phase)

func physics_inputs(delta: float, speed: float, screen_throttle: bool, screen_brake: bool) -> Dictionary:
    var binding: Node = game.get("info_binding")
    if is_instance_valid(binding) and bool(binding.get("passenger_mode")):
        screen_throttle = false
        screen_brake = false
    var desired_brake := maxf(brake_demand,1.0 if screen_brake or emergency else 0.0)
    var unattended: bool=game.has_method("driver_has_control") and not game.call("driver_has_control") and not (is_instance_valid(binding) and bool(binding.get("passenger_mode")))
    if unattended: desired_brake=1.0
    if bool(switches.ars) and speed > 16.67:
        desired_brake = maxf(desired_brake,0.65)
        notice = "АРС: ограничение 60 км/ч"
    var desired_traction := maxf(maxf(controller_value,0.0),1.0 if screen_throttle else 0.0)
    if not is_instance_valid(binding) and bool(switches.mode) and not screen_throttle and not screen_brake and brake_demand == 0.0 and controller_notch > 0:
        desired_traction = clampf((target_speed-speed)*0.5,0.0,1.0)
        desired_brake = maxf(desired_brake,clampf((speed-target_speed)*0.3,0.0,0.5))
    if unattended: desired_traction=0.0
    if switches.reserve: desired_traction = minf(desired_traction,0.4)
    applied_brake = move_toward(applied_brake,desired_brake,delta*(5.0 if switches.ept or emergency or screen_brake else 1.5))
    if applied_brake > 0.01 or not bool(doors.call("can_move")) or direction == 0:
        desired_traction = 0.0
    traction_actual = desired_traction
    line_pressure = 5.0-applied_brake*3.5
    cylinder_pressure = applied_brake*3.5
    window_temperature.x = move_toward(window_temperature.x,32.0 if switches.heatLeft else 8.0,delta*0.45)
    window_temperature.y = move_toward(window_temperature.y,32.0 if switches.heatRight else 8.0,delta*0.45)
    voltage_kv = 0.75
    current_ka = desired_traction*0.65*(1.0-0.55*speed/22.0)+(0.002 if switches.cabLight else 0.0)+(0.004 if switches.heatLeft else 0.0)+(0.004 if switches.heatRight else 0.0)
    return {"traction":desired_traction,"brake":applied_brake,"direction":direction,"adhesion":1.1 if sand_left or sand_right else 1.0}

func _process(delta: float) -> void:
    if not ready_for_play or not is_instance_valid(model):
        return
    clock += delta
    if _visual_model!=model: _bind_visual_model()
    _animate_controls(1.0-exp(-minf(delta,0.1)*18.0))
    _update_wipers()
    _apply_cab_light()
    _update_headlights()
    if _applied_volume!=volume:
        _applied_volume=volume
        var gain := linear_to_db(maxf(volume,0.001))
        _horn.volume_db=gain
        _radio.volume_db=gain
    _update_instruments()
    _video_clock += delta
    if _video_clock > 0.2:
        _video_clock = 0.0
        _update_video()

func _bind_visual_model() -> void:
    _visual_model=model
    _headlights_applied=-1
    _wipers.assign([model.find_child("Wiper_Left",true,false),model.find_child("Wiper_Right",true,false)])
    _rotary_bases.clear()
    for id in ROTARIES:
        if bases.has(id):
            var base: Transform3D=bases[id]
            _rotary_bases[id]=base.basis.get_euler().z

func _animate_controls(smooth: float) -> void:
    var screen_throttle := bool(game.get("throttle"))
    var screen_brake := bool(game.get("brake"))
    for id in moving:
        var node := moving[id] as Node3D
        if not is_instance_valid(node): continue
        var base: Transform3D=bases[id]
        if _source_enabled.has(id) and not bool(_source_enabled[id]):
            if node.transform!=base: node.transform=base
            continue
        if id=="master":
            var lever := -maxf(brake_demand,1.0 if screen_brake else 0.0) if brake_demand>0.0 or screen_brake else maxf(controller_value,1.0 if screen_throttle else 0.0)
            var position := node.position
            position.y=lerpf(position.y,-0.079+lever*(0.249 if lever>0.0 else 0.079),smooth)
            if node.position!=position: node.position=position
        elif id=="brake":
            var rotation := node.rotation
            rotation.y=lerpf(rotation.y,-applied_brake*1.6,smooth)
            if node.rotation!=rotation: node.rotation=rotation
        elif _rotary_bases.has(id):
            var setting := float(switches.get(id,false))
            if id in ["brake1","brake2"]: setting=brake_demand
            if id=="volume": setting=volume
            var rotation := node.rotation
            rotation.z=lerpf(rotation.z,float(_rotary_bases[id])-(setting-0.5)*1.5,smooth)
            if node.rotation!=rotation: node.rotation=rotation
        else:
            var pressed := float(node.get_meta("pressed_until",0.0))>clock
            if id=="lampTest": pressed=lamp_test
            if id=="horn": pressed=horn_active
            if id=="radioTalk": pressed=radio_tx
            if id=="sandLeft": pressed=sand_left
            if id=="sandRight": pressed=sand_right
            var position := node.position
            position.z=lerpf(position.z,base.origin.z-(0.005 if pressed else 0.0),smooth)
            if node.position!=position: node.position=position

func _update_wipers() -> void:
    var left: bool=switches.wiperLeft
    var right: bool=switches.wiperRight
    var sweep := sin(clock*2.6)*0.45+0.45 if left or right else 0.0
    for i in _wipers.size():
        var node: Node3D=_wipers[i]
        if not is_instance_valid(node): continue
        var rotation := node.rotation
        rotation.z=(sweep if left else 0.0) if i==0 else (-sweep if right else 0.0)
        if node.rotation!=rotation: node.rotation=rotation

func _update_headlights() -> void:
    var consist := game.get("train") as Node3D
    if not is_instance_valid(consist): return
    if _headlight_owner!=consist:
        _headlight_owner=consist
        _headlights=consist.find_children("TrainHeadlight*","SpotLight3D",true,false)
        _headlights_applied=-1
    var enabled: bool=switches.headlights
    if _headlights_applied==int(enabled): return
    _headlights_applied=int(enabled)
    for lamp in _headlights:
        if not is_instance_valid(lamp):
            _headlight_owner=null
            continue
        if lamp.visible!=enabled: lamp.visible=enabled
    var energy := 1.5 if enabled else 0.0
    var color := Color(0.65,0.60,0.49) if enabled else Color(0.075,0.07,0.06)
    for material in _lamp_materials:
        if material.emission_energy_multiplier!=energy: material.emission_energy_multiplier=energy
        if material.albedo_color!=color: material.albedo_color=color

func _bind_instruments() -> void:
    var speed_group := model.find_child("SpeedDisplay",true,false) as Node3D
    for child in speed_group.get_children():
        if child is MeshInstance3D and child.get_aabb().size.x > 0.04 and child.get_aabb().size.x < 0.055 and child.get_aabb().size.y < 0.012:
            var segment := child as MeshInstance3D
            var original := segment.get_active_material(0) as BaseMaterial3D
            segment.material_override = original.duplicate() as BaseMaterial3D
            _speed_segments.append(segment)
    var upper := model.find_child("InstrumentBinnacle",true,false) as Node3D
    for child in upper.find_children("*","MeshInstance3D",true,false):
        var mesh := child as MeshInstance3D
        var size := mesh.get_aabb().size
        if size.x > 0.029 and size.x < 0.032 and size.y > 0.029 and size.y < 0.032 and size.z < 0.015:
            var material := (mesh.get_active_material(0) as BaseMaterial3D).duplicate() as BaseMaterial3D
            _pilot_colors.append(material.albedo_color)
            _pilot_materials.append(material)
            mesh.material_override = material
    for id in ["Gauge_кВ_Needle","Gauge_кА_Needle"]:
        var needle := model.find_child(id,true,false) as Node3D
        if needle != null: _gauge_needles.append(needle)
    var radio := model.find_child("RadioConsole",true,false) as Node3D
    _radio_readout = Label3D.new()
    _radio_readout.position = Vector3(0.02,-0.25,0.075)
    _radio_readout.pixel_size = 0.00045
    _radio_readout.font_size = 20
    _radio_readout.modulate = Color(0.6,0.9,0.5)
    _radio_readout.layers = 2
    radio.add_child(_radio_readout)
    if _speed_segments.size() != 14 or _pilot_materials.size() != 10 or _gauge_needles.size() != 2:
        push_error("Cab instrument attachment mismatch: segments=%d lamps=%d needles=%d" % [_speed_segments.size(),_pilot_materials.size(),_gauge_needles.size()])
    _readout = Label3D.new()
    _readout.font_size = 28
    _readout.pixel_size = 0.0007
    _readout.position = Vector3(0.3,1.11,1.05)
    _readout.rotation.x = -0.1
    _readout.modulate = Color(0.7,1.0,0.55)
    _readout.layers = 2
    model.add_child(_readout)

func _update_instruments() -> void:
    if _instrument_model!=model:
        # The existing leading-cab presenter swaps the instruments with the model.
        _instrument_model=model
        _speed_on_display=-1
        _pilot_pattern=-1
        _radio_display_mode=-1
        _speed_materials.clear()
        for segment in _speed_segments:
            _speed_materials.append(segment.material_override as BaseMaterial3D)
        for needle in _gauge_needles:
            needle.rotation.z=-PI*.75
        _radio_readout.hide()
        _readout.hide()
    var number: int=88 if lamp_test else clampi(roundi(float(game.get("speed"))*3.6),0,99)
    if _speed_on_display!=number:
        _speed_on_display=number
        var tens: int=int(float(number)*.1)
        var units: int=number%10
        for index in _speed_materials.size():
            var digit: int=tens if index<7 else units
            var on: bool=(int(SPEED_BITS[digit]) & (1 << (index%7)))!=0
            var material: BaseMaterial3D=_speed_materials[index]
            material.albedo_color=Color(.65,.88,.13) if on else Color(.018,.027,.012)
            material.emission_enabled=on
            material.emission=Color(.4,.65,.08)
    var openness: float=doors.get("openness")
    var pattern := 0
    if lamp_test:
        pattern=(1<<_pilot_materials.size())-1
    else:
        pattern=int(traction_actual>0.0)
        pattern|=int(applied_brake>.01)<<2
        pattern|=int(traction_actual==0.0 and applied_brake<.01)<<4
        pattern|=int(bool(doors.get("target_open")))<<6
        pattern|=int(openness>.001 and openness<.999)<<7
        pattern|=int(bool(doors.call("can_move")))<<8
    if pattern!=_pilot_pattern:
        var changes: int=-1 if _pilot_pattern<0 else pattern^_pilot_pattern
        _pilot_pattern=pattern
        for index in _pilot_materials.size():
            var mask := 1<<index
            if (changes & mask)==0: continue
            var on: bool=(pattern & mask)!=0
            _pilot_materials[index].albedo_color=_pilot_colors[index] if on else Color(.035,.04,.035)
            _pilot_materials[index].emission_enabled=true
            _pilot_materials[index].emission=_pilot_colors[index]
            _pilot_materials[index].emission_energy_multiplier=.9 if on else .02
    var radio_mode := 2 if radio_tx else 1 if radio_call else 0
    if radio_channel!=_radio_display_channel or radio_mode!=_radio_display_mode:
        _radio_display_channel=radio_channel
        _radio_display_mode=radio_mode
        _radio_readout.text=radio_channel+" · "+["ПРИЁМ","ВЫЗОВ","ПЕРЕДАЧА"][radio_mode]

func _install_audio() -> void:
    _horn = AudioStreamPlayer.new()
    _radio = AudioStreamPlayer.new()
    add_child(_horn)
    add_child(_radio)
    _horn.stream = _tone(330.0,0.45,true)
    # Radio controls cannot replay a station announcement from another route.

func _tone(frequency: float, seconds: float, loop: bool) -> AudioStreamWAV:
    var stream := AudioStreamWAV.new()
    stream.format = AudioStreamWAV.FORMAT_16_BITS
    stream.mix_rate = 22050
    var samples := int(seconds*22050.0)
    var bytes := PackedByteArray()
    bytes.resize(samples*2)
    for i in range(samples):
        var t := float(i)/22050.0
        var envelope := minf(1.0,float(mini(i,samples-1-i))/220.0)
        bytes.encode_s16(i*2,int((sin(t*frequency*TAU)+sin(t*440.0*TAU))*2300.0*envelope))
    stream.data = bytes
    if loop:
        stream.loop_mode = AudioStreamWAV.LOOP_FORWARD
        stream.loop_end = samples
    return stream

func _make_video() -> Dictionary:
    var viewport := SubViewport.new()
    viewport.size = Vector2i(256,512)
    viewport.world_3d = get_world_3d()
    viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
    viewport.transparent_bg = false
    add_child(viewport)
    var camera := Camera3D.new()
    camera.cull_mask = 1 | Feeds.STATION_LIGHT_LAYER
    camera.fov = 48.0
    camera.far = 120.0
    camera.near = 0.08
    viewport.add_child(camera)
    camera.current = true
    var material := StandardMaterial3D.new()
    material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
    material.albedo_texture = viewport.get_texture()
    material.uv1_scale = Vector3(-1,1,1)
    material.uv1_offset = Vector3(1,0,0)
    return {"viewport":viewport,"camera":camera,"material":material}

func _install_video(lead: Node3D) -> void:
    _install_car_mirrors(lead,false)
    # The original fourth GLB has a reversed, translated cab frame. Work in
    # its authored local coordinates instead of applying head-car coordinates.
    var rear := (game.get("train") as Node3D).get_node("OriginalV106Car04") as Node3D
    var housing := rear.find_child("mirror-right",true,false) as MeshInstance3D
    if housing != null:
        var rear_frame := housing.get_parent() as Node3D
        preload("res://scripts/cab_view_cleanup_v37.gd").apply(rear_frame)
        _install_car_mirrors(rear_frame,true)

func _install_car_mirrors(frame: Node3D,rear: bool) -> void:
    var cleanup = preload("res://scripts/cab_view_cleanup_v37.gd")
    var originals: Dictionary = cleanup.mirror_parts(frame)
    for child in frame.find_children("mirror-*","MeshInstance3D",true,false):
        var housing := child as MeshInstance3D
        if model.is_ancestor_of(housing): continue
        var center := frame.to_local(housing.to_global(housing.get_aabb().get_center()))
        var side := signf(center.x)
        var yellow := housing.get_active_material(0)
        var pivot := Node3D.new()
        pivot.name = "CompleteOriginalMirrorLeft" if side < 0.0 else "CompleteOriginalMirrorRight"
        frame.add_child(pivot)
        pivot.position = center
        housing.reparent(pivot,true)
        var video := _make_video()
        video["side"] = side
        video["pivot"] = pivot
        video["frame"] = frame
        video["rear"] = rear
        for part in originals[side]:
            # Retain the original reflective pane; replace the old straight
            # support with the photographed forward-facing bent bracket.
            if not bool(part.get_meta("reflection")):
                part.free()
                continue
            frame.add_child(part)
            part.reparent(pivot,true)
            part.material_override = video.material
            part.layers = 32
            part.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
        housing.layers = 1
        pivot.position = cleanup.mirror_position(side)
        pivot.scale = Vector3(1.35,1.45,1.0)
        cleanup.mirror_mount(frame,side,yellow)
        _mirrors.append(video)

func _update_video() -> void:
    var viewer := get_viewport().get_camera_3d()
    if viewer==null: return
    var driving:=_driver_mirror_enabled(viewer)
    for video in _mirrors:
        if not driving or (driver_mirror_view.is_valid() and bool(video.rear)!=(active_trip_direction<0)):
            _set_mirror_live(video,false,"inactive_cab_or_view")
            continue
        var enabled := bool(switches.mirrorLeft if video.side < 0.0 else switches.mirrorRight)
        var pivot := video.pivot as Node3D
        var frame := video.frame as Node3D
        var behind := Vector3(float(video.side)*1.90,2.40,65.0)
        if video.get("folded")!=(not enabled) or video.get("mirror_model")!=model:
            var eye: Vector3 = POSITION+EYE if bool(video.rear) else frame.to_local(to_global(EYE))
            var toward_eye := (eye-pivot.position).normalized()
            var toward_rear := (behind-pivot.position).normalized()
            var normal := (toward_eye+toward_rear).normalized()
            var open_angle := atan2(normal.x,normal.z)
            var rotation := pivot.rotation
            rotation.y=open_angle if enabled else open_angle+float(video.side)*PI*0.5
            if pivot.rotation!=rotation: pivot.rotation=rotation
            video["folded"]=not enabled
            video["mirror_model"]=model
        if not enabled or not _mirror_pane_visible(video,viewer):
            _set_mirror_live(video,false,"folded" if not enabled else "out_of_view")
            continue
        _set_mirror_live(video,true,"visible_in_active_cab")
        var camera := video.camera as Camera3D
        if camera.far!=MIRROR_USEFUL_RANGE_M: camera.far=MIRROR_USEFUL_RANGE_M
        # A small outboard offset keeps the rear-view lens clear of the body
        # after moving the visible mirror inward into the windscreen opening.
        var lens := pivot.position
        lens.x = float(video.side)*maxf(absf(lens.x),1.46)
        lens.z += 0.04
        var origin := frame.to_global(lens)
        var target := frame.to_global(behind)
        var up := frame.global_basis.y
        if video.get("camera_origin",Vector3.INF)!=origin or video.get("camera_target",Vector3.INF)!=target or video.get("camera_up",Vector3.INF)!=up:
            video["camera_origin"]=origin
            video["camera_target"]=target
            video["camera_up"]=up
            camera.global_position=origin
            camera.look_at(target,up)
        var first:=_first_mirror_draw.bind(video,viewer,int(video.generation)) if not video.get("has_frame",false) else Callable()
        Feeds.request(self,video.viewport,"cab_mirror",_mirror_feed_required.bind(video,viewer),first)

func disable_mirror_views(reason: String) -> void:
    for video in _mirrors: _set_mirror_live(video,false,reason)

func _set_mirror_live(video: Dictionary, active: bool, reason: String) -> void:
    var view: SubViewport=video.viewport
    if not is_instance_valid(view): return
    if video.has("mirror_live") and bool(video.mirror_live)==active: return
    video["mirror_live"]=active
    video["generation"]=int(video.get("generation",0))+1
    video["has_frame"]=false
    var camera: Camera3D=video.camera
    if active:
        camera.make_current()
    else:
        camera.clear_current(false)
        view.render_target_update_mode=SubViewport.UPDATE_DISABLED
        video.material.albedo_texture=Feeds.mirror_placeholder()
    var viewer:=get_viewport().get_camera_3d() if is_inside_tree() else null
    var pivot: Node3D=video.pivot
    var distance: float=viewer.global_position.distance_to(pivot.global_position) if is_instance_valid(viewer) and is_instance_valid(pivot) else INF
    Feeds.mirror_state(self,view,"cab_mirror",active,reason,"driver",distance)

func _first_mirror_draw(video: Dictionary, viewer: Camera3D, generation: int) -> void:
    var dispatched:=Time.get_ticks_usec()
    await RenderingServer.frame_post_draw
    if not is_inside_tree() or generation!=int(video.generation) or not _mirror_feed_required(video,viewer): return
    video.material.albedo_texture=video.viewport.get_texture()
    video["has_frame"]=true
    Feeds.mirror_first_frame(self,"cab_mirror",dispatched,"driver")

func _driver_mirror_enabled(viewer: Camera3D) -> bool:
    if not is_instance_valid(viewer) or Feeds.mirror_context(viewer).is_empty(): return false
    if driver_mirror_view.is_valid(): return bool(driver_mirror_view.call(viewer))
    return is_instance_valid(game) and str(game.get("camera_mode"))=="cabin" and viewer==game.get("camera")

func _mirror_feed_required(video: Dictionary, viewer: Camera3D) -> bool:
    if not is_instance_valid(viewer) or get_viewport().get_camera_3d()!=viewer: return false
    if not video.get("mirror_live",false) or not _driver_mirror_enabled(viewer): return false
    if driver_mirror_view.is_valid() and bool(video.rear)!=(active_trip_direction<0): return false
    return bool(switches.mirrorLeft if video.side<0.0 else switches.mirrorRight) and _mirror_pane_visible(video,viewer)

func _mirror_pane_visible(video: Dictionary, viewer: Camera3D) -> bool:
    if (viewer.cull_mask & 32)==0: return false
    var pivot := video.pivot as Node3D
    if not is_instance_valid(pivot) or not pivot.is_visible_in_tree(): return false
    # In the prepared variant the view/material are rebound at mount. Locate
    # the real display surfaces on first use, then use their current bounds.
    if not video.has("surfaces"):
        var surfaces: Array[MeshInstance3D] = []
        for child in pivot.get_children():
            if child is MeshInstance3D and child.material_override==video.material:
                surfaces.append(child)
        video["surfaces"]=surfaces
    for surface in video.surfaces:
        if Feeds.visible_surface(viewer,surface): return true
    # Retain compatible cabs with no material anchor, such as a historical
    # standalone module mounted by the viewer.
    return video.surfaces.is_empty() and viewer.is_position_in_frustum(pivot.global_position)

func make_screen_controls(ui: CanvasLayer) -> void:
    _cab_light_button = Button.new()
    _cab_light_button.position = Vector2(245,55)
    _cab_light_button.custom_minimum_size = Vector2(240,42)
    _cab_light_button.toggle_mode = true
    ui.add_child(_cab_light_button)
    _cab_light_button.pressed.connect(func(): command("cabLight"); _apply_cab_light())
    _apply_cab_light()
    var toggle := Button.new()
    toggle.text = "ПУЛЬТ / ДВЕРИ"
    toggle.position = Vector2(15,55)
    toggle.custom_minimum_size = Vector2(220,42)
    ui.add_child(toggle)
    var panel := VBoxContainer.new()
    panel.position = Vector2(15,100)
    panel.visible = false
    ui.add_child(panel)
    toggle.pressed.connect(func(): panel.visible = not panel.visible)
    var row := GridContainer.new()
    row.columns = 3
    panel.add_child(row)
    for entry in [["ТЯГА +","tractionUp"],["НЕЙТРАЛЬ","release"],["ТЯГА −","tractionDown"],["ЛЕВЫЕ ДВЕРИ","openLeft"],["ЗАКРЫТЬ","close"],["ПРАВЫЕ ДВЕРИ","openRight"],["РЕВЕРС","reverse"],["ФАРЫ","headlights"],["СВЕТ КАБИНЫ","cabLight"],["СЛУЖ. ТОРМОЗ","service"],["ЭКСТРЕННЫЙ","emergency"],["СИГНАЛ","horn"]]:
        var button := Button.new()
        button.text = entry[0]
        button.custom_minimum_size = Vector2(150,42)
        row.add_child(button)
        var id: String = entry[1]
        if id == "horn":
            button.button_down.connect(func(): command(id))
            button.button_up.connect(func(): command(id,0.0,"release"))
        else:
            button.pressed.connect(func(): command(id))
    var all_controls := OptionButton.new()
    for id in CONTROL_IDS:
        all_controls.add_item(CONTROL_TITLES[id])
    panel.add_child(all_controls)
    var activate := Button.new()
    activate.text = "Выбранный орган: нажать / удерживать"
    panel.add_child(activate)
    activate.button_down.connect(func(): command(CONTROL_IDS[all_controls.selected]))
    activate.button_up.connect(func(): command(CONTROL_IDS[all_controls.selected],0.0,"release"))
    var status := Label.new()
    status.add_theme_font_size_override("font_size",16)
    panel.add_child(status)
    var timer := Timer.new()
    timer.wait_time = 0.25
    timer.autostart = true
    panel.add_child(timer)
    timer.timeout.connect(func():
        status.text = "%s · Тяга %d · Тормоз %.0f%%\n%s" % ["ВПЕРЁД" if direction == 1 else "НАЗАД" if direction == -1 else "НЕЙТРАЛЬ",controller_notch,applied_brake*100,notice]
        status.text += "\nОбогрев: Л %s %.0f°C · П %s %.0f°C" % ["ВКЛ" if switches.heatLeft else "ВЫКЛ",window_temperature.x,"ВКЛ" if switches.heatRight else "ВЫКЛ",window_temperature.y]
    )

func cancel_interaction() -> void:
    var was_master := _active == "master"
    _active = ""
    _pointer = -2
    if was_master: master_interaction_changed.emit(false)
    horn_active = false
    radio_tx = false
    sand_left = false
    sand_right = false
    lamp_test = false
    if _horn != null: _horn.stop()

func _notification(what: int) -> void:
    if what == NOTIFICATION_APPLICATION_FOCUS_OUT:
        cancel_interaction()
    if what==NOTIFICATION_PAUSED and is_inside_tree(): disable_mirror_views("paused")


func _input(event: InputEvent) -> void:
    if is_instance_valid(game) and game.has_method("driver_has_control") and not game.call("driver_has_control"):
        return
    # Capture the physical master before GUI/unhandled-input routing. Once held,
    # continue receiving the same finger even over other controls or outside the
    # projected grip; the camera must never consume a controller drag.
    if ready_for_play and is_instance_valid(game) and str(game.get("camera_mode")) == "cabin":
        var camera := game.get("camera") as Camera3D
        var pressing: bool = (event is InputEventScreenTouch and event.pressed) or (event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed)
        var captured := _active == "master"
        # Android can emit a second, emulated mouse stream for the same touch.
        # Consume it while the real finger owns the lever, rather than letting
        # the orbit camera rotate or steal the gesture.
        if captured and _pointer >= 0 and event is InputEventMouse:
            get_viewport().set_input_as_handled()
            return
        if captured or (pressing and not _screen_pointer_reserved(event.position) and _master_hit(event.position,camera)):
            if handle_input(event,camera):
                get_viewport().set_input_as_handled()
                return
    # Release a captured 3D control even if the pointer ends over screen UI.
    var released: bool = (event is InputEventScreenTouch and not event.pressed) or (event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and not event.pressed)
    if released and not _active.is_empty() and is_instance_valid(game):
        if handle_input(event,game.get("camera") as Camera3D):
            get_viewport().set_input_as_handled()
    if event is InputEventKey and not event.pressed and event.physical_keycode == KEY_T:
        lamp_test = false
    if event is InputEventKey and not event.pressed and event.physical_keycode == KEY_H:
        horn_active = false
        if _horn != null: _horn.stop()




func get_master_value() -> float:
    # Shared commanded setting; readers never reconstruct it from rounded notches.
    return controller_value

func master_is_held() -> bool:
    return _active == "master"

func _screen_pointer_reserved(point: Vector2) -> bool:
    if not is_instance_valid(game): return false
    var overlay := game.get("_flight_ui") as Control
    return is_instance_valid(overlay) and overlay.has_method("blocks_cab_pointer") and bool(overlay.call("blocks_cab_pointer",point))
