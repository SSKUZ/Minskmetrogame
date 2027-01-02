extends "res://modules/trains/v106/v106_train.gd"
const LineInfo = preload("res://modules/line/line_info.gd")
var line: Node3D
var service_ready := false
var track_x := 0.992
var flight_position := Vector3.ZERO
var _last_speed := 0.0
var _saloon_fov := 80.0
var _pose_cars: Array[Dictionary] = []
var _pose_couplers: Array[Dictionary] = []
var _posed_distance := NAN
var _posed_track_x := NAN
var _posed_path := 0
var _posed_path_revision := -1
var _posed_root := Transform3D.IDENTITY
var _posed_route := Transform3D.IDENTITY
var _pose_frames: Dictionary = {}
var _station_sample_z := NAN
var _station_sample_path := 0
var _station_sample_revision := -1
var _station_sample: Dictionary = {}
var _in_motion_step := false
var _platform_station: Node3D
var _flight_frame:=Transform3D.IDENTITY
var _flight_region_key:=""
var _station_braking:=false

func _ready() -> void:
    spawn_z=430.0
    super._ready()
    if bool(get_meta("dispatch_background",false)):
        if is_instance_valid(_ui_layer): _ui_layer.hide()
        if is_instance_valid(camera): camera.clear_current()
        if is_instance_valid(line.world.train.camera): line.world.train.camera.make_current()
    route_end_distance=line.path.lower_z+80.0
    set_physics_process(false)

func _attach_fourth_car(third_car: Node3D, third_bounds: AABB) -> void:
    super._attach_fourth_car(third_car,third_bounds)
    _install_inspection_ui()
    _set_camera_mode("cabin")
    set_physics_process(true)
    if bool(get_meta("dispatch_background",false)):
        _ui_layer.hide()
        camera.clear_current()
        line.world.train.camera.make_current()

func _create_info_binding() -> Node:
    return LineInfo.new()

func _decorate_consist() -> void:
    # Use the saved working passenger-demo advertising/realism integration.
    preload("res://scripts/depot/saloon_advertising_v46.gd").decorate(self,train,door_system)
    preload("res://scripts/depot/saloon_realism_v49.gd").apply(train,door_system)
    preload("res://scripts/depot/goodmix_restore.gd").apply(train)

func _install_inspection_ui() -> void:
    for child in _ui_layer.get_children():
        if child is HBoxContainer and (child.name=="ViewModes" or child.get_child_count()==2): child.hide()
        if child is VBoxContainer and child.name=="CameraMovement": child.hide()
    _flight_ui=preload("res://scripts/depot/mobile_inspection_ui.gd").new()
    _ui_layer.add_child(_flight_ui)
    _flight_ui.call("initialize",self)
    var row := HBoxContainer.new()
    row.position=Vector2(15,200)
    _ui_layer.add_child(row)
    var outside := Button.new()
    outside.text="СНАРУЖИ"
    outside.pressed.connect(func(): _set_camera_mode("external"))
    row.add_child(outside)
    var cars := OptionButton.new()
    for i in range(4): cars.add_item("Вагон %d" % (i+1))
    cars.item_selected.connect(func(i: int):
        if camera_mode not in ["salon","external"]: _set_camera_mode("salon")
        _focused_car=i
        _update_camera())
    row.add_child(cars)

var _active_resource_wait: Dictionary={}
var _last_resource_wait: Dictionary={}

func resource_wait_metrics() -> Dictionary:
    return {"active":_active_resource_wait.duplicate(),"last":_last_resource_wait.duplicate()}

func _note_resource_wait(reason: String, station_index: int) -> void:
    if str(_active_resource_wait.get("reason",""))==reason and int(_active_resource_wait.get("station_index",-1))==station_index:
        return
    var now:=Time.get_ticks_msec()
    if not _active_resource_wait.is_empty():
        _last_resource_wait=_active_resource_wait
        _last_resource_wait["ended_at_ms"]=now
        _last_resource_wait["duration_ms"]=now-int(_last_resource_wait.started_at_ms)
        _last_resource_wait["next_reason"]=reason if not reason.is_empty() else "resource_guard_released"
    _active_resource_wait={} if reason.is_empty() else {"reason":reason,"station_index":station_index,
        "started_at_ms":now,"train_z":distance,"speed_mps":speed}

