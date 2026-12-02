extends CanvasLayer
## Opt-in overlay for the integrated game; never modifies cab or menu scenes.
var core: Node
var permission: Label
var warning: Label
var completion: PanelContainer
var shade: ColorRect
var _tween: Tween
var _blink: Tween
var _allowed: bool = false
func configure(session: Node) -> void:
    core = session
    layer = 80
    var root: Control = Control.new()
    root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
    root.mouse_filter = Control.MOUSE_FILTER_IGNORE
    add_child(root)
    permission = Label.new()
    permission.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
    permission.offset_top = 18
    permission.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
    permission.text = "РАЗРЕШЕНО СЛЕДОВАНИЕ В ДЕПО"
    permission.add_theme_color_override("font_color", Color(0.35,1,0.5))
    permission.add_theme_color_override("font_shadow_color", Color(0.1,1,0.3,0.7))
    permission.add_theme_constant_override("shadow_outline_size", 8)
    permission.add_theme_font_size_override("font_size", 22)
    root.add_child(permission)
    permission.hide()
    warning = Label.new()
    warning.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
    warning.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
    warning.add_theme_font_size_override("font_size", 24)
    root.add_child(warning)
    warning.hide()
    completion = PanelContainer.new()
    completion.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
    completion.position = Vector2(-190,-130)
    completion.custom_minimum_size = Vector2(380,260)
    root.add_child(completion)
    var list: VBoxContainer = VBoxContainer.new()
    completion.add_child(list)
    var title: Label = Label.new()
    title.text = "РЕЙС ЗАВЕРШЁН"
    title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
    list.add_child(title)
    for item in [["Продолжить машинистом",core.continue_driver],["Выбрать другой режим",core.choose_mode],["Завершить игру",core.end_session]]:
        var button: Button = Button.new()
        button.text = item[0]
        button.custom_minimum_size.y = 56
        var action: Callable = item[1]
        button.pressed.connect(func():
            if action.call() == true: completion.hide())
        list.add_child(button)
    completion.hide()
    shade = ColorRect.new()
    shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
    shade.color = Color.BLACK
    shade.modulate.a = 0
    shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
    root.add_child(shade)
    core.event.connect(_event)
    set_process(true)
func _event(kind: String, data: Dictionary) -> void:
    if kind == "depot_permission":
        _allowed = bool(data.get("allowed", false))
        if is_instance_valid(_blink): _blink.kill()
        permission.modulate.a = 1
        permission.visible = _allowed and core.modes.mode == "driver"
        if permission.visible:
            _blink = create_tween().set_loops(3)
            _blink.tween_property(permission,"modulate:a",0.35,0.16)
            _blink.tween_property(permission,"modulate:a",1.0,0.16)
    if kind == "inspection_warning": warning.show()
    if kind == "inspection_warning_cleared": warning.hide()
    if kind == "completion_menu": completion.show()
    if kind == "session_ended":
        completion.hide()
        permission.hide()
        warning.hide()
func _process(_delta: float) -> void:
    if not is_instance_valid(core): return
    permission.visible = _allowed and core.modes.mode == "driver"
    if warning.visible:
        var value: Dictionary = core.inspection.snapshot()
        warning.text = "Конечная станция. Пожалуйста, покиньте вагон\n%d" % ceili(float(value.warning_left))
func fade(data: Dictionary) -> bool:
    if not is_instance_valid(shade): return false
    if is_instance_valid(_tween): _tween.kill()
    var opaque: bool = bool(data.get("opaque", true))
    shade.mouse_filter = Control.MOUSE_FILTER_STOP
    _tween = create_tween()
    _tween.tween_property(shade,"modulate:a",1.0 if opaque else 0.0,0.45)
    if not opaque: _tween.tween_callback(func(): shade.mouse_filter = Control.MOUSE_FILTER_IGNORE)
    return true
func evidence() -> Dictionary:
    return {"screen_opaque":shade.modulate.a >= 0.999,"screen_clear":shade.modulate.a <= 0.001}
