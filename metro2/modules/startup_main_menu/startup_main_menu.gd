extends Node3D
## Autonomous UI. Never instantiates a station, train, route or player controller.
## Future host: connect selection_confirmed and read get_selection().
signal selection_changed(selection: Dictionary)
signal selection_confirmed(selection: Dictionary)
signal exit_requested
signal module_prepared
signal launch_requested(selection: Dictionary)

const Brand = preload("res://modules/startup_main_menu/components/brand_lockup.gd")
const SKYLINE = preload("res://modules/startup_main_menu/art/minsk_skyline.svg")
const Style = preload("res://modules/startup_main_menu/components/menu_style.gd")
const Card = preload("res://modules/startup_main_menu/components/menu_card.gd")
const MenuSfx = preload("res://modules/startup_main_menu/components/menu_sfx.gd")
const Presentation = preload("res://modules/startup_main_menu/loading/presentation.gd")
const WorldLauncher = preload("res://modules/startup_main_menu/loading/world_launcher.gd")
const Screen = preload("res://modules/startup_main_menu/screens/menu_screen.gd")
const Selection = preload("res://modules/startup_main_menu/data/start_selection.gd")
const CONFIG := "res://modules/startup_main_menu/data/menu.json"
const SOURCES := "res://modules/startup_main_menu/images/sources.json"
const SCREENS := {
    "splash": preload("res://modules/startup_main_menu/screens/splash.tscn"),
    "mode": preload("res://modules/startup_main_menu/screens/mode.tscn"),
    "depot": preload("res://modules/startup_main_menu/screens/depot.tscn"),
    "station": preload("res://modules/startup_main_menu/screens/station.tscn"),
    "confirmation": preload("res://modules/startup_main_menu/screens/confirmation.tscn")
}
@export var hold_startup := false
@export var viewer_embedded := false
var _config: Dictionary
var _textures: Dictionary = {}
var _credits: Array = []
var _selection := Selection.new()
var _remembered := {"driver": "", "passenger": ""}
var _screen_key := "splash"
var _epoch := 0
var _prepared := false
var _transition: Tween
var _spinner_tween: Tween
var _background_tween: Tween
var _spinner_track: ColorRect
var _spinner_segment: ColorRect
var _canvas: CanvasLayer
var _root: Control
var _background: TextureRect
var _background_fade: TextureRect
var _host: Control
var _screen: Screen
var _back: Button
var _exit: Button
var _step: Label
var _info: Label
var _action: Button
var _progress: ProgressBar
var _loading_message: Label
var _cards: Array[Card] = []
var _credits_panel: PanelContainer
var _reduced_motion := false
var _brand: Control
var _fullscreen: Button
var _header_train: TextureRect
var _skyline: TextureRect
var _settings_button: Button
var _about_button: Button
var _pending_mode := ""
var _mode_next: Button
var _gallery: GridContainer
var _footer_spacer: Control
var _modal_overlay: Control
var _launch_note: Label
var _launch_handler: Callable
var _preferences := ConfigFile.new()
var _ui_scale := 1.0
var _fullscreen_callback: JavaScriptObject
var _sfx: Node
var _presentation: Presentation
var _launching := false


func _ready() -> void:
    _config = JSON.parse_string(FileAccess.get_file_as_string(CONFIG))
    _credits = JSON.parse_string(FileAccess.get_file_as_string(SOURCES))
    _preferences.load("user://metro_main_menu_ui.cfg")
    _reduced_motion = bool(_preferences.get_value("ui","reduced_motion",false))
    _ui_scale = clampf(float(_preferences.get_value("ui","scale",1.0)),0.85,1.15)
    _sfx = MenuSfx.new()
    add_child(_sfx)
    get_tree().node_added.connect(_on_menu_node_added)
    _build_shell()
    _presentation = Presentation.new()
    add_child(_presentation)
    _presentation.return_requested.connect(_return_from_loading)
    get_viewport().size_changed.connect(_layout)
    _layout()
    _textures["train"] = load("res://modules/startup_main_menu/images/train.jpg") as Texture2D
    _set_background("train")
    await _show_screen("splash")
    # Each frame advances real menu-only resource preparation; no invented percentage.
    for source in _credits:
        var path: String = source.get("path", "")
        if not _textures.has(str(source.id)) and ResourceLoader.exists(path):
            _textures[str(source.id)] = load(path) as Texture2D
        if str(source.id) == "train": _set_background("train")
        await get_tree().process_frame
    _prepared = true
    module_prepared.emit()
    if not hold_startup: finish_startup()

