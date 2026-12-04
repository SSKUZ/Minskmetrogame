extends Node3D
const Catalog = preload("res://modules/core/module_catalog.gd")
const CameraRig = preload("res://viewers/inspection_camera.gd")
const Joystick = preload("res://viewers/flight_joystick.gd")
const PackLoader = preload("res://viewers/module_pack_loader.gd")
const PhonePreview = preload("res://viewers/passenger_phone_preview.gd")
# Registered optional helper: the existing package planner reads this title/ID
# binding; it is loaded by the station toolbar, not by normal station opening.
const CONNECTION_PACKAGE := ["Показать соединения с тоннелем","tunnel_connector"]
var _connection_button: Button
var _connection_preview: Node3D
var _connection_binding: Dictionary = {}
var _resume_connections := false
var _connection_reload_used := false
var _pack_loader: Node
const INSPECTION_TRAIN := "res://viewers/v106_inspection.tscn"
const AD_STATUS := "ADVERTISING: ENABLED — V49 FIXED MOUNTS"
var active_module: Node3D
var active_key := ""
var selected_car := 1
var busy := false
var rig: Node3D
var collision: StaticBody3D
var _single_car := false
var _status: Label
var _diagnostics: Label
var _menu: PanelContainer
var _train_tools: HFlowContainer
var _toolbar: HFlowContainer
var _joystick: Control
var _hint: Label
var _menu_scroll: ScrollContainer
var _environment: Environment
var _sun: DirectionalLight3D
var _car_label: Label
var _home_point := Vector3.ZERO
var _home_radius := 25.0
var _view_kind := "external"

func _ready() -> void:
    _create_world()
    rig = CameraRig.new()
    rig.name = "ViewerCameraRig"
    add_child(rig)
    _build_ui()
    _pack_loader = PackLoader.new()
    add_child(_pack_loader)
    _pack_loader.progress.connect(_set_status)
    get_viewport().size_changed.connect(_layout_ui)
    _layout_ui()
    _set_status("Выберите модуль для осмотра")
    _publish_state()
    if OS.has_feature("web"):
        # Consume this one-shot resume request before loading any station.
        _resume_connections=bool(JavaScriptBridge.eval("(function(){const u=new URL(window.location.href);const requested=u.searchParams.get('connections')==='1';u.searchParams.delete('connections');history.replaceState(null,'',u.href);return requested;})()",true))
        _connection_reload_used=_resume_connections
        var selected: Variant=JavaScriptBridge.eval("new URL(window.location.href).searchParams.get('module') || ''",true)
        var key := str(selected) if selected!=null else ""
        if Catalog.SCENES.has(key) or key in ["car1","car2","car3","car4"]:
            call_deferred("open_module",key)

func _create_world() -> void:
    var world := WorldEnvironment.new()
    _environment = Environment.new()
    _environment.background_mode = Environment.BG_COLOR
    _environment.background_color = Color(0.08,0.10,0.13)
    _environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
    _environment.ambient_light_color = Color(0.85,0.90,1.0)
    _environment.ambient_light_energy = 0.65
    world.environment = _environment
    add_child(world)
    _sun = DirectionalLight3D.new()
    _sun.rotation_degrees = Vector3(-47,-38,0)
    _sun.light_energy = 1.05
    add_child(_sun)

func _button(parent: Node, text: String, action: Callable) -> Button:
    var button := Button.new()
    button.text = text
    button.custom_minimum_size = Vector2(70,56)
    button.focus_mode = Control.FOCUS_NONE
    button.pressed.connect(action)
    parent.add_child(button)
    return button

