extends "res://modules/line/line_passengers.gd"
const RouteSeats = preload("res://platforms/android_first_station/route_station_seating.gd")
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

func add_platform(station: Dictionary, instance: Node3D) -> void:
    var index: int=int(station.index)
    var restored: bool=_platform_states.has(index)
    var existing: bool=_platforms.has(index)
    await super.add_platform(station,instance)
    if existing or not platform_ready(index): return
    var nav: RefCounted=_platforms[index].navigation
    _register_obstacles(instance,nav)
    if str(station.module_id)=="malinovka":
        # The prepared scene's navigation has no obstacle rectangles. The
        # crowd registers the retained column collisions here. World door
        # selection runs every physics tick: give it this same navigation
        # object so it cannot reopen a door the NPC probe has just rejected.
        _line.platform_data[index].navigation=nav
    var centre: float=nav.platform_area.get_center().x
    var terminal_side: float=terminal_boarding_edge(index,nav)
    platform_waiting.register(index,instance,RouteSeats.runtime_places(instance),terminal_side)
    for person in agents:
        if person.space!="platform" or int(person.get_meta("origin_station",-1))!=index: continue
        # Keep companions on one edge and distribute the existing cohort between
        # both sides at intermediate stations. No new agents/models are created.
        var side: float=float(person.get_meta("mini_platform_edge",signf(person.position.x-centre)))
        var distance: float=maxf(1.0,absf(person.position.x-centre))
        person.hide()
        var start: Vector3=person.position if restored else Vector3(centre+side*distance,nav.height,person.position.z)
        var safe: Vector3=_free_spawn(person,nav,start,terminal_side)
        if not safe.is_finite():
            _platforms[index].ready=false
            _platform_errors[index]="NPC_SAFE_SPACE_MISSING: "+str(station.module_id)
            return
        person.position=safe
        _attach_body(person)
        person.show()
        person.set_meta("mini_platform_edge",side)

const NPC_LAYER := 1<<21
var _bodies: Dictionary={}
var _yielding: Dictionary={}
var _queries: Dictionary={}

func _register_obstacles(root: Node3D,nav: RefCounted) -> void:
    for body in root.find_children("*","StaticBody3D",true,false):
        if body.collision_layer==0: continue
        for hit in body.get_children():
            if not hit is CollisionShape3D or hit.disabled: continue
            var size:=Vector3.ZERO
            if hit.shape is BoxShape3D: size=hit.shape.size
            elif hit.shape is CylinderShape3D: size=Vector3(hit.shape.radius*2,hit.shape.height,hit.shape.radius*2)
            elif hit.shape is CapsuleShape3D: size=Vector3(hit.shape.radius*2,hit.shape.height,hit.shape.radius*2)
            else: continue
            var box: AABB=hit.global_transform*AABB(-size*.5,size)
            if box.end.y<=nav.height+.16 or box.position.y>=nav.height+1.6: continue
            var rect:=Rect2(box.position.x,box.position.z,box.size.x,box.size.z)
            if nav.platform_area.intersects(rect) and not nav.obstacles.has(rect): nav.obstacles.append(rect)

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
    for hit in get_world_3d().direct_space_state.intersect_shape(query,32):
        var collider: CollisionObject3D=hit.collider as CollisionObject3D
        var own_seat:=false
        if collider!=null and is_instance_valid(person.car) and person.car.is_ancestor_of(collider) and bool(person.slot.get("seated",false)):
            var owner_id: int=collider.shape_find_owner(int(hit.shape))
            var shape_node: Node3D=collider.shape_owner_get_owner(owner_id) as Node3D
            if shape_node!=null and str(shape_node.get_meta("metro_walk_kind",""))=="OriginalSeatLimit":
                var local: Vector3=person.car.to_local(shape_node.global_position)
                var anchor: Vector3=person.slot.position
                own_seat=absf(local.x-anchor.x)<.015 and absf(local.z-anchor.z)<.015
        if not own_seat and _separating_from_officer(person,point,collider): continue
        if not own_seat: return false
    return true

func flow_position_clear(person: Node3D,world: Vector3) -> bool:
    return body_clear(person,world)

func flow_platform_floor(world: Vector3) -> bool:
    var ray:=PhysicsRayQueryParameters3D.create(world+Vector3.UP*.3,world-Vector3.UP*.25,(1<<16)|(1<<17))
    var floor: Dictionary=get_world_3d().direct_space_state.intersect_ray(ray)
    return not floor.is_empty() and floor.normal.y>=.65 and absf(floor.position.y-world.y)<=.12

func _free_spawn(person: Node3D,nav: RefCounted,start: Vector3,side: float) -> Vector3:
    var preferred: Vector3=nav.free_point(start)
    var candidates: Array[Vector3]=[preferred]
    for z in range(1,21):
        for x in range(1,10):
            candidates.append(Vector3(lerpf(nav.platform.position.x,nav.platform.end.x,float(x)/10.0),nav.height,lerpf(nav.platform.position.y,nav.platform.end.y,float(z)/21.0)))
    candidates.sort_custom(func(a,b):return a.distance_squared_to(start)<b.distance_squared_to(start))
    for point in candidates:
        if side!=0.0 and signf(point.x-nav.platform_area.get_center().x)!=side: continue
        if not nav.clear_segment(point,point) or not body_clear(person,to_global(point)): continue
        var occupied:=false
        for other in agents:
            if other==person or not other.has_meta("mini_npc_body"): continue
            if other.global_position.distance_to(to_global(point))<float(person.radius)+float(other.radius)+.08:
                occupied=true
                break
        if occupied: continue
        if not flow_platform_floor(to_global(point)): continue
        return point
    return Vector3(INF,INF,INF)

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
    # Cab driving parks the player's capsule. NPCs still need the very same
    # live door blockers and threshold supports as a walking player.
    var session: Node=_line.gameplay
    if is_instance_valid(session) and session.running and (not is_instance_valid(session.player) or not session.player.active):
        session._geometry.update_doors(session)
    super._physics_process(delta)
    for id in _bodies.keys():
        var person: Node3D=_bodies[id].person.get_ref()
        if not is_instance_valid(person) or person.is_queued_for_deletion():
            _queries.erase(id)
            _bodies.erase(id)
            _yielding.erase(id)
            continue
        var body: Node3D=_bodies[id].body
        var position_at_feet: Vector3=person.global_position
        if person.has_meta("station_bench"):
            var seat: Dictionary=person.get_meta("station_bench")
            position_at_feet=position_at_feet.lerp(to_global(seat.point),person.station_bench_weight())
        if not body.global_position.is_equal_approx(position_at_feet): body.global_position=position_at_feet
        var pose: Basis=person.global_basis.orthonormalized()
        if not body.global_basis.is_equal_approx(pose):
            body.global_basis=pose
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