func _on_menu_node_added(node: Node) -> void:
    if node is Button:
        var button := node as Button
        button.pressed.connect(func():
            if not is_instance_valid(button) or not is_instance_valid(_sfx): return
            if not _root.is_ancestor_of(button): return
            var label := button.text.to_lower()
            var kind := "button"
            if label.contains("назад") or label.contains("вернут") or label.contains("модулям"):
                kind = "back"
            elif label.contains("начать"):
                kind = "launch" if _screen_key == "confirmation" else "forward"
            elif label.contains("далее"):
                kind = "forward"
            elif label.is_empty():
                kind = "select"
            _sfx.play(kind)
        )

func get_selection() -> Dictionary:
    return _selection.to_dictionary()

func set_startup_progress(completed: float, total: float, message: String = "") -> void:
    # Optional future real loader adapter. No loader is connected in this module.
    if _screen_key != "splash" or not is_instance_valid(_progress): return
    if total > 0.0:
        if _spinner_tween != null: _spinner_tween.kill()
        _spinner_track.hide()
        _progress.show()
        _progress.max_value = total
        _progress.value = clampf(completed, 0.0, total)
    else:
        _progress.hide()
        _spinner_track.show()
        _start_spinner()
    if not message.is_empty(): _loading_message.text = message

func finish_startup() -> void:
    if not _prepared or _screen_key != "splash": return
    if _spinner_tween != null: _spinner_tween.kill()
    _show_screen("mode")

func set_reduced_motion(enabled: bool) -> void:
    _reduced_motion = enabled

func _build_shell() -> void:
    _canvas = CanvasLayer.new()
    _canvas.layer = 12
    add_child(_canvas)
    _root = Control.new()
    _root.name = "MenuCanvas"
    _root.mouse_filter = Control.MOUSE_FILTER_STOP
    _canvas.add_child(_root)
    var theme := Theme.new()
    theme.default_font = Style.BODY
    theme.default_font_size = 21
    _root.theme = theme
    var solid := ColorRect.new()
    solid.color = Style.INK
    solid.mouse_filter = Control.MOUSE_FILTER_IGNORE
    Style.full(solid,_root)
    _background = Style.picture(null)
    Style.full(_background,_root)
    _background_fade = Style.picture(null)
    Style.full(_background_fade,_root)
    _background_fade.modulate.a = 0
    Style.full(Style.wash(Color(0.01,0.04,0.065,0.84),Color(0.01,0.04,0.065,0.23),false),_root)
    Style.full(Style.wash(Color(0.01,0.04,0.065,0.12),Color(0.01,0.04,0.065,0.91)),_root)
    _skyline = Style.picture(SKYLINE)
    _skyline.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
    _skyline.modulate = Color(Style.BLUE,0.55)
    _root.add_child(_skyline)
    _brand = Brand.new()
    _root.add_child(_brand)
    _header_train = Style.icon("train",56,Style.BLUE)
    _root.add_child(_header_train)
    _step = Style.label("",18,Style.WHITE,false,true)
    _root.add_child(_step)
    _fullscreen = Style.button("На весь экран",false,"blue","fullscreen")
    _root.add_child(_fullscreen)
    _fullscreen.pressed.connect(_toggle_fullscreen)
    if OS.has_feature("web"):
        _fullscreen_callback = JavaScriptBridge.create_callback(func(_args):_update_fullscreen_label())
        JavaScriptBridge.get_interface("document").addEventListener("fullscreenchange",_fullscreen_callback)
    _update_fullscreen_label()
    _back = Style.button("ВЕРНУТЬСЯ К ВЫБОРУ",false,"blue","back")
    _root.add_child(_back)
    _back.z_index = 20
    _back.pressed.connect(_go_back)
    _exit = Style.button("К модулям")
    _exit.visible = viewer_embedded
    _exit.custom_minimum_size = Vector2(158,32)
    _exit.add_theme_font_size_override("font_size",14)
    _root.add_child(_exit)
    _exit.pressed.connect(func():exit_requested.emit())
    _host = Control.new()
    Style.full(_host,_root)
    _host.offset_left = 36
    _host.offset_right = -36
    _host.offset_top = 114
    _host.offset_bottom = -46
    var credits := LinkButton.new()
    credits.text = "Фотографии и авторы"
    credits.add_theme_font_size_override("font_size",16)
    credits.add_theme_color_override("font_color",Style.MUTED)
    _root.add_child(credits)
    credits.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT)
    credits.offset_left = 36
    credits.offset_top = -30
    credits.offset_right = 280
    credits.pressed.connect(_toggle_credits)
    _settings_button = Style.button("Настройки",false,"blue","settings")
    _settings_button.custom_minimum_size = Vector2(162,34)
    _settings_button.add_theme_font_size_override("font_size",15)
    _root.add_child(_settings_button)
    _settings_button.pressed.connect(_open_settings)
    _about_button = Style.button("Об игре",false,"blue","info")
    _about_button.custom_minimum_size = Vector2(140,34)
    _about_button.add_theme_font_size_override("font_size",15)
    _root.add_child(_about_button)
    _about_button.pressed.connect(_open_about)
    # GUI hit order follows tree order, independently of CanvasItem z_index.
    _root.move_child(_back,_root.get_child_count()-1)

