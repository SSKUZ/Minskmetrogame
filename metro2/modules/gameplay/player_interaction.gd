extends Node
const WalkPortals=preload("res://modules/gameplay/walk_lite.gd")
const StationSeats = preload("res://modules/gameplay/station_seating.gd")
const Geometry = preload("res://modules/gameplay/world_geometry.gd")
var service: Node
var cab_points: Array[Dictionary]=[]
var seat: Dictionary={}
var current: Dictionary={}
var _clock:=0.0

func initialize(owner_service: Node) -> void:
    service=owner_service
    if is_instance_valid(service.train.door_system): service.train.door_system.player_hold_side=hold_player_side

func _process(delta: float) -> void:
    if not service.running or service.direct_driver or not is_instance_valid(service.player): return
    _clock-=delta
    if _clock>0.0: return
    _clock=0.15
    # Cab access geometry is optional for platform startup. Build its authored
    # interaction points only when a walking player actually approaches the
    # stopped train; never block the role menu or passenger spawn on this work.
    if not service._cab_ready and not service._cab_busy and service._cab_error.is_empty() and service.train.train.visible and absf(service.train.speed)<0.05:
        var cab: Node3D=service.train.cab_runtime
        if is_instance_valid(cab) and service.player.global_position.distance_to(cab.global_position)<12.0:
            call_deferred("_prepare_cab_points")
    current=_near_action()
    service.ui.interact.text=str(current.get("title","ВЗАИМОДЕЙСТВИЕ"))
    service.ui.interact.disabled=current.is_empty()

func _near_action() -> Dictionary:
    if service.direct_driver or not is_instance_valid(service.player) or not service.player.active: return {}
    var player: Node3D=service.player
    if service.driver_seated: return {"kind":"leave_driver","title":"ПОКИНУТЬ ПУЛЬТ"}
    if not seat.is_empty(): return {"kind":"stand","title":"ВСТАТЬ"}
    var car: Node3D=service.first_car()
    var cab: Node3D=service.train.cab_runtime
    var driver_point: Vector3=cab.to_global(Vector3(-0.55,0.08,2.12))
    var near_workplace: bool=service._cab_ready and service.role=="driver" and player.aboard==car and player.global_position.distance_to(driver_point)<1.15
    var inside: Dictionary=inside_cab()
    if not inside.is_empty():
        if near_workplace and not _looking_at(inside.entry.global_position):
            return {"kind":"drive","title":"ЗАНЯТЬ МЕСТО МАШИНИСТА"}
        return {"kind":"exit_cab","title":"ВЫЙТИ ИЗ КАБИНЫ"}
    if player.aboard==null and service.train.train.visible:
        for point in cab_points:
            var offset: Vector3=player.global_position-point.entry.global_position
            if Vector2(offset.x,offset.z).length()>float(point.rules.horizontal_range) or absf(offset.y)>float(point.rules.vertical_range): continue
            return {"kind":"enter_cab","cab":point,"title":"ВОЙТИ В КАБИНУ"}
    if near_workplace: return {"kind":"drive","title":"ЗАНЯТЬ МЕСТО МАШИНИСТА"}
    if is_instance_valid(player.aboard):
        for place in service.line.passengers.layout.places:
            if not place.seated or place.used or place.car!=player.aboard: continue
            var target: Vector3=place.car.to_global(place.position)
            if player.global_position.distance_to(target)>0.85: continue
            if _clear_reach(player.global_position+Vector3.UP*0.65,target+Vector3.UP*0.55):
                return {"kind":"sit","place":place,"title":"СЕСТЬ"}
    else:
        return _station_seat_action(player)
    return {}

