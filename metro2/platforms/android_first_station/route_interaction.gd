extends "res://modules/gameplay/player_interaction.gd"
## Keep the existing Android inter-car passages ahead of the native doorway logic.
func update_car_membership(previous: Vector3) -> void:
    if service.line.transfer_between_cars(previous): return
    super.update_car_membership(previous)

# Test the capsule envelope, not only its centre, at the doorway threshold.
func _passage(car: Node3D, from: Vector3, to: Vector3) -> bool:
    var owner_service: Node=service.timetable.service_for_car(car)
    if not is_instance_valid(owner_service) or absf(float(owner_service.train.speed))>0.05: return false
    var a: Vector3=car.to_local(from)
    var b: Vector3=car.to_local(to)
    var layout=owner_service.line.passengers.layout
    for door in layout.doors:
        if door.car!=car or not layout.usable(door) or not layout.platform_selected: continue
        var p: Vector3=door.marker.position
        if absf(b.z-p.z)>0.70 or absf(b.y-p.y)>0.60: continue
        if signf(b.x)!=float(door.side) or maxf(absf(a.x),absf(b.x))+float(service.rules.walking.radius)<1.1: continue
        var landing: Vector3=layout.landing(door,0.8)
        for record in service.line.stations:
            var index: int=int(record.index)
            if not service.line.passengers.platform_spawn_ready(index): continue
            var station: Node3D=service.line.station_instance(index)
            if service._geometry.covers(station,landing,0.5): return true
    return false


func sit(place: Dictionary) -> void:
    super.sit(place)
    # Keep station benches' native orientation and the existing stand action.
    if seat!=place or place.get("kind","train")=="station": return
    var car: Node3D = place.car
    var player: CharacterBody3D = service.player
    var inward: Vector3 = car.global_basis*Vector3(-signf(float(place.position.x)),0,0)
    if inward.length_squared()<0.5: return
    var forward: Vector3 = (player.global_basis.inverse()*inward).normalized()
    player.yaw = atan2(-forward.x,-forward.z)
    player.pitch = 0.0
    player._eye_pose()

func _process(delta: float) -> void:
    # Native access preparation formerly watched only the controller at CAB_A.
    # Watch the current assigned head while a driver request is pending.
    if service.running and not service.direct_driver and is_instance_valid(service.player):
        if not service._cab_ready and not service._cab_busy and service._cab_error.is_empty() and service.train.train.visible and absf(service.train.speed)<0.05:
            var leading: Vector3=service.train.cab_presenter.leading_position()
            if service.player.global_position.distance_to(leading)<12.0:
                call_deferred("_prepare_cab_points")
    super._process(delta)

func _prepare_cab_points() -> void:
    super._prepare_cab_points()
    if service._cab_ready and service.train.cab_presenter!=null:
        service.train.cab_presenter.bind_access_points(cab_points)

func _near_action() -> Dictionary:
    if not service.direct_driver and is_instance_valid(service.player) and service.player.active and seat.is_empty():
        var leading: Node3D=service.first_car()
        if service.train.train.visible and absf(service.train.speed)<0.05:
            for point in cab_points:
                if point.car!=leading: continue
                var offset: Vector3=service.player.global_position-point.entry.global_position
                var near_entry: bool=Vector2(offset.x,offset.z).length()<=float(point.rules.horizontal_range) and absf(offset.y)<=float(point.rules.vertical_range)
                var inside: bool=service.player.aboard==leading and (point.zone as AABB).has_point(leading.to_local(service.player.global_position))
                if (service.player.aboard==null or service.player.aboard==leading) and (near_entry or inside):
                    return {"kind":"enter_cab","cab":point,"title":"ВОЙТИ В КАБИНУ"}
    var action: Dictionary=super._near_action()
    if action.get("kind","")=="sit" and action.place.get("kind","train")=="station": action.title="СЕСТЬ"
    if action.get("kind","")=="enter_cab" and action.cab.car!=service.first_car(): return {}
    return action

func enter_cab(point: Dictionary) -> void:
    if not service.running or not service.player.active or service.direct_driver: return
    if point.car!=service.first_car() or absf(service.train.speed)>float(point.rules.max_speed): return
    var player: CharacterBody3D=service.player
    if is_instance_valid(player.aboard) and player.aboard!=point.car: return
    var offset: Vector3=player.global_position-point.entry.global_position
    var near_entry: bool=Vector2(offset.x,offset.z).length()<=float(point.rules.horizontal_range) and absf(offset.y)<=float(point.rules.vertical_range)
    var inside: bool=player.aboard==point.car and (point.zone as AABB).has_point(point.car.to_local(player.global_position))
    if not near_entry and not inside: return
    # The driver request goes straight to the existing seated cab runtime.
    # No walking character is spawned inside the instrument panel: the native
    # handoff parks its capsule and places the proxy at the assigned head.
    # CAB_A remains unchanged; CAB_B uses the existing presenter.
    if player.aboard==null: player.attach_car(point.car)
    if player.aboard!=point.car: return
    service.driver_requested=true
    service.enter_requested_driver(point)

func _people_clear(point: Vector3,up: Vector3) -> bool:
    if not super._people_clear(point,up): return false
    if not is_instance_valid(service.line.duty): return true
    for actor in service.line.duty.duty.actors():
        var offset: Vector3=actor.global_position-point
        if absf(offset.dot(up))>1.0: continue
        if (offset-up*offset.dot(up)).length()<float(service.player.rules.radius)+float(actor.radius)+float(service.rules.seating.npc_clearance):
            return false
    return true