func _layout() -> void:
    var viewport := get_viewport().get_visible_rect().size
    var available := Rect2(Vector2.ZERO,viewport)
    if OS.has_feature("web"):
        var raw: Variant = JavaScriptBridge.eval("(function(){var e=document.createElement('div');e.style.cssText='position:fixed;visibility:hidden;pointer-events:none;padding:env(safe-area-inset-top) env(safe-area-inset-right) env(safe-area-inset-bottom) env(safe-area-inset-left)';document.body.appendChild(e);var c=getComputedStyle(e);var p=[parseFloat(c.paddingLeft)||0,parseFloat(c.paddingTop)||0,parseFloat(c.paddingRight)||0,parseFloat(c.paddingBottom)||0];e.remove();return JSON.stringify(p);})()",true)
        var insets: Variant = JSON.parse_string(str(raw))
        if insets is Array and insets.size()==4:
            var start := Vector2(float(insets[0]),float(insets[1]))
            var end := Vector2(float(insets[2]),float(insets[3]))
            available = Rect2(start,Vector2(maxf(viewport.x-start.x-end.x,1),maxf(viewport.y-start.y-end.y,1)))
    if OS.has_feature("android") and not OS.has_feature("web"):
        var safe := DisplayServer.get_display_safe_area()
        var physical := Vector2(DisplayServer.screen_get_size())
        if physical.x>0 and physical.y>0 and safe.size.x>0 and safe.size.y>0:
            var ratio := viewport/physical
            available = Rect2(Vector2(safe.position)*ratio,Vector2(safe.size)*ratio)
    var factor := clampf(minf(available.size.x/1440.0,available.size.y/810.0),0.70,1.65)*_ui_scale
    _root.position = available.position
    _root.scale = Vector2.ONE*factor
    _root.size = available.size/factor
    var narrow := _root.size.x<1100
    _brand.position = Vector2(26,7)
    _brand.size = Vector2(minf(405,_root.size.x-128) if narrow else 510,94)
    _fullscreen.position = Vector2(_root.size.x-354,20)
    _fullscreen.size = Vector2(326,58)
    _fullscreen.custom_minimum_size.x = 64 if _root.size.x<860 else 326
    if _root.size.x<860:
        _fullscreen.position.x = _root.size.x-92
        _fullscreen.size.x = 64
    _fullscreen.add_theme_font_size_override("font_size",18)
    _header_train.position = Vector2(572,22)
    _header_train.size = Vector2(48,58)
    _step.position = Vector2(639,38)
    _step.visible = _root.size.x>1300 and _screen_key!="splash"
    _header_train.visible = _step.visible
    _back.position = Vector2(36,_root.size.y-111)
    _back.text = "НАЗАД" if narrow else "ВЕРНУТЬСЯ К ВЫБОРУ"
    _back.custom_minimum_size = Vector2(145 if narrow else 320,58)
    _back.size = _back.custom_minimum_size
    _back.add_theme_font_size_override("font_size",17 if narrow else 18)
    _exit.position = Vector2(_root.size.x-184,_root.size.y-36)
    _settings_button.position = Vector2(300,_root.size.y-36)
    _about_button.position = Vector2(474,_root.size.y-36)
    _skyline.position = Vector2(maxf(620,_root.size.x-760),_root.size.y-96)
    _skyline.size = Vector2(maxf(1,minf(700,_root.size.x-620)),92)
    _skyline.visible = _root.size.x>900
    if is_instance_valid(_footer_spacer):
        _footer_spacer.custom_minimum_size.x = 162 if narrow else 338
    _fit_gallery()
    _update_fullscreen_label()

