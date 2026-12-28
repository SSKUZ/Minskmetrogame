extends "res://scripts/v106_four_cars_preview.gd"
## Owns one existing controller/door system. No station, depot, tunnel or world.
signal consist_ready
@export var spawn_z := 430.0
var destination_signs: Node
var passenger_equipment: Node3D
var route_information: Callable
var _pose_cache: Dictionary = {}
var _rest_poses: Dictionary = {}
var _flight_ui: Control
var _tracked_pose_root: Node3D
var _consist_topology_dirty := true
var _standalone_pose_root := Transform3D.IDENTITY
var _standalone_distance := NAN

func _ready() -> void:
    distance = spawn_z
    route_end_distance = -1000000.0
    super._ready()
    _diagnostics_enabled = false

func _create_world_environment() -> void:
    pass

func _create_route_tunnel() -> void:
    pass

func _attach_fourth_car(third_car: Node3D, third_bounds: AABB) -> void:
    super._attach_fourth_car(third_car,third_bounds)
    if not is_instance_valid(door_system) or not is_instance_valid(cab_runtime):
        push_error("V47: incomplete consist")
        return
    preload("res://modules/trains/v106/saloon_finish.gd").apply(train,door_system)
    # Some viewer/line decorators omit the legacy restoration. Install it once
    # here so the same saved caution signs accompany every modular consist.
    var head_car = train.get_node("OriginalV106Car01") as Node3D
    if not head_car.has_node("FixedBodyWarningSigns"):
        preload("res://scripts/v106_warning_stickers.gd").restore(train,door_system)
    preload("res://modules/trains/v106/cab_door_badge.gd").apply(train)
    destination_signs=preload("res://modules/trains/v106/destination_signs.gd").new()
    destination_signs.name="TrainDestinationSigns"
    add_child(destination_signs)
    destination_signs.call("initialize",self,train)
    passenger_equipment = preload("res://scripts/depot/saloon_equipment.gd").new()
    passenger_equipment.name = "PassengerSaloonEquipment"
    add_child(passenger_equipment)
    passenger_equipment.call("initialize",self,train)
    consist_ready.emit()

func bind_tunnel(tunnel: Node3D) -> void:
    # The route owns the tunnel; the existing controller only configures it.
    _tunnel = tunnel
    _configure_tunnel()

func passenger_information() -> Dictionary:
    if is_instance_valid(info_binding):
        return info_binding.call("passenger_information")
    if route_information.is_valid():
        return route_information.call()
    return {"current_station":"", "next_station":"", "at_station":false}

func _info_route_root() -> Node:
    return get_parent()

func _track_consist_root() -> void:
    if _tracked_pose_root==train: return
    if is_instance_valid(_tracked_pose_root):
        _tracked_pose_root.child_order_changed.disconnect(invalidate_consist_pose)
    _tracked_pose_root=train
    train.child_order_changed.connect(invalidate_consist_pose)
    invalidate_consist_pose()

func invalidate_consist_pose() -> void:
    _consist_topology_dirty=true

func _prune_consist_records() -> void:
    for car in _pose_cache.keys():
        if not is_instance_valid(car):
            _pose_cache.erase(car)
            _rest_poses.erase(car)
            _bogie_visuals._cars.erase(car)

func _place_consist() -> void:
    if not is_instance_valid(train): return
    _track_consist_root()
    var root_pose := train.global_transform
    if not _consist_topology_dirty and _standalone_pose_root==root_pose and _standalone_distance==distance: return
    if _consist_topology_dirty: _prune_consist_records()
    _consist_topology_dirty=false
    _standalone_pose_root=root_pose
    _standalone_distance=distance
    preload("res://scripts/depot/v106_route_placement.gd").place(self,_pose_cache,_rest_poses)

func _configure_tunnel() -> void:
    _place_consist()
    super._configure_tunnel()

func _update_camera() -> void:
    _place_consist()
    if camera_mode == "salon" and is_instance_valid(passenger_equipment):
        var selected := train.get_node("OriginalV106Car%02d" % (_focused_car+1)) as Node3D
        var mount := passenger_equipment.call("camera_mount",selected) as Node3D
        camera.global_position = mount.global_position
        camera.global_basis = mount.global_basis*Basis.from_euler(Vector3(-orbit_pitch,orbit_yaw,0))
        return
    super._update_camera()

