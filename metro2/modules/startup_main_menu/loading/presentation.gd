extends CanvasLayer
## Presentation only: readiness and measured progress belong to the existing host.
signal return_requested
const CONFIG := "res://modules/startup_main_menu/loading/presentation.json"
const Style = preload("res://modules/startup_main_menu/components/menu_style.gd")
var settings: Dictionary = {}
var _menu: AudioStreamPlayer
var _music: AudioStreamPlayer
var _audio_fade: Tween
var _image_fade: Tween
var _root: Control
var _frame: Control
var _front: TextureRect
var _next: TextureRect
var _bar: ProgressBar
var _percent: Label
var _status: Label
var _back: Button
var _cache: Dictionary = {}
var _index := 0
var _elapsed := 0.0
var _active := false
var _failed := false
var _finished := false
var _target := 0.0
var _measured := false
var _preview := false

func _ready() -> void:
    layer = 40
    settings = JSON.parse_string(FileAccess.get_file_as_string(CONFIG))
    _menu = _player(str(settings.menu_music))
    _music = _player(str(settings.loading_music))
    _build()
    get_viewport().size_changed.connect(_layout)
    _layout()
    start_menu()

func _player(path: String) -> AudioStreamPlayer:
    var player := AudioStreamPlayer.new()
    var stream := load(path) as AudioStreamOggVorbis
    if stream != null:
        stream.loop = true
        stream.loop_offset = 0.0
    player.stream = stream
    player.volume_db = -60.0
    add_child(player)
    return player

func start_menu() -> void:
    _finished = false
    _active = false
    _preview = false
    _root.hide()
    if _audio_fade != null: _audio_fade.kill()
    _music.stop()
    _menu.volume_db = float(settings.menu_volume_db)
    if not _menu.playing and _menu.stream != null: _menu.play()

func _input(event: InputEvent) -> void:
    # Godot's Web audio backend resumes its context on a trusted gesture.
    # If playback was rejected, retry only the active stream on that gesture.
    if _finished: return
    if event is InputEventMouseButton or event is InputEventScreenTouch or event is InputEventKey:
        if not event.is_pressed(): return
        var player := _music if _active else _menu
        if not player.playing and player.stream != null: player.play()

func begin_preview() -> bool:
    if not begin(): return false
    _preview = true
    _bar.hide()
    _bar.indeterminate = false
    _percent.text = "ПРЕДПРОСМОТР ЗАГРУЗОЧНОГО ЭКРАНА"
    _status.text = "Слайд-шоу и музыка · без загрузки игрового мира"
    _back.show()
    return true

func begin() -> bool:
    _finished = false
    _failed = false
    _preview = false
    _active = true
    _bar.show()
    _elapsed = 0.0
    _index = 0
    _target = 0.0
    _bar.value = 0.0
    _back.hide()
    _front.modulate.a = 1.0
    _next.modulate.a = 0.0
    _front.texture = _texture(0)
    _root.modulate.a = 1.0
    _root.show()
    update_progress(0, 0, "Подготовка игрового мира…")
    if _audio_fade != null: _audio_fade.kill()
    _music.volume_db = -60.0
    if _music.stream != null and not _music.playing: _music.play()
    _audio_fade = create_tween().set_parallel(true)
    _audio_fade.tween_property(_menu, "volume_db", -60.0, float(settings.music_fade_seconds))
    _audio_fade.tween_property(_music, "volume_db", float(settings.loading_volume_db), float(settings.music_fade_seconds))
    _audio_fade.chain().tween_callback(_menu.stop)
    if settings.slides.size() != 10 or _front.texture == null:
        fail("Не удалось прочитать утверждённые фотографии загрузки.")
        return false
    return true

func _texture(index: int) -> Texture2D:
    var path: String = str(settings.slides[index].path)
    if not _cache.has(path): _cache[path] = load(path) as Texture2D
    return _cache[path] as Texture2D

func _process(delta: float) -> void:
    if not _active or _failed: return
    # Smoothing never runs ahead of measured work and never manufactures 100%.
    if _measured: _bar.value = minf(_target, move_toward(_bar.value, _target, delta * 80.0))
    _elapsed += delta
    if _elapsed < float(settings.slide_seconds): return
    _elapsed = fmod(_elapsed, float(settings.slide_seconds))
    _index = (_index + 1) % settings.slides.size()
    var texture := _texture(_index)
    if texture == null:
        fail("Не удалось прочитать фотографию %d." % (_index + 1))
        return
    _next.texture = texture
    _next.modulate.a = 0.0
    # Keep the old image opaque beneath the new one: no black midpoint.
    if _image_fade != null: _image_fade.kill()
    _image_fade = create_tween()
    _image_fade.tween_property(_next, "modulate:a", 1.0, float(settings.crossfade_seconds))
    _image_fade.tween_callback(func():
        _front.texture = texture
        _next.modulate.a = 0.0)

