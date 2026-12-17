extends "res://modules/line/station_streamer.gd"
## Preserve the existing single demand/retention/pump. Only bridge construction
## and readiness to the universal loader; no NPC readiness is claimed.
var ownership: Dictionary = {}

func is_service_ready(index: int) -> bool:
    return is_loaded(index) and state(index)==State.SERVICE_READY

func _load_station(index: int) -> bool:
    # Reuse an already prepared instance; the native pump remains the only
    # constructor and retry owner.
    if is_service_ready(index): return true
    if is_loaded(index): return await _prepare_service(index,station(index))
    _errors.erase(index)
    var id: String = str(line.stations[index].module_id)
    _states[index] = State.SCENE_CREATING
    _loading_id = id
    var result: Dictionary = await line.loader.load_module(id,line,"scene",{"index":index})
    _loading_id = ""
    if not result.get("ready",false): return _load_failed(index,str(result.get("error")))
    var instance := result.instance as Node3D
    if not _wanted.has(index):
        await line.loader.release_module(str(result.release.owner_token))
        return true
    instances[index] = instance
    ownership[instance] = str(result.release.owner_token)
    var budget = BuildBudget.new(self,2000)
    _scene_bounds[index] = await _measure_station(instance,budget)
    budget.release_sources()
    if not await _prepare_service(index,instance): return false
    station_loaded.emit(index,instance)
    return true

func _prepare_service(index: int, node: Node3D) -> bool:
    if not is_instance_valid(node): return false
    _states[index] = State.SCENE_READY
    if is_instance_valid(line.crowd):
        await line.crowd.add_platform(line.stations[index],node)
        var deadline: int=Time.get_ticks_msec()+180000
        while not line.crowd.platform_ready(index):
            var reason: String=line.crowd.platform_error(index)
            if not reason.is_empty() or Time.get_ticks_msec()>deadline:
                return _load_failed(index,"PLATFORM_PASSENGERS_NOT_READY: "+(reason if not reason.is_empty() else "NPC_PREPARATION_TIMEOUT"))
            if not is_instance_valid(node) or not _wanted.has(index): return false
            await get_tree().process_frame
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
    if not is_instance_valid(line): return
    if _startup_target>=0 and not is_instance_valid(line.gameplay):
        _wanted.clear()
        _wanted[_startup_target] = true
        _retention.clear()
        _retention[_startup_target] = PLAYER
        _next_index = _startup_target
        if not _busy:
            _busy = true
            call_deferred("_pump")
        return
    if is_instance_valid(line.gameplay) and line.gameplay.direct_driver and line.tokens.has("depot_malinovka") and absf(line.train.speed)<0.05 and line.train.distance>float(line.layout.depot_socket_z):
        _wanted.clear()
        _retention.clear()
        _next_index = -1
        return
    super.refresh()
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

        elif not line.gameplay.virtual_wait:
            # The RUN target remains authoritative. Once it is ready, use the same
            # pump to prepare one following heavy station before the current stop.
            # A player waiting on a platform never generates this demand.
            var travelling: bool = line.gameplay.direct_driver or is_instance_valid(line.gameplay.player.aboard)
            if travelling and _next_index>=0 and is_service_ready(_next_index):
                var following: int = _next_index+_direction
                if following>=0 and following<line.stations.size() and str(line.stations[following].module_id) in ["ploshchad_lenina","oktyabrskaya","ploshchad_pobedy"]:
                    var occupied_previous := false
                    for index in _retention:
                        if int(index)!=_next_index and int(index)!=following:
                            occupied_previous = true
                            break
                    if not occupied_previous: _wanted[following]=true
