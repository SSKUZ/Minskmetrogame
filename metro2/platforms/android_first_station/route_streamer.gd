extends "res://modules/line/station_streamer.gd"
## Preserve the existing single demand/retention/pump. Only bridge construction
## and readiness to the universal loader; no NPC readiness is claimed.
var ownership: Dictionary = {}
var _bounds_by_source: Dictionary={}
var _station_load_times: Dictionary={}
var _station_load_phases: Dictionary={}
var _demand_since: Dictionary={}
var _warm_requested_ms:=0
var _cancelled_loads:=0
var _warm_station:=-1
var _door_transfer_station:=-1

func streaming_metrics() -> Dictionary:
    var snapshot: Dictionary=super.streaming_metrics()
    snapshot["station_wall_ms"]=_station_load_times.duplicate()
    snapshot["station_phases_ms"]=_station_load_phases.duplicate()
    snapshot["warm_requested_ms"]=_warm_requested_ms
    snapshot["cancelled_loads"]=_cancelled_loads
    snapshot["warm_station_index"]=_warm_station
    snapshot["door_transfer_station"]=_door_transfer_station
    return snapshot

func player_station_index() -> int:
    var passenger := _player.get_ref() as Node3D if _player!=null else null
    if is_instance_valid(passenger) and bool(passenger.get("active")) and not is_instance_valid(passenger.get("aboard")):
        var owner: Node3D=line.station_at_point(passenger.global_position)
        if is_instance_valid(owner):
            var index: int=int(owner.get_meta("route_station_index",-1))
            if index>=0 and station(index)==owner: return index
    return super.player_station_index()

func _still_requested(index: int) -> bool:
    return not _stopping and not line.host.cancelled and _wanted.has(index)

func is_service_ready(index: int) -> bool:
    return is_loaded(index) and state(index)==State.SERVICE_READY

func connector_slice_us(index: int) -> int:
    # Prepared scenes normally skip clipping. Keep the existing cooperative
    # fallback for native scenes, with separate loading-screen headroom.
    if not line.host.playing: return 6500
    if index==_next_index and _door_transfer_station<0:
        var distance: float=absf(_z-float(line.stations[index].stop_z))
        var lead: float=maxf(float(line.layout.streaming.approach_guard_m),_speed*minf(8.0,_load_seconds))
        if distance<=lead: return 2600
    return 1500

func _record_demand() -> void:
    for index in _demand_since.keys():
        if not _wanted.has(index) or is_service_ready(int(index)): _demand_since.erase(index)
    for index in _wanted:
        if not _demand_since.has(index) and not is_service_ready(int(index)):
            _demand_since[index]=Time.get_ticks_msec()

func _load_station(index: int) -> bool:
    # Reuse an already prepared instance; the native pump remains the only
    # constructor and retry owner.
    if is_service_ready(index): return true
    if is_loaded(index):
        var retry_node:=station(index)
        var ready: bool=await _prepare_service(index,retry_node)
        if ready and is_service_ready(index): station_loaded.emit(index,retry_node)
        return ready
    _errors.erase(index)
    var id: String = str(line.stations[index].module_id)
    var started:=Time.get_ticks_msec()
    var startup: bool=not line.host.playing
    var queued: int=maxi(0,started-int(_demand_since.get(index,started)))
    _states[index] = State.RESOURCE_PREPARING
    _loading_id = id
    var result: Dictionary = await line.loader.load_module(id,line,"scene",
        {"index":index,"required":_still_requested.bind(index),"keep_scene_template":false,
            "separate_scene_attach":not startup})
    var scene_ready_ms:=Time.get_ticks_msec()
    _loading_id = ""
    if result.get("state","")=="CANCELLED":
        _cancelled_loads+=1
        return true
    if not result.get("ready",false): return _load_failed(index,str(result.get("error")))
    var instance := result.instance as Node3D
    if not _still_requested(index):
        _cancelled_loads+=1
        await line.loader.release_module(str(result.release.owner_token))
        return true
    instances[index] = instance
    ownership[instance] = str(result.release.owner_token)
    var source: Dictionary=instance.get_meta("station_render",{})
    var key: String=str(source.get("source_key",""))
    if not key.is_empty() and _bounds_by_source.has(key):
        _scene_bounds[index]=instance.global_transform*(_bounds_by_source[key] as AABB)
    else:
        var budget = BuildBudget.new(self,5000 if startup else 2000)
        _building_budget=budget
        var bounds: AABB=await _measure_station(instance,budget)
        budget.release_sources()
        _building_budget=null
        if not is_instance_valid(instance) or _stopping: return true
        _scene_bounds[index]=bounds
        if not key.is_empty(): _bounds_by_source[key]=instance.global_transform.affine_inverse()*bounds
    if not _still_requested(index): return true
    var service_started_ms:=Time.get_ticks_msec()
    if not await _prepare_service(index,instance): return false
    if not is_service_ready(index): return true
    var elapsed:=Time.get_ticks_msec()-started
    _station_load_times[id]=elapsed
    _station_load_phases[id]={"startup":startup,"queued":queued,"scene_wall":scene_ready_ms-started,
        "bounds_wall":service_started_ms-scene_ready_ms,"service_wall":Time.get_ticks_msec()-service_started_ms,
        "ready_at_ms":Time.get_ticks_msec()}
    _demand_since.erase(index)
    _load_seconds=clampf(maxf(float(elapsed)*.001,_load_seconds*.8),2.0,90.0)
    station_loaded.emit(index,instance)
    return true

