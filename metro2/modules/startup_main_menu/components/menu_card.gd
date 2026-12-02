extends Control
## Container owns this slot; only the inner button is animated.
signal chosen(id: String)
const Style = preload("res://modules/startup_main_menu/components/menu_style.gd")
var item_id := ""
var selected := false
var _button: Button
var _mark: Label
var _motion: Tween
var _accent := Style.BLUE

func configure(data: Dictionary, texture: Texture2D, compact: bool = false) -> void:
    item_id = str(data.id)
    _accent = Color(str(data.get("color", "529fff")))
    custom_minimum_size = Vector2(232, 146) if compact else Vector2(480, 340)
    size_flags_horizontal = Control.SIZE_EXPAND_FILL
    _button = Button.new()
    _button.text = ""
    _button.tooltip_text = str(data.title) + "\n" + str(data.get("description", ""))
    _button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
    _button.clip_contents = true
    Style.full(_button, self)
    var photo := Style.picture(texture)
    Style.full(photo, _button)
    if texture != null and data.has("image_focus_y"):
        # Preserve the selected portrait source while framing its subject in a wide card.
        photo.set_anchors_preset(Control.PRESET_TOP_LEFT)
        var image_size := texture.get_size()
        var focus_y := clampf(float(data.image_focus_y), 0.0, 1.0)
        var align_photo := func():
            var factor := maxf(_button.size.x / image_size.x, _button.size.y / image_size.y)
            photo.size = image_size * factor
            photo.position = (_button.size - photo.size) * Vector2(0.5, focus_y)
        _button.resized.connect(align_photo)
        align_photo.call()
    if texture == null:
        var neutral := ColorRect.new()
        neutral.color = Color("1b2b40")
        neutral.mouse_filter = Control.MOUSE_FILTER_IGNORE
        Style.full(neutral, _button)
        var symbol := Style.label(str(data.get("fallback_symbol", "М")), 70 if compact else 130, Color("304762"))
        symbol.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
        symbol.vertical_alignment = VERTICAL_ALIGNMENT_TOP
        Style.full(symbol, _button)
        symbol.offset_right = -24
    Style.full(Style.wash(Color(0.02, 0.04, 0.07, 0.03), Color(0.02, 0.04, 0.07, 0.97)), _button)
    var stripe := ColorRect.new()
    stripe.color = _accent
    stripe.mouse_filter = Control.MOUSE_FILTER_IGNORE
    _button.add_child(stripe)
    stripe.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
    stripe.offset_top = 0
    stripe.offset_bottom = 4
    var content := VBoxContainer.new()
    content.mouse_filter = Control.MOUSE_FILTER_IGNORE
    _button.add_child(content)
    content.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
    content.offset_left = 20
    content.offset_right = -20
    content.offset_top = 14
    content.offset_bottom = -18
    var tag := Style.label(str(data.get("tag", "")), 14, Style.MUTED)
    content.add_child(tag)
    var space := Control.new()
    space.mouse_filter = Control.MOUSE_FILTER_IGNORE
    space.size_flags_vertical = Control.SIZE_EXPAND_FILL
    content.add_child(space)
    var title := Style.label(str(data.title), 20 if compact else 34)
    title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    title.custom_minimum_size.x = 180 if compact else 360
    content.add_child(title)
    var description := str(data.get("description", ""))
    if not description.is_empty() and not compact:
        var caption := Style.label(description, 19, Style.MUTED)
        caption.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
        content.add_child(caption)
    _mark = Style.label("ВЫБРАНО  ✓", 14, _accent)
    _mark.visible = false
    content.add_child(_mark)
    _refresh_style()
    _button.pressed.connect(func(): chosen.emit(item_id))
    _button.mouse_entered.connect(func(): _hover(true))
    _button.mouse_exited.connect(func(): _hover(false))
    _button.focus_entered.connect(func(): _hover(true))
    _button.focus_exited.connect(func(): _hover(false))

func set_selected(value: bool) -> void:
    selected = value
    _mark.visible = value
    _refresh_style()

func _refresh_style() -> void:
    _button.add_theme_stylebox_override("normal", Style.box(Style.PANEL, _accent if selected else Color("37465a"), 3 if selected else 1))
    _button.add_theme_stylebox_override("hover", Style.box(Color("20324a"), _accent, 2))
    _button.add_theme_stylebox_override("pressed", Style.box(Color("304c6c"), Color.WHITE, 2))
    _button.add_theme_stylebox_override("focus", Style.box(Color.TRANSPARENT, Color.WHITE, 2))
    # The border is above the photograph; button background is behind children.
    var frame := _button.get_node_or_null("SelectionFrame") as Panel
    if frame == null:
        frame = Panel.new()
        frame.name = "SelectionFrame"
        frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
        Style.full(frame, _button)
    frame.add_theme_stylebox_override("panel", Style.box(Color.TRANSPARENT, _accent if selected else Color("53657a"), 3 if selected else 1))

func _hover(value: bool) -> void:
    if _motion != null and _motion.is_running(): return
    var tween := create_tween()
    tween.tween_property(_button, "modulate", Color(1.09, 1.09, 1.09) if value else Color.WHITE, 0.12)

func reveal(delay: float, duration: float) -> void:
    _button.modulate.a = 0
    _button.position = Vector2(22, 18)
    _button.pivot_offset = size * 0.5
    _button.scale = Vector2(0.97, 0.97)
    _motion = create_tween()
    _motion.set_parallel(true)
    _motion.tween_property(_button, "modulate:a", 1.0, duration).set_delay(delay)
    _motion.tween_property(_button, "position", Vector2.ZERO, duration).set_delay(delay).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
    _motion.tween_property(_button, "scale", Vector2.ONE, duration).set_delay(delay).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)

func focus_card() -> void:
    _button.grab_focus()
