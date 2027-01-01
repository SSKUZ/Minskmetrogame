extends "res://modules/line/line_train.gd"
## The original LineTrain owns traction, inertia, braking, bogies and car poses.
const PassengerLayout = preload("res://scripts/passengers/passenger_train_adapter.gd")
const InputPort = preload("res://platforms/android_first_station/route_input_port.gd")
const CabPresenter = preload("res://modules/trains/v106/leading_cab_presenter.gd")
var cab_presenter
var layout: RefCounted = PassengerLayout.new()
var trip_direction := 1
var assembled := false
var failure := ""
var _platform_view := Transform3D.IDENTITY
var _platform_view_ready := false
var _ride_vibration := 0.0

func _ready() -> void:
    super._ready()
    route_end_distance = float(line.path.lower_z)-_train_bounds.position.z
    camera.clear_current()
    _ui_layer.hide()
    # The driver view is a fixed, natural perspective rather than a wide inspector lens.
    _cab_fov = 62.0
    camera.keep_aspect = Camera3D.KEEP_WIDTH
    camera.fov = _cab_fov

func _make_route_input() -> void:
    info_binding = InputPort.new()
    info_binding.owner_route = line
    info_binding.passenger_mode = line.host.route_role=="passenger"
    add_child(info_binding)

func _attach_fourth_car(third_car: Node3D, third_bounds: AABB) -> void:
    set_meta("train_variant","original")
    _make_route_input()
    var hidden: Array[Node3D] = []
    var ancestor: Node = self
    while ancestor!=null:
        if ancestor is Node3D and not ancestor.visible:
            hidden.append(ancestor)
            ancestor.show()
        ancestor = ancestor.get_parent()
    super._attach_fourth_car(third_car,third_bounds)
    for node in hidden: node.hide()
    _finish_route_attachment(false)

func _finish_route_attachment(prepared: bool) -> void:
    # The deferred fourth-car assembly adds native cab buttons and diagnostics
    # after _install_inspection_ui; suppress those duplicates as well.
    for child in _ui_layer.get_children():
        if child is CanvasItem and child!=_flight_ui: child.hide()
    _ui_layer.hide()
    camera.clear_current()
    if not is_instance_valid(door_system) or not door_system.validated or not is_instance_valid(cab_runtime) or not cab_runtime.ready_for_play:
        failure = "V106_NATIVE_SERVICES_NOT_READY"
        return
    if not prepared:
        preload("res://platforms/android_first_station/saloon_service_finish.gd").apply(train)
    cab_runtime.bind_trip_direction(1,true)
    cab_runtime.direction = 1
    if not prepared: layout.configure(train,door_system)
    if layout.cars.size()!=4:
        failure = "V106_FOUR_CARS_REQUIRED"
        return
    cab_presenter = CabPresenter.new()
    cab_presenter.initialize(self)
    cab_runtime.driver_mirror_view = _uses_driver_mirror
    cab_runtime.disable_mirror_views("initial_view")
    cab_runtime.set_process_input(line.host.route_role=="driver")
    cab_runtime.set_process_unhandled_input(line.host.route_role=="driver")
    camera_mode = "cabin" if line.host.route_role=="driver" else "walk"
    assembled = true

func _uses_driver_mirror(viewer: Camera3D) -> bool:
    if viewer!=camera or camera_mode!="cabin" or not is_instance_valid(line): return false
    var service: Node = line.gameplay
    return is_instance_valid(service) and service.role=="driver" and service.driver_seated

func _install_inspection_ui() -> void:
    # Restore the approved native touch controller, door and informator overlay.
    # Only the native mobile cab deck belongs in the Android game.
    # Standalone inspector widgets and their diagnostics remain in their source.
    for child in _ui_layer.get_children():
        if child is CanvasItem: child.hide()
    _flight_ui=preload("res://scripts/depot/mobile_inspection_ui.gd").new()
    _ui_layer.add_child(_flight_ui)
    _flight_ui.call("initialize",self)
    var flight_button: Control = _flight_ui.get("_flight") as Control
    if is_instance_valid(flight_button): flight_button.hide()

func _decorate_consist() -> void:
    preload("res://scripts/depot/saloon_advertising_v46.gd").decorate(self,train,door_system)
    preload("res://scripts/depot/saloon_realism_v49.gd").apply(train,door_system)
    preload("res://scripts/depot/goodmix_restore.gd").apply(train)

func assigned_cab_direction() -> int:
    return trip_direction # Manual reversor manoeuvres do not reassign the leading cab.

func select_assigned_cab(control_transfer: bool = false) -> bool:
    if cab_presenter==null: return super.select_assigned_cab(control_transfer)
    return cab_presenter.select(control_transfer)