func _physics_process(delta: float) -> void:
    if not service_ready: return
    var direction: int=int(cab_runtime.direction)
    var limit: float=-INF if direction>0 else INF
    for tunnel in line.tunnels:
        if not bool(get_meta("dispatch_background",false)): tunnel.update_motion(direction,speed)
        if direction==0: continue
        var tunnel_limit: float=tunnel.approach_limit(distance,direction,_train_bounds)
        limit=maxf(limit,tunnel_limit) if direction>0 else minf(limit,tunnel_limit)
    var before_move: float=distance
    var loading_hold: bool=is_finite(limit) and absf(distance-limit)<=1.0
    if is_finite(limit):
        var remaining: float=absf(distance-limit)
        # Only genuinely missing base track can constrain movement. Station
        # architecture and decorative HTTP resources never enter this limit.
        var safe_speed: float=sqrt(2.0*float(line.layout.streaming.braking_deceleration_mps2)*maxf(0.0,remaining-1.0))
        speed=minf(speed,safe_speed)
    # A missing platform uses the original ramped cab brake. Unlike the
    # existing base-track guard it never clamps speed or rewrites position.
    var saved_brake: float=float(cab_runtime.brake_demand)
    _station_braking=false
    var guard: Dictionary=line.streamer.movement_guard(direction,self)
    if not guard.is_empty():
        var remaining: float=float(guard.remaining)
        var stopping: float=speed*speed/(2.0*float(line.layout.streaming.braking_deceleration_mps2))+speed+2.0
        if remaining<=stopping:
            _station_braking=true
            cab_runtime.brake_demand=maxf(saved_brake,1.0)
            var index: int=int(guard.index)
            var problem: String=line.streamer.station_error(index)
            line._stream_status.text="Ожидание платформы: "+str(line.stations[index].module_id)+(" · "+problem if not problem.is_empty() else " · подготовка станции")
    if is_instance_valid(line.gameplay):
        var traffic: float=line.gameplay.timetable.traffic_remaining(self,direction)
        if traffic<=speed*speed/(2.0*float(line.layout.streaming.braking_deceleration_mps2))+speed+2.0:
            cab_runtime.brake_demand=maxf(float(cab_runtime.brake_demand),1.0)
    _in_motion_step=true
    super._physics_process(delta)
    cab_runtime.brake_demand=saved_brake
    _in_motion_step=false
    if loading_hold or (is_finite(limit) and ((direction>0 and distance<limit) or (direction<0 and distance>limit))):
        distance=before_move if loading_hold else limit
        speed=0.0
    if distance>442.0:
        distance=442.0
        speed=0.0
    var wait_reason: String="base_track" if loading_hold else ("station" if _station_braking else "")
    _note_resource_wait(wait_reason,int(guard.get("index",-1)) if wait_reason=="station" else -1)
    _finalize_integrated_motion(before_move)
    _place_consist()
    _update_camera()
    var nearest := _nearest_station_for_motion()
    if not nearest.is_empty():
        _station=line.station_instance(int(nearest.index))
        _station_stop_z=float(nearest.stop_z)
        var origin := Vector3(0.992,1.2,_station_stop_z)
        if line.station_sound_origin.global_position!=origin:
            line.station_sound_origin.global_position=origin
    if is_instance_valid(line.passengers): line.passengers.update_service(nearest,speed,(speed-_last_speed)/maxf(delta,0.001))
    _last_speed=speed
    if camera_mode=="flight" and is_instance_valid(_flight_ui):
        var axis: Vector2=_flight_ui.get("stick")
        var view := Basis.from_euler(Vector3(-orbit_pitch,orbit_yaw,0))
        flight_position+=(view.x*axis.x+view.z*axis.y)*CAMERA_MOVE_SPEED*delta
        _update_camera()
    if hud.is_visible_in_tree():
        var text := "ДЕПО — ПЛОЩАДЬ ЛЕНИНА · %.0f км/ч · %s" % [speed*3.6,str(info_binding.passenger_information().current_station)]
        if hud.text!=text: hud.text=text

func _commit_integrated_position() -> void:
    # LineTrain commits the final rail pose after tunnel/manual/automatic limits.
    pass

func _finalize_integrated_motion(_previous_distance: float) -> void:
    pass

