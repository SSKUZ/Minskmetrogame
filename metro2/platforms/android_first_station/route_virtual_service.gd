extends "res://modules/gameplay/virtual_train_service.gd"
## Native hidden-reuse safety and minute headway, no second train or scheduler.
var _initial_depot_activation := false
var _initial_depot_used := false

func _approach(index: int,travel_direction: int,train: Node3D) -> Dictionary:
    if not _initial_depot_used and index==0 and service.role=="passenger" and service.host.selected_start_index==0 and service.host.route_role=="passenger":
        var z: float=float(service.line.layout.depot_train_root_z)
        service.line.bind_trip_direction(1)
        var box: AABB=service.line.path.frame_at(z,float(_policy.track_x["1"]))*train._train_bounds
        return {"z":z,"direction":1,"speed":0.0,"bounds":box,"travel_seconds":0.0,"initial_depot":true}
    service.line.bind_trip_direction(travel_direction)
    return super._approach(index,travel_direction,train)

func _outside_station_view(box: AABB,index: int) -> bool:
    if _initial_depot_activation and index==0: return true
    return super._outside_station_view(box,index)

func _audio_quiet(train: Node3D) -> bool:
    if train.info_binding.audio.announcer.is_busy(): return false
    for kind in ["AudioStreamPlayer","AudioStreamPlayer3D","AudioStreamPlayer2D"]:
        for player in train.find_children("*",kind,true,false):
            if player.playing and player.volume_db>float(_policy.shuttle.recycle_below_db): return false
    return true

func _activate(data: Dictionary,slot: Dictionary,index: int,candidate: Dictionary) -> bool:
    var depot_start: bool=bool(candidate.get("initial_depot",false)) and not _initial_depot_used
    if depot_start:
        var duty: Node=service.line.duty
        if not service.line.tokens.has("depot_malinovka"):
            if is_instance_valid(duty) and not duty._depot_busy: duty._ensure_depot()
            data.attempts=maxi(0,int(data.attempts)-1)
            data.reason="Подготовка депо Малиновка"
            return false
    var centre: float = float(_policy.track_x[str(candidate.direction)])
    for tunnel in service.line.tunnels:
        if is_equal_approx(tunnel.center_x,centre): continue
        # The existing LineTunnel already owns both conductor variants. Rebind
        # its parameter only while the original consist is hidden and unoccupied.
        if tunnel._base_busy or tunnel._busy:
            if not data.has("track_binding_at"): data.track_binding_at = _now()
            if _now()-float(data.track_binding_at)>60.0:
                _block_call("Не завершена подготовка пути. Доступен штатный повтор.")
            data.attempts = maxi(0,int(data.attempts)-1)
            data.reason = "Подготовка существующих ресурсов встречного пути"
            return false
        for key in tunnel._base_active.keys(): tunnel._release_base(tunnel._base_active[key])
        tunnel._base_active.clear()
        for key in tunnel._route_active.keys():
            var section: Node3D = tunnel._route_active[key]
            tunnel._store.release_chunk(section)
            section.queue_free()
        tunnel._route_active.clear()
        tunnel.center_x = centre
        tunnel.base_ready = false
        tunnel.sync_to_view()
    service.train.trip_direction = int(candidate.direction)
    service.train.select_assigned_cab()
    _initial_depot_activation=depot_start
    var activated: bool=super._activate(data,slot,index,candidate)
    _initial_depot_activation=false
    if activated and depot_start: _initial_depot_used=true
    return activated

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
    var duty: Node=service.line.duty
    if is_instance_valid(duty) and duty.active and not duty.can_depart() and travel_direction<0:
        return 0.0
    return super.traffic_remaining(actor,travel_direction)
