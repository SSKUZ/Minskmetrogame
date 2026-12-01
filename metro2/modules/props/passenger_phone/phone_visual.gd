extends Node3D
## Portrait handset without a hand, centred in a landscape gameplay viewport.
## The existing PassengerPhone controller owns screen content, input and open/close state.
const PROFILE := "res://modules/props/passenger_phone/hand_profile.json"
var profile: Dictionary
var screen_points: Array[Vector3]=[]
var _camera: Camera3D
var _asset: Node3D

func _ready() -> void:
    profile=JSON.parse_string(FileAccess.get_file_as_string(PROFILE))
    _asset=Node3D.new();_asset.name="PortraitSmartphoneWithoutHand";add_child(_asset)
    var refiner=preload("res://modules/props/passenger_phone/phone_refinement.gd").new()
    refiner.apply(_asset,profile)
    var rect: Array=profile.screen_bounds_pixels
    for px in [Vector2(float(rect[0]),float(rect[1])),Vector2(float(rect[2]),float(rect[1])),Vector2(float(rect[2]),float(rect[3])),Vector2(float(rect[0]),float(rect[3]))]:
        screen_points.append(_pixel_point(px))
    var marker=Marker3D.new();marker.name="InteractiveScreenCentre"
    marker.position=(screen_points[0]+screen_points[2])*0.5;add_child(marker)
    marker.set_meta("portable_role","interaction")

func _pixel_point(px: Vector2) -> Vector3:
    return Vector3((px.x-float(profile.origin_pixels[0]))*float(profile.metres_per_pixel),(float(profile.origin_pixels[1])-px.y)*float(profile.metres_per_pixel),0.0015)

func pose(camera: Camera3D,bounds: Vector2,amount: float) -> void:
    _camera=camera
    var distance=float(profile.view_distance_m)
    var half_height=distance*tan(deg_to_rad(camera.fov)*0.5)
    var half_width=half_height*bounds.x/maxf(bounds.y,1.0)
    # Size the upright handset by the height of the landscape viewport.
    # Centre the body itself; the interactive screen rectangle follows its projected glass.
    var body: Array=profile.phone_bounds_pixels
    var physical_height=(float(body[3])-float(body[1]))*float(profile.metres_per_pixel)
    var physical_width=(float(body[2])-float(body[0]))*float(profile.metres_per_pixel)
    var target_height=minf(bounds.y*float(profile.phone_target_height_fraction),bounds.x*float(profile.phone_target_width_limit)*physical_height/physical_width)
    var uniform_scale=target_height/maxf(bounds.y,1.0)*half_height*2.0/physical_height
    rotation=Vector3(0,0,float(profile.rotation_z_rad));scale=Vector3.ONE*uniform_scale
    var centre=_pixel_point(Vector2((float(body[0])+float(body[2]))*0.5,(float(body[1])+float(body[3]))*0.5))
    var target=Vector3((float(profile.screen_centre_fraction[0])*2.0-1.0)*half_width,(1.0-float(profile.screen_centre_fraction[1])*2.0)*half_height,-distance)
    var easing=amount*amount*(3.0-2.0*amount)
    target.y-=(1.0-easing)*half_height*2.6
    position=target-transform.basis*centre

func screen_rect() -> Rect2:
    var minimum=Vector2(INF,INF);var maximum=Vector2(-INF,-INF)
    for point in screen_points:
        var px=_camera.unproject_position(to_global(point))
        minimum=minimum.min(px);maximum=maximum.max(px)
    return Rect2(minimum,maximum-minimum)