func _build_ui() -> void:
    var ui := CanvasLayer.new()
    ui.name = "ViewerInterface"
    add_child(ui)
    var toolbar := HFlowContainer.new()
    _toolbar = toolbar
    toolbar.position = Vector2(10,8)
    ui.add_child(toolbar)
    _button(toolbar,"Модули",func():
        _menu.visible = not _menu.visible
        _joystick.visible = not _menu.visible and is_instance_valid(active_module) and active_key!="passenger_npc_viewer"
        rig.clear_gestures())
    _button(toolbar,"Сброс",reset_view)
    _connection_button = _button(toolbar,CONNECTION_PACKAGE[0],_toggle_tunnel_connections)
    _connection_button.hide()
    _status = Label.new()
    _status.position = Vector2(12,62)
    _status.add_theme_font_size_override("font_size",18)
    ui.add_child(_status)
    _diagnostics = Label.new()
    _diagnostics.position = Vector2(12,88)
    _diagnostics.add_theme_font_size_override("font_size",15)
    _diagnostics.modulate = Color(1.0,0.83,0.35)
    ui.add_child(_diagnostics)
    _menu = PanelContainer.new()
    _menu.z_index = 10
    _menu.position = Vector2(10,145)
    _menu.custom_minimum_size = Vector2(270,0)
    ui.add_child(_menu)
    var list := VBoxContainer.new()
    _menu_scroll = ScrollContainer.new()
    _menu_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
    _menu.add_child(_menu_scroll)
    list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    _menu_scroll.add_child(list)
    for group in [
        ["ИГРА",[["Депо — Площадь Ленина","full_line"]]],
        ["ПАССАЖИРЫ И NPC",[["Пассажиры и NPC","passenger_npc_viewer"]]],
        ["ИНТЕРАКТИВНЫЕ МОДУЛИ",[["Игровая логика · ТЗ №67 (без линии)","core_gameplay"],["Главное меню · ТЗ №66","startup_main_menu"],["Смартфон пассажира · предпросмотр","passenger_phone"]]],
        ["ПОЕЗДА",[["Состав V106 · 4 вагона","v106"],["Вагон №1","car1"],["Вагон №2","car2"],["Вагон №3","car3"],["Вагон №4","car4"]]],
        ["СТАНЦИИ",[["Уручье","uruchye"],["Борисовский тракт","borisovsky_trakt"],["Восток","vostok"],["Московская","moskovskaya"],["Парк Челюскинцев","park_chelyuskintsev"],["Академия наук","akademiya_nauk"],["Площадь Якуба Коласа","yakuba_kolasa"],["Площадь Победы","ploshchad_pobedy"],["Октябрьская","oktyabrskaya"],["Площадь Ленина","ploshchad_lenina"],["Институт культуры","institut_kultury"],["Грушевка","grushevka"],["Михалово","mihalovo"],["Петровщина","petrovshchina"],["Малиновка","malinovka"]]],
        ["ТОННЕЛИ",[["Стандартный участок · 16 м","tunnel_16m"]]],
        ["ДЕПО",[["Депо Уручье","depot"],["Депо Малиновка","depot_malinovka"]]]]:
        var heading := Label.new()
        heading.text = group[0]
        list.add_child(heading)
        for entry in group[1]:
            var key: String = entry[1]
            var button := _button(list,entry[0],func(): open_module(key))
            button.custom_minimum_size.y = 52
    _train_tools = HFlowContainer.new()
    _train_tools.position = Vector2(310,145)
    _train_tools.hide()
    ui.add_child(_train_tools)
    _button(_train_tools,"◀",func(): focus_car(wrapi(selected_car-1,1,5)))
    _car_label = Label.new()
    _train_tools.add_child(_car_label)
    _button(_train_tools,"▶",func(): focus_car(wrapi(selected_car+1,1,5)))
    _button(_train_tools,"Снаружи",func(): focus_car(selected_car))
    _button(_train_tools,"Салон",func(): inspect_interior("salon"))
    _button(_train_tools,"Кабина №1",func(): inspect_interior("cab"))
    _joystick = Joystick.new()
    _joystick.name = "FlightJoystick"
    _joystick.size = Vector2(160,160)
    ui.add_child(_joystick)
    _joystick.axis_changed.connect(func(axis: Vector2): rig.move_axis = Vector3(axis.x,0,axis.y))
    _joystick.hide()
    var hint := Label.new()
    _hint = hint
    hint.position = Vector2(-520,-35)
    hint.text = "1 палец: вращение · 2: зум · WASD / Q,E: обзор"
    hint.add_theme_font_size_override("font_size",14)
    ui.add_child(hint)

func _set_status(message: String) -> void:
    _status.text = message
    if OS.has_feature("web"):
        JavaScriptBridge.eval("window.metro2ViewerLoadStatus = "+JSON.stringify(message)+"; null",true)

