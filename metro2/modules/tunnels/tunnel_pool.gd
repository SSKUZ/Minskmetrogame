extends "res://modules/tunnels/tunnel_section_16m.gd"
## Controller of the existing tunnel_system scene, reusing its inherited pool
## containers and public train/camera contract. No parallel runtime is installed.
signal resources_ready
signal coverage_blocked(reason: String)
@export_range(4,32) var pool_capacity: int = 10
var _prepared: bool = false
var _warming: bool = false
var _extra_protected: Callable
var _locked_spans: Array[Vector2] = []
var _last_signature: String = ""
var _blocked: bool = false
var _authored: Array[Dictionary] = []
var _legacy_masks: bool = true
var _last_required: Dictionary = {}
var _light_tick: int = 0
var _ever_placed: bool = false
var _hidden_evidence: Callable
var _protection_failed: bool = false
const Portal = preload("res://modules/tunnels/station_approach.gd")
var approach: Node3D

func _ready() -> void:
    _prepare_bank()
    approach = Portal.new()
    approach.name = "StationApproach"
    add_child(approach)
    set_process(true)

func configure(train: Node3D, bounds: AABB, camera: Camera3D) -> void:
    _train = train
    _train_bounds = bounds
    _camera = camera
    if not _prepared and not _warming: _warm_pool()

func set_visibility_evidence(provider: Callable) -> void:
    # Optional host proof for fully occluded / fully black fog volumes in ALL
    # supplied legal views. Missing or false evidence never means hidden.
    _hidden_evidence = provider

func set_protection(provider: Callable, required_route_spans: Array[Vector2]) -> void:
    # Extra boxes must be world-space AABBs (including remote player/cameras).
    _extra_protected = provider
    _locked_spans = required_route_spans.duplicate()

func prepare_authored(records: Array[Dictionary]) -> bool:
    # Call before configure/warmup. Special/curved sections have real path frames
    # and remain pinned, never recycled as if they were plain straight blocks.
    if _warming or _prepared: return false
    for record in records:
        if float(record.get("length_m",0))<=0: return false
        if not record.has("start_z") or not record.has("length_m"): return false
        if str(record.get("variant","A")) == "C" and record.get("frames",[]).is_empty(): return false
    _legacy_masks = false
    _authored = records.duplicate(true)
    return true

func _warm_pool() -> void:
    _warming = true
    if _legacy_masks:
        var low: float = floorf(STATION_EXIT_Z/100)*100
        var high: float = ceilf(STATION_ENTRY_Z/100)*100
        var portal_end: float = ceilf(Route.PORTAL_Z/100)*100
        _authored = [
            {"start_z":low,"length_m":STATION_EXIT_Z-low,"variant":"A"},
            {"start_z":STATION_EXIT_Z,"length_m":STATION_ENTRY_Z-STATION_EXIT_Z,"excluded":true},
            {"start_z":STATION_ENTRY_Z,"length_m":high-STATION_ENTRY_Z,"variant":"A"},
            {"start_z":floorf(Route.PORTAL_Z/100)*100,"length_m":Route.PORTAL_Z-floorf(Route.PORTAL_Z/100)*100,"variant":"A"},
            {"start_z":Route.PORTAL_Z,"length_m":portal_end-Route.PORTAL_Z,"excluded":true}]
    var budget = preload("res://modules/line/build_budget.gd").new(self,1500)
    for i in pool_capacity:
        var section: Node3D = make_section(100.0,"A" if i%3!=1 else "B")
        if section == null:
            _warming = false
            _fail("Invalid preloaded tunnel geometry")
            return
        add_child(section)
        section.hide()
        _spares.append(section)
        if not await budget.checkpoint(): return
    for record in _authored:
        if bool(record.get("excluded",false)) or float(record.length_m)<=.0001: continue
        var section: Node3D = make_section(float(record.length_m),str(record.get("variant","A")),record.get("frames",[]))
        if section == null:
            _warming = false
            _fail("Authored tunnel frames do not satisfy the section contract")
            return
        section.position = Vector3(center_x,0,float(record.start_z))
        section.set_meta("unique",true)
        section.set_meta("authored",true)
        add_child(section)
        _sections.append(section)
        record["_node"] = section
        if not await budget.checkpoint(): return
    _warming = false
    _prepared = true
    sync_to_view()
    resources_ready.emit()

func _process(_delta: float) -> void:
    sync_to_view()

func _bounds(node: Node3D) -> AABB:
    var result: AABB = AABB()
    var first: bool = true
    for mesh in node.find_children("*","VisualInstance3D",true,false):
        if not mesh is GeometryInstance3D or not mesh.is_visible_in_tree(): continue
        var box: AABB = mesh.global_transform*mesh.get_aabb()
        if first: result = box; first = false
        else: result = result.merge(box)
    if first:
        result = node.global_transform*AABB(Vector3(-3.2,-.5,0),Vector3(6.4,7.6,float(node.get_meta("length_m",100))))
    return result

