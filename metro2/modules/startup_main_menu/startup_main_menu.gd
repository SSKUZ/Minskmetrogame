extends Node3D
## Autonomous UI. Never instantiates a station, train, route or player controller.
## Future host: connect selection_confirmed and read get_selection().
signal selection_changed(selection: Dictionary)
signal selection_confirmed(selection: Dictionary)
signal exit_requested
signal module_prepared

const Style = preload("res://modules/startup_main_menu/components/menu_style.gd")
const Card = preload("res://modules/startup_main_menu/components/menu_card.gd")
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

func _ready() -> void:
    _config = JSON.parse_string(FileAccess.get_file_as_string(CONFIG))
    _credits = JSON.parse_string(FileAccess.get_file_as_string(SOURCES))
    _build_shell()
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
    theme.default_font = preload("res://modules/startup_main_menu/images/interface.ttf")
    theme.default_font_size = 20
    _root.theme = theme
    var solid := ColorRect.new()
    solid.color = Style.INK
    solid.mouse_filter = Control.MOUSE_FILTER_IGNORE
    Style.full(solid, _root)
    _background = Style.picture(null)
    Style.full(_background, _root)
    _background_fade = Style.picture(null)
    Style.full(_background_fade, _root)
    _background_fade.modulate.a = 0
    Style.full(Style.wash(Color(0.025, 0.04, 0.065, 0.88), Color(0.025, 0.04, 0.065, 0.30), false), _root)
    Style.full(Style.wash(Color(0.025, 0.04, 0.065, 0.30), Color(0.025, 0.04, 0.065, 0.97)), _root)
    var top := HBoxContainer.new()
    top.position = Vector2(32, 18)
    top.add_theme_constant_override("separation", 14)
    _root.add_child(top)
    var logo := Style.label("М", 32)
    logo.custom_minimum_size = Vector2(48, 48)
    logo.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
    logo.add_theme_stylebox_override("normal", Style.box(Style.RED, Color.TRANSPARENT, 0, 10))
    top.add_child(logo)
    var brand := VBoxContainer.new()
    top.add_child(brand)
    brand.add_child(Style.label("МИНСКОЕ МЕТРО", 18))
    brand.add_child(Style.label("СИМУЛЯТОР  /  2.0", 12, Style.MUTED))
    _step = Style.label("", 14, Style.MUTED)
    _root.add_child(_step)
    _step.position = Vector2(370, 36)
    _back = Style.button("←  Назад")
    _back.custom_minimum_size.x = 130
    _root.add_child(_back)
    _back.pressed.connect(_go_back)
    _exit = Style.button("К модулям")
    _exit.custom_minimum_size.x = 160
    _exit.visible = viewer_embedded
    _root.add_child(_exit)
    _exit.pressed.connect(func(): exit_requested.emit())
    _host = Control.new()
    _root.add_child(_host)
    _host.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
    _host.offset_left = 40
    _host.offset_right = -40
    _host.offset_top = 100
    _host.offset_bottom = -42
    var credits := LinkButton.new()
    credits.text = "Фотографии и авторы"
    credits.add_theme_font_size_override("font_size", 13)
    credits.add_theme_color_override("font_color", Style.MUTED)
    _root.add_child(credits)
    credits.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT)
    credits.offset_left = 40
    credits.offset_top = -30
    credits.offset_right = 270
    credits.pressed.connect(_toggle_credits)
    var rule := ColorRect.new()
    rule.color = Style.BLUE
    rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
    _root.add_child(rule)
    rule.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
    rule.offset_top = -3

func _layout() -> void:
    var viewport := get_viewport().get_visible_rect().size
    var factor := clampf(minf(viewport.x / float(_config.layout.reference_width), viewport.y / float(_config.layout.reference_height)), 0.70, 1.65)
    _root.scale = Vector2.ONE * factor
    _root.size = viewport / factor
    _back.position = Vector2(_root.size.x - (324 if viewer_embedded else 170), 22)
    _exit.position = Vector2(_root.size.x - 186, 22)
    _step.visible = _root.size.x > 1050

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
    _screen = SCREENS[key].instantiate() as Screen
    Style.full(_screen, _host)
    _step.visible = key != "splash" and _root.size.x > 1050
    _back.visible = key in ["depot", "station", "confirmation"]
    _step.text = {"mode":"01  /  РЕЖИМ", "depot":"02  /  ЭЛЕКТРОДЕПО", "station":"02  /  СТАНЦИЯ", "confirmation":"03  /  ВАШ ВЫБОР"}.get(key, "")
    match key:
        "splash": _build_splash()
        "mode":
            _set_background("train")
            _build_modes()
        "depot":
            _set_background("")
            _build_places(_config.depots, false)
        "station":
            _set_background("malinovka")
            _build_places(_config.stations, true)
        "confirmation":
            _set_background(_selection.place_id)
            _build_confirmation()
    _screen.modulate.a = 0
    await get_tree().process_frame
    if current_epoch != _epoch: return
    _transition = create_tween()
    _transition.tween_property(_screen, "modulate:a", 1.0, 0.01 if _reduced_motion else float(_config.animation.screen_duration_seconds))
    var gap: float = _config.animation.station_interval_seconds if key == "station" else _config.animation.large_interval_seconds
    var duration: float = _config.animation.station_duration_seconds if key == "station" else _config.animation.large_duration_seconds
    for index in _cards.size():
        _cards[index].reveal(0.0 if _reduced_motion else 0.08 + index * gap, 0.01 if _reduced_motion else duration)
    if not _cards.is_empty():
        var focus_target: Card = _cards[0]
        for card in _cards:
            if card.item_id == _selection.place_id: focus_target = card
        focus_target.focus_card()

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
    row.add_theme_constant_override("separation", 22)
    row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    _screen.content.add_child(row)
    for item in _config.modes:
        var card := Card.new()
        row.add_child(card)
        card.configure(item, _textures.get(str(item.image)) as Texture2D)
        card.chosen.connect(_choose_mode)
        _cards.append(card)
    _screen.footer.add_child(Style.label("Две роли. Один метрополитен.", 18, Style.MUTED))