func open_module(key: String) -> void:
    if busy: return
    if not (Catalog.SCENES.has(key) or key in ["car1","car2","car3","car4","passenger_phone"]):
        _set_status("Неизвестный модуль: " + key)
        return
    busy = true
    if _pack_loader.requires_new_session(key):
        _set_status("Освобождение памяти перед сменой модуля…")
        await unload_module()
        if _pack_loader.restart_viewer(key): return
        _set_status("Не удалось перезапустить просмотрщик")
        busy=false
        return
    _status.show()
    _diagnostics.show()
    _hint.show()
    _set_status("Загрузка: " + key)
    if key=="passenger_phone":
        await unload_module()
        active_module=PhonePreview.new()
        active_key=key
        add_child(active_module)
        rig.enabled=false
        rig.clear_gestures()
        rig.camera.clear_current(false)
        _joystick.hide()
        _train_tools.hide()
        _hint.hide()
        _diagnostics.hide()
        _menu.hide()
        _set_status("Смартфон пассажира · отдельный предпросмотр")
        busy=false
        _publish_state()
        return
    # The old scene, textures and model references must be gone BEFORE the
    # next package starts downloading/warming, not after its peak allocation.
    await unload_module()
    if not await _pack_loader.ensure_module(key):
        if _pack_loader.publication_changed and _pack_loader.restart_viewer(key): return
        busy = false
        _menu.show()
        return
    if key=="full_line": _pack_loader.retain_only_module_resources(key)
    await get_tree().process_frame
    var train_selection := key == "v106" or key.begins_with("car")
    if train_selection:
        # Single-thread Web builds must not wait on a background dependency graph.
        # Resolve each heavy imported model on the main thread, yielding between
        # resources; the final scene then reuses those cached resources.
        var scene: PackedScene = await _pack_loader.prepare_train_scene(INSPECTION_TRAIN)
        if scene != null:
            _set_status("Создание состава V106…")
            await get_tree().process_frame
            active_module = scene.instantiate() as Node3D
    else:
        active_module = Catalog.create_module(key)
    if active_module == null:
        _menu.show()
        _set_status("Ошибка загрузки модуля: " + key + ". Можно повторить выбор.")
        busy = false
        return
    if key=="passenger_npc_viewer" and not _attach_npc_memory_lifecycle(active_module):
        active_module.free()
        active_module=null
        _set_status("Не удалось подготовить безопасную загрузку NPC")
        busy=false
        _menu.show()
        return
    active_key = key
    if key=="full_line": active_module.set("pack_loader",_pack_loader)
    if key=="startup_main_menu":
        active_module.set("viewer_embedded",true)
        active_module.connect("exit_requested",_close_startup_menu)
    add_child(active_module)
    if key=="passenger_npc_viewer":
        active_module.configure_viewer(rig,_pack_loader,_environment,_sun)
        rig.camera.make_current()
        _joystick.hide()
        _train_tools.hide()
        _hint.hide()
        _status.hide()
        _diagnostics.hide()
        _menu.hide()
        busy=false
        _publish_state()
        return
    if key=="startup_main_menu":
        rig.enabled=false
        rig.clear_gestures()
        _joystick.hide()
        _train_tools.hide()
        _hint.hide()
        _diagnostics.hide()
        _status.hide()
        _toolbar.hide()
        _menu.hide()
        busy=false
        _publish_state()
        return
    if active_module.has_method("static_loading_complete"):
        while is_instance_valid(active_module) and not bool(active_module.call("static_loading_complete")):
            await get_tree().process_frame
        if not is_instance_valid(active_module) or bool(active_module.get("static_failed")):
            await unload_module()
            _menu.show()
            _set_status("Не удалось загрузить геометрию станции. Можно повторить выбор.")
            busy=false
            return
    if key=="full_line":
        _pack_loader.release_module_resources(key)
        rig.enabled=false
        rig.clear_gestures()
        rig.camera.clear_current(false)
        _joystick.hide()
        _hint.hide()
        _diagnostics.hide()
        _status.hide()
        _train_tools.hide()
        _menu.hide()
        busy=false
        return
    _hint.show()
    _diagnostics.show()
    _status.show()
    _single_car = key.begins_with("car")
    selected_car = int(key.substr(3)) if _single_car else 1
    if train_selection:
        # V47 defers the fourth car. Yield through its initialization once.
        var ready_started := Time.get_ticks_msec()
        while (not is_instance_valid(active_module.get("door_system")) or not is_instance_valid(active_module.get("cab_runtime"))) and Time.get_ticks_msec()-ready_started < 15000:
            await get_tree().process_frame
        if not is_instance_valid(active_module.get("door_system")) or not is_instance_valid(active_module.get("cab_runtime")):
            _set_status("Состав не готов; можно выбрать другой модуль")
            busy = false
            return
        active_module.set("camera",rig.camera)
        _pack_loader.release_module_resources("v106")
        _set_car_visibility()
        _diagnostics.text = AD_STATUS + "\nWARNING STICKER RESTORE: DISABLED IN VIEWER"
        if _single_car: _diagnostics.text += "\nSINGLE CAR: FULL CONSIST LOADED (V47 DEPENDENCY)"
    else:
        _diagnostics.text = "Оригинальный модуль · без загрузки поезда"
    _joystick.show()
    _train_tools.visible = train_selection
    call_deferred("_layout_ui")
    _menu.hide()
    _configure_light(key)
    rig.camera.make_current()
    busy = false
    if train_selection:
        focus_car(selected_car)
        if not _single_car:
            _home_point = _bounds(active_module.get("train")).get_center()
            _home_radius = 85.0
            reset_view()
    else:
        match key:
            "vostok", "moskovskaya", "park_chelyuskintsev", "akademiya_nauk", "yakuba_kolasa", "ploshchad_pobedy":
                _home_point = Vector3(-4.0,2.7,48.0)
                _home_radius = 3.0
            "mihalovo", "petrovshchina", "malinovka":
                _home_point = Vector3(-5.37,2.8,34.0)
                _home_radius = 3.0
            "grushevka":
                _home_point = Vector3(-3.4,2.65,16.0)
                _home_radius = 3.0
            "institut_kultury":
                _home_point = Vector3(-5.37,2.8,16.0)
                _home_radius = 3.0
            "ploshchad_lenina":
                _home_point = Vector3(-5.37,2.8,15.0)
                _home_radius = 3.0
            "oktyabrskaya":
                _home_point = Vector3(-4.1,2.8,24.0)
                _home_radius = 3.0
            "borisovsky_trakt":
                _home_point = Vector3(-4.3,2.6,48.0)
                _home_radius = 3.0
            "uruchye":
                _home_point = Vector3(-5.37,2.5,39.6)
                _home_radius = 45.0
            "tunnel_16m":
                _home_point = Vector3(0.992,2.5,8)
                _home_radius = 10.0
            "depot_malinovka":
                _home_point = Vector3(0.992,2.6,12.0)
                _home_radius = 3.0
            "depot":
                _home_point = Vector3(0.992,9,450)
                _home_radius = 160.0
        rig.move_speed = 28.0 if key == "depot" else 7.0
        reset_view()
        if key in ["mihalovo", "malinovka"]:
            # Start inside the clear platform aisle, not in a nearby wall or column.
            # The previous 3 m orbit placed the camera against station geometry.
            rig.enter_interior(Transform3D(Basis.IDENTITY, Vector3(-5.37, 2.85, 39.612)))
    if key == "depot_malinovka":
        rig.enter_interior(Transform3D(Basis(Vector3.UP,PI),Vector3(0.992,2.6,-7.0)))
    _configure_connection_button()
    _set_status("Открыт: " + key + " · Свободный полёт")
    _publish_state()
    if _resume_connections:
        _resume_connections=false
        if not _connection_binding.is_empty(): call_deferred("_toggle_tunnel_connections")

