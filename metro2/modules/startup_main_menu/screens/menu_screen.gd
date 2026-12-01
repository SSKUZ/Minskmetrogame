extends VBoxContainer
const Style = preload("res://modules/startup_main_menu/components/menu_style.gd")
@export var eyebrow := "МИНСКИЙ МЕТРОПОЛИТЕН"
@export var heading := ""
@export var caption := ""
var content: VBoxContainer
var footer: HBoxContainer
var title_label: Label

func _ready() -> void:
    add_theme_constant_override("separation", 12)
    add_child(Style.label(eyebrow, 14, Style.BLUE))
    title_label = Style.label(heading, 36)
    title_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    add_child(title_label)
    var description := Style.label(caption, 18, Style.MUTED)
    description.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    add_child(description)
    var scroll := ScrollContainer.new()
    scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
    scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    scroll.follow_focus = true
    add_child(scroll)
    content = VBoxContainer.new()
    content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    content.add_theme_constant_override("separation", 14)
    scroll.add_child(content)
    footer = HBoxContainer.new()
    footer.add_theme_constant_override("separation", 18)
    footer.custom_minimum_size.y = 68
    add_child(footer)