func driver_has_control() -> bool:
    return is_instance_valid(line) and line.host.playing and ((is_instance_valid(line.gameplay) and line.gameplay.driver_seated) or (is_instance_valid(line.automatic) and line.host.route_role=="passenger"))

func _set_camera_mode(mode: String) -> void:
    # The free-flight inspection camera is not a playable driving mode.
    if mode=="flight" and is_instance_valid(line) and line.host.route_role=="driver": return
    if mode=="platform" and camera_mode=="platform": mode="cabin"
    if mode!=camera_mode: _platform_view_ready = false
    # Native LineTrain binds/pins the actual station before changing modes.
    super._set_camera_mode(mode)
    if camera_mode!="cabin" and is_instance_valid(cab_runtime): cab_runtime.disable_mirror_views("camera_changed")

func _update_camera() -> void:
    if _in_motion_step or not is_instance_valid(line): return
    if is_instance_valid(line.host.player): line.host.player.sync_carrier()
    if cab_presenter!=null:
        var service: Node = line.gameplay
        cab_presenter.update_view(is_instance_valid(service) and service.role=="driver" and service.driver_seated and camera_mode=="cabin")
    if camera_mode=="walk":
        if is_instance_valid(line.host.player) and is_instance_valid(camera):
            var eye_pose: Transform3D=line.host.player.eye.global_transform
            if camera.global_transform!=eye_pose: camera.global_transform=eye_pose
        return
    super._update_camera()
    if camera_mode=="platform" and is_instance_valid(_platform_station):
        if not _platform_view_ready:
            camera.global_position = _platform_station.to_global(Vector3(-2.3,2.8,32.0))
            var focus := train.to_global(_train_bounds.get_center())
            if camera.global_position.distance_squared_to(focus)>0.01:
                camera.look_at(focus,Vector3.UP)
            _platform_view = camera.global_transform
            _platform_view_ready = true
        if camera.global_transform!=_platform_view: camera.global_transform=_platform_view
    if is_instance_valid(camera):
        # Godot fov is horizontal only with KEEP_WIDTH. Lock the cab to 62
        # horizontal degrees on phones/tablets without changing passenger view.
        if camera_mode=="cabin":
            if camera.keep_aspect!=Camera3D.KEEP_WIDTH: camera.keep_aspect=Camera3D.KEEP_WIDTH
            if camera.fov!=62.0: camera.fov=62.0
        elif camera.keep_aspect!=Camera3D.KEEP_HEIGHT:
            camera.keep_aspect=Camera3D.KEEP_HEIGHT
        _camera_vibration()

func _zoom_view(ratio: float) -> void:
    # Cab zoom is configured once, not altered by pinch gestures in a trip.
    if camera_mode=="cabin": return
    super._zoom_view(ratio)

func _input(event: InputEvent) -> void:
    if is_instance_valid(line) and line.host.route_role=="driver" and line.host.playing:
        super._input(event)

func _unhandled_input(event: InputEvent) -> void:
    if is_instance_valid(line) and line.host.route_role=="driver" and line.host.playing:
        super._unhandled_input(event)

func release_distant_platform_camera() -> void:
    # Keep the selected stationary view until the same button returns to cab.
    # The existing streamer retains its station through retained_platform_station.
    if camera_mode=="platform": return
    super.release_distant_platform_camera()


func _camera_vibration() -> void:
    if camera_mode!="salon" or not is_instance_valid(camera) or absf(speed)<.05:
        _ride_vibration=0.0
        return
    var target: float=smoothstep(.05,16.0,absf(speed))
    _ride_vibration=lerpf(_ride_vibration,target,1.0-exp(-minf(get_process_delta_time(),.1)*5.0))
    var t: float=float(Time.get_ticks_msec())*.001
    camera.translate_object_local(Vector3(sin(t*17.3)*.0008,sin(t*23.1)*.0012,0)*_ride_vibration)
    camera.rotate_object_local(Vector3.FORWARD,sin(t*11.7)*.00045*_ride_vibration)

func _physics_process(delta: float) -> void:
    super._physics_process(delta)

func _finalize_integrated_motion(previous_distance: float) -> void:
    var automatic: Node=line.automatic
    if not is_instance_valid(automatic) or line.host.route_role!="passenger" or automatic.phase!=automatic.Phase.RUN:
        return
    if automatic.target<0 or automatic.target>=line.stations.size(): return
    var stop: float=float(line.stations[automatic.target].stop_z)
    if is_finite(stop) and (previous_distance-stop)*float(trip_direction)>=0.0 and (distance-stop)*float(trip_direction)<0.0:
        # Same automatic stop datum. Publish the final pose once in this tick.
        distance=stop
        speed=0.0
