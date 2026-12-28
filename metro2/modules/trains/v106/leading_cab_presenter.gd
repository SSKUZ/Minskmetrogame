extends RefCounted
## One native cab controller; two views of the same authored interior resources.
## Direction is supplied by the existing trip authority, never velocity/camera.
## CAB_A's original model, setup and local pose are retained.
const Access = preload("res://modules/gameplay/cab_access.gd")
const VIEW_FIELDS := ["model","controls","moving","_speed_segments","_gauge_needles",
    "_radio_readout","_readout","_cab_light","_cab_fill"]
var train: Node3D
var cab
var _a_car: Node3D
var _a_parent: Node3D
var _a_pose := Transform3D.IDENTITY
var _a_model: Node3D
var _a_view: Dictionary = {}
var _a_parking: Node3D
var _b_car: Node3D
var _b_frame: Node3D
var _b_mount: Node3D
var _b_model: Node3D
var _b_view: Dictionary = {}
var _simple: Array[Dictionary] = []
var _picks: Array[Dictionary] = []
var _in_b := false
var _private := false
var error_message := ""

func initialize(owner_train: Node3D) -> void:
    train=owner_train
    cab=train.get("cab_runtime")
    _a_car=cab.active_head
    _a_parent=cab.get_parent()
    _a_pose=cab.transform
    _a_model=cab.model
    for field in VIEW_FIELDS: _a_view[field]=cab.get(field)
    # The native video binding retains the actual authored rear frame BEFORE
    # its animated mirror housings are reparented into pivots. A mirror pivot
    # is not a cab mount, and its rotation/scale must never drive this cabin.
    for mirror in cab.get("_mirrors"):
        if bool(mirror.get("rear",false)):
            _b_frame=mirror.frame
            break
    if not is_instance_valid(_b_frame): return
    for car in train.get("layout").cars:
        if car==_b_frame or car.is_ancestor_of(_b_frame):
            _b_car=car
            break

func leading_car() -> Node3D:
    var direction: int=int(train.call("assigned_cab_direction"))
    return _a_car if direction==1 else _b_car if direction==-1 else null

func leading_position() -> Vector3:
    return _a_parent.to_global(_a_pose.origin) if int(train.call("assigned_cab_direction"))==1 else _b_frame.to_global(cab.POSITION) if is_instance_valid(_b_frame) else Vector3.INF

func occupied_car() -> Node3D:
    return _b_car if _in_b else _a_car

func is_cab_b() -> bool:
    return _in_b

func select(control_transfer: bool=false) -> bool:
    var direction: int=int(train.call("assigned_cab_direction"))
    if direction not in [-1,1] or not is_instance_valid(leading_car()): return false
    # Automatic service may assign a different head while the train is hidden.
    # It never moves CAB_A or exposes/constructs a detailed CAB_B interior.
    if not control_transfer: return true
    if direction==1:
        leave()
        return true
    if _in_b: return true
    if absf(float(train.get("speed")))>0.05: return false
    if not _prepare_b(): return false
    cab.cancel_interaction()
    _a_model.reparent(_a_parking,false)
    _b_model.reparent(cab,false)
    cab.reparent(_b_mount,false)
    cab.transform=Transform3D.IDENTITY
    for field in VIEW_FIELDS: cab.set(field,_b_view[field])
    cab.active_head=_b_car
    cab.active_trip_direction=-1
    cab.direction=direction
    cab.set("_material_light_state",-1.0)
    _in_b=true
    train.set_meta("active_cab",{"id":"CAB_B","direction":direction,"mount":str(_b_mount.get_path())})
    return true

func leave() -> void:
    if not _in_b: return
    cab.cancel_interaction()
    update_view(false)
    _b_model.reparent(_b_mount,false)
    cab.reparent(_a_parent,false)
    cab.transform=_a_pose
    _a_model.reparent(cab,false)
    for field in VIEW_FIELDS: cab.set(field,_a_view[field])
    cab.active_head=_a_car
    cab.active_trip_direction=int(train.call("assigned_cab_direction"))
    cab.set("_material_light_state",-1.0)
    _in_b=false
    train.set_meta("active_cab",{"id":"CAB_A","direction":cab.active_trip_direction,
        "mount":str(_a_parent.get_path())})

func update_view(driver_cabin_visible: bool) -> void:
    var enabled: bool=_in_b and driver_cabin_visible
    if enabled==_private: return
    _private=enabled
    if is_instance_valid(_b_model): _b_model.visible=enabled
    for item in _simple:
        if is_instance_valid(item.node): item.node.visible=item.driver if enabled else item.passenger
    for item in _picks:
        if is_instance_valid(item.node): item.node.collision_layer=item.layer if enabled else 0