func _nearest_station_for_motion() -> Dictionary:
    var path: RefCounted=line.path
    var path_id := path.get_instance_id()
    if (_station_sample_z!=distance or _station_sample_path!=path_id
            or _station_sample_revision!=path.station_reference_revision):
        _station_sample_z=distance
        _station_sample_path=path_id
        _station_sample_revision=path.station_reference_revision
        _station_sample=path.nearest_station(distance)
    return _station_sample

func _cache_consist() -> void:
    _prune_consist_records()
    _pose_cars.clear()
    _pose_couplers.clear()
    for node in train.get_children():
        if not node is Node3D: continue
        var car := node as Node3D
        if str(car.name).begins_with("OriginalV106Car"):
            if not _pose_cache.has(car): _pose_cache[car]=_get_model_bounds(car)
            if not _rest_poses.has(car): _rest_poses[car]=car.transform
            var bounds: AABB=_pose_cache[car]
            var rest: Transform3D=_rest_poses[car]
            var centre: Vector3=rest*bounds.get_center()
            var supports: PackedFloat32Array=_bogie_visuals.setup_car(car,bounds,rest)
            _pose_cars.append({"node":car,"centre":centre,"model_centre":bounds.get_center(),"basis":rest.basis,
                "front":float(supports[0]),"rear":float(supports[1]),
                "balance":(centre.z-supports[0])/maxf(0.1,supports[1]-supports[0]),
                "bogies":_bogie_visuals._cars[car].bogies})
        elif car.get_child_count()>0 and car.get_child(0) is MeshInstance3D:
            if not car.has_meta("line_coupler_pose"): car.set_meta("line_coupler_pose",car.transform)
            var rest: Transform3D=car.get_meta("line_coupler_pose")
            _pose_couplers.append({"node":car,"z":float((car.get_child(0) as Node3D).position.z+rest.origin.z)})
    _consist_topology_dirty=false
    _posed_distance=NAN

func _pose_frame(z: float) -> Transform3D:
    if not _pose_frames.has(z):
        _pose_frames[z]=line.path.frame_at(z,track_x)
    return _pose_frames[z]

func _place_consist() -> void:
    if not is_instance_valid(line) or line.path==null or not is_instance_valid(train): return
    _track_consist_root()
    if _consist_topology_dirty: _cache_consist()
    _sync_train_root_distance()
    var root_pose := train.global_transform
    var route_pose: Transform3D=line.global_transform
    var path_id: int=line.path.get_instance_id()
    var revision: int=line.path.pose_revision
    var rail_changed := (_posed_distance!=distance or _posed_track_x!=track_x
        or _posed_path!=path_id or _posed_path_revision!=revision)
    if not rail_changed and _posed_root==root_pose and _posed_route==route_pose: return
    if rail_changed: _pose_frames.clear()
    _posed_distance=distance
    _posed_track_x=track_x
    _posed_path=path_id
    _posed_path_revision=revision
    _posed_root=root_pose
    _posed_route=route_pose
    var wheel_angle: float=fposmod((distance-430.0)/0.390,TAU)
    for record in _pose_cars:
        var front: Vector3=_pose_frame(distance+float(record.front)).origin
        var rear: Vector3=_pose_frame(distance+float(record.rear)).origin
        var tangent: Vector3=(rear-front).normalized()
        var right: Vector3=Vector3.UP.cross(tangent).normalized()
        var basis: Basis=Basis(right,tangent.cross(right).normalized(),tangent)*record.basis
        var target: Vector3=front.lerp(rear,float(record.balance))+Vector3(record.centre.x,record.centre.y+0.22,0)
        var pose := route_pose*Transform3D(basis,target-basis*record.model_centre)
        if record.node.global_transform!=pose: record.node.global_transform=pose
        for bogie in record.bogies:
            var frame: Transform3D=_pose_frame(distance+float(bogie.z))
            frame.origin.y+=0.390
            frame=route_pose*frame
            if bogie.root.global_transform!=frame: bogie.root.global_transform=frame
            for wheel in bogie.wheels:
                var rotation: Vector3=wheel.rotation
                rotation.x=wheel_angle
                if wheel.rotation!=rotation: wheel.rotation=rotation
    for record in _pose_couplers:
        var frame: Transform3D=_pose_frame(distance+float(record.z))
        var pose := route_pose*Transform3D(frame.basis,frame.origin+Vector3(0,0.22,0)-frame.basis*Vector3(0,0,float(record.z)))
        if record.node.global_transform!=pose: record.node.global_transform=pose

