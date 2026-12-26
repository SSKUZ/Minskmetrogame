extends "res://modules/line/line_passengers.gd"
## Bind the existing crowd/boarding service to the already configured V106.
## The host and NPCs share the same door queues, places and reservations.
func initialize_line(owner_line: Node3D, game: Node3D) -> void:
    add_to_group("mini_route_passengers")
    _line=owner_line
    _game=game
    layout=game.layout
    boarding.layout=layout
    boarding.platform_root=self
    boarding.navigation=navigation
    configure_passenger_flow()

const NPC_LAYER := 1<<21
const PLATFORM_LAYER := 1<<16
var _bodies: Dictionary={}
var _yielding: Dictionary={}
var _queries: Dictionary={}
var _next_placement_retry:=0
var _placement_station_cursor:=0

func shared_platform_navigation(index: int) -> RefCounted:
    return _line.platform_data[index].navigation if _line.platform_data.has(index) else null

func prepare_platform_people(index: int,instance: Node3D,people: Array,budget: RefCounted) -> bool:
    if people.is_empty(): return true
    var entry: Dictionary=_platforms[index]
    var nav: RefCounted=entry.navigation
    entry.placement_grid=[]
    entry.placement_requests=[]
    entry.placement_floor={}
    var area: Rect2=nav.platform.grow(-.24)
    if area.has_area():
        # Keep prepared obstacles and sample the walk band at fixed metre spacing.
        # The exact capsule and a station floor hit are still required at use.
        var columns: int=maxi(1,ceili(area.size.x/.52))
        var rows: int=maxi(1,ceili(area.size.y/2.4))
        for row in rows:
            if not await budget.checkpoint(): return false
            for column in columns:
                var point:=Vector3(area.position.x+area.size.x*(column+.5)/columns,nav.height,area.position.y+area.size.y*(row+.5)/rows)
                if nav.clear_segment(point,point): entry.placement_grid.append(point)
    for person in people:
        if not await budget.checkpoint(): return false
        var edge: float=float(person.get_meta("mini_platform_edge",1.0))
        var preferred: Vector3=person.position
        var candidates: Array=entry.placement_grid.filter(func(point):
            return signf(point.x-nav.platform_area.get_center().x)==edge)
        candidates.sort_custom(func(a,b):return a.distance_squared_to(preferred)<b.distance_squared_to(preferred))
        if signf(preferred.x-nav.platform_area.get_center().x)==edge and nav.clear_segment(preferred,preferred):
            candidates.push_front(preferred)
        var request: Dictionary={"person":weakref(person),"candidates":candidates,"cursor":0}
        if not _try_placement(instance,entry,request,8) and not candidates.is_empty():
            entry.placement_requests.append(request)
    return true

func _try_placement(station: Node3D,entry: Dictionary,request: Dictionary,max_probes: int) -> bool:
    var person: Node3D=request.person.get_ref()
    if not is_instance_valid(person) or person.is_queued_for_deletion(): return true
    var area: Rect2=entry.navigation.platform.grow(-float(person.radius)-.06)
    var candidates: Array=request.candidates
    for _i in mini(max_probes,candidates.size()):
        var point: Vector3=candidates[request.cursor]
        request.cursor=(int(request.cursor)+1)%candidates.size()
        if not area.has_point(Vector2(point.x,point.z)): continue
        var world: Vector3=to_global(point)
        if not entry.placement_floor.has(point):
            if not _platform_support(world,station): continue
            entry.placement_floor[point]=true
        if not body_clear(person,world): continue
        # A newly attached capsule can become visible to the physics server
        # after this slice. Keep earlier placements in this slice separate.
        var occupied: bool=agents.any(func(other):
            if other==person or not other.has_meta("mini_npc_body"): return false
            var gap: float=float(person.radius)+float(other.radius)+.08
            return other.global_position.distance_squared_to(world)<gap*gap)
        if occupied: continue
        person.position=point
        _attach_body(person)
        person.remove_meta("platform_placement_pending")
        person.show()
        return true
    return false

func _retry_platform_placements() -> void:
    var now: int=Time.get_ticks_msec()
    if now<_next_placement_retry: return
    _next_placement_retry=now+95
    var stations: Array=_platforms.keys()
    for offset in stations.size():
        var slot: int=(_placement_station_cursor+offset)%stations.size()
        var index: int=int(stations[slot])
        var entry: Dictionary=_platforms[index]
        if not platform_ready(index) or entry.get("placement_requests",[]).is_empty(): continue
        var station: Node3D=_line.station_instance(index)
        var requests: Array=entry.placement_requests
        var request: Dictionary=requests.pop_front()
        if not _try_placement(station,entry,request,6): requests.append(request)
        _placement_station_cursor=(slot+1)%stations.size()
        return