func _close_startup_menu() -> void:
    if active_key!="startup_main_menu" or busy: return
    busy=true
    await unload_module()
    _toolbar.show()
    _status.show()
    _menu.show()
    _set_status("Выберите модуль для осмотра")
    busy=false
    _publish_state()

func unload_module() -> void:
    _discard_tunnel_connections()
    _connection_binding.clear()
    _connection_button.hide()
    rig.enabled = false
    rig.clear_gestures()
    _joystick.reset()
    _joystick.hide()
    if is_instance_valid(collision):
        collision.collision_layer = 0
        collision.queue_free()
    collision = null
    if is_instance_valid(active_module): active_module.queue_free()
    active_module = null
    active_key = ""
    _train_tools.hide()
    _pack_loader.release_all_resources()
    # Never instantiate the next module while the old subtree is pending deletion.
    await get_tree().process_frame

func _configure_light(key: String) -> void:
    _environment.ambient_light_energy = 0.085 if key == "tunnel_16m" else 0.42 if key in ["uruchye","borisovsky_trakt","vostok","moskovskaya","park_chelyuskintsev","akademiya_nauk","yakuba_kolasa","ploshchad_pobedy","oktyabrskaya","ploshchad_lenina","institut_kultury","grushevka","mihalovo","petrovshchina","malinovka"] else 0.65
    _sun.light_energy = 0.025 if key == "tunnel_16m" else 0.15 if key in ["uruchye","borisovsky_trakt","vostok","moskovskaya","park_chelyuskintsev","akademiya_nauk","yakuba_kolasa","ploshchad_pobedy","oktyabrskaya","ploshchad_lenina","institut_kultury","grushevka","mihalovo","petrovshchina","malinovka"] else 1.05
    if key == "depot_malinovka":
        _environment.ambient_light_energy = 0.46
        _sun.light_energy = 0.0
    _environment.background_color = Color(0.006,0.008,0.012) if key == "tunnel_16m" else Color(0.08,0.10,0.13)