func _station_seat_action(player: Node3D, verify_exit: bool=false) -> Dictionary:
    var best: Dictionary={}
    var unavailable: Dictionary={}
    var distance:=pow(float(service.rules.seating.interaction_range),2.0)
    var unavailable_distance:=distance
    var position:=player.global_position
    # Seating uses the resident physical region and authored seat anchors. It
    # is also available on a platform outside the active passenger service.
    for record in service.line.stations:
        var station: Node3D=service.line.station_instance(int(record.index))
        if not is_instance_valid(station) or not service._geometry.covers(station,position,.05): continue
        for place in StationSeats.runtime_places(station):
            var target: Vector3=station.to_global(place.position)
            var offset:=position-target
            var front: Vector3=(station.global_basis*place.forward).normalized()
            var squared:=offset.length_squared()
            if squared>distance or absf(offset.y)>.32 or offset.dot(front)<=.06: continue
            if not service._geometry.covers(station,target,.05): continue
            if bool(place.used) and squared>unavailable_distance: continue
            if not _clear_reach(position+Vector3.UP*1.2,target+Vector3.UP*float(place.eye_height)): continue
            var reason: String=""
            if bool(place.used) or not _people_clear(target,Vector3.UP):
                reason="occupied_or_reserved"
            elif verify_exit:
                if not _bench_pose_clear(station,place): reason="seat_obstructed"
                elif not _has_bench_exit(station,place): reason="no_safe_exit"
            if not reason.is_empty():
                if squared<=unavailable_distance:
                    unavailable={"kind":"bench_unavailable","title":"МЕСТО НЕДОСТУПНО","reason":reason,
                        "station":str(record.module_id),"seat_id":int(place.id)}
                    unavailable_distance=squared
                continue
            best=place
            distance=squared
    return {"kind":"sit","place":best,"title":"СЕСТЬ НА ЛАВОЧКУ"} if not best.is_empty() else unavailable

func activate() -> void:
    current=_near_action()
    match str(current.get("kind","")):
        "drive": service.occupy_driver()
        "leave_driver": service.leave_driver()
        "stand": stand()
        "sit": sit(current.place)
        "bench_unavailable": _notice_bench_unavailable(current)
        "enter_cab": enter_cab(current.cab)
        "exit_cab": exit_cab()

func _anchor(place: Dictionary) -> Node3D:
    if place.get("kind", "train")=="station":
        return place.anchor.get_ref() as Node3D
    return place.get("car") as Node3D

func sit(place: Dictionary) -> void:
    var player: CharacterBody3D=service.player
    if place.get("kind","train")=="station":
        var selection:=_station_seat_action(player,true)
        if selection.get("kind","")!="sit":
            if selection.is_empty(): selection={"reason":"no_reachable_seat","seat_id":int(place.id)}
            _notice_bench_unavailable(selection)
            return
        place=selection.place
    var owner_node: Node3D=_anchor(place)
    if bool(place.get("used",false)) or not is_instance_valid(owner_node): return
    var target: Vector3=owner_node.to_global(place.position)
    var up: Vector3=owner_node.global_basis.y.normalized()
    if not _people_clear(target,up):
        service.ui.notice("Место занято пассажиром")
        return
    place.used=true
    seat=place
    player.global_position=target
    # Preserve the carrier and its orientation; assigning local IDENTITY here
    # used to reintroduce the imported car's scale into the player and camera.
    player.set_seated(true,float(place.get("eye_height",service.rules.seating.eye_height)))
    if place.get("kind","train")=="station":
        var forward: Vector3=(player.global_basis.inverse()*owner_node.global_basis*place.forward).normalized()
        player.yaw=atan2(-forward.x,-forward.z)
    else:
        var view: Basis=owner_node.global_basis.orthonormalized()*Basis(Vector3.UP,float(place.heading))
        player.yaw=(player.global_basis.inverse()*view).get_euler().y
    player.pitch=0.0
    player._eye_pose()

func release_seat() -> void:
    if not seat.is_empty(): seat.used=false
    seat={}
    if is_instance_valid(service.player): service.player.seated=false

func _exit_tree() -> void:
    if not seat.is_empty(): seat.used=false
    seat={}