func _set_background(id: String) -> void:
    if _background_tween != null: _background_tween.kill()
    _background_fade.texture = _background.texture
    _background.texture = _textures.get(id) as Texture2D
    _background_fade.modulate.a = 1.0
    _background_tween = create_tween()
    _background_tween.tween_property(_background_fade, "modulate:a", 0.0, 0.01 if _reduced_motion else 0.26)

func _show_screen(key: String) -> void:
    _epoch += 1
    var current_epoch := _epoch
    _screen_key = key
    if _transition != null: _transition.kill()
    if is_instance_valid(_credits_panel): _credits_panel.queue_free()
    if is_instance_valid(_screen):
        _host.remove_child(_screen)
        _screen.queue_free()
    _cards.clear()
    _info = null
    _action = null
    _gallery = null
    _footer_spacer = null
    _launch_note = null
    _mode_next = null
    _close_modal()
    _screen = SCREENS[key].instantiate() as Screen
    Style.full(_screen, _host)
    _step.visible = key != "splash" and _root.size.x > 1300
    _header_train.visible = _step.visible
    _settings_button.visible = key == "mode"
    _about_button.visible = key == "mode"
    _skyline.modulate = Color(Style.GREEN if key=="depot" else Style.BLUE,0.55)
    _back.visible = key in ["depot", "station", "confirmation"]
    _step.text = {"mode":"01  /  РЕЖИМ", "depot":"02  /  ЭЛЕКТРОДЕПО", "station":"02  /  СТАНЦИЯ", "confirmation":"03  /  ВАШ ВЫБОР"}.get(key, "")
    match key:
        "splash": _build_splash()
        "mode":
            _set_background("train")
            _build_modes()
        "depot":
            _set_background("depot_malinovka")
            _build_places(_config.depots, false)
        "station":
            _set_background("malinovka")
            _build_places(_config.stations, true)
        "confirmation":
            _set_background(_selection.place_id)
            _build_confirmation()
    _screen.modulate.a = 0
    _layout()
    await get_tree().process_frame
    if current_epoch != _epoch: return
    _transition = create_tween()
    _transition.tween_property(_screen, "modulate:a", 1.0, 0.01 if _reduced_motion else float(_config.animation.screen_duration_seconds))
    var gap: float = _config.animation.station_interval_seconds if key == "station" else _config.animation.large_interval_seconds
    var duration: float = _config.animation.station_duration_seconds if key == "station" else _config.animation.large_duration_seconds
    for index in _cards.size():
        var reveal_delay: float = 0.0 if _reduced_motion else 0.08 + index * gap
        _cards[index].reveal(reveal_delay, 0.01 if _reduced_motion else duration)
        if not _reduced_motion:
            _play_reveal_after(reveal_delay, current_epoch, key == "station")
    if not _cards.is_empty():
        var focus_target: Card = _cards[0]
        for card in _cards:
            if card.item_id == _selection.place_id: focus_target = card
        focus_target.focus_card()

func _play_reveal_after(delay: float, epoch: int, station: bool) -> void:
    await get_tree().create_timer(delay).timeout
    if is_inside_tree() and epoch == _epoch and is_instance_valid(_sfx):
        _sfx.play("station_reveal" if station else "reveal")

func _build_splash() -> void:
    _screen.title_label.add_theme_font_size_override("font_size", 60)
    _back.hide()
    _step.hide()
    var space := Control.new()
    space.custom_minimum_size.y = 220
    _screen.content.add_child(space)
    _screen.content.add_child(Style.label("ГОРОД ПОД ГОРОДОМ", 18, Style.MUTED))
    var bottom := VBoxContainer.new()
    bottom.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    _screen.footer.add_child(bottom)
    _loading_message = Style.label("Подготовка интерфейса…", 17, Style.MUTED)
    bottom.add_child(_loading_message)
    _progress = ProgressBar.new()
    _progress.custom_minimum_size = Vector2(260, 5)
    _progress.show_percentage = false
    _progress.hide()
    var track_style := StyleBoxFlat.new()
    track_style.bg_color = Color("263549")
    track_style.set_corner_radius_all(3)
    var fill_style := track_style.duplicate() as StyleBoxFlat
    fill_style.bg_color = Style.BLUE
    _progress.add_theme_stylebox_override("background", track_style)
    _progress.add_theme_stylebox_override("fill", fill_style)
    bottom.add_child(_progress)
    _spinner_track = ColorRect.new()
    _spinner_track.color = Color("263549")
    _spinner_track.custom_minimum_size = Vector2(260, 5)
    _spinner_track.clip_contents = true
    bottom.add_child(_spinner_track)
    _spinner_segment = ColorRect.new()
    _spinner_segment.color = Style.BLUE
    _spinner_segment.size = Vector2(160, 5)
    _spinner_track.add_child(_spinner_segment)
    _start_spinner()

