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
    _floor_ray.collision_mask=PLATFORM_LAYER

const NPC_LAYER := 1<<21
const PLATFORM_LAYER := 1<<16
var _bodies: Dictionary={}
var _queries: Dictionary={}
var _next_placement_retry:=0
var _last_placement_slice:=0
var _placement_station_cursor:=0
var _floor_ray:=PhysicsRayQueryParameters3D.new()
var _floor_result:=""
var _floor_height:=NAN
var _floor_hit: Dictionary={}
var _capture_capsule_contact:=false
var _capsule_hit: Dictionary={}

func shared_platform_navigation(index: int) -> RefCounted:
    return _line.platform_data[index].navigation if _line.platform_data.has(index) else null

func prepare_platform_people(index: int,instance: Node3D,people: Array,budget: RefCounted) -> bool:
    var entry: Dictionary=_platforms[index]
    var nav: RefCounted=entry.navigation
    entry.placement_grid={-1:[],1:[]}
    entry.placement_requests=[]
    entry.placement_floor={}
    var area: Rect2=nav.platform.grow(-.24)
    if area.has_area():
        var columns: int=maxi(1,ceili(area.size.x/.52))
        var rows: int=maxi(1,ceili(area.size.y/2.4))
        for row in rows:
            if not await budget.checkpoint() or not is_instance_valid(instance) or _platforms.get(index)!=entry: return false
            for column in columns:
                var point:=Vector3(area.position.x+area.size.x*(column+.5)/columns,nav.height,area.position.y+area.size.y*(row+.5)/rows)
                var edge:=1 if point.x>=nav.platform_area.get_center().x else -1
                if nav.clear_segment(point,point):
                    entry.placement_grid[edge].append(point)
                else:
                    _placement_rejected(entry,edge,"grid_obstacle")
    for person in people:
        var edge: int=int(person.get_meta("mini_platform_edge",1))
        var preferred: Vector3=person.position
        var grid: Array=entry.placement_grid[edge]
        # The grid is sorted by chainage. Share it across the whole side, and
        # start at the longitudinal row nearest the passenger's own preference.
        var lower:=0
        var upper:=grid.size()
        while lower<upper:
            var middle: int=(lower+upper)>>1
            if (grid[middle] as Vector3).z<preferred.z: lower=middle+1
            else: upper=middle
        var preferred_valid: bool=signf(preferred.x-nav.platform_area.get_center().x)==float(edge) and nav.clear_segment(preferred,preferred)
        if not preferred_valid: _placement_rejected(entry,edge,"preferred_position_invalid")
        if grid.is_empty() and not preferred_valid:
            _placement_failed(entry,edge,"no_candidate_on_side")
            continue
        entry.placement_requests.append({"person":weakref(person),"edge":edge,"preferred":preferred,
            "preferred_valid":preferred_valid,
            "left":mini(lower,maxi(0,grid.size()-1))-1,"right":mini(lower,maxi(0,grid.size()-1)),
            "temporary":[],"retry":0,"after":0,"started":Time.get_ticks_msec()})
    return true

func _placement_rejected(entry: Dictionary,edge: int,reason: String) -> void:
    var reasons: Dictionary=entry.placement_reasons.get(edge,{})
    reasons[reason]=int(reasons.get(reason,0))+1
    entry.placement_reasons[edge]=reasons

func _placement_failed(entry: Dictionary,edge: int,reason: String) -> void:
    entry.placement_failed+=1
    entry.placement_failed_sides[edge]=int(entry.placement_failed_sides.get(edge,0))+1
    _placement_rejected(entry,edge,reason)

func _next_placement_point(grid: Array,request: Dictionary) -> Vector3:
    if request.preferred_valid:
        request.preferred_valid=false
        return request.preferred
    if int(request.retry)>0:
        if request.temporary.is_empty(): return Vector3.INF
        return request.temporary.pop_front()
    var left: int=request.left
    var right: int=request.right
    if left<0 and right>=grid.size(): return Vector3.INF
    var preferred: Vector3=request.preferred
    if left>=0 and (right>=grid.size() or absf(grid[left].z-preferred.z)<=absf(grid[right].z-preferred.z)):
        request.left=left-1
        return grid[left]
    request.right=right+1
    return grid[right]

