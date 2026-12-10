extends RefCounted
## Shared TZ66.2 palette and vector-backed interactive controls.
const INK := Color("07131f")
const PANEL := Color("10283c")
const WHITE := Color("f6faff")
const MUTED := Color("c0d4e4")
const BLUE := Color("58ceff")
const GREEN := Color("76ff13")
const RED := Color("f3263b")
const BODY = preload("res://modules/startup_main_menu/images/interface.ttf")
const HEADING = preload("res://modules/startup_main_menu/art/fonts/heading.ttf")
const STRONG = preload("res://modules/startup_main_menu/art/fonts/strong.ttf")
const ICONS := {
    "train":preload("res://modules/startup_main_menu/art/icons/train.svg"),
    "driver":preload("res://modules/startup_main_menu/art/icons/driver.svg"),
    "passenger":preload("res://modules/startup_main_menu/art/icons/passenger.svg"),
    "depot":preload("res://modules/startup_main_menu/art/icons/depot.svg"),
    "pin":preload("res://modules/startup_main_menu/art/icons/pin.svg"),
    "check":preload("res://modules/startup_main_menu/art/icons/check.svg"),
    "info":preload("res://modules/startup_main_menu/art/icons/info.svg"),
    "back":preload("res://modules/startup_main_menu/art/icons/back.svg"),
    "play":preload("res://modules/startup_main_menu/art/icons/play.svg"),
    "next":preload("res://modules/startup_main_menu/art/icons/next.svg"),
    "fullscreen":preload("res://modules/startup_main_menu/art/icons/fullscreen.svg"),
    "settings":preload("res://modules/startup_main_menu/art/icons/settings.svg")
}
const BUTTON_TEXTURES := {
    "green":preload("res://modules/startup_main_menu/art/green_button.svg"),
    "red":preload("res://modules/startup_main_menu/art/red_button.svg"),
    "blue":preload("res://modules/startup_main_menu/art/blue_button.svg")
}

static func box(fill: Color, border: Color = Color.TRANSPARENT, width: int = 0, radius: int = 18) -> StyleBoxFlat:
    var result := StyleBoxFlat.new()
    result.bg_color = fill
    result.border_color = border
    result.set_border_width_all(width)
    result.set_corner_radius_all(radius)
    result.set_content_margin_all(18)
    return result

static func glass(accent: Color = BLUE, selected: bool = false) -> StyleBoxFlat:
    var result := box(Color(0.025,0.09,0.15,0.82), accent, 3 if selected else 1, 22)
    result.shadow_color = Color(accent, 0.38 if selected else 0.19)
    result.shadow_size = 14 if selected else 8
    result.shadow_offset = Vector2.ZERO
    return result

static func label(text: String, font_size: int = 22, color: Color = WHITE, heading: bool = false, strong: bool = false) -> Label:
    var node := Label.new()
    node.text = text
    node.add_theme_font_override("font", HEADING if heading else STRONG if strong else BODY)
    node.add_theme_font_size_override("font_size", font_size)
    node.add_theme_color_override("font_color", color)
    node.add_theme_color_override("font_shadow_color", Color(0,0.015,0.03,0.8))
    node.add_theme_constant_override("shadow_offset_x", 1)
    node.add_theme_constant_override("shadow_offset_y", 2)
    node.mouse_filter = Control.MOUSE_FILTER_IGNORE
    return node

static func button(text: String, primary: bool = false, tone: String = "green", icon_name: String = "") -> Button:
    var node := Button.new()
    node.text = text
    node.custom_minimum_size = Vector2(188,58)
    node.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
    node.add_theme_font_override("font", HEADING if primary else STRONG)
    node.add_theme_font_size_override("font_size", 26 if primary else 20)
    var skin := StyleBoxTexture.new()
    skin.texture = BUTTON_TEXTURES[tone if primary else "blue"]
    for side in [SIDE_LEFT,SIDE_RIGHT,SIDE_TOP,SIDE_BOTTOM]:
        skin.set_texture_margin(side,28)
        skin.set_content_margin(side,18 if side in [SIDE_LEFT,SIDE_RIGHT] else 8)
    node.add_theme_stylebox_override("normal", skin)
    var hover := skin.duplicate() as StyleBoxTexture
    hover.modulate_color = Color(1.18,1.18,1.18)
    node.add_theme_stylebox_override("hover", hover)
    var pressed := skin.duplicate() as StyleBoxTexture
    pressed.modulate_color = Color(0.75,0.85,0.9)
    node.add_theme_stylebox_override("pressed", pressed)
    node.add_theme_stylebox_override("focus", box(Color.TRANSPARENT, WHITE, 2, 22))
    node.add_theme_stylebox_override("disabled", box(Color(0.035,0.08,0.12,0.9),Color("395368"),1,22))
    node.add_theme_color_override("font_color",WHITE)
    node.add_theme_color_override("font_disabled_color",Color("8ba4b8"))
    if not icon_name.is_empty():
        node.icon = ICONS[icon_name]
        node.expand_icon = true
        node.add_theme_constant_override("icon_max_width",30 if primary else 23)
        node.add_theme_constant_override("h_separation",12)
    return node

static func picture(texture: Texture2D) -> TextureRect:
    var node := TextureRect.new()
    node.texture = texture
    node.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
    node.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
    node.mouse_filter = Control.MOUSE_FILTER_IGNORE
    return node

static func icon(name: String, extent: int = 28, color: Color = WHITE) -> TextureRect:
    var node := picture(ICONS[name])
    node.custom_minimum_size = Vector2(extent,extent)
    node.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
    node.modulate = color
    return node

static func wash(start: Color, finish: Color, vertical: bool = true) -> TextureRect:
    var gradient := Gradient.new()
    gradient.colors = PackedColorArray([start,finish])
    var texture := GradientTexture2D.new()
    texture.gradient = gradient
    texture.width = 8
    texture.height = 256
    texture.fill_from = Vector2.ZERO
    texture.fill_to = Vector2(0,1) if vertical else Vector2(1,0)
    return picture(texture)

static func full(node: Control, parent: Node) -> void:
    parent.add_child(node)
    node.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