func _set_car_visibility() -> void:
    var consist := active_module.get("train") as Node3D
    for node in consist.get_children():
        if not node is Node3D: continue
        var number := str(node.name).trim_prefix("OriginalV106Car").to_int()
        node.visible = not _single_car or number == selected_car

func focus_car(index: int) -> void:
    if busy or not is_instance_valid(active_module) or not (active_key == "v106" or active_key.begins_with("car")): return
    selected_car = clampi(index,1,4)
    if _single_car:
        _set_car_visibility()
    var car := (active_module.get("train") as Node3D).get_node("OriginalV106Car%02d" % selected_car) as Node3D
    var bounds := _bounds(car)
    _home_point = bounds.get_center()
    _home_radius = maxf(12.0,bounds.size.length()*0.9)
    _car_label.text = "Вагон %d/4" % selected_car
    rig.move_speed = 7.0
    reset_view()
    _publish_state()

func inspect_interior(kind: String) -> void:
    if busy or not is_instance_valid(active_module) or not _train_tools.visible: return
    var consist := active_module.get("train") as Node3D
    var pose := Transform3D.IDENTITY
    if kind == "cab":
        if _single_car and selected_car != 1:
            focus_car(1)
        var cab := active_module.get("cab_runtime") as Node3D
        var eye: Vector3 = cab.call("eye_in_train")
        pose = Transform3D(consist.global_basis,consist.to_global(eye))
    else:
        var car := consist.get_node("OriginalV106Car%02d" % selected_car) as Node3D
        var equipment := active_module.get("passenger_equipment") as Node3D
        var mount := equipment.call("camera_mount",car) as Node3D
        pose = mount.global_transform
    _view_kind = kind
    rig.enter_interior(pose)
    _set_status("Кабина №1" if kind == "cab" else "Салон вагона %d" % selected_car)
    _publish_state()

func reset_view() -> void:
    if active_key=="passenger_npc_viewer" and is_instance_valid(active_module):
        active_module._frame()
        return
    if not is_instance_valid(active_module) or busy: return
    if active_key in ["full_line","startup_main_menu"]: return
    _view_kind = "external"
    _set_status("Свободный полёт · джойстик и жесты")
    _joystick.reset()
    rig.frame_point(_home_point,_home_radius)
    if active_key in ["uruchye","tunnel_16m"]:
        rig.yaw = 0.0
        rig.pitch = 0.03
        rig._apply(false)
    _publish_state()

func _bounds(module: Node3D) -> AABB:
    var result := AABB()
    var found := false
    for node in module.find_children("*","MeshInstance3D",true,false):
        var mesh := node as MeshInstance3D
        if mesh.mesh == null or not mesh.is_visible_in_tree(): continue
        var bounds := mesh.global_transform*mesh.get_aabb()
        result = result.merge(bounds) if found else bounds
        found = true
    return result

func diagnostic_state() -> Dictionary:
    return {"module":active_key,"loaded_modules":1 if is_instance_valid(active_module) else 0,
        "car":selected_car,"view":_view_kind,"free":rig.free_mode,"busy":busy,
        "collision_proxies":collision.get_meta("proxy_count",0) if is_instance_valid(collision) else 0,
        "advertising":AD_STATUS if _train_tools.visible else "NOT LOADED",
        "single_car_full_consist":_single_car and _train_tools.visible}

