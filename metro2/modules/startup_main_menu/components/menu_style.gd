extends RefCounted

const INK := Color("0b111c")
const PANEL := Color("152131")
const WHITE := Color("f5f7fb")
const MUTED := Color("aab9cc")
const BLUE := Color("529fff")
const RED := Color("dc354a")

static func box(fill: Color, border: Color = Color.TRANSPARENT, width: int = 0, radius: int = 16) -> StyleBoxFlat:
    var result := StyleBoxFlat.new()
    result.bg_color = fill
    result.border_color = border
    result.set_border_width_all(width)
    result.set_corner_radius_all(radius)
    result.content_margin_left = 22
    result.content_margin_right = 22
    result.content_margin_top = 14
    result.content_margin_bottom = 14
    return result

static func label(text: String, font_size: int = 22, color: Color = WHITE) -> Label:
    var node := Label.new()
    node.text = text
    node.add_theme_font_size_override("font_size", font_size)
    node.add_theme_color_override("font_color", color)
    node.mouse_filter = Control.MOUSE_FILTER_IGNORE
    return node

static func button(text: String, primary: bool = false) -> Button:
    var node := Button.new()
    node.text = text
    node.custom_minimum_size = Vector2(188, 58)
    node.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
    node.add_theme_font_size_override("font_size", 19)
    node.add_theme_stylebox_override("normal", box(RED if primary else PANEL))
    node.add_theme_stylebox_override("hover", box(Color("ed4a60") if primary else Color("263c56"), BLUE, 1))
    node.add_theme_stylebox_override("pressed", box(Color("ab2439") if primary else Color("304e72"), WHITE, 1))
    node.add_theme_stylebox_override("focus", box(Color(0, 0, 0, 0), WHITE, 2))
    node.add_theme_stylebox_override("disabled", box(Color("1c2633")))
    node.add_theme_color_override("font_color", WHITE)
    node.add_theme_color_override("font_disabled_color", Color("66778d"))
    return node

static func picture(texture: Texture2D) -> TextureRect:
    var node := TextureRect.new()
    node.texture = texture
    node.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
    node.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
    node.mouse_filter = Control.MOUSE_FILTER_IGNORE
    return node

static func wash(start: Color, finish: Color, vertical: bool = true) -> TextureRect:
    var gradient := Gradient.new()
    gradient.colors = PackedColorArray([start, finish])
    var texture := GradientTexture2D.new()
    texture.gradient = gradient
    texture.width = 8
    texture.height = 256
    texture.fill_from = Vector2.ZERO
    texture.fill_to = Vector2(0, 1) if vertical else Vector2(1, 0)
    return picture(texture)

static func full(node: Control, parent: Node) -> void:
    parent.add_child(node)
    node.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