func body_clear(person: Node3D,point: Vector3) -> bool:
    var id: int=person.get_instance_id()
    if not _queries.has(id):
        var shape:=CapsuleShape3D.new()
        shape.radius=float(person.radius)
        shape.height=1.15 if bool(person.get_meta("passenger_child",false)) else 1.6
        var created:=PhysicsShapeQueryParameters3D.new()
        created.shape=shape
        created.collide_with_areas=false
        _queries[id]=created
    var query: PhysicsShapeQueryParameters3D=_queries[id]
    query.transform=Transform3D(Basis.IDENTITY,point+Vector3.UP*((query.shape as CapsuleShape3D).height*.5+.035))
    query.collision_mask=(1<<16)|(1<<17)|NPC_LAYER
    if is_instance_valid(_line.host.player): query.collision_mask|=_line.host.player.collision_layer
    if _bodies.has(id): query.exclude=[(_bodies[id].body as CollisionObject3D).get_rid()]
    var space: PhysicsDirectSpaceState3D=get_world_3d().direct_space_state
    var hits: Array=space.intersect_shape(query,1)
    if hits.is_empty(): return true
    if not _ignorable_contact(person,point,hits[0]): return false
    for hit in space.intersect_shape(query,32):
        if not _ignorable_contact(person,point,hit): return false
    return true

func _ignorable_contact(person: Node3D,point: Vector3,hit: Dictionary) -> bool:
    var collider: CollisionObject3D=hit.collider as CollisionObject3D
    var own_seat:=false
    if collider!=null and is_instance_valid(person.car) and person.car.is_ancestor_of(collider) and bool(person.slot.get("seated",false)):
        var owner_id: int=collider.shape_find_owner(int(hit.shape))
        var shape_node: Node3D=collider.shape_owner_get_owner(owner_id) as Node3D
        if shape_node!=null and str(shape_node.get_meta("metro_walk_kind",""))=="OriginalSeatLimit":
            var local: Vector3=person.car.to_local(shape_node.global_position)
            var anchor: Vector3=person.slot.position
            own_seat=absf(local.x-anchor.x)<.015 and absf(local.z-anchor.z)<.015
    return own_seat or _separating_from_officer(person,point,collider)

func flow_position_clear(person: Node3D,world: Vector3) -> bool:
    return body_clear(person,world)

func flow_platform_floor(world: Vector3) -> bool:
    return _platform_support(world)

func _platform_support(world: Vector3,station: Node3D=null) -> bool:
    var ray:=PhysicsRayQueryParameters3D.create(world+Vector3.UP*.3,world-Vector3.UP*.25,PLATFORM_LAYER)
    var floor: Dictionary=get_world_3d().direct_space_state.intersect_ray(ray)
    if floor.is_empty() or floor.normal.y<.65 or absf(floor.position.y-world.y)>.12: return false
    return station==null or (floor.collider is Node and station.is_ancestor_of(floor.collider))

func _attach_body(person: Node3D) -> void:
    if person.has_meta("mini_npc_body"): return
    var body:=AnimatableBody3D.new()
    body.name="PassengerPhysicalBody"
    body.sync_to_physics=false
    body.collision_layer=NPC_LAYER
    body.collision_mask=0
    body.set_meta("metro_npc_agent",weakref(person))
    var shape:=CapsuleShape3D.new()
    shape.radius=float(person.radius)
    shape.height=1.15 if bool(person.get_meta("passenger_child",false)) else 1.6
    var hit:=CollisionShape3D.new()
    hit.shape=shape
    hit.position.y=shape.height*.5+.025
    body.add_child(hit)
    person.add_child(body)
    person.set_meta("mini_npc_body",true)
    _bodies[person.get_instance_id()]={"person":weakref(person),"body":body}