func _choose_mode(mode: String) -> void:
    _selection.clear(mode)
    _show_screen("depot" if mode == "driver" else "station")

func _build_places(items: Array, compact: bool) -> void:
    var grid := GridContainer.new()
    grid.columns = int(_config.layout.station_columns) if compact else 2
    grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    grid.add_theme_constant_override("h_separation", 16)
    grid.add_theme_constant_override("v_separation", 14)
    _screen.content.add_child(grid)
    for index in items.size():
        var item: Dictionary = items[index].duplicate(true)
        item.tag = ("1  /  МОСКОВСКАЯ  ·  %02d" % (index + 1)) if compact else "ЭЛЕКТРОДЕПО"
        var card := Card.new()
        grid.add_child(card)
        card.configure(item, _textures.get(str(item.get("image", item.id))) as Texture2D, compact)
        card.chosen.connect(_choose_place)
        _cards.append(card)
    _info = Style.label("Выберите станцию" if compact else "Выберите электродепо", 20)
    _info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    _info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    _screen.footer.add_child(_info)
    _action = Style.button("НАЧАТЬ ПУТЕШЕСТВИЕ" if compact else "НАЧАТЬ РЕЙС", true)
    _action.custom_minimum_size.x = 310
    _action.disabled = true
    _screen.footer.add_child(_action)
    _action.pressed.connect(_confirm)
    var remembered: String = _remembered[_selection.mode]
    if not remembered.is_empty(): _choose_place(remembered)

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
    _action.disabled = false
    selection_changed.emit(get_selection())

func _confirm() -> void:
    if not _selection.is_complete(): return
    _show_screen("confirmation")
    selection_confirmed.emit(get_selection())

func _build_confirmation() -> void:
    var driver := _selection.mode == "driver"
    _screen.title_label.text = "ПОДГОТОВКА РЕЙСА" if driver else "ПОДГОТОВКА ПУТЕШЕСТВИЯ"
    var item := _find_place(_selection.place_id)
    var panel := PanelContainer.new()
    panel.custom_minimum_size = Vector2(680, 260)
    panel.add_theme_stylebox_override("panel", Style.box(Color(0.06, 0.10, 0.16, 0.93), Color("3b526e"), 1))
    _screen.content.add_child(panel)
    var content := VBoxContainer.new()
    content.add_theme_constant_override("separation", 18)
    panel.add_child(content)
    content.add_child(Style.label("ВЫБОР СОХРАНЁН  ✓", 16, Style.BLUE))
    content.add_child(Style.label("Режим: " + ("Машинист" if driver else "Пассажир"), 24))
    var place := Style.label("Место начала: " + str(item.get("title", "")), 30)
    place.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    content.add_child(place)
    content.add_child(Style.label("Московская линия", 19, Style.MUTED))
    var note := Style.label("Место начала выбрано. Запуск путешествия будет доступен после подключения игры.", 18, Style.MUTED)
    note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    content.add_child(note)
    var button := Style.button("ВЕРНУТЬСЯ К ВЫБОРУ", true)
    button.custom_minimum_size.x = 320
    _screen.footer.add_child(button)
    button.pressed.connect(_go_back)

func _go_back() -> void:
    if is_instance_valid(_credits_panel):
        _credits_panel.queue_free()
        return
    match _screen_key:
        "confirmation": _show_screen("depot" if _selection.mode == "driver" else "station")
        "depot", "station": _show_screen("mode")

func _unhandled_input(event: InputEvent) -> void:
    if event.is_action_pressed("ui_cancel"):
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
    text.append_text("[b]Фотографии и авторы[/b]\n\nШрифт: DejaVu Sans Condensed · [url=https://dejavu-fonts.github.io/License.html]Лицензия[/url]\n\n")
    for source in _credits:
        text.append_text(str(source.title) + "\n" + str(source.author) + " · " + str(source.license) + "\n")
        if not str(source.get("source_url", "")).is_empty():
            text.append_text("[url=" + str(source.source_url) + "]Источник[/url]  ")
        if not str(source.get("license_url", "")).is_empty():
            text.append_text("[url=" + str(source.license_url) + "]Лицензия[/url]")
        text.append_text("\n" + str(source.get("changes", "")) + "\n\n")