func stand() -> void:
    if seat.is_empty(): return
    var owner_node: Node3D=_anchor(seat)
    if not is_instance_valid(owner_node):
        service.respawn("Посадочное место недоступно. Возвращение на платформу")
        return
    var player: CharacterBody3D=service.player
    var up: Vector3=owner_node.global_basis.y.normalized()
    var candidates: Array[Vector3]=[]
    var is_station: bool=seat.get("kind","train")=="station"
    if is_station:
        candidates=_bench_stand_candidates(owner_node,seat)
    else:
        var state: Dictionary=owner_node.get_meta("metro_walk_lite_train",{})
        if state.is_empty():
            service.ui.notice("Пол вагона ещё не подготовлен для вставания")
            return
        for offset in service.rules.seating.train_along:
            for x in service.rules.seating.train_aisle_x:
                candidates.append(owner_node.to_global(Vector3(float(x),float(state.floor),float(seat.position.z)+float(offset))))
    for candidate in candidates:
        var floor: Vector3=_stand_floor(owner_node,candidate,up,is_station)
        if not is_finite(floor.y): continue
        player.global_position=floor+up*float(service.rules.seating.floor_clearance)
        release_seat()
        player.set_seated(false)
        return
    service.ui.notice("Рядом нет свободной безопасной точки для вставания. Освободите проход и повторите.")

func _notice_bench_unavailable(action: Dictionary) -> void:
    match str(action.get("reason","")):
        "occupied_or_reserved": service.ui.notice("Место занято или пассажир уже идёт к нему")
        "no_safe_exit": service.ui.notice("Рядом нет свободного прохода для вставания")
        "seat_obstructed": service.ui.notice("Рядом с местом мешает препятствие")
        _: service.ui.notice("Подойдите к свободному месту на лавочке")

func _bench_pose_clear(station: Node3D, place: Dictionary) -> bool:
    var player: CharacterBody3D=service.player
    var feet: Vector3=place.position
    var radius: float=float(player.rules.radius)
    var rise: float=float(place.height)-feet.y
    # Check the seated torso above the seat surface. The bench itself supports
    # the seated pose, and the player's standing capsule is disabled there.
    var shape:=CapsuleShape3D.new()
    shape.radius=radius
    shape.height=maxf(radius*2.0,float(place.eye_height)+.10-rise)
    var centre:=Vector3(feet.x,float(place.height)+shape.height*.5+.035,feet.z)
    var query:=PhysicsShapeQueryParameters3D.new()
    query.shape=shape
    query.transform=Transform3D(station.global_basis.orthonormalized(),station.to_global(centre))
    query.collision_mask=player.collision_mask
    query.exclude=[player.get_rid()]
    return player.get_world_3d().direct_space_state.intersect_shape(query,1).is_empty()

func _has_bench_exit(station: Node3D, place: Dictionary) -> bool:
    var up: Vector3=station.global_basis.y.normalized()
    for candidate in _bench_stand_candidates(station,place):
        if is_finite(_stand_floor(station,candidate,up,true).y): return true
    return false

func _bench_stand_candidates(station: Node3D, place: Dictionary) -> Array[Vector3]:
    var points: Array[Vector3]=[]
    var forward: Vector3=place.forward
    var along:=Vector3.UP.cross(forward).normalized()
    for distance in service.rules.seating.stand_forward:
        for offset in service.rules.seating.stand_along:
            points.append(station.to_global(place.position+forward*float(distance)+along*float(offset)))
    return points

func _stand_floor(owner_node: Node3D, candidate: Vector3, up: Vector3, station: bool) -> Vector3:
    var invalid:=Vector3(candidate.x,NAN,candidate.z)
    var player: CharacterBody3D=service.player
    if not service._geometry.covers(owner_node,candidate,0.05): return invalid
    var space: PhysicsDirectSpaceState3D=player.get_world_3d().direct_space_state
    # A short ray rejects benches, stairs on another level and missing floors.
    # Do not exclude the car's body: it also owns real walls and seat geometry.
    var ray:=PhysicsRayQueryParameters3D.create(candidate+up*0.22,candidate-up*0.28,Geometry.WORLD if station else Geometry.TRAIN,[player.get_rid()])
    var hit: Dictionary=space.intersect_ray(ray)
    if hit.is_empty() or (hit.normal as Vector3).dot(up)<0.65: return invalid
    var collider: Node=hit.collider as Node
    if not is_instance_valid(collider) or not owner_node.is_ancestor_of(collider): return invalid
    var floor: Vector3=hit.position
    if absf((floor-candidate).dot(up))>0.20 or not _people_clear(floor,up): return invalid
    var query:=PhysicsShapeQueryParameters3D.new()
    query.shape=player.capsule.shape
    query.transform=Transform3D(owner_node.global_basis.orthonormalized(),floor+up*(float(player.rules.height)*0.5+float(service.rules.seating.floor_clearance)))
    query.margin=0.01
    query.collision_mask=player.collision_mask
    query.exclude=[player.get_rid()]
    if not space.intersect_shape(query,1).is_empty(): return invalid
    # At shoulder height, the bench/seat is below the ray while real walls
    # still prevent choosing a free point through the back of a compartment.
    if not _clear_reach(player.global_position+up*1.70,floor+up*1.70): return invalid
    return floor

