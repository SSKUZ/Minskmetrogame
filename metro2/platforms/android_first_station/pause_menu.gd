extends CanvasLayer
## Android overlay using the approved menu components and native SceneTree pause.
const Style = preload("res://modules/startup_main_menu/components/menu_style.gd")
var host: Node3D
var root: Control
var overlay: Control
var button: Button
var panel: PanelContainer
var confirm: ConfirmationDialog
var _paused_at := -1
var _paused_audio: Array[Dictionary] = []
const MUSIC_BUS := "MetroMusic"
const SOUND_BUS := "MetroGameSound"

func initialize(owner_host: Node3D) -> void:
    host = owner_host
    layer = 100
    process_mode = Node.PROCESS_MODE_ALWAYS
    root = Control.new()
    root.mouse_filter = Control.MOUSE_FILTER_IGNORE
    add_child(root)
    root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
    button = Style.button("Ⅱ",false,"blue")
    button.custom_minimum_size = Vector2(58,54)
    root.add_child(button)
    button.pressed.connect(toggle)
    button.hide()
    overlay = Control.new()
    Style.full(overlay,root)
    var dim := ColorRect.new()
    dim.color = Color(0.005,0.015,0.025)
    Style.full(dim,overlay)
    var margin := MarginContainer.new()
    Style.full(margin,overlay)
    for side in ["left","right","top","bottom"]: margin.add_theme_constant_override("margin_"+side,16)
    var center := CenterContainer.new()
    margin.add_child(center)
    panel = PanelContainer.new()
    panel.add_theme_stylebox_override("panel",Style.glass(Style.BLUE))
    center.add_child(panel)
    var scroll := ScrollContainer.new()
    panel.add_child(scroll)
    var column := VBoxContainer.new()
    column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    column.add_theme_constant_override("separation",10)
    scroll.add_child(column)
    column.add_child(Style.label("ПАУЗА",30,Style.WHITE,true))
    _button(column,"Продолжить игру",resume)
    _button(column,"Настройки",_settings)
    _button(column,"Главное меню",func(): host.return_to_menu())
    _button(column,"Выйти из игры",func(): confirm.popup_centered(Vector2i(420,180)))
    confirm = ConfirmationDialog.new()
    confirm.title = "Выйти из игры"
    confirm.dialog_text = "Вы действительно хотите выйти из игры?"
    confirm.ok_button_text = "Да, выйти"
    confirm.cancel_button_text = "Нет, остаться"
    confirm.get_ok_button().custom_minimum_size = Vector2(150,48)
    confirm.get_cancel_button().custom_minimum_size = Vector2(150,48)
    add_child(confirm)
    confirm.confirmed.connect(func(): get_tree().quit())
    overlay.hide()
    get_viewport().size_changed.connect(_layout)
    _layout()
    _prepare_audio()
    get_tree().node_added.connect(_audio_added)

func _button(parent: Control,title: String,action: Callable) -> void:
    var item := Style.button(title,false,"blue")
    item.custom_minimum_size.y = 48
    parent.add_child(item)
    item.pressed.connect(action)

func place_button(point: Vector2) -> void:
    button.position = point

func _layout() -> void:
    var bounds := get_viewport().get_visible_rect().size
    panel.custom_minimum_size = Vector2(minf(520,maxf(200,bounds.x-32)),maxf(120,minf(350,bounds.y-32)))

func _process(_delta: float) -> void:
    button.visible = is_instance_valid(host) and host.playing and _paused_at<0

func toggle() -> void:
    if _paused_at>=0: resume()
    else: open()

func open() -> void:
    if _paused_at>=0 or not host.playing: return
    host.camera_touch_id = -1
    if is_instance_valid(host.consist):
        host.consist.camera_touch_id = -1
        if is_instance_valid(host.consist._flight_ui): host.consist._flight_ui._release_pointer()
        if is_instance_valid(host.consist.cab_runtime): host.consist.cab_runtime.cancel_interaction()
    if is_instance_valid(host.joystick): host.joystick.reset()
    if is_instance_valid(host.player): host.player.stick = Vector2.ZERO
    _paused_at = Time.get_ticks_msec()
    _paused_audio.clear()
    _pause_audio(get_tree().root)
    overlay.show()
    host.set_menu_render_paused(true)
    get_tree().paused = true