func _start_spinner() -> void:
    if _spinner_tween != null: _spinner_tween.kill()
    _spinner_segment.position.x = -160
    _spinner_tween = create_tween().set_loops()
    _spinner_tween.tween_property(_spinner_segment, "position:x", 1600.0, 1.2).from(-160.0)

func _build_modes() -> void:
    var row := HBoxContainer.new()
    row.add_theme_constant_override("separation",22)
    row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    row.size_flags_vertical = Control.SIZE_EXPAND_FILL
    _screen.content.add_child(row)
    for item in _config.modes:
        var card := Card.new()
        row.add_child(card)
        card.configure(item,_textures.get(str(item.image)) as Texture2D)
        card.chosen.connect(_choose_mode)
        _cards.append(card)
    var caption := Style.label("Две роли. Один метрополитен.",20,Style.MUTED)
    caption.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    caption.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    _screen.footer.add_child(caption)
    _mode_next = Style.button("ДАЛЕЕ",true,"red","next")
    _mode_next.custom_minimum_size.x = 300
    _mode_next.disabled = true
    _screen.footer.add_child(_mode_next)
    _mode_next.pressed.connect(_continue_mode)
    if not _selection.mode.is_empty():_choose_mode(_selection.mode)

func _choose_mode(mode: String) -> void:
    if mode not in ["driver","passenger"]:return
    _pending_mode = mode
    for card in _cards:card.set_selected(card.item_id==mode)
    _mode_next.disabled = false

func _continue_mode() -> void:
    if _pending_mode not in ["driver","passenger"]:return
    _selection.clear(_pending_mode)
    _show_screen("depot" if _pending_mode=="driver" else "station")

func _build_places(items: Array, compact: bool) -> void:
    var grid := GridContainer.new()
    grid.columns = int(_config.layout.station_columns) if compact else 2
    grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    grid.size_flags_vertical = Control.SIZE_EXPAND_FILL
    grid.add_theme_constant_override("h_separation",14)
    grid.add_theme_constant_override("v_separation",12)
    _screen.content.add_child(grid)
    if compact:
        _gallery = grid
        _screen.content_scroll.clip_contents = true
        _screen.content_scroll.resized.connect(_fit_gallery)
    for index in items.size():
        var item: Dictionary = items[index].duplicate(true)
        item.tag = ("1 / МОСКОВСКАЯ · %02d"%(index+1)) if compact else "ЭЛЕКТРОДЕПО"
        var card := Card.new()
        grid.add_child(card)
        card.configure(item,_textures.get(str(item.get("image",item.id))) as Texture2D,compact)
        card.chosen.connect(_choose_place)
        _cards.append(card)
    _footer_spacer = Control.new()
    _footer_spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
    _footer_spacer.custom_minimum_size.x = 162 if _root.size.x<1100 else 338
    _screen.footer.add_child(_footer_spacer)
    var info_panel := PanelContainer.new()
    info_panel.add_theme_stylebox_override("panel",Style.box(Color(0.015,0.14,0.08,0.55),Color(Style.GREEN,0.5),1,12))
    info_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    _screen.footer.add_child(info_panel)
    var info_row := HBoxContainer.new()
    info_panel.add_child(info_row)
    info_row.add_child(Style.icon("pin" if compact else "depot",26,Style.GREEN))
    _info = Style.label("Выберите станцию" if compact else "Выберите депо",21,Style.WHITE,false,true)
    _info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    _info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    info_row.add_child(_info)
    _action = Style.button("НАЧАТЬ ИГРУ" if compact else "НАЧАТЬ РЕЙС",true,"green","play")
    _action.custom_minimum_size.x = 310
    _action.disabled = true
    _screen.footer.add_child(_action)
    _action.pressed.connect(_confirm)
    var remembered: String = _remembered[_selection.mode]
    if not remembered.is_empty():_choose_place(remembered)

func _find_place(id: String) -> Dictionary:
    var items: Array = _config.depots if _selection.mode == "driver" else _config.stations
    for item in items:
        if str(item.id) == id: return item
    return {}