func _observers() -> Array[Camera3D]:
    var result: Array[Camera3D] = []
    if is_instance_valid(_camera): result.append(_camera)
    # Inspect the live camera inventory only on a slot change, never assume that
    # a free-flight view or a current mirror viewport cannot see the old section.
    for node in get_tree().root.find_children("*","Camera3D",true,false):
        if node.is_current() and not result.has(node): result.append(node)
    return result

func _outside_view(box: AABB, camera: Camera3D) -> bool:
    if box.has_point(camera.global_position): return false
    var inside: Vector3 = camera.global_position-camera.global_basis.z*(camera.near+minf(1.0,(camera.far-camera.near)*.5))
    for plane in camera.get_frustum():
        var inside_distance: float = plane.distance_to(inside)
        if absf(inside_distance)<.000001: continue
        var all_outside: bool = true
        for i in range(8):
            if plane.distance_to(box.get_endpoint(i))*inside_distance>=-.00001:
                all_outside = false
                break
        if all_outside: return true
    return false

func _protected_boxes() -> Array[AABB]:
    _protection_failed = false
    var result: Array[AABB] = []
    if is_instance_valid(_train): result.append((_train.global_transform*_train_bounds).grow(GUARD_DISTANCE))
    for player in get_tree().get_nodes_in_group("metro_player"):
        if player is Node3D: result.append(AABB(player.global_position-Vector3(.4,.1,.4),Vector3(.8,2,.8)).grow(2))
    if _extra_protected.is_valid():
        var supplied = _extra_protected.call()
        if not supplied is Array:
            _protection_failed = true
        else:
            for box in supplied:
                if box is AABB and box.position.is_finite() and box.size.is_finite() and box.size.x>=0 and box.size.y>=0 and box.size.z>=0: result.append(box)
                else: _protection_failed = true
    return result

func _may_retire(section: Node3D, boxes: Array[AABB], cameras: Array[Camera3D]) -> bool:
    if bool(section.get_meta("unique",false)) or cameras.is_empty(): return false
    var box: AABB = _bounds(section)
    for protected_box in boxes:
        if box.intersects(protected_box): return false
    for span in _locked_spans:
        var low: float = minf(span.x,span.y)
        var high: float = maxf(span.x,span.y)
        if box.position.z<=high and box.end.z>=low: return false
    return _hidden(box,cameras,"retire")

func _hidden(box: AABB, cameras: Array[Camera3D], purpose: String) -> bool:
    if cameras.is_empty(): return false
    var outside_all: bool = true
    for camera in cameras:
        if not _outside_view(box,camera): outside_all = false;break
    if outside_all: return true
    if not _hidden_evidence.is_valid(): return false
    return _hidden_evidence.call({"bounds":box,"cameras":cameras,"purpose":purpose}) == true

func _include_slots(required: Dictionary, z0: float, z1: float) -> void:
    for slot in range(floori((minf(z0,z1)-VISIBLE_DISTANCE-GUARD_DISTANCE)/100),floori((maxf(z0,z1)+VISIBLE_DISTANCE+GUARD_DISTANCE)/100)+1): required[slot] = true

func _span(record: Dictionary) -> Vector2:
    var start: float = float(record.start_z)
    var frames: Array = record.get("frames",[])
    if frames.is_empty(): return Vector2(start,start+float(record.length_m))
    var low: float = INF
    var high: float = -INF
    for frame in frames:
        var pose: Transform3D = frame.pose
        low = minf(low,start+pose.origin.z)
        high = maxf(high,start+pose.origin.z)
    return Vector2(low,high)

func _joins_straight(boundary: float, lower_end: bool) -> bool:
    for record in _authored:
        if bool(record.get("excluded",false)): continue
        var span: Vector2 = _span(record)
        if absf((span.x if lower_end else span.y)-boundary)>.001: continue
        var section: Node3D = record.get("_node",null) as Node3D
        if not is_instance_valid(section): return false
        var point: Node3D = section.get_node("Connections/Exit" if lower_end else "Connections/Entry") as Node3D
        var expected: Vector3 = to_global(Vector3(center_x,0,boundary))
        if point.global_position.distance_to(expected)>.001: return false
        if point.global_basis.z.normalized().dot(global_basis.z.normalized())<.99999: return false
        if point.global_basis.y.normalized().dot(global_basis.y.normalized())<.99999: return false
    return true

func _authored_covers(start: float, end: float) -> bool:
    var intervals: Array[Vector2] = []
    for record in _authored:
        intervals.append(_span(record))
    intervals.sort_custom(func(a,b):return a.x<b.x)
    var covered: float = start
    for interval in intervals:
        if interval.y<=covered: continue
        if interval.x>covered+.001: return false
        covered = maxf(covered,interval.y)
        if covered>=end-.001: return true
    return false