func _people_clear(point: Vector3, up: Vector3) -> bool:
    # NPCs are Node3D agents, not physics bodies; a shape query alone misses them.
    var managers: Array=[service.line.passengers]
    for lease in service.timetable.slots:
        var context: Node=lease.get("context")
        if is_instance_valid(context) and context.passengers not in managers:
            managers.append(context.passengers)
    for manager in managers:
        for agent in manager.agents:
            if not is_instance_valid(agent) or not agent.is_inside_tree(): continue
            var offset: Vector3=agent.global_position-point
            var vertical: float=offset.dot(up)
            if absf(vertical)>1.0: continue
            var radius: float=float(service.player.rules.radius)+float(agent.radius)+float(service.rules.seating.npc_clearance)
            if (offset-up*vertical).length()<radius: return false
    return true

func doorway_clear() -> bool:
    return not hold_player_side(-1) and not hold_player_side(1)

func hold_player_side(side: int) -> bool:
    var player: Node3D=service.player
    if service.driver_seated or not is_instance_valid(player) or not player.active or player.seated: return false
    var controller: Node=service.train.door_system
    if not is_instance_valid(controller) or float(controller.side_open[side])<=.001: return false
    var radius: float=float(player.rules.radius)
    var local_by_car: Dictionary={}
    for door in service.line.passengers.layout.doors:
        if int(door.side)!=side: continue
        if not local_by_car.has(door.car): local_by_car[door.car]=door.car.to_local(player.global_position)
        var point: Vector3=local_by_car[door.car]
        var seam: Vector3=door.marker.position
        var portal:=WalkPortals.portal_for(door)
        if not portal.is_empty(): seam.x=portal.blocker.position.x
        if absf(point.x-seam.x)<.12+radius and absf(point.z-seam.z)<.73+radius and absf(point.y-seam.y)<.65: return true
    return false

func guard_doors() -> void:
    # The controller checks hold_player_side at the actual leaf animation.
    pass

func update_car_membership(previous: Vector3) -> void:
    var player: Node3D=service.player
    if service.driver_seated or player.seated: return
    if is_instance_valid(player.aboard):
        var car: Node3D=player.aboard
        var state: Dictionary=car.get_meta("metro_walk_lite_train",{})
        if state.is_empty():
            player.global_position=previous
            player.velocity=Vector3.ZERO
            return
        var local: Vector3=car.to_local(player.global_position)
        var box: AABB=state.bounds
        var radius: float=float(service.rules.walking.radius)
        var at_side: bool=local.x<box.position.x+radius or local.x>box.end.x-radius
        var passage: bool=at_side and _passage(car,previous,player.global_position)
        if absf(local.x)>1.50 and passage:
            player.attach_car(null)
            _after_door_transfer()
            return
        # Never detach because of a transient floor/transform discrepancy.
        var corrected: Vector3=local
        if not passage: corrected.x=clampf(local.x,box.position.x+radius,box.end.x-radius)
        corrected.z=clampf(local.z,box.position.z+radius,box.end.z-radius)
        if local.y<float(state.floor)-0.15:
            corrected.y=float(state.floor)+0.04
            player.velocity=Vector3.ZERO
        if not corrected.is_equal_approx(local):
            if corrected.x!=local.x and player.movement_passage_reason.is_empty(): player.movement_passage_reason="car_side_limit"
            player.global_position=car.to_global(corrected)
    else:
        for car in service.timetable.boarding_cars():
            var state: Dictionary=car.get_meta("metro_walk_lite_train",{})
            if state.is_empty(): continue
            var local: Vector3=car.to_local(player.global_position)
            var box: AABB=state.bounds
            if absf(local.x)>1.10 or local.z<box.position.z or local.z>box.end.z or absf(local.y-float(state.floor))>0.60: continue
            if _passage(car,previous,player.global_position):
                player.attach_car(car)
                if player.aboard==car: _after_door_transfer()
            else:
                if player.movement_passage_reason.is_empty(): player.movement_passage_reason="door_threshold_mismatch"
                player.global_position=previous
                player.velocity=Vector3.ZERO
            return