func _choose_place(id: String) -> void:
    var item := _find_place(id)
    if item.is_empty(): return
    _selection.choose(str(item.id), str(item.get("line_id", "")), "depot" if _selection.mode == "driver" else "station")
    _remembered[_selection.mode] = id
    for card in _cards: card.set_selected(card.item_id == id)
    _info.text = str(item.title)
    _info.add_theme_color_override("font_color",Style.GREEN)
    if _selection.mode=="driver":_set_background(id)
    _action.disabled = false
    selection_changed.emit(get_selection())

func _confirm() -> void:
    if not _selection.is_complete(): return
    _show_screen("confirmation")
    selection_confirmed.emit(get_selection())

func _build_confirmation() -> void:
    var driver := _selection.mode=="driver"
    _screen.title_label.text = "ПОДГОТОВКА РЕЙСА" if driver else "ПОДГОТОВКА СИМУЛЯТОРА"
    _screen.eyebrow_label.text = "01 / МАШИНИСТ" if driver else "02 / ПАССАЖИР"
    var item := _find_place(_selection.place_id)
    var panel := PanelContainer.new()
    panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    panel.add_theme_stylebox_override("panel",Style.glass(Style.BLUE))
    _screen.content.add_child(panel)
    var body := VBoxContainer.new()
    body.add_theme_constant_override("separation",16)
    panel.add_child(body)
    body.add_child(Style.label("ВЫБОР СОХРАНЁН  ✓",18,Style.GREEN,false,true))
    _summary_row(body,"driver" if driver else "passenger","Режим: "+("Машинист" if driver else "Пассажир"))
    _summary_row(body,"depot" if driver else "pin",("Начало: " if driver else "Место начала: ")+str(item.get("title","")))
    _summary_row(body,"train","Московская линия")
    var separator := ColorRect.new()
    separator.color = Color(Style.BLUE,0.5)
    separator.custom_minimum_size.y = 2
    separator.mouse_filter = Control.MOUSE_FILTER_IGNORE
    body.add_child(separator)
    _summary_row(body,"check","Выбор сохранён" if driver else "Место начала выбрано",Style.GREEN)
    _launch_note = Style.label("Запуск симуляции будет доступен после подключения игры.",20,Style.MUTED)
    _launch_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    body.add_child(_launch_note)
    _footer_spacer = Control.new()
    _footer_spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
    _footer_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    _screen.footer.add_child(_footer_spacer)
    var launch := Style.button("НАЧАТЬ РЕЙС" if driver else "НАЧАТЬ ИГРУ",true,"green","play")
    launch.custom_minimum_size.x = 330
    launch.pressed.connect(_request_launch)
    _screen.footer.add_child(launch)
    if viewer_embedded:
        var preview := Style.button("▶ ПРЕДПРОСМОТР ЗАГРУЗКИ", false, "green", "play")
        preview.pressed.connect(_preview_loading)
        _screen.footer.add_child(preview)

func _go_back() -> void:
    if is_instance_valid(_modal_overlay):
        _close_modal()
        return
    if is_instance_valid(_credits_panel):
        _credits_panel.queue_free()
        return
    match _screen_key:
        "confirmation": _show_screen("depot" if _selection.mode == "driver" else "station")
        "depot", "station": _show_screen("mode")

func _unhandled_input(event: InputEvent) -> void:
    if _launching: return
    if event.is_action_pressed("ui_cancel"):
        _sfx.play("back")
        _go_back()
        get_viewport().set_input_as_handled()