func _publish_state() -> void:
    if OS.has_feature("web"):
        JavaScriptBridge.eval("window.metro2ViewerDiagnostics = "+JSON.stringify(diagnostic_state())+"; null",true)

func _layout_ui() -> void:
    if not is_instance_valid(_toolbar): return
    var viewport_size := get_viewport().get_visible_rect().size
    var width := viewport_size.x
    var height := viewport_size.y
    var portrait := height > width
    var top := 90.0
    _toolbar.position = Vector2(12,top)
    _toolbar.size.x = width-24.0
    _toolbar.size.y = 0.0
    var requested_width := 0.0
    var visible_buttons := 0
    for child in _toolbar.get_children():
        if child is Control and child.visible:
            requested_width += child.get_combined_minimum_size().x
            visible_buttons += 1
    requested_width += maxf(0,visible_buttons-1)*float(_toolbar.get_theme_constant("h_separation"))
    var connection_wrap := 56.0+float(_toolbar.get_theme_constant("v_separation")) if _connection_button.visible and requested_width>width-24 else 0.0
    _status.position = Vector2(12,top+68+connection_wrap)
    _status.size = Vector2(width-24,48)
    _status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    _diagnostics.position = Vector2(12,top+118+connection_wrap)
    _diagnostics.size = Vector2(width-24,76)
    _diagnostics.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    _train_tools.position = Vector2(12 if portrait else 200,top+205+connection_wrap)
    _train_tools.size = Vector2(width-24 if portrait else width-212,0)
    _joystick.position = Vector2(20,height-190)
    _hint.position = Vector2(12,height-30)
    _hint.size.x = width-24
    _hint.text = "Джойстик — полёт · палец — взгляд · 2 — зум" if portrait else "Джойстик / WASD — полёт · палец / мышь — взгляд · 2 пальца / колесо — зум"
    var menu_top := top+205+connection_wrap
    _menu.position = Vector2(12,menu_top)
    _menu.custom_minimum_size = Vector2(minf(340,width-24),0)
    _menu_scroll.custom_minimum_size = Vector2(0,maxf(80,height-menu_top-215))
    _menu.size = Vector2(minf(340,width-24),maxf(80,height-menu_top-215))
    _menu_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL

# A prepared station opts in with its own geometry contract. Other stations have
# no sidecar and retain the existing toolbar/scene behaviour without an ID list.
func _configure_connection_button() -> void:
    _connection_binding.clear()
    _connection_button.hide()
    var path := "res://modules/stations/"+active_key+"/tunnel_connections.json"
    if not FileAccess.file_exists(path): return
    var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
    if not data is Dictionary or str(data.get("module_id",""))!=active_key: return
    if str(data.get("standard",""))!="MetroTunnelConnector/1": return
    _connection_binding = data
    _connection_button.text = "Показать соединения с тоннелем"
    _connection_button.disabled = false
    _connection_button.show()
    call_deferred("_layout_ui")

func _toggle_tunnel_connections() -> void:
    if busy or not is_instance_valid(active_module) or _connection_binding.is_empty(): return
    if is_instance_valid(_connection_preview):
        _discard_tunnel_connections()
        _connection_button.text = "Показать соединения с тоннелем"
        await get_tree().process_frame
        _set_status("Соединения скрыты · станция остаётся загруженной")
        return
    busy = true
    _connection_button.disabled = true
    _set_status("Загрузка соединений и секций тоннеля ТЗ №69…")
    var station := active_module
    # Both use existing verified package downloads and publication registries.
    # No tunnel, connector or train package is requested on a normal opening.
    var mounted: bool = await _pack_loader.ensure_module("tunnel_connector",station,true)
    if mounted: mounted = await _pack_loader.ensure_module("tunnel_16m",station)
    if not mounted:
        # A newer mounted station/shared script needs a fresh WebAssembly heap.
        # Preserve the selected station and this explicit connection request,
        # with at most one automatic navigation for an in-flight publication.
        if _pack_loader.publication_changed and not _connection_reload_used:
            _connection_reload_used=true
            if _pack_loader.restart_viewer(active_key,{"connections":true}): return
        _set_status("Не удалось загрузить соединения: "+str(_pack_loader.error_message))
        busy = false
        _connection_button.disabled = false
        return
    var scene := load(Catalog.SCENES["tunnel_connector"]) as PackedScene
    var tunnel := load(Catalog.SCENES["tunnel_16m"]) as PackedScene
    if scene==null or tunnel==null:
        _set_status("Пакет соединений или тоннеля недоступен")
        busy = false
        _connection_button.disabled = false
        return
    _connection_preview = scene.instantiate() as Node3D
    _connection_preview.hide()
    station.add_child(_connection_preview)
    _set_status("Подготовка четырёх соединений без перезагрузки станции…")
    var complete: bool = await _connection_preview.prepare(station,_connection_binding,tunnel)
    if not complete:
        var reason := str(_connection_preview.error_message)
        _discard_tunnel_connections()
        _set_status("Соединения не открыты: "+reason)
    else:
        _connection_button.text = "Скрыть соединения с тоннелем"
        _set_status("Соединения: оба пути, оба торца · по одной секции 16 м")
    busy = false
    _connection_button.disabled = false

