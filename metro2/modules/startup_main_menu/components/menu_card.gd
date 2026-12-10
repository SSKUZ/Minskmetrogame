extends Control
## One real Button per card; every decorative child ignores pointer input.
signal chosen(id: String)
const Style = preload("res://modules/startup_main_menu/components/menu_style.gd")
const PHOTO_SHADER = preload("res://modules/startup_main_menu/components/card_photo.gdshader")
var item_id := ""
var selected := false
var _button: Button
var _mark: TextureRect
var _title: Label
var _ribbon: PanelContainer
var _frame: Panel
var _photo_material: ShaderMaterial
var _motion: Tween
var _compact := false
var _accent := Style.BLUE

func configure(data: Dictionary, texture: Texture2D, compact: bool = false) -> void:
    item_id = str(data.id)
    _compact = compact
    _accent = Style.BLUE if compact else Style.GREEN if item_id == "driver" or item_id.begins_with("depot") else Style.BLUE
    custom_minimum_size = Vector2(192,124) if compact else Vector2(380,320)
    size_flags_horizontal = Control.SIZE_EXPAND_FILL
    size_flags_vertical = Control.SIZE_EXPAND_FILL
    _button = Button.new()
    _button.tooltip_text = str(data.title)+"\n"+str(data.get("description",""))
    _button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
    _button.clip_contents = false
    _button.add_theme_stylebox_override("normal",Style.box(Style.INK))
    _button.add_theme_stylebox_override("hover",Style.box(Style.INK))
    _button.add_theme_stylebox_override("pressed",Style.box(Style.INK))
    _button.add_theme_stylebox_override("focus",Style.box(Color.TRANSPARENT,Style.WHITE,2,22))
    Style.full(_button,self)
    var photo := Style.picture(texture)
    photo.stretch_mode = TextureRect.STRETCH_SCALE
    Style.full(photo,_button)
    if texture != null:
        _photo_material = ShaderMaterial.new()
        _photo_material.shader = PHOTO_SHADER
        _photo_material.set_shader_parameter("image_size",texture.get_size())
        _photo_material.set_shader_parameter("focus",Vector2(0.5,float(data.get("image_focus_y",0.5))))
        _photo_material.set_shader_parameter("preserve_portrait",str(data.get("image_fit",""))=="contain")
        photo.material = _photo_material
        _button.resized.connect(_fit_photo)
        _fit_photo()
    var body := VBoxContainer.new()
    body.mouse_filter = Control.MOUSE_FILTER_IGNORE
    body.add_theme_constant_override("separation",compact_int(3,8))
    Style.full(body,_button)
    body.offset_left = 17 if compact else 24
    body.offset_right = -48 if compact else -78
    body.offset_top = 10 if compact else 18
    body.offset_bottom = -12 if compact else -22
    var badge := HBoxContainer.new()
    badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
    body.add_child(badge)
    if not compact:
        badge.add_child(Style.icon("driver" if item_id=="driver" else "passenger" if item_id=="passenger" else "depot",28,_accent))
    var tag := Style.label(str(data.get("tag","")),13 if compact else 16,Style.WHITE,false,true)
    badge.add_child(tag)
    var space := Control.new()
    space.mouse_filter = Control.MOUSE_FILTER_IGNORE
    space.size_flags_vertical = Control.SIZE_EXPAND_FILL
    body.add_child(space)
    var title_text := str(data.title)
    if item_id=="depot": title_text = "«УРУЧЬЕ»"
    if item_id=="depot_malinovka": title_text = "«МАЛИНОВКА»"
    _title = Style.label(title_text,20 if compact else 34,Style.WHITE,not compact,compact)
    _title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    if compact:
        body.add_child(_title)
    else:
        _ribbon = PanelContainer.new()
        _ribbon.mouse_filter = Control.MOUSE_FILTER_IGNORE
        body.add_child(_ribbon)
        _ribbon.add_child(_title)
    var description := str(data.get("description",""))
    if not compact and not description.is_empty():
        var caption := Style.label(description,19,Style.WHITE)
        caption.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
        body.add_child(caption)
    _mark = Style.icon("check",compact_int(28,48),Style.GREEN)
    _button.add_child(_mark)
    _mark.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT)
    _mark.offset_left = -44 if compact else -70
    _mark.offset_top = -42 if compact else -70
    _mark.offset_right = -12 if compact else -18
    _mark.offset_bottom = -10 if compact else -18
    _mark.visible = false
    _frame = Panel.new()
    _frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
    _frame.z_index = 4
    Style.full(_frame,_button)
    _refresh_style()
    _button.pressed.connect(func():chosen.emit(item_id))
    _button.mouse_entered.connect(func():_hover(true))
    _button.mouse_exited.connect(func():_hover(false))
    _button.focus_entered.connect(func():_hover(true))
    _button.focus_exited.connect(func():_hover(false))

func compact_int(small: int, large: int) -> int:
    return small if _compact else large

func _fit_photo() -> void:
    if _photo_material != null:
        _photo_material.set_shader_parameter("rect_size",Vector2(maxf(_button.size.x,1),maxf(_button.size.y,1)))

func set_selected(value: bool) -> void:
    selected = value
    _mark.visible = value
    _refresh_style()

func _refresh_style() -> void:
    var edge := Style.GREEN if selected else Color("9cd7f0")
    var outline := Style.glass(edge,selected)
    outline.bg_color = Color.TRANSPARENT
    outline.set_border_width_all(3 if selected else 2)
    _frame.add_theme_stylebox_override("panel",outline)
    _title.add_theme_color_override("font_color",Style.GREEN if selected and _compact else Style.WHITE)
    if _ribbon != null:
        var ribbon_fill := Color(0.02,0.22,0.03,0.90) if selected else Color(0.015,0.1,0.18,0.90)
        _ribbon.add_theme_stylebox_override("panel",Style.box(ribbon_fill,Style.GREEN if selected else _accent,1,8))

func _hover(value: bool) -> void:
    if _motion != null and _motion.is_running():return
    create_tween().tween_property(_frame,"modulate",Color(1.2,1.2,1.2) if value else Color.WHITE,0.12)

func reveal(delay: float, duration: float) -> void:
    _button.modulate.a = 0
    _button.position = Vector2(22,18)
    _button.pivot_offset = size*0.5
    _button.scale = Vector2(0.97,0.97)
    _motion = create_tween()
    _motion.set_parallel(true)
    _motion.tween_property(_button,"modulate:a",1.0,duration).set_delay(delay)
    _motion.tween_property(_button,"position",Vector2.ZERO,duration).set_delay(delay).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
    _motion.tween_property(_button,"scale",Vector2.ONE,duration).set_delay(delay).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)

func focus_card() -> void:
    _button.grab_focus()