func _toggle_credits() -> void:
    if is_instance_valid(_credits_panel):
        _credits_panel.queue_free()
        return
    _credits_panel = PanelContainer.new()
    _credits_panel.z_index = 30
    Style.full(_credits_panel, _root)
    _credits_panel.offset_left = 32
    _credits_panel.offset_top = 90
    _credits_panel.offset_right = -32
    _credits_panel.offset_bottom = -42
    _credits_panel.add_theme_stylebox_override("panel", Style.box(Style.INK, Color("3b526e"), 1))
    var column := VBoxContainer.new()
    column.add_theme_constant_override("separation", 12)
    _credits_panel.add_child(column)
    var close := Style.button("←  Вернуться к меню")
    close.pressed.connect(_toggle_credits)
    column.add_child(close)
    var scroll := ScrollContainer.new()
    scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
    column.add_child(scroll)
    var text := RichTextLabel.new()
    text.bbcode_enabled = true
    text.fit_content = true
    text.scroll_active = false
    text.custom_minimum_size.x = 600
    text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    text.meta_clicked.connect(func(url: Variant):
        var address := str(url)
        if address.begins_with("https://"): OS.shell_open(address))
    scroll.add_child(text)
    text.append_text("[b]Фотографии и авторы[/b]\n\nШрифт: DejaVu Sans Condensed / Bold / Bold Oblique · [url=https://dejavu-fonts.github.io/License.html]Лицензия[/url]\n\n")
    for source in _credits:
        text.append_text(str(source.title) + "\n" + str(source.author) + " · " + str(source.license) + "\n")
        if not str(source.get("source_url", "")).is_empty():
            text.append_text("[url=" + str(source.source_url) + "]Источник[/url]  ")
        if not str(source.get("license_url", "")).is_empty():
            text.append_text("[url=" + str(source.license_url) + "]Лицензия[/url]")
        text.append_text("\n" + str(source.get("changes", "")) + "\n\n")

func _fit_gallery() -> void:
    if not is_instance_valid(_gallery) or not is_instance_valid(_screen):return
    var available := _screen.content_scroll.size
    if available.y<1:return
    var height := clampf((available.y-58)/3.0,114.0,178.0)
    for card in _cards:
        card.custom_minimum_size = Vector2(192,height)

func _summary_row(parent: Node, icon_name: String, text: String, color: Color = Style.WHITE) -> void:
    var row := HBoxContainer.new()
    row.add_theme_constant_override("separation",16)
    parent.add_child(row)
    row.add_child(Style.icon(icon_name,32,color))
    var label := Style.label(text,25,color,false,true)
    label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    row.add_child(label)

func set_launch_handler(handler: Callable) -> void:
    # Optional host adapter only. This module never supplies a world launcher.
    _launch_handler = handler

func create_world_launcher(host: Node3D, loader: Node, scenes: Dictionary) -> Node:
    var launcher := WorldLauncher.new()
    launcher.configure(host, self, loader, scenes)
    return launcher

func _preview_loading() -> void:
    if _launching or not viewer_embedded: return
    _launching = true
    _root.hide()
    if not _presentation.begin_preview():
        _launching = false
        _root.show()

func _request_launch() -> void:
    if _launching or not _selection.is_complete():return
    if _launch_handler.is_valid():
        _launching = true
        _root.hide()
        if not _presentation.begin(): return
        launch_requested.emit(get_selection())
        # Give the loading canvas a frame before package IO. The confirmation
        # sound keeps playing while music crossfades; no slideshow-cycle delay.
        await get_tree().process_frame
        _launch_handler.call(get_selection())
    else:
        if is_instance_valid(_launch_note):
            _launch_note.text = "Запуск симуляции будет доступен после подключения игры."
        var body := _open_dialog("ИГРА ПОКА НЕ ПОДКЛЮЧЕНА")
        var message := Style.label("Выбор места начала сохранён. Запуск симуляции будет доступен после подключения игры.",23,Style.MUTED)
        message.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
        body.add_child(message)

func world_load_progress(completed: float, total: float, message: String) -> void:
    _presentation.update_progress(completed, total, message)

func world_load_failed(message: String) -> void:
    _presentation.fail(message)

func world_load_finished() -> void:
    await _presentation.finish()

func _return_from_loading() -> void:
    _sfx.play("back")
    _launching = false
    _root.show()
    _presentation.start_menu()

func _toggle_fullscreen() -> void:
    if OS.has_feature("web"):
        JavaScriptBridge.eval("if(document.fullscreenElement){document.exitFullscreen().catch(function(){});}else if(document.documentElement.requestFullscreen){document.documentElement.requestFullscreen().catch(function(){});} null;",true)
    else:
        var full := DisplayServer.window_get_mode()==DisplayServer.WINDOW_MODE_FULLSCREEN
        DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED if full else DisplayServer.WINDOW_MODE_FULLSCREEN)
        _update_fullscreen_label()

func _update_fullscreen_label() -> void:
    var full := bool(JavaScriptBridge.eval("Boolean(document.fullscreenElement)",true)) if OS.has_feature("web") else DisplayServer.window_get_mode()==DisplayServer.WINDOW_MODE_FULLSCREEN
    _fullscreen.text = "" if _root.size.x<860 else "Выйти из всего экрана" if full else "На весь экран"
    if OS.has_feature("web"):
        _fullscreen.disabled = not bool(JavaScriptBridge.eval("Boolean(document.fullscreenEnabled)",true))
        _fullscreen.tooltip_text = "Полноэкранный режим" if not _fullscreen.disabled else "Браузер ограничил полноэкранный режим"