func _try_placement(station: Node3D,entry: Dictionary,request: Dictionary,max_probes: int,reserved_probe: bool=false) -> bool:
    var person: Node3D=request.person.get_ref()
    if not is_instance_valid(person) or person.is_queued_for_deletion(): return true
    var area: Rect2=entry.navigation.platform.grow(-float(person.radius)-.06)
    var edge: int=request.edge
    var grid: Array=entry.placement_grid[edge]
    for i in max_probes:
        if not (reserved_probe and i==0) and not work_available(): return false
        var started:=begin_work()
        var point:=_next_placement_point(grid,request)
        if not point.is_finite():
            end_work(started)
            if int(request.retry)==0 and not request.temporary.is_empty():
                request.retry=1
                request.after=Time.get_ticks_msec()+850
                return false
            _placement_failed(entry,edge,"candidates_exhausted")
            return true
        var reason:=_placement_reason(station,entry,person,point,area)
        end_work(started)
        if not reason.is_empty():
            _placement_rejected(entry,edge,reason)
            if int(request.retry)==0 and reason in ["occupied","capsule_blocked","floor_missing"] and request.temporary.size()<16:
                request.temporary.append(point)
            continue
        var foot:=to_global(point)
        foot.y=float(entry.placement_floor[point].height)
        person.position=to_local(foot)
        _attach_body(person)
        person.remove_meta("platform_placement_pending")
        person.show()
        index_person(person)
        entry.placement_done+=1
        entry.placement_sides[edge]=int(entry.placement_sides.get(edge,0))+1
        entry.placement_wait_max_ms=maxi(int(entry.placement_wait_max_ms),Time.get_ticks_msec()-int(request.started))
        _next_assignment=0
        return true
    return false

func _placement_reason(station: Node3D,entry: Dictionary,person: Node3D,point: Vector3,area: Rect2) -> String:
    if not area.has_point(Vector2(point.x,point.z)): return "outside_area"
    var world:=to_global(point)
    var floor: Dictionary=entry.placement_floor
    if not is_instance_valid(station) or not station.has_meta("station_physics_live"): return "physics_not_registered"
    var proof: Dictionary=floor.get(point,{})
    var now:=Time.get_ticks_msec()
    var region: Dictionary=station.get_meta("metro_walk_lite_region",{})
    var revision: int=region.get("revision",0)
    if proof.is_empty() or now>=int(proof.retry) or (not str(proof.reason).is_empty() and int(proof.revision)!=revision):
        var reason: String="" if _platform_support(world,station) else _floor_result
        proof={"reason":reason,"retry":now+800 if reason=="floor_missing" else 9223372036854775807,
            "revision":revision,"height":_floor_height}
        floor[point]=proof
        if not reason.is_empty(): _record_placement_contact(entry,person,point,reason,_floor_hit)
    if not str(proof.reason).is_empty(): return proof.reason
    world.y=float(proof.height)
    for other in people_near(world,1.0,1.4):
        if other==person: continue
        var gap: float=float(person.radius)+float(other.radius)+.08
        if other.global_position.distance_squared_to(world)<gap*gap: return "occupied"
    _capture_capsule_contact=true
    _capsule_hit={}
    var clear:=body_clear(person,world)
    _capture_capsule_contact=false
    if not clear: _record_placement_contact(entry,person,point,"capsule_blocked",_capsule_hit)
    return "" if clear else "capsule_blocked"

func _record_placement_contact(entry: Dictionary,person: Node3D,point: Vector3,reason: String,hit: Dictionary) -> void:
    var key: String="%d/%s" % [int(person.get_meta("mini_platform_edge",0)),reason]
    if entry.placement_evidence.has(key): return
    var sample: Dictionary={"candidate":str(point),"radius":float(person.radius)}
    var collider:=hit.get("collider") as CollisionObject3D
    if is_instance_valid(collider):
        var owner:=collider.shape_find_owner(int(hit.get("shape",0)))
        var node:=collider.shape_owner_get_owner(owner) as CollisionShape3D
        sample["collider"]=str(collider.get_path())
        if is_instance_valid(node):
            sample["shape"]=node.shape.get_class() if node.shape!=null else ""
            sample["shape_path"]=str(node.get_path())
            sample["source"]=str(node.get_meta("metro_walk_source","native"))
    if hit.has("position"): sample["hit"]=str(hit.position)
    if hit.has("normal"): sample["normal"]=str(hit.normal)
    entry.placement_evidence[key]=sample

func _retry_platform_placements() -> void:
    var now: int=Time.get_ticks_msec()
    if now<_next_placement_retry: return
    var reserve: bool=not work_available()
    if reserve and now-_last_placement_slice<220: return
    _next_placement_retry=now+24
    var stations: Array=_platforms.keys()
    for offset in stations.size():
        var slot: int=(_placement_station_cursor+offset)%stations.size()
        var index: int=int(stations[slot])
        var entry: Dictionary=_platforms[index]
        if not platform_ready(index) or entry.get("placement_requests",[]).is_empty(): continue
        var station: Node3D=_line.station_instance(index)
        if not is_instance_valid(station) or not station.has_meta("station_physics_live"): continue
        var requests: Array=entry.placement_requests
        for i in mini(4,requests.size()):
            var request: Dictionary=requests.pop_front()
            if now<int(request.after):
                requests.append(request)
                continue
            _last_placement_slice=now
            if not _try_placement(station,entry,request,1 if reserve else 3,reserve): requests.append(request)
            if reserve or not work_available(): break
        _placement_station_cursor=(slot+1)%stations.size()
        return

