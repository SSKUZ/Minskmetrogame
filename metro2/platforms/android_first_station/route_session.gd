extends "res://modules/gameplay/gameplay_service.gd"
## Android host binds the existing TZ67 service to its already-created player,
## loader and walking geometry. No second player, train or automatic authority.
var host: Node3D
var last_error := ""
var driver_requested := false

func initialize_route(world: Node3D) -> Dictionary:
    line = world
    host = world.host
    train = world.train
    player = host.player
    rules = host.rules
    _geometry = host.walking
    role = host.route_role
    direct_driver = role=="driver"
    driver_seated = direct_driver
    _safe_station = host.selected_start_index
    start_station = _safe_station
    line.gameplay = self
    line.passengers = host
    timetable = preload("res://platforms/android_first_station/route_virtual_service.gd").new()
    timetable.initialize(self)
    if not timetable.available: return {"ready":false,"error":"TZ67_DISPATCH_PARAMETERS_MISSING"}
    interaction = preload("res://platforms/android_first_station/route_interaction.gd").new()
    add_child(interaction)
    interaction.initialize(self)
    automatic = preload("res://platforms/android_first_station/route_automatic.gd").new()
    add_child(automatic)
    automatic.initialize(self)
    line.automatic = automatic
    ui = preload("res://platforms/android_first_station/route_gameplay_ui.gd").new()
    add_child(ui)
    ui.initialize(self)
    ui.hide()
    return {"ready":true}

func _update_walk_door_geometry() -> void:
    # RouteWorld applies the shared walking constraints after platform selection.
    pass

func start_route() -> bool:
    line.duty=preload("res://platforms/android_first_station/route_duty.gd").new()
    line.add_child(line.duty)
    line.duty.initialize_route(self)
    prepared = true
    running = true
    timetable.register_current_train()
    if role=="driver":
        timetable.cancel()
        automatic.disable()
        _set_automatic(false)
        if not _activate_direct_driver():
            running = false
            last_error = "LEADING_CAB_CONTROL_TRANSFER_FAILED"
            return false
    else:
        _set_automatic(true)
        _retire_train(true) # Hidden before the player's first gameplay frame.
        timetable.schedule(start_station)
        _use_character_view()
    ui.show()
    line.streamer.clear_startup_target()
    _sync_host()
    for tunnel in line.tunnels: tunnel.configure(train.train,train._train_bounds,host.camera)
    return true

func switch_role(next_role: String) -> void:
    if next_role=="driver":
        if not running or _respawning or role=="driver": return
        driver_requested=true
        ui.notice("Подойдите к головному вагону, чтобы стать машинистом")
        return
    driver_requested=false
    super.switch_role(next_role)
    _sync_host()

func first_car() -> Node3D:
    if train.cab_presenter==null: return super.first_car()
    if train.cab_presenter.is_cab_b():
        return train.cab_presenter.occupied_car()
    return train.cab_presenter.leading_car()

func enter_requested_driver(point: Dictionary) -> void:
    if not driver_requested or not running or _respawning: return
    if point.car!=first_car() or player.aboard!=point.car: return
    # The original role handoff retains its stopped-train/station checks,
    # automatic-service release, brake state and shared input authority.
    if role=="driver":
        if absf(train.speed)>.05 or station_at_train()<0: return
        if not _activate_direct_driver(): return
    else:
        super.switch_role("driver")
    if role=="driver" and driver_seated:
        driver_requested=false
    _sync_host()

func _driver_to_passenger() -> void:
    if station_at_train()<0 or absf(train.speed)>0.05:
        ui.notice("Покинуть пульт можно после остановки на готовой станции")
        return
    var demand: float = float(train.cab_runtime.controller_value)
    _ensure_player()
    var car: Node3D = first_car()
    var feet: Vector3 = train.cab_runtime.to_global(Vector3(0.05,1.073-train.cab_runtime.POSITION.y,2.18))
    if not _geometry.covers(car,feet,0.30):
        ui.notice("Пол ведущей кабины ещё не подготовлен")
        return
    player.attach_car(car)
    direct_driver = false
    driver_seated = true
    player.active = true
    super.leave_driver(true) # Native cab-local exit; never a station teleport.
    if train.cab_presenter!=null: train.cab_presenter.leave()
    role = "passenger"
    _set_automatic(true)
    automatic.enable(demand)
    timetable.handover(train)
    line.streamer.register_player(player)
    _use_character_view()

func walk_action() -> void:
    if direct_driver:
        _driver_to_passenger()
    else:
        super.walk_action()
    _sync_host()

func _use_character_view() -> void:
    if train.camera_mode!="walk" or not train.camera.is_current(): train.activate_character_view(player.eye)
    var projection := player.eye.get_node_or_null("PassengerGameCamera") as Camera3D
    if projection!=null:
        train.camera.keep_aspect = projection.keep_aspect
        train.camera.fov = projection.fov
    host.camera = train.camera

func _sync_host() -> void:
    if train.cab_presenter!=null:
        if role!="driver" or not driver_seated:
            train.cab_presenter.leave()
        elif train.cab_presenter.is_cab_b() and is_instance_valid(player):
            # The direct-driver proxy is inactive, but remains physically at
            # the occupied CAB_B as the train moves, never at CAB_A.
            player.sync_carrier()
            player.global_transform=Transform3D(train.cab_runtime.global_basis,train.cab_runtime.to_global(Vector3(-0.55,0.08,2.12)))
    if (role!="driver" or not driver_seated) and (host.route_role=="driver" or host.driver_seated):
        train.cab_runtime.disable_mirror_views("left_driver_position")
    host.route_role = role
    host.driver_seated = driver_seated
    host.camera = train.camera
    train.cab_runtime.set_process_input(role=="driver" and driver_seated)
    train.cab_runtime.set_process_unhandled_input(role=="driver" and driver_seated)
    if is_instance_valid(host.joystick): host.joystick.visible = not driver_seated
    if train.camera_mode=="walk": _use_character_view()

func request_walk_area(target: Vector3=Vector3.INF) -> void:
    host.request_walk_area(target)

func respawn(message: String) -> void:
    host.respawn(message)

func _process(_delta: float) -> void:
    if not running: return
    _sync_host()
    line._start_service_if_ready()
    if train.camera_mode=="walk": train._update_camera()
    if role=="passenger" and not is_instance_valid(player.aboard):
        host.notice(timetable.status_text())