func release_station(station: Node3D) -> void:
    if _station==station: _station=null
    if _platform_station==station: _platform_station=null

func retained_platform_station() -> Node3D:
    return _platform_station if camera_mode=="platform" and is_instance_valid(_platform_station) else null

func platform_camera_available() -> bool:
    if camera_mode=="platform" and is_instance_valid(_platform_station): return true
    return is_instance_valid(_station) and absf(distance-_station_stop_z)<180.0

func engine_direction_for_core(core_direction: int) -> int:
    # TZ67 +: Malinovka -> Uruchye; this legacy route's engine + travels -Z.
    # This boundary is valid only for the authored world-aligned route roots.
    # Curved car poses are independent; a rotated/relocated route needs its own
    # explicit coordinate adapter instead of a guessed universal sign flip.
    if core_direction not in [-1,1] or not is_instance_valid(line): return 0
    if not line.global_transform.is_equal_approx(Transform3D.IDENTITY): return 0
    if not global_transform.is_equal_approx(Transform3D.IDENTITY): return 0
    return -core_direction

func assigned_cab_direction() -> int:
    var core: Node = get_meta("cab_trip_session",null) as Node
    if is_instance_valid(core) and not core.route.trip.is_empty():
        # Initial player_mode runs before core.state becomes running too.
        return engine_direction_for_core(int(core.route.trip.direction))
    if is_instance_valid(line) and is_instance_valid(line.gameplay):
        var automatic: Node = line.gameplay.automatic
        if is_instance_valid(automatic) and automatic.phase!=automatic.Phase.IDLE:
            return int(automatic.direction)
    # A manual reversor is not a new trip. Keep the assigned head through
    # neutral, braking and short manoeuvres until an actual service handoff.
    return int(cab_runtime.active_trip_direction) if is_instance_valid(cab_runtime) else 1

func select_assigned_cab(control_transfer: bool = false) -> bool:
    if not is_instance_valid(cab_runtime): return false
    return cab_runtime.bind_trip_direction(assigned_cab_direction(),control_transfer)

func _update_camera() -> void:
    if bool(get_meta("dispatch_background",false)): return
    if _in_motion_step: return
    if not is_instance_valid(camera) or not is_instance_valid(train): return
    if camera_mode=="walk" and is_instance_valid(line.gameplay) and is_instance_valid(line.gameplay.player) and is_instance_valid(line.gameplay.player.eye):
        camera.global_transform=line.gameplay.player.eye.global_transform
        return
    _place_consist()
    if is_instance_valid(cab_runtime) and not driver_has_control(): select_assigned_cab()
    if camera_mode=="flight":
        _constrain_flight()
        camera.global_position=flight_position
        camera.global_basis=Basis.from_euler(Vector3(-orbit_pitch,orbit_yaw,0))
        return
    if camera_mode=="platform" and is_instance_valid(_platform_station):
        camera.global_position=_platform_station.to_global(Vector3(-2.3,2.8,32.0))
        camera.global_basis=Basis.from_euler(Vector3(-orbit_pitch,PI+orbit_yaw,0))
        return
    if camera_mode=="external" and _focused_car>=0 and _focused_car<_car_centers.size():
        var car: Node3D=_pose_cars[_focused_car].node
        var focus := car.to_global((_pose_cache[car] as AABB).get_center())+camera_pan
        camera.global_position=focus+Vector3(sin(orbit_yaw)*cos(orbit_pitch),sin(orbit_pitch),cos(orbit_yaw)*cos(orbit_pitch))*orbit_radius
        if camera.global_position.distance_squared_to(focus)>0.001: camera.look_at(focus)
        return
    super._update_camera()

func _set_camera_mode(mode: String) -> void:
    if mode=="walk" and is_instance_valid(line.gameplay) and line.gameplay.direct_driver: mode="cabin"
    if mode=="platform" and camera_mode!="platform":
        if not platform_camera_available(): return
        _platform_station=_station
    if mode=="flight" and is_instance_valid(camera):
        flight_position=camera.global_position
        _flight_region_key=""
    super._set_camera_mode(mode)
    if camera_mode!="platform": _platform_station=null
    if is_instance_valid(line) and is_instance_valid(line.streamer): line.streamer.refresh()