func _after_door_transfer() -> void:
    service.line.streamer.refresh()

func _passage(car: Node3D,from: Vector3,to: Vector3) -> bool:
    var owner_service: Node=service.timetable.service_for_car(car)
    if not is_instance_valid(owner_service) or absf(float(owner_service.train.speed))>=.05: return false
    var layout=owner_service.line.passengers.layout
    for door in layout.doors:
        if door.car!=car or not WalkPortals.matches_portal(door,from,to,float(service.rules.walking.radius)): continue
        var reason:=WalkPortals.portal_reason(layout,door)
        if not reason.is_empty():
            service.player.movement_passage_reason=reason
            continue
        var landing: Vector3=layout.landing(door,.80)
        for index in service.line.passengers._platforms:
            var nav: RefCounted=service.line.passengers._platforms[index].navigation
            if not layout.is_selected_navigation(nav): continue
            var station: Node3D=service.line.station_instance(int(index))
            reason=service._geometry.region_reason(station,landing)
            if reason.is_empty():
                service.player.movement_passage_reason=""
                return true
            service.player.movement_passage_reason="door_"+reason
            service.request_walk_area(landing)
    return false

func _clear_reach(from: Vector3, to: Vector3) -> bool:
    var query:=PhysicsRayQueryParameters3D.create(from,to,service.player.collision_mask,[service.player.get_rid()])
    return service.player.get_world_3d().direct_space_state.intersect_ray(query).is_empty()

func _looking_at(point: Vector3) -> bool:
    var offset: Vector3=point-service.player.global_position
    var gaze: Vector3=-service.player.eye.global_basis.z
    offset.y=0.0
    gaze.y=0.0
    return offset.normalized().dot(gaze.normalized())>0.45

func close_cab_for_departure() -> bool:
    # Original side doors remain closed; instant access has no door animation.
    return true

func inside_cab() -> Dictionary:
    if service.direct_driver or not is_instance_valid(service.player): return {}
    var player: Node3D=service.player
    if not is_instance_valid(player.aboard): return {}
    for point in cab_points:
        if point.car==player.aboard and (point.zone as AABB).has_point(point.car.to_local(player.global_position)):
            return point
    return {}

func enter_cab(point: Dictionary) -> void:
    if service.direct_driver or not is_instance_valid(service.player) or not service.running or not service.player.active or service.player.aboard!=null: return
    if point.entry.global_position.z>96.0:
        service.ui.notice("Пеший доступ в депо отключён. Для осмотра используйте полёт.")
        return
    if absf(float(service.train.speed))>float(point.rules.max_speed):
        service.ui.notice("Войти в кабину можно только после остановки")
        return
    var offset: Vector3=service.player.global_position-point.entry.global_position
    if Vector2(offset.x,offset.z).length()>float(point.rules.horizontal_range) or absf(offset.y)>float(point.rules.vertical_range): return
    var target: Vector3=_safe_cab_position(point,true)
    if not is_finite(target.y):
        service.ui.notice("В кабине пока нет свободной подготовленной точки входа")
        return
    _transfer(point.car,target,service.player.eye.global_basis)

func exit_cab() -> void:
    if service.direct_driver: return
    var point: Dictionary=inside_cab()
    if point.is_empty() or not service.running: return
    if absf(float(service.train.speed))>float(point.rules.max_speed):
        service.ui.notice("Выход из кабины запрещён во время движения")
        return
    var target: Vector3=_safe_cab_position(point,false)
    if not is_finite(target.y):
        service.ui.notice("Безопасный выход недоступен: нужна готовая платформа или пол депо")
        return
    var view: Basis=service.train.camera.global_basis
    if service.driver_seated: service.leave_driver()
    _transfer(null,target,view)

