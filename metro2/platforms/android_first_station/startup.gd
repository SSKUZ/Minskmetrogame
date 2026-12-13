extends CanvasLayer
## Actual scene/resource milestones; elapsed minimum display time is separate.
var picture: TextureRect
var mask: ColorRect
var bar: ProgressBar
var caption: Label
var target := 0.0
var started_msec := 0

func _ready() -> void:
    layer = 100
    started_msec = Time.get_ticks_msec()
    var black := ColorRect.new()
    black.color = Color.BLACK
    black.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
    add_child(black)
    picture = TextureRect.new()
    picture.texture = load("res://platforms/android_first_station/approved_splash.jpg")
    picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
    picture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
    add_child(picture)
    mask = ColorRect.new()
    mask.color = Color.BLACK
    add_child(mask)
    bar = ProgressBar.new()
    bar.show_percentage = false
    bar.value = 0
    var track := StyleBoxFlat.new()
    track.bg_color = Color(0.055,0.008,0.008,1)
    track.set_corner_radius_all(12)
    track.set_border_width_all(1)
    track.border_color = Color(0.7,0.12,0.12,1)
    bar.add_theme_stylebox_override("background",track)
    var fill := StyleBoxFlat.new()
    fill.bg_color = Color(0.95,0.015,0.025,1)
    fill.set_corner_radius_all(12)
    fill.shadow_color = Color(1,0.02,0.02,0.65)
    fill.shadow_size = 12
    bar.add_theme_stylebox_override("fill",fill)
    add_child(bar)
    caption = Label.new()
    caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
    caption.add_theme_color_override("font_color",Color.WHITE)
    caption.add_theme_font_size_override("font_size",16)
    add_child(caption)
    get_viewport().size_changed.connect(_layout)
    _layout()
    report(0,"Подготовка главного меню · этап 0/3")

func _layout() -> void:
    var viewport := get_viewport().get_visible_rect().size
    var image_size := Vector2(1536,864)
    var factor: float = minf(viewport.x/image_size.x,viewport.y/image_size.y)
    var offset := (viewport-image_size*factor)*0.5
    picture.position = offset
    picture.size = image_size*factor
    # Cover the original painted progress and its glow; do not edit the art.
    mask.position = offset+Vector2(468,760)*factor
    mask.size = Vector2(602,58)*factor
    bar.position = offset+Vector2(484,778)*factor
    bar.size = Vector2(568,20)*factor
    caption.position = offset+Vector2(312,820)*factor
    caption.size = Vector2(912,30)*factor

func report(completed: float, message: String) -> void:
    target = clampf(completed,0,100)
    caption.text = message

func _process(delta: float) -> void:
    bar.value = minf(target,move_toward(bar.value,target,delta*120))

func finish(minimum_seconds: float) -> void:
    report(100,"Главное меню готово · 100%")
    while Time.get_ticks_msec()-started_msec < int(minimum_seconds*1000) or bar.value < 100:
        await get_tree().process_frame
    hide()