func body_clear(person: Node3D,point: Vector3) -> bool:
    var id: int=person.get_instance_id()
    if not _queries.has(id):
        _track_body_lifetime(person,id)
        var shape:=CapsuleShape3D.new()
        shape.radius=float(person.radius)
        shape.height=1.15 if bool(person.get_meta("passenger_child",false)) else 1.6
        var created:=PhysicsShapeQueryParameters3D.new()
        created.shape=shape
        created.collide_with_areas=false
        if _bodies.has(id): created.exclude=[(_bodies[id].body as CollisionObject3D).get_rid()]
        _queries[id]=created
    var query: PhysicsShapeQueryParameters3D=_queries[id]
    query.transform=Transform3D(Basis.IDENTITY,point+Vector3.UP*((query.shape as CapsuleShape3D).height*.5+.035))
    query.collision_mask=(1<<16)|(1<<17)|NPC_LAYER
    if is_instance_valid(_line.host.player): query.collision_mask|=_line.host.player.collision_layer
    note_work("capsule_queries")
    var space: PhysicsDirectSpaceState3D=get_world_3d().direct_space_state
    var hits: Array=space.intersect_shape(query,1)
    if hits.is_empty(): return true
    if not _ignorable_contact(person,point,hits[0]):
        _record_capsule_hit(person,hits[0])
        return false
    note_work("capsule_expanded_queries")
    var expanded: Array=space.intersect_shape(query,32)
    if expanded.size()>=32:
        _record_capsule_hit(person,expanded[0])
        return false
    for hit in expanded:
        if not _ignorable_contact(person,point,hit):
            _record_capsule_hit(person,hit)
            return false
    return true

func _record_capsule_hit(person: Node3D,hit: Dictionary) -> void:
    if _capture_capsule_contact: _capsule_hit=hit
    if person.state not in ["alighting","boarding","returning","exitQueued"] and not bool(person.get_meta("clearing_door",false)): return
    var collider:=hit.collider as CollisionObject3D
    if not is_instance_valid(collider): return
    var shape_index: int=hit.shape
    if int(person.motion_obstruction.get("collider_id",-1))==collider.get_instance_id() and int(person.motion_obstruction.get("shape_index",-1))==shape_index: return
    var owner_id:=collider.shape_find_owner(shape_index)
    var shape_node:=collider.shape_owner_get_owner(owner_id) as CollisionShape3D
    person.motion_obstruction={"kind":"capsule","collider":str(collider.get_path()),
        "collider_id":collider.get_instance_id(),"shape_index":shape_index}
    if is_instance_valid(shape_node):
        person.motion_obstruction["shape"]=str(shape_node.get_path())
        person.motion_obstruction["source"]=str(shape_node.get_meta("metro_walk_source","native"))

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

func flow_platform_landing(world: Vector3,index: int=-1) -> Vector3:
    if index<0: index=_active_station
    var station: Node3D=_line.station_instance(index) if index>=0 else null
    if not _platform_support(world,station): return Vector3.INF
    return Vector3(world.x,_floor_height,world.z)

func _platform_support(world: Vector3,station: Node3D=null) -> bool:
    _floor_ray.from=world+Vector3.UP*.3
    _floor_ray.to=world-Vector3.UP*.25
    note_work("floor_queries")
    var floor: Dictionary=get_world_3d().direct_space_state.intersect_ray(_floor_ray)
    if station!=null: _floor_hit=floor
    if floor.is_empty(): _floor_result="floor_missing"
    elif floor.normal.y<.65: _floor_result="floor_slope"
    elif absf(floor.position.y-world.y)>.12: _floor_result="floor_height"
    elif station!=null and not (floor.collider is Node and station.is_ancestor_of(floor.collider)): _floor_result="floor_wrong_collider_owner"
    else: _floor_result=""
    _floor_height=float(floor.position.y) if _floor_result.is_empty() else NAN
    return _floor_result.is_empty()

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
    var id:=person.get_instance_id()
    if _queries.has(id):
        var query: PhysicsShapeQueryParameters3D=_queries[id]
        query.exclude=[body.get_rid()]
    _bodies[id]={"person":weakref(person),"body":body}
    _track_body_lifetime(person,id)

var _body_agents: Dictionary={}

func _track_body_lifetime(person: Node3D,id: int) -> void:
    _body_agents[id]=weakref(person)
    var cleanup:=_forget_if_removed.bind(id)
    if not person.tree_exiting.is_connected(cleanup): person.tree_exiting.connect(cleanup,CONNECT_ONE_SHOT)