func _safe_cab_position(point: Dictionary, interior: bool) -> Vector3:
    var car: Node3D=point.car
    var marker: Marker3D=point.interior if interior else point.exterior
    var candidates: Array[Vector3]=[marker.global_position]
    var alternatives: Array=point.interior_alternatives if interior else point.exterior_alternatives
    for local in alternatives: candidates.append(car.to_global(local))
    var player: CharacterBody3D=service.player
    for candidate in candidates:
        # Only inspect already prepared physics. Interaction never loads models
        # or starts a collision/geometry preparation operation.
        if interior and not service._geometry.covers(car,candidate,0.5): continue
        var mask: int=Geometry.TRAIN if interior else Geometry.WORLD
        var ray:=PhysicsRayQueryParameters3D.create(candidate+Vector3.UP*(0.75 if interior else 2.0),candidate-Vector3.UP*(0.4 if interior else 3.0),mask,[player.get_rid()])
        var hit: Dictionary=player.get_world_3d().direct_space_state.intersect_ray(ray)
        if hit.is_empty() or (hit.normal as Vector3).dot(Vector3.UP)<0.65: continue
        var surface_owner: Node=hit.collider as Node
        var floor: Vector3=hit.position
        if interior:
            if not is_instance_valid(surface_owner) or not car.is_ancestor_of(surface_owner) or absf(floor.y-candidate.y)>0.28: continue
        elif not _exterior_surface(floor,surface_owner): continue
        var query:=PhysicsShapeQueryParameters3D.new()
        query.shape=player.capsule.shape
        query.transform=Transform3D(Basis.IDENTITY,floor+Vector3.UP*(float(player.rules.height)*0.5+0.06))
        query.collision_mask=player.collision_mask
        query.exclude=[player.get_rid()]
        if not player.get_world_3d().direct_space_state.intersect_shape(query,1).is_empty(): continue
        return floor
    return Vector3(marker.global_position.x,NAN,marker.global_position.z)

func _exterior_surface(floor: Vector3, owner: Node) -> bool:
    if not is_instance_valid(owner): return false
    if floor.z>96.0: return false
    for record in service.line.stations:
        var index: int=int(record.index)
        if not service.line.passengers.platform_spawn_ready(index): continue
        var station: Node3D=service.line.station_instance(index)
        if not is_instance_valid(station) or not station.is_ancestor_of(owner): continue
        var nav: RefCounted=service.line.passengers._platforms[index].navigation
        var area: Rect2=nav.platform.grow(-float(service.rules.walking.radius)-0.05)
        if area.has_point(Vector2(floor.x,floor.z)) and absf(floor.y-float(nav.height))<0.25: return true
    return false

func _transfer(car: Node3D, floor: Vector3, view: Basis) -> void:
    var player: CharacterBody3D=service.player
    player.attach_car(car)
    player.global_position=floor+Vector3.UP*0.04
    player.velocity=Vector3.ZERO
    player.stick=Vector2.ZERO
    player._climb.clear()
    player._safe_position=player.global_position
    var local_view: Basis=player.global_basis.inverse()*view
    player.yaw=local_view.get_euler().y
    player.pitch=local_view.get_euler().x
    player._eye_pose()
    player.capsule.set_deferred("disabled",false)
    service.train.activate_character_view(player.eye)
    service.line.streamer.refresh()

func _prepare_cab_points() -> void:
    # Optional transfer markers, reached only by an already active walker.
    # No door construction, mesh traversal or startup readiness dependency.
    if not service.running or service._starting or service.direct_driver or not is_instance_valid(service.player): return
    if service._cab_busy or service._cab_ready: return
    service._cab_busy=true
    service._cab_error=""
    var script=load("res://modules/gameplay/cab_access.gd")
    if script==null or not script is Script or not script.can_instantiate():
        service._cab_error="Не загружены точки входа в кабину"
    else:
        var access=script.new()
        cab_points=access.prepare_points(service.train.train)
        service._cab_ready=cab_points.size()==2
        service._cab_error=access.error_message
        if not service._cab_ready and service._cab_error.is_empty():
            service._cab_error="Не удалось подготовить точки входа в кабину"
    service._cab_busy=false
    if not service._cab_error.is_empty(): service.ui.notice(service._cab_error)

