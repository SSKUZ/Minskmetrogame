extends "res://modules/gameplay/automatic_service.gd"
## Reuse TZ67's entire driving/doors/dwell/terminal state machine.
func enable(initial_master: float=NAN) -> void:
    service.line.bind_trip_direction(int(service.train.cab_runtime.direction))
    super.enable(initial_master)

func approach_station(index: int,travel_direction: int) -> void:
    service.line.bind_trip_direction(travel_direction)
    super.approach_station(index,travel_direction)

func _physics_process(delta: float) -> void:
    if service.running and service.role=="passenger" and not service.virtual_wait:
        if target<0 or target>=service.line.stations.size():
            _run_out(delta)
            return
        if phase==Phase.DWELL and target==0 and direction>0 and not service.line.passengers.complete():
            # The ordinary dwell deadline must not cancel an in-progress
            # Malinovka boarding queue before people reach the real doors.
            dwell_left=maxf(0.0,dwell_left-delta)
            _drive(-1.0,delta)
            return
        if phase==Phase.TERMINAL and target==0 and direction<0:
            _drive(-1.0,delta)
            if boundary_departure_ready(target,direction):
                phase=Phase.DWELL
                dwell_left=0.0
                _phase_at=_now()
            return
    var previous: int = direction
    super._physics_process(delta)
    if direction!=previous and direction in [-1,1]:
        service.line.bind_trip_direction(direction)
        service.train.select_assigned_cab()

func boundary_departure_ready(index: int,travel_direction: int) -> bool:
    if index==service.line.stations.size()-1 and travel_direction>0: return true
    if index==0 and travel_direction<0:
        return service.line.terminal_departure_ready()
    return false

func _run_out(delta: float) -> void:
    if phase!=Phase.RUN or not service.line.ready_for_service:
        _drive(-1.0,delta)
        return
    var train: Node3D=service.train
    var endpoint: float=float(service.line.layout.depot_train_root_z) if direction<0 else float(service.line.path.lower_z)-float(train._train_bounds.position.z)+8.0
    var remaining: float=(float(train.distance)-endpoint)*float(direction)
    if direction<0 and remaining<=.40 and absf(train.speed)<.10:
        _drive(-1.0,delta)
        return
    var desired: float=minf(float(service.rules.service.cruise_speed),sqrt(maxf(0.0,2.0*float(service.rules.service.braking_deceleration)*maxf(0.0,remaining-.3))))
    var demand: float=clampf((desired-absf(train.speed))*.9,-1.0,1.0)
    if not train.door_system.can_move(): demand=-1.0
    _drive(demand,delta)
    if remaining<1.0 and absf(train.speed)<.05 and is_instance_valid(service.player.aboard):
        service.ui.notice("Граница Mini Route: скрытый перенос ожидает освобождения состава. Перенос с игроком на борту не выполняется.")

