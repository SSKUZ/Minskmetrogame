extends "res://modules/gameplay/virtual_train_service.gd"
## Native hidden-reuse safety and minute headway, no second train or scheduler.
var _initial_depot_activation := false
var _initial_depot_used := false

func _approach(index: int,travel_direction: int,train: Node3D) -> Dictionary:
    if index!=0:
        service.line.bind_trip_direction(travel_direction)
        var candidate: Dictionary=super._approach(index,travel_direction,train)
        _prepare_approach_track(train,candidate)
        return candidate
    if travel_direction!=1 or service.role!="passenger": return {}
    # Use the authored depot departure mark, already on the opposite route track.
    # This point is beyond the tunnel-only search's upper bound.
    var z: float=float(service.line.layout.depot_train_root_z)
    var track: float=float(_policy.track_x["1"])
    var box: AABB=service.line.path.frame_at(z,track)*train._train_bounds
    var first: bool=not _initial_depot_used and service.host.selected_start_index==0
    if not first and not _outside_station_view(box,index): return {}
    service.line.bind_trip_direction(1)
    var candidate: Dictionary={"z":z,"direction":1,"speed":0.0,"bounds":box,"travel_seconds":0.0,"initial_depot":first}
    _prepare_approach_track(train,candidate)
    return candidate

func _prepare_approach_track(train: Node3D, candidate: Dictionary) -> void:
    if candidate.is_empty() or train.train.visible or _occupied(train) or pending.get("state","")!="REUSABLE": return
    var track: float=float(_policy.track_x[str(candidate.direction)])
    for tunnel in service.line.tunnels:
        tunnel.prepare_incoming_track(str(pending.id),track,float(candidate.z),int(candidate.direction),float(candidate.speed),train._train_bounds)

func _outside_station_view(box: AABB,index: int) -> bool:
    if _initial_depot_activation and index==0: return true
    return super._outside_station_view(box,index)

func _reusable(slot: Dictionary,index: int) -> bool:
    if index==0 and int(slot.automatic.direction)<0:
        var train: Node3D=slot.context.train
        var depot_stop: float=float(service.line.layout.depot_train_root_z)
        if train.speed>.05 or train.distance<depot_stop-.85: return false
    return super._reusable(slot,index)

func _audio_quiet(train: Node3D) -> bool:
    if train.info_binding.audio.announcer.is_busy(): return false
    for kind in ["AudioStreamPlayer","AudioStreamPlayer3D","AudioStreamPlayer2D"]:
        for player in train.find_children("*",kind,true,false):
            if player.playing and player.volume_db>float(_policy.shuttle.recycle_below_db): return false
    return true

func _activate(data: Dictionary,slot: Dictionary,index: int,candidate: Dictionary) -> bool:
    var depot_start: bool=bool(candidate.get("initial_depot",false)) and not _initial_depot_used
    # The hidden consist's base corridor is requested before its due departure.
    # Decorative chunks can still be waiting for the station pump; their
    # completion has no bearing on the physical readiness of this track.
    for tunnel in service.line.tunnels:
        if tunnel.incoming_track_ready(str(data.id)): continue
        if not data.has("track_binding_at"): data.track_binding_at = _now()
        if _now()-float(data.track_binding_at)>60.0:
            _block_call("Не завершена подготовка базового пути. Доступен штатный повтор.")
        else:
            data.reason="Подготовка базового встречного пути"
        data.attempts=maxi(0,int(data.attempts)-1)
        return false
    data.erase("track_binding_at")
    service.train.trip_direction = int(candidate.direction)
    service.train.select_assigned_cab()
    _initial_depot_activation=depot_start
    var activated: bool=super._activate(data,slot,index,candidate)
    _initial_depot_activation=false
    if activated and index==0: _initial_depot_used=true
    return activated

func retry_dispatch() -> void:
    if pending.get("state","")=="BLOCKED": pending.erase("track_binding_at")
    super.retry_dispatch()

func _retire(slot: Dictionary) -> void:
    super._retire(slot)
    # This point is reached only after the native view/audio/occupancy guards.
    var profile: Dictionary=service.host.config.get("build_profile",{})
    if not profile.is_empty() and not bool(slot.active) and not pending.is_empty():
        pending.arrival_at=_now()+float(profile.hidden_return_seconds)

func terminal_ready(visit: int, train: Node3D=null) -> bool:
    var profile: Dictionary=service.host.config.get("build_profile",{})
    if not profile.is_empty():
        var actor: Node3D=train if is_instance_valid(train) else service.train
        var index: int=station_at_vehicle(actor,service.line.passengers)
        if index>=0 and str(service.line.stations[index].module_id) not in profile.true_terminal_module_ids:
            return true # Temporary route boundary: native reversal, no real terminal duty.
    return super.terminal_ready(visit,train)

func traffic_remaining(actor: Node3D,travel_direction: int) -> float:
    return super.traffic_remaining(actor,travel_direction)

