extends VBoxContainer
const Style = preload("res://modules/startup_main_menu/components/menu_style.gd")
@export var eyebrow := "МИНСКИЙ МЕТРОПОЛИТЕН"
@export var heading := ""
@export var caption := ""
var content: VBoxContainer
var footer: HBoxContainer
var title_label: Label
var content_scroll: ScrollContainer
var caption_label: Label
var eyebrow_label: Label

func _ready() -> void:
    add_theme_constant_override("separation",10)
    eyebrow_label = Style.label(eyebrow,17,Style.BLUE,false,true)
    add_child(eyebrow_label)
    title_label = Style.label(heading,43,Style.WHITE,true)
    title_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    add_child(title_label)
    caption_label = Style.label(caption,21,Style.MUTED)
    caption_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    caption_label.visible = not caption.is_empty()
    add_child(caption_label)
    content_scroll = ScrollContainer.new()
    content_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
    content_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    content_scroll.follow_focus = true
    content_scroll.add_theme_stylebox_override("panel",Style.box(Color.TRANSPARENT))
    add_child(content_scroll)
    content = VBoxContainer.new()
    content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    content.size_flags_vertical = Control.SIZE_EXPAND_FILL
    content.add_theme_constant_override("separation",14)
    content_scroll.add_child(content)
    footer = HBoxContainer.new()
    footer.add_theme_constant_override("separation",16)
    footer.custom_minimum_size.y = 68
    add_child(footer)