func resume() -> void:
    if _paused_at<0: return
    var tree := get_tree()
    var duration: int = Time.get_ticks_msec()-_paused_at
    tree.root.set_meta("metro_paused_msec",int(tree.root.get_meta("metro_paused_msec",0))+duration)
    _paused_at = -1
    for entry in _paused_audio:
        var audio: Node = entry.ref.get_ref()
        if is_instance_valid(audio): audio.stream_paused = false
    _paused_audio.clear()
    if is_instance_valid(host.menu): host.menu._close_modal()
    confirm.hide()
    overlay.hide()
    if is_instance_valid(host):
        host.set_menu_render_paused(false)
        if host.application_backgrounded:
            # Release the menu pause on the next foreground transition.
            host._application_owns_pause=true
            return
    tree.paused = false

func _pause_audio(node: Node) -> void:
    if node is AudioStreamPlayer or node is AudioStreamPlayer2D or node is AudioStreamPlayer3D:
        if node.playing and not node.stream_paused:
            _paused_audio.append({"ref":weakref(node)})
            node.stream_paused = true
    for child in node.get_children(): _pause_audio(child)

func _unhandled_input(event: InputEvent) -> void:
    if _paused_at>=0 and event.is_action_pressed("ui_cancel"):
        if confirm.visible: confirm.hide()
        elif is_instance_valid(host.menu._modal_overlay): host.menu._close_modal()
        else: resume()
        get_viewport().set_input_as_handled()

func _settings() -> void:
    # Preserve the existing scale/reduced-motion settings and modal components.
    host.menu._open_settings()
    var modal: Control = host.menu._modal_overlay
    modal.reparent(root,false)
    modal.process_mode = Node.PROCESS_MODE_ALWAYS
    modal.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
    var areas: Array[Node] = modal.find_children("*","ScrollContainer",true,false)
    if areas.is_empty(): return
    var body := areas[0].get_child(0) as VBoxContainer
    _volume(body,"Музыка",MUSIC_BUS,"music")
    _volume(body,"Звуки игры",SOUND_BUS,"sound")

func _volume(body: VBoxContainer,title: String,bus: String,key: String) -> void:
    body.add_child(Style.label(title,23,Style.WHITE))
    var slider := HSlider.new()
    slider.min_value = 0
    slider.max_value = 100
    slider.step = 1
    slider.value = 0 if AudioServer.is_bus_mute(AudioServer.get_bus_index(bus)) else db_to_linear(AudioServer.get_bus_volume_db(AudioServer.get_bus_index(bus)))*100.0
    slider.custom_minimum_size = Vector2(260,48)
    body.add_child(slider)
    slider.value_changed.connect(func(value: float):
        _set_volume(bus,value/100.0)
        host.menu._preferences.set_value("audio",key,value/100.0)
        host.menu._save_preferences())

func _set_volume(bus: String,value: float) -> void:
    var index: int = AudioServer.get_bus_index(bus)
    AudioServer.set_bus_mute(index,value<=0.0)
    AudioServer.set_bus_volume_db(index,linear_to_db(maxf(0.0001,value)))

func _prepare_audio() -> void:
    for bus in [MUSIC_BUS,SOUND_BUS]:
        if AudioServer.get_bus_index(bus)<0:
            AudioServer.add_bus()
            var index: int = AudioServer.bus_count-1
            AudioServer.set_bus_name(index,bus)
            AudioServer.set_bus_send(index,"Master")
    _set_volume(MUSIC_BUS,clampf(float(host.menu._preferences.get_value("audio","music",1.0)),0,1))
    _set_volume(SOUND_BUS,clampf(float(host.menu._preferences.get_value("audio","sound",1.0)),0,1))
    _route_audio_tree(get_tree().root)

func _audio_added(node: Node) -> void:
    if node is AudioStreamPlayer or node is AudioStreamPlayer2D or node is AudioStreamPlayer3D:
        call_deferred("_route_audio",node)

func _route_audio_tree(node: Node) -> void:
    _route_audio(node)
    for child in node.get_children(): _route_audio_tree(child)

func _route_audio(node: Node) -> void:
    if not is_instance_valid(node): return
    if not (node is AudioStreamPlayer or node is AudioStreamPlayer2D or node is AudioStreamPlayer3D): return
    var presentation: Node = host.menu._presentation
    if node==presentation._menu or node==presentation._music:
        node.bus = MUSIC_BUS
    elif node.bus=="Master":
        node.bus = SOUND_BUS

func _exit_tree() -> void:
    if _paused_at>=0: resume()
    if get_tree().node_added.is_connected(_audio_added): get_tree().node_added.disconnect(_audio_added)