func _authored_overlap(start: float, end: float) -> bool:
    for record in _authored:
        var span: Vector2 = _span(record)
        if span.x<end and span.y>start: return true
    return false

func sync_to_view() -> void:
    if not _prepared or not is_instance_valid(_train) or not is_instance_valid(_camera): return
    if _train_bounds.size.z<=0 or not _train_bounds.size.is_finite() or not _train_bounds.position.is_finite():
        _fail("Missing complete consist bounds")
        return
    var train_box: AABB = _train.global_transform*_train_bounds
    var required: Dictionary = {}
    _include_slots(required,train_box.position.z,train_box.end.z)
    _include_slots(required,_camera.global_position.z,_camera.global_position.z)
    var boxes: Array[AABB] = _protected_boxes()
    if _protection_failed:
        _fail("Invalid protected volume evidence")
        return
    for box in boxes: _include_slots(required,box.position.z,box.end.z)
    # Do not place a straight block across a station or a surveyed special span.
    # Hosts provide complete aligned ownership; uncovered boundary fragments
    # must be pre-authored (short lengths), not stretched or silently omitted.
    for slot in required.keys():
        if _legacy_masks and float(slot)*100>=Route.PORTAL_Z:
            required.erase(slot)
        elif _authored_overlap(float(slot)*100,float(slot+1)*100):
            if not _authored_covers(float(slot)*100,float(slot+1)*100):
                _fail("Authored/real-station spans leave a boundary gap; supply short connector ownership")
                return
            required.erase(slot)
        elif not _joins_straight(float(slot)*100,false) or not _joins_straight(float(slot+1)*100,true):
            _fail("Authored/straight rail endpoints or tangents disagree; supply a surveyed transition")
            return
    _last_required = required.duplicate()
    var signature: String = str(required.keys())
    # Retry a blocked retirement when the camera turns, even without movement.
    if signature==_last_signature and not _blocked:
        _select_lights()
        return
    _last_signature = signature
    var cameras: Array[Camera3D] = _observers()
    for slot in _active.keys():
        if required.has(slot): continue
        var section: Node3D = _active[slot]
        if not _may_retire(section,boxes,cameras): continue
        section.hide()
        _spares.append(section)
        _active.erase(slot)
    var missing: Array = []
    for slot in required:
        if not _active.has(slot): missing.append(slot)
    if missing.size()>_spares.size():
        _fail("Preloaded tunnel capacity exhausted; visible/occupied sections are retained")
        _select_lights()
        return
    if _ever_placed:
        for slot in missing:
            var target: AABB = global_transform*AABB(Vector3(center_x-3.2,-.5,float(slot)*100),Vector3(6.4,7.6,100))
            for box in boxes:
                if target.intersects(box):
                    _fail("A destination section is still occupied/protected")
                    return
            if not _hidden(target,cameras,"place"):
                _fail("Destination section is observable; need occlusion/fog evidence or an off-view slot")
                return
    _blocked = false
    # Allocate the entire missing set atomically; there is no half-filled pool.
    for slot in missing:
        var section: Node3D = _spares.pop_back()
        section.position = Vector3(center_x,0,float(slot)*100)
        section.set_meta("slot",slot)
        section.show()
        _active[slot] = section
        recycle_count += 1
    _ever_placed = true
    _select_lights()

func _select_lights() -> void:
    if not is_instance_valid(_camera) or Time.get_ticks_msec()<_light_tick: return
    _light_tick = Time.get_ticks_msec()+200
    var lights: Array[OmniLight3D] = []
    for section in _active.values()+_sections:
        if not is_instance_valid(section) or not section.visible: continue
        for light in section.find_children("WallLight","OmniLight3D",true,false): lights.append(light)
    lights.sort_custom(func(a,b):return a.global_position.distance_squared_to(_camera.global_position)<b.global_position.distance_squared_to(_camera.global_position))
    for i in lights.size(): lights[i].visible = i<2 and lights[i].global_position.distance_to(_camera.global_position)<36

func _fail(reason: String) -> void:
    if not _blocked: coverage_blocked.emit(reason)
    _blocked = true

func coverage_is_valid() -> bool:
    if not _prepared or _blocked: return false
    return is_instance_valid(_train) and is_instance_valid(_camera) and (_last_required.is_empty() or not _active.is_empty())

func active_module_count() -> int:
    return _active.size()+_sections.size()

func prepare_station_approach(mesh: Mesh, world_pose: Transform3D, base_energy: float = 1.0) -> bool:
    return approach.prepare(mesh,world_pose,base_energy)

func station_geometry_ready(ready: bool) -> void:
    approach.handoff(ready)