func _prepare_service(index: int, node: Node3D) -> bool:
    if not is_instance_valid(node) or not _still_requested(index): return false
    if not node.has_meta("station_physics_live"): return _load_failed(index,"STATION_PHYSICS_NOT_REGISTERED")
    _states[index] = State.SCENE_READY
    if is_instance_valid(line.crowd):
        await line.crowd.add_platform(line.stations[index],node)
        var deadline: int=Time.get_ticks_msec()+180000
        while not line.crowd.platform_ready(index):
            var reason: String=line.crowd.platform_error(index)
            if not reason.is_empty() or Time.get_ticks_msec()>deadline:
                return _load_failed(index,"PLATFORM_PASSENGERS_NOT_READY: "+(reason if not reason.is_empty() else "NPC_PREPARATION_TIMEOUT"))
            if not is_instance_valid(node) or not _still_requested(index): return true
            await get_tree().process_frame
    if not _still_requested(index): return true
    _states[index] = State.SERVICE_READY
    return true

func _dispose_station(node: Node3D) -> void:
    if ownership.has(node):
        var token: String = ownership[node]
        ownership.erase(node)
        await line.loader.release_module(token)
    elif is_instance_valid(node):
        node.queue_free()
        await get_tree().process_frame

func refresh() -> void:
    if _stopping or not is_instance_valid(line): return
    if line.host.cancelled:
        _wanted.clear()
        _retention.clear()
        _demand_since.clear()
        return
    if _startup_target>=0 and not is_instance_valid(line.gameplay):
        _wanted.clear()
        _wanted[_startup_target] = true
        _retention.clear()
        _retention[_startup_target] = PLAYER
        _next_index = _startup_target
        _record_demand()
        if not _busy:
            _busy = true
            call_deferred("_pump")
        return
    if is_instance_valid(line.gameplay) and line.gameplay.direct_driver and line.tokens.has("depot_malinovka") and absf(line.train.speed)<0.05 and line.train.distance>float(line.layout.depot_socket_z):
        _wanted.clear()
        _retention.clear()
        _demand_since.clear()
        _next_index = -1
        return
    _door_transfer_station=_open_transfer_station()
    var direction: int=int(line.train.cab_runtime.direction) if _door_transfer_station>=0 else 0
    if direction==0: direction=_direction
    var next_at_door: int=_door_transfer_station+direction if _door_transfer_station>=0 else -1
    var keep_next: bool=_door_transfer_station>=0 and next_at_door>=0 and next_at_door<line.stations.size() and _wanted.has(next_at_door)
    var previous_warm:=_warm_station
    super.refresh()
    _warm_station=-1
    if is_instance_valid(line.gameplay) and line.gameplay.running:
        var waiting: int = line.gameplay.timetable.platform_shuttle_station()
        if waiting>=0:
            # One physical train may depart, but it does not demand distant
            # station scenes while the real character remains on this platform.
            _wanted.clear()
            _wanted[waiting] = true
            _retention.clear()
            _retention[waiting] = PLAYER|CAMERA
            _next_index = waiting

        elif not line.gameplay.virtual_wait and _door_transfer_station<0:
            # One speculative template follows the actual route direction.
            # The next station itself remains the single pump's primary demand.
            var travelling: bool=line.gameplay.direct_driver or is_instance_valid(line.gameplay.player.aboard)
            if travelling and _next_index>=0 and is_service_ready(_next_index):
                var following: int=_next_index+_direction
                var distance: float=absf(_z-float(line.stations[_next_index].stop_z))
                var lead: float=maxf(float(line.layout.streaming.prefetch_min_m),_speed*_load_seconds)
                if following>=0 and following<line.stations.size() and distance<=lead and not is_loaded(following):
                    _warm_station=following
    if _door_transfer_station>=0:
        # Decode only the next station's local template while the sill is in
        # use. The existing handoff guard below still governs scene attachment.
        if next_at_door>=0 and next_at_door<line.stations.size() and not is_loaded(next_at_door):
            _warm_station=next_at_door
        # A stopped, open train and the same platform keep ownership on both
        # sides of the sill. Keep existing adjacent work, but don't start or
        # cancel it just because the physical passenger changed carriers.
        if _next_index!=_door_transfer_station and _next_index!=next_at_door and not _retention.has(_next_index):
            _wanted.erase(_next_index)
        if keep_next:
            _wanted[next_at_door]=true
        elif not _retention.has(next_at_door):
            _wanted.erase(next_at_door)
        _next_index=next_at_door if keep_next else _door_transfer_station
        _wanted[_door_transfer_station]=true
        _retention[_door_transfer_station]=int(_retention.get(_door_transfer_station,0))|TRAIN
        if keep_next and previous_warm==next_at_door+direction and previous_warm>=0 and not is_loaded(previous_warm):
            _warm_station=previous_warm
    _record_demand()
    if _warm_station!=previous_warm:
        _warm_requested_ms=Time.get_ticks_msec() if _warm_station>=0 else 0
    var warm_id: String=str(line.stations[_warm_station].module_id) if _warm_station>=0 else ""
    if is_instance_valid(line.loader): line.loader.prefetch_local(warm_id)

func _open_transfer_station() -> int:
    if not is_instance_valid(line.gameplay) or not line.gameplay.running or line.gameplay.virtual_wait or line.gameplay.role!="passenger": return -1
    var passenger: Node3D=line.gameplay.player
    if not is_instance_valid(passenger) or not passenger.active or not is_instance_valid(line.train): return -1
    if absf(float(line.train.speed))>=.05 or not line.train.layout.platform_selected: return -1
    var doors: Node=line.train.door_system
    if not doors.target_open and float(doors.openness)<=0.0: return -1
    var platform: Node3D=line.selected_platform_owner(line.train.layout)
    if not is_instance_valid(platform): return -1
    var index: int=platform.get_meta("route_station_index",-1)
    if index<0 or station(index)!=platform: return -1
    return index if is_instance_valid(passenger.aboard) or player_station_index()==index else -1
