extends "res://modules/gameplay/automatic_service.gd"
## Short-route adapter of the existing automatic service: no NPC, timetable,
## announcements or terminal reversal. _drive remains the original cab command.
func initialize(owner_service: Node) -> void:
    service = owner_service
    process_priority = -15
    phase = Phase.DWELL
    dwell_left = 12.0
    target = 1

func _physics_process(delta: float) -> void:
    if not service.playing or service.route_role!="passenger": return
    var train: Node3D = service.consist
    if not train.service_ready: return
    match phase:
        Phase.DWELL:
            _drive(-1.0,delta)
            if not is_instance_valid(service.player.aboard): return
            dwell_left = maxf(0,dwell_left-delta)
            service.notice("Отправление через %.0f с" % dwell_left)
            if dwell_left>0 or not service.active_route.doorways_clear(): return
            train.door_system.request_close()
            phase = Phase.CLOSING
        Phase.CLOSING:
            _drive(-1.0,delta)
            if not service.active_route.doorways_clear():
                train.door_system.request_side(-1,train.speed)
                dwell_left = 3.0
                phase = Phase.DWELL
                return
            if train.door_system.can_move(): phase = Phase.RUN
        Phase.RUN:
            var record: Dictionary = service.active_route.stations[target]
            var remaining: float = train.distance-float(record.stop_z)
            var speed: float = absf(train.speed)
            var desired: float = minf(float(service.rules.service.cruise_speed),sqrt(2.0*float(service.rules.service.braking_deceleration)*maxf(remaining-0.30,0)))
            var request: float = -1.0 if remaining<=0.25 else clampf((desired-speed)*0.9,-1,1)
            if not train.door_system.can_move(): request = -1.0
            _drive(request,delta)
            service.notice("Петровщина · %.0f м · %.0f км/ч" % [remaining,speed*3.6])
            if speed<0.045 and remaining<=0.8:
                phase = Phase.ARRIVAL
        Phase.ARRIVAL:
            _drive(-1.0,delta)
            if not service.active_route.streamer.is_service_ready(target): return
            if not service.active_route.select_platform(target): return
            if train.door_system.request_side(-1,train.speed): phase = Phase.OPENING
        Phase.OPENING:
            _drive(-1.0,delta)
            if float(train.door_system.side_open[-1])>=0.99:
                phase = Phase.TERMINAL
                service.notice("Петровщина. Можно выйти на платформу")
        Phase.TERMINAL, Phase.BLOCKED:
            _drive(-1.0,delta)
