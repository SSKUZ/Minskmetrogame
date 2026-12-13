extends "res://modules/trains/v106/v106_train.gd"
## Android-only stationary use of the published complete V106 assembler.
## Original GLBs, native door leaves, cab, saloon finishes and lights are retained.
const Layout = preload("res://scripts/passengers/passenger_train_adapter.gd")
const TailResource = preload("res://assets/v106_original/car04/v106_car_04.glb")
var layout: RefCounted = Layout.new()
var assembled := false
var failure := ""

func _ready() -> void:
    route_information = func(): return {"current_station":"МАЛІНАЎКА","next_station":"","at_station":true}
    super._ready()
    camera_mode = "walk"
    camera.current = false
    _ui_layer.hide()
    set_physics_process(false)
    set_process_input(false)
    set_process_unhandled_input(false)

func _attach_fourth_car(third_car: Node3D, third_bounds: AABB) -> void:
    super._attach_fourth_car(third_car, third_bounds)
    _ui_layer.hide()
    camera.current = false
    if not is_instance_valid(door_system) or not door_system.validated:
        failure = "V106_NATIVE_DOORS_NOT_READY"
        return
    if not is_instance_valid(cab_runtime) or not cab_runtime.ready_for_play:
        failure = "V106_ORIGINAL_CAB_NOT_READY"
        return
    cab_runtime.set_process_input(false)
    cab_runtime.set_process_unhandled_input(false)
    layout.configure(train, door_system)
    if layout.cars.size() != 4:
        failure = "V106_REQUIRES_FOUR_ORIGINAL_CARS"
        return
    assembled = true

func prepare(service: Node, platform: Dictionary) -> bool:
    var started: int = Time.get_ticks_msec()
    while not assembled and failure.is_empty():
        if service.cancelled or not is_inside_tree(): return false
        if Time.get_ticks_msec()-started > 120000:
            failure = "V106_ASSEMBLY_TIMEOUT: original four-car/cab initialization did not finish"
            return false
        await get_tree().process_frame
    if not failure.is_empty(): return false
    var entry := get_parent().get_node_or_null("Connections/Entry") as Node3D
    var exit := get_parent().get_node_or_null("Connections/Exit") as Node3D
    if entry == null or exit == null or absf(entry.position.x-exit.position.x)>0.001:
        failure = "MALINOVKA_TRACK1_SOURCE_SOCKET_MISSING"
        return false
    # Native V106 root retains its authored rail-to-body vertical datum (0.22).
    train.position.x = entry.position.x
    train.position.y += entry.position.y
    var area_data: Array = platform.area
    var area := Rect2(float(area_data[0]),float(area_data[1]),float(area_data[2]),float(area_data[3]))
    var count: int = layout.select_platform(area,float(platform.height),service.navigation)
    if count < 16:
        failure = "V106_PLATFORM_DOOR_LANDINGS_INCOMPLETE: "+str(count)
        return false
    var side := 0
    for car in layout.cars:
        var usable: Array = layout.doors.filter(func(d): return d.car==car and d.available)
        if usable.size()!=4:
            failure = "V106_CAR_PLATFORM_DOORS_INCOMPLETE: "+str(car.name)
            return false
        for door in usable:
            if side!=0 and side!=int(door.side):
                failure = "V106_PLATFORM_ORIENTATION_CONFLICT"
                return false
            side = int(door.side)
    var bounds: AABB = _get_model_bounds(train)
    var occupied: AABB = train.transform*bounds
    if occupied.position.z < float(area_data[1]) or occupied.end.z > float(area_data[1])+float(area_data[3]):
        failure = "V106_CONSIST_OUTSIDE_AUTHORED_PLATFORM_LENGTH"
        return false
    door_system.request_close()
    if side==0 or not door_system.request_side(side,0.0):
        failure = "V106_PLATFORM_DOOR_OPEN_REQUEST_REJECTED"
        return false
    while float(door_system.side_open[side]) < 0.99:
        if service.cancelled: return false
        await get_tree().process_frame
    if float(door_system.side_open[-side]) > 0.001:
        failure = "V106_OPPOSITE_DOORS_MUST_REMAIN_CLOSED"
        return false
    if not await service.walking.prepare_train(service):
        failure = "V106_NATIVE_WALKING_CONSTRAINTS_FAILED"
        return false
    # Ensure collision registration completes before player spawn/readiness.
    await get_tree().physics_frame
    for car in layout.cars:
        var state: Dictionary = car.get_meta("metro_walk_lite_train",{})
        if state.is_empty() or state.portals.size()!=8:
            failure = "V106_NATIVE_SALOON_PORTALS_MISSING: "+str(car.name)
            return false
    return true

func driver_has_control() -> bool:
    return false

func _update_camera() -> void:
    _place_consist()

func _physics_process(_delta: float) -> void:
    pass # Static inspection: original movement controller is never activated.

func _input(_event: InputEvent) -> void:
    pass # Existing Android passenger controller owns all touches.

func _unhandled_input(_event: InputEvent) -> void:
    pass