func bind_access_points(points: Array) -> void:
    if not is_instance_valid(_b_frame): return
    var data: Dictionary=JSON.parse_string(FileAccess.get_file_as_string(Access.DATA))
    var frame: Transform3D=_b_car.global_transform.affine_inverse()*_b_frame.global_transform
    for point in points:
        if point.car!=_b_car: continue
        # Reuse the existing three points and safety rules, in the actual CAB_B
        # frame. The imported rear frame can be reversed inside its car wrapper.
        point.entry.position=frame*_v(data.markers.CabEntryPoint)
        point.interior.position=frame*_v(data.markers.CabInteriorSpawn)
        point.exterior.position=frame*_v(data.markers.CabExteriorSpawn)
        point.interior_alternatives.clear()
        point.exterior_alternatives.clear()
        for value in data.interior_alternatives: point.interior_alternatives.append(frame*_v(value))
        for value in data.exterior_alternatives: point.exterior_alternatives.append(frame*_v(value))
        point.zone=frame*AABB(_v(data.cab_zone.minimum),_v(data.cab_zone.size))
        point.driving_workplace=true
        point.entry.get_parent().set_meta("portable_frame",frame)
        point.entry.get_parent().set_meta("cab_id","CAB_B")

func _prepare_b() -> bool:
    if is_instance_valid(_b_model): return true
    if not is_instance_valid(_b_car) or not is_instance_valid(_b_frame):
        error_message="Не найдена исходная точка CAB_B"
        return false
    _b_mount=_b_frame.get_node_or_null("ActiveCabMount") as Node3D
    if _b_mount==null:
        _b_mount=Marker3D.new()
        _b_mount.name="ActiveCabMount"
        _b_mount.position=cab.POSITION
        _b_mount.set_meta("functional_point",{"kind":"cab_mount","cab_id":"CAB_B",
            "trip_direction":-1,"units":"metres","source":"native cab rear mirror frame",
            "local_transform":Transform3D(Basis.IDENTITY,cab.POSITION)})
        _b_frame.add_child(_b_mount)
    elif not _b_mount.transform.is_equal_approx(Transform3D(Basis.IDENTITY,cab.POSITION)):
        error_message="Несовместимая привязка CAB_B"
        return false
    # Apply the existing lining exclusion only while the driver uses CAB_B.
    # Record and restore every changed source mesh; never hide a whole car.
    if _b_frame.has_meta("v106_prepared_rear_lining"):
        for node in _b_frame.find_children("*","MeshInstance3D",true,false):
            if node.has_meta("v106_rear_driver_visible"):
                _simple.append({"node":node,"passenger":node.visible,
                    "driver":bool(node.get_meta("v106_rear_driver_visible"))})
    else:
        _simple=rear_lining_changes()
    _b_model=_a_model.duplicate(0) as Node3D
    if _b_model==null:
        error_message="Не удалось подготовить представление CAB_B"
        return false
    _b_model.name="CabBOriginalInterior"
    _b_model.hide()
    _b_mount.add_child(_b_model)
    for field in VIEW_FIELDS: _b_view[field]=_remap(_a_view[field])
    _a_parking=Node3D.new()
    _a_parking.name="CabAOriginalInteriorMount"
    _a_parking.transform=_a_pose
    _a_parent.add_child(_a_parking)
    for node in _b_model.find_children("*","CollisionObject3D",true,false):
        _picks.append({"node":node,"layer":node.collision_layer})
        node.collision_layer=0
    return true

func rear_lining_changes() -> Array[Dictionary]:
    var changed: Array[Dictionary]=[]
    if not is_instance_valid(_b_frame): return changed
    var before: Array[Dictionary]=[]
    for node in _b_frame.find_children("*","MeshInstance3D",true,false):
        before.append({"node":node,"visible":node.visible})
    cab.call("_hide_old_interior",_b_frame)
    for item in before:
        if item.node.visible!=item.visible:
            changed.append({"node":item.node,"passenger":item.visible,"driver":item.node.visible})
        item.node.visible=item.visible
    return changed

func _remap(value):
    if value is Node:
        if value==_a_model: return _b_model
        if _a_model.is_ancestor_of(value): return _b_model.get_node(_a_model.get_path_to(value))
        return value
    if value is Array:
        var result: Array=value.duplicate()
        for index in range(result.size()): result[index]=_remap(result[index])
        return result
    if value is Dictionary:
        var result: Dictionary=value.duplicate()
        for key in result: result[key]=_remap(result[key])
        return result
    return value # Meshes, materials, textures and controller state are shared.

func _v(values: Array) -> Vector3:
    return Vector3(float(values[0]),float(values[1]),float(values[2]))