func update_progress(completed: float, total: float, message: String) -> void:
    if not _active or _failed or _preview: return
    _status.text = message
    _measured = total > 0.0
    _bar.show_percentage = false
    _bar.indeterminate = not _measured
    if _measured:
        _target = clampf(completed / total * 100.0, 0.0, 99.0)
        if _bar.value > _target: _bar.value = _target
        _percent.text = "Загрузка ресурсов — %d%%" % floori(_target)
    else:
        _percent.text = "Загрузка игрового мира…"

func finish() -> void:
    _finished = true
    _active = false
    _bar.indeterminate = false
    _bar.value = 100.0
    _percent.text = "Загрузка игрового мира — 100%"
    _status.text = "Готово"
    if _image_fade != null: _image_fade.kill()
    if _audio_fade != null: _audio_fade.kill()
    var fade := create_tween().set_parallel(true)
    fade.tween_property(_music, "volume_db", -60.0, float(settings.music_fade_seconds))
    fade.tween_property(_root, "modulate:a", 0.0, float(settings.music_fade_seconds))
    await fade.finished
    _music.stop()
    _root.hide()

func fail(message: String) -> void:
    _failed = true
    _bar.indeterminate = false
    _percent.text = "Не удалось загрузить игровой мир"
    _status.text = message
    _back.show()
    if _image_fade != null: _image_fade.kill()
    if _audio_fade != null: _audio_fade.kill()
    _audio_fade = create_tween()
    _audio_fade.tween_property(_music, "volume_db", -60.0, float(settings.music_fade_seconds))
    _audio_fade.tween_callback(_music.stop)

func _build() -> void:
    _root = Control.new()
    var theme := Theme.new()
    theme.default_font = Style.BODY
    theme.default_font_size = 28
    _root.theme = theme
    add_child(_root)
    _root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
    var backdrop := ColorRect.new()
    backdrop.color = Color("03080e")
    _root.add_child(backdrop)
    backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
    _frame = Control.new()
    _root.add_child(_frame)
    for i in 2:
        var photo := TextureRect.new()
        photo.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
        photo.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
        photo.mouse_filter = Control.MOUSE_FILTER_IGNORE
        _frame.add_child(photo)
        photo.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
        if i == 0: _front = photo
        else: _next = photo
    var panel := PanelContainer.new()
    panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
    _frame.add_child(panel)
    panel.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
    panel.offset_left = 36
    panel.offset_right = -36
    panel.offset_top = -170
    panel.offset_bottom = -24
    var glass := StyleBoxFlat.new()
    glass.bg_color = Color(0.01, 0.025, 0.04, 0.88)
    glass.content_margin_left = 20
    glass.content_margin_right = 20
    glass.content_margin_top = 12
    glass.content_margin_bottom = 12
    glass.set_corner_radius_all(8)
    panel.add_theme_stylebox_override("panel", glass)
    var column := VBoxContainer.new()
    column.add_theme_constant_override("separation", 8)
    panel.add_child(column)
    _percent = Label.new()
    _percent.add_theme_font_size_override("font_size", 30)
    column.add_child(_percent)
    _bar = ProgressBar.new()
    _bar.custom_minimum_size.y = 8
    _bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
    var track := StyleBoxFlat.new()
    track.bg_color = Color(0.04, 0.10, 0.08, 0.85)
    track.set_corner_radius_all(4)
    _bar.add_theme_stylebox_override("background", track)
    var fill := StyleBoxFlat.new()
    fill.bg_color = Color("76ff13")
    fill.set_corner_radius_all(4)
    fill.shadow_color = Color(0.36, 1.0, 0.08, 0.35)
    fill.shadow_size = 5
    _bar.add_theme_stylebox_override("fill", fill)
    column.add_child(_bar)
    _status = Label.new()
    _status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    _status.add_theme_font_size_override("font_size", 26)
    column.add_child(_status)
    _back = Button.new()
    _back.text = "Вернуться к выбору"
    _back.custom_minimum_size.y = 64
    _back.add_theme_font_size_override("font_size", 28)
    _back.pressed.connect(func(): return_requested.emit())
    column.add_child(_back)
    _root.hide()

func _layout() -> void:
    var viewport := get_viewport().get_visible_rect().size
    # A logical 1600x900 frame fits any viewport without cropping the artwork.
    var factor := minf(viewport.x / 1600.0, viewport.y / 900.0)
    _frame.size = Vector2(1600, 900)
    _frame.scale = Vector2.ONE * factor
    _frame.position = (viewport - _frame.size * factor) * 0.5