func bump(person: Node3D,player: Node3D) -> void:
    if not is_instance_valid(person) or person.state in ["seated","sittingDown","standingUp"]: return
    var id: int=person.get_instance_id()
    # Repeated player contact must remain responsive; a previous sidestep
    # does not suppress a new one. The existing collision/nav checks still apply.
    var frame:=person.get_parent() as Node3D
    var away: Vector3=frame.global_basis.inverse()*(person.global_position-player.global_position)
    away.y=0
    if away.length_squared()<.001: away=Vector3.RIGHT
    away=away.normalized()
    var people: Array=[]
    for other in agents:
        if other!=person: people.append({"position":frame.to_local(other.global_position),"clearance":float(person.radius)+float(other.radius)+.06})
    for direction in [away,Vector3.UP.cross(away),-Vector3.UP.cross(away)]:
        var goal: Vector3=person.position+direction*.38
        if not body_clear(person,frame.to_global(goal)): continue
        if not person.navigation.clear_segment(person.position,goal,people,person.space=="platform"): continue
        if person.space=="platform" and not person.navigation.platform.has_point(Vector2(goal.x,goal.z)): continue
        if person.space=="train" and person.aisle.has_area() and not person.aisle.has_point(Vector2(goal.x,goal.z)): continue
        # Replace the previous sidestep rather than accumulating stale detours.
        person.detour.clear()
        if person.path.is_empty(): person.path=[goal]
        else: person.detour.push_front(goal)
        _yielding[id]={"person":weakref(person),"goal":goal}
        break

func _physics_process(delta: float) -> void:
    super._physics_process(delta)
    _retry_platform_placements()
    for id in _bodies.keys():
        var person: Node3D=_bodies[id].person.get_ref()
        if not is_instance_valid(person) or person.is_queued_for_deletion():
            _queries.erase(id)
            _bodies.erase(id)
            _yielding.erase(id)
            continue
        var body: Node3D=_bodies[id].body
        # The capsule follows the passenger by parenting. Only sitting on a
        # station bench adds the animated local offset.
        if person.has_meta("station_bench"):
            var seat: Dictionary=person.get_meta("station_bench")
            var position_at_feet: Vector3=person.global_position.lerp(to_global(seat.point),person.station_bench_weight())
            if not body.global_position.is_equal_approx(position_at_feet): body.global_position=position_at_feet
        elif body.position!=Vector3.ZERO:
            body.position=Vector3.ZERO
        if _yielding.has(id) and (person.position.distance_to(_yielding[id].goal)<.04 or (person.path.is_empty() and person.detour.is_empty())):
            _yielding.erase(id)

func terminal_clear() -> bool:
    if not platform_ready(0) or _active_station!=0 or _travel_direction>=0: return false
    if agents.any(func(person):return person.space=="train"): return false
    return not _has_alighters() and doors_clear()

func clear_alighting_way(person: Node3D) -> void:
    if person.space!="train" or person.state!="alighting" or person.path.is_empty(): return
    var frame:=person.get_parent() as Node3D
    var goal: Vector3=frame.to_global(person.detour[0] if not person.detour.is_empty() else person.path[0])
    var start: Vector3=person.global_position
    var finish: Vector3=start.move_toward(goal,1.0)
    # A waiting platform body cannot replan an alighter's train-local aisle
    # path. Reuse the existing checked sidestep for the actual nearby blocker.
    for other in agents:
        if other==person or other.space!="platform" or int(other.get_meta("origin_station",-1))!=_active_station: continue
        if other.state not in ["waiting","waitingNextTrain","queued","queueing"]: continue
        if absf(other.global_position.y-start.y)>1.4: continue
        var distance: float=navigation.distance_to_segment(Vector2(other.global_position.x,other.global_position.z),Vector2(start.x,start.z),Vector2(finish.x,finish.z))
        if distance<float(person.radius)+float(other.radius)+.06:
            bump(other,person)

func _separating_from_officer(person: Node3D,point: Vector3,collider: CollisionObject3D) -> bool:
    if person.space!="platform" or collider==null: return false
    var officer:=collider.get_parent() as Node3D
    if officer==null or str(officer.get_meta("npc_role",""))!="StationDutyOfficer": return false
    if str(officer.station_id)!="malinovka" or absf(person.global_position.y-officer.global_position.y)>1.4: return false
    var start:=Vector2(person.global_position.x-officer.global_position.x,person.global_position.z-officer.global_position.z)
    var motion:=Vector2(point.x-person.global_position.x,point.z-person.global_position.z)
    var contact: float=float(person.radius)+float(officer.radius)+.06
    # Permit only monotonic separation from an already touching dynamic body.
    # Every wall, floor, other NPC and new contact is still checked normally.
    return start.length_squared()<contact*contact and motion.dot(start)>=0.0 and (start+motion).length_squared()>start.length_squared()+.0000000001

