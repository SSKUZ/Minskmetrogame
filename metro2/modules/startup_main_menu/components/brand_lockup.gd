extends Control
const Style = preload("res://modules/startup_main_menu/components/menu_style.gd")
const MARK = preload("res://modules/startup_main_menu/art/metro_mark.svg")
var _mark: TextureRect
var _name: Label
var _version: Label
var _subtitle: Label
var _rule: Panel

func _ready() -> void:
    mouse_filter = Control.MOUSE_FILTER_IGNORE
    _mark = Style.picture(MARK)
    _mark.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
    add_child(_mark)
    _name = Style.label("МИНСКИЙ\nМЕТРОПОЛИТЕН",28,Style.WHITE,true)
    _name.add_theme_constant_override("line_spacing",-7)
    add_child(_name)
    _version = Style.label("2.0",30,Style.WHITE,true)
    _version.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
    var badge := Style.box(Style.RED,Color("ff7781"),1,7)
    badge.set_content_margin_all(2)
    _version.add_theme_stylebox_override("normal",badge)
    add_child(_version)
    _subtitle = Style.label("С И М У Л Я Т О Р   М Е Т Р О",11,Style.WHITE,false,true)
    add_child(_subtitle)
    _rule = Panel.new()
    _rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
    var edge := Style.box(Style.BLUE,Color.TRANSPARENT,0,1)
    edge.shadow_color = Color(Style.BLUE,0.5)
    edge.shadow_size = 6
    _rule.add_theme_stylebox_override("panel",edge)
    add_child(_rule)
    resized.connect(_layout)
    _layout()

func _layout() -> void:
    var compact := size.x < 480
    var mark_width := 94.0 if compact else 114.0
    var title_size := 23 if compact else 28
    _mark.position = Vector2.ZERO
    _mark.size = Vector2(mark_width,82)
    _name.position = Vector2(mark_width+10,1)
    _name.add_theme_font_size_override("font_size",title_size)
    _name.size = Vector2(maxf(size.x-mark_width-76,1),64)
    _version.position = Vector2(size.x-66,26)
    _version.size = Vector2(64,35)
    _version.add_theme_font_size_override("font_size",25 if compact else 28)
    _subtitle.position = Vector2(mark_width+12,65)
    _subtitle.add_theme_font_size_override("font_size",9 if compact else 11)
    _rule.position = Vector2(10,87)
    _rule.size = Vector2(maxf(size.x-20,1),2)