func release_distant_platform_camera() -> void:
    if camera_mode!="platform" or not is_instance_valid(_platform_station): return
    var pinned: int=line.streamer.player_station_index()
    for record in line.stations:
        if line.station_instance(int(record.index))!=_platform_station: continue
        if int(record.index)==pinned: return
        var margin: float=float(line.layout.free_camera.station_retention_margin)
        if distance+_train_bounds.end.z>=float(record.low)-margin and distance+_train_bounds.position.z<=float(record.high)+margin: return
        # The existing platform view ceases to be available beyond the active
        # corridor. Use the ordinary exterior view, without moving the player.
        _platform_station=null
        camera_mode="external"
        _update_camera()
        return

func _flight_region() -> Dictionary:
    var policy: Dictionary=line.layout.free_camera
    var index: int=line.streamer.player_station_index()
    # The character's ownership decides the region, never train speed. An
    # onboard camera therefore keeps the same frame through every stop/start.
    if index>=0 and line.streamer.is_loaded(index):
        var actual: AABB=line.streamer.station_camera_bounds(index)
        var box: AABB=actual.grow(float(policy.station_exterior_margin))
        # Include all authored stairs/transfers; longitudinal extension into
        # adjoining tunnel space is capped separately from exterior clearance.
        box.position.z=actual.position.z-float(policy.station_tunnel_margin)
        box.size.z=actual.size.z+2.0*float(policy.station_tunnel_margin)
        return {"key":"station:%d" % index,"frame":Transform3D.IDENTITY,"bounds":box}
    var frame: Transform3D=line.path.frame_at(distance,track_x)
    var inverse: Transform3D=frame.affine_inverse()
    var box:=AABB()
    var found:=false
    for record in _pose_cars:
        var car_bounds: AABB=inverse*(record.node.global_transform*(_pose_cache[record.node] as AABB))
        box=box.merge(car_bounds) if found else car_bounds
        found=true
    if not found: box=_train_bounds
    box.position.x-=float(policy.train_side_margin)
    box.size.x+=2.0*float(policy.train_side_margin)
    box.position.z-=float(policy.train_end_margin)
    box.size.z+=2.0*float(policy.train_end_margin)
    box.size.y+=float(policy.train_top_margin)
    return {"key":"train","frame":frame,"bounds":box}

func _constrain_flight() -> void:
    var region: Dictionary=_flight_region()
    var frame: Transform3D=region.frame
    var key: String=str(region.key)
    # Carry the camera with the moving train's frame, including bends. It does
    # not remain at the old world boundary while the whole region moves away.
    if key=="train" and key==_flight_region_key:
        flight_position=frame*(_flight_frame.affine_inverse()*flight_position)
    var point: Vector3=frame.affine_inverse()*flight_position
    var box: AABB=region.bounds
    point=Vector3(clampf(point.x,box.position.x,box.end.x),clampf(point.y,box.position.y,box.end.y),clampf(point.z,box.position.z,box.end.z))
    flight_position=frame*point
    _flight_frame=frame
    _flight_region_key=key

func _publish_diagnostics() -> void:
    pass

func driver_has_control() -> bool:
    return is_instance_valid(line.gameplay) and line.gameplay.running and line.gameplay.role=="driver" and line.gameplay.driver_seated

func _input(event: InputEvent) -> void:
    if bool(get_meta("dispatch_background",false)): return
    if is_instance_valid(line.gameplay) and (not line.gameplay.running or camera_mode=="walk"): return
    super._input(event)

func _unhandled_input(event: InputEvent) -> void:
    if bool(get_meta("dispatch_background",false)): return
    if is_instance_valid(line.gameplay) and (not line.gameplay.running or camera_mode=="walk"): return
    super._unhandled_input(event)

func activate_character_view(eye: Node3D) -> bool:
    camera_touch_id=-1
    if not is_instance_valid(camera) or not is_instance_valid(eye): return false
    if is_instance_valid(cab_runtime): cab_runtime.cancel_interaction()
    if is_instance_valid(_flight_ui): _flight_ui._release_pointer()
    _touch_points.clear()
    _pinching=false
    touch_dragging=false
    camera_mode="walk"
    camera.global_transform=eye.global_transform
    camera.make_current()
    return camera.is_current()