func _discard_tunnel_connections() -> void:
    if not is_instance_valid(_connection_preview): return
    _connection_preview.restore()
    _connection_preview.queue_free()
    _connection_preview = null
    _pack_loader.release_module_resources("tunnel_connector")
    _pack_loader.release_module_resources("tunnel_16m")

# Compile this small host subclass only AFTER the optional published NPC PCK is
# mounted. A static extends/preload here would pull the entire NPC dependency
# graph into boot or overwrite newer independently published actor scripts.
# The mounted scene/controller remains the authoritative base implementation.
func _attach_npc_memory_lifecycle(module: Node3D) -> bool:
    var base := module.get_script() as Script
    if base==null or base.resource_path.is_empty(): return false
    var adapter := GDScript.new()
    adapter.source_code = "extends "+JSON.stringify(base.resource_path)+"\n"+NPC_MEMORY_LIFECYCLE
    if adapter.reload()!=OK: return false
    module.set_script(adapter)
    return true

const NPC_MEMORY_LIFECYCLE := """
var _memory_preview_started := false
var _memory_initial_pending := false

func configure_viewer(camera_rig: Node3D, pack_loader: Node, scene_environment: Environment, light: DirectionalLight3D) -> void:
    super.configure_viewer(camera_rig,pack_loader,scene_environment,light)
    var saved: Dictionary=packs.resume_state("passenger_npc_viewer")
    if saved.is_empty(): return
    categories.select(clampi(int(saved.get("category",0)),0,categories.item_count-1))
    category=categories.get_item_text(categories.selected)
    genders.select(clampi(int(saved.get("gender",0)),0,genders.item_count-1))
    # The base queued its initial load. Rebuild only the list synchronously;
    # its deferred reload is coalesced by the guard below before actor creation.
    _filter()
    for i in range(filtered.size()):
        if str(filtered[i].id)==str(saved.get("actor","")):
            actors.select(i)
            selected=filtered[i]
            break
    zones.select(clampi(int(saved.get("zone",0)),0,zones.item_count-1))
    group_count.select(clampi(int(saved.get("count",0)),0,group_count.item_count-1))
    comparison.select(clampi(int(saved.get("comparison",0)),0,comparison.item_count-1))

func _reload() -> void:
    if selected.is_empty() or packs==null: return
    if _memory_initial_pending: return
    if _memory_preview_started and OS.has_feature("web"):
        var saved := {"category":categories.selected,"gender":genders.selected,"actor":selected.get("id",""),"zone":zones.selected,"count":group_count.selected,"comparison":comparison.selected}
        packs.restart_viewer("passenger_npc_viewer",saved)
        return
    _memory_initial_pending=true
    # Both configure/list restoration may have queued an initial reload. Give
    # them one frame to coalesce before starting the actual actor initializer.
    await get_tree().process_frame
    _memory_initial_pending=false
    _memory_preview_started=true
    _progress("Подготовка ресурсов выбранного NPC…")
    var requested: Array=[selected]
    if comparison.selected>0 and zones.get_item_text(zones.selected) in ["Площадка","Ходьба","Телефон"]:
        requested.append(filtered[comparison.selected-1])
    var models: Array[PackedScene]=[]
    for entry in requested:
        var scene: PackedScene=await packs.prepare_model_resource(str(entry.get("resource","")),self)
        if scene==null:
            status.text="Не удалось подготовить ресурс выбранного NPC"
            return
        models.append(scene)
    await super._reload()
"""