func _exit_tree() -> void:
    if get_tree().node_added.is_connected(_on_menu_node_added):
        get_tree().node_added.disconnect(_on_menu_node_added)
    if OS.has_feature("web") and _fullscreen_callback != null:
        JavaScriptBridge.get_interface("document").removeEventListener("fullscreenchange",_fullscreen_callback)

func _close_modal() -> void:
    if is_instance_valid(_modal_overlay):
        var previous := _modal_overlay
        _modal_overlay = null
        if previous.get_parent()!=null:previous.get_parent().remove_child(previous)
        previous.queue_free()

func _open_dialog(title: String) -> VBoxContainer:
    _close_modal()
    _modal_overlay = Control.new()
    _modal_overlay.z_index = 45
    _modal_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
    Style.full(_modal_overlay,_root)
    var dimmer := ColorRect.new()
    dimmer.color = Color(0.005,0.015,0.025,0.88)
    dimmer.mouse_filter = Control.MOUSE_FILTER_STOP
    Style.full(dimmer,_modal_overlay)
    var panel := PanelContainer.new()
    panel.add_theme_stylebox_override("panel",Style.glass(Style.BLUE))
    Style.full(panel,_modal_overlay)
    panel.offset_left = maxf(32,(_root.size.x-820)*0.5)
    panel.offset_right = -panel.offset_left
    panel.offset_top = 34
    panel.offset_bottom = -34
    var column := VBoxContainer.new()
    column.add_theme_constant_override("separation",18)
    panel.add_child(column)
    var heading := Style.label(title,30,Style.WHITE,true)
    heading.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    column.add_child(heading)
    var scroll := ScrollContainer.new()
    scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
    column.add_child(scroll)
    var body := VBoxContainer.new()
    body.add_theme_constant_override("separation",20)
    body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    scroll.add_child(body)
    var close := Style.button("ВЕРНУТЬСЯ",false,"blue","back")
    close.pressed.connect(_close_modal)
    column.add_child(close)
    return body

func _open_settings() -> void:
    var body := _open_dialog("НАСТРОЙКИ ИНТЕРФЕЙСА")
    var motion := Style.button("Сократить анимации",false,"blue","check")
    motion.toggle_mode = true
    motion.button_pressed = _reduced_motion
    motion.toggled.connect(func(enabled: bool):
        set_reduced_motion(enabled)
        _save_preferences())
    body.add_child(motion)
    var size_label := Style.label("Масштаб интерфейса: %d%%"%roundi(_ui_scale*100),23,Style.WHITE,false,true)
    body.add_child(size_label)
    var scale_control := HSlider.new()
    scale_control.min_value = 0.85
    scale_control.max_value = 1.15
    scale_control.step = 0.05
    scale_control.value = _ui_scale
    scale_control.custom_minimum_size = Vector2(300,52)
    scale_control.add_theme_stylebox_override("slider",Style.box(Color("17384d"),Style.BLUE,1,6))
    scale_control.add_theme_stylebox_override("grabber_area",Style.box(Color("43a71b"),Style.GREEN,1,6))
    body.add_child(scale_control)
    scale_control.value_changed.connect(func(value: float):
        _ui_scale = value
        size_label.text = "Масштаб интерфейса: %d%%"%roundi(value*100)
        _layout()
        _save_preferences())
    var reset := Style.button("Сбросить настройки")
    reset.pressed.connect(func():
        _ui_scale = 1.0
        set_reduced_motion(false)
        _save_preferences()
        _layout()
        _open_settings())
    body.add_child(reset)

func _save_preferences() -> void:
    _preferences.set_value("ui","scale",_ui_scale)
    _preferences.set_value("ui","reduced_motion",_reduced_motion)
    _preferences.save("user://metro_main_menu_ui.cfg")

func _open_about() -> void:
    var body := _open_dialog("МИНСКИЙ МЕТРОПОЛИТЕН 2.0")
    var message := Style.label("СИМУЛЯТОР МЕТРО\n\nДве роли. Один метрополитен.\n\nСамостоятельное главное меню с выбором режима, электродепо и станции. Запуск симуляции ещё не подключён.",24,Style.MUTED)
    message.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    body.add_child(message)