func _forget_if_removed(id: int) -> void:
    call_deferred("_forget_body",id)

func _forget_body(id: int) -> void:
    if not _body_agents.has(id): return
    var person:=(_body_agents[id] as WeakRef).get_ref() as Node3D
    if is_instance_valid(person) and person.is_inside_tree() and not person.is_queued_for_deletion():
        _track_body_lifetime(person,id)
        return
    _body_agents.erase(id)
    _queries.erase(id)
    _bodies.erase(id)
    _bench_bodies.erase(id)

func bump(person: Node3D,player: Node3D) -> void:
    if not is_instance_valid(person) or person.state in ["seated","sittingDown","standingUp"]: return
    # Repeated player contact must remain responsive; a previous sidestep
    # does not suppress a new one. The existing collision/nav checks still apply.
    var frame:=person.get_parent() as Node3D
    var away: Vector3=frame.global_basis.inverse()*(person.global_position-player.global_position)
    away.y=0
    if away.length_squared()<.001: away=Vector3.RIGHT
    away=away.normalized()
    var people: Array=[]
    for other in people_near(person.global_position,1.8):
        if other!=person: people.append({"position":frame.to_local(other.global_position),"clearance":float(person.radius)+float(other.radius)+.06})
    for direction in [away,Vector3.UP.cross(away),-Vector3.UP.cross(away)]:
        var goal: Vector3=person.position+direction*.38
        var world: Vector3=frame.to_global(goal)
        if person.space=="platform":
            var index: int=int(person.get_meta("origin_station",-1))
            if index<0 or not _platform_support(world,_line.station_instance(index)): continue
            world.y=_floor_height
            goal=frame.to_local(world)
        if not body_clear(person,world): continue
        if not person.navigation.clear_segment(person.position,goal,people,person.space=="platform"): continue
        if person.space=="platform" and not person.navigation.platform.has_point(Vector2(goal.x,goal.z)): continue
        if person.space=="train" and person.aisle.has_area() and not person.aisle.has_point(Vector2(goal.x,goal.z)): continue
        # Replace the previous sidestep rather than accumulating stale detours.
        person.detour.clear()
        if person.path.is_empty(): person.path=[goal]
        else: person.detour.push_front(goal)
        break

var _bench_bodies: Dictionary={}

func bench_changed(person: Node3D) -> void:
    var id:=person.get_instance_id()
    if person.has_meta("station_bench"):
        if _bodies.has(id): _bench_bodies[id]=person
    elif _bench_bodies.erase(id) and _bodies.has(id):
        (_bodies[id].body as Node3D).position=Vector3.ZERO

func after_door_work() -> void:
    _retry_platform_placements()

func _physics_process(delta: float) -> void:
    super._physics_process(delta)
    for id in _bench_bodies:
        var person: Node3D=_bench_bodies[id]
        if not is_instance_valid(person) or person.state not in ["sittingDown","benchStanding","seated"]: continue
        var body: Node3D=_bodies[id].body
        var seat: Dictionary=person.get_meta("station_bench")
        var position_at_feet: Vector3=person.global_position.lerp(to_global(seat.point),person.station_bench_weight())
        if not body.global_position.is_equal_approx(position_at_feet): body.global_position=position_at_feet

func terminal_clear() -> bool:
    if not platform_ready(0) or _active_station!=0 or _travel_direction>=0: return false
    if agents.any(func(person):return person.space=="train"): return false
    return not _has_alighters() and doors_clear()

func clear_alighting_way(person: Node3D,landing: Vector3,bridge_exit: Vector3=Vector3.INF) -> void:
    if person.space!="train": return
    var start: Vector3=bridge_exit if bridge_exit.is_finite() else person.global_position
    var finish: Vector3=start.move_toward(landing,1.65)
    # A waiting platform body cannot replan an alighter's train-local aisle
    # path. Reuse the existing checked sidestep for the actual nearby blocker.
    for other in people_in_box(start,finish,1.0,1.4):
        if other==person or other.space!="platform" or int(other.get_meta("origin_station",-1))!=_active_station: continue
        if other.state not in ["waiting","waitingNextTrain","queued","queueing"]: continue
        if absf(other.global_position.y-start.y)>1.4: continue
        var distance: float=navigation.distance_to_segment(Vector2(other.global_position.x,other.global_position.z),Vector2(start.x,start.z),Vector2(finish.x,finish.z))
        if distance<float(person.radius)+float(other.radius)+.06 and work_available():
            var door: Dictionary=layout.door(other.door_id)
            if not door.is_empty() and door.active==other: continue
            if other.state in ["queued","queueing"]:
                boarding.remove_from_door(other,door)
                other.car=null
                other.state="waitingNextTrain"
                other.set_meta("queue_retry_at",Time.get_ticks_msec()+1450)
            bump(other,person)
            return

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

