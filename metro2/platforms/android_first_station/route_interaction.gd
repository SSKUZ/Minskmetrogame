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
