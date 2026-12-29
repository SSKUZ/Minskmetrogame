extends RefCounted
const WalkPortals=preload("res://modules/gameplay/walk_lite.gd")
## Existing per-door queues and seat reservations; one assignment unit per frame.
var layout: RefCounted
var navigation: RefCounted
var platform_root: Node3D
var opened := false
var exchange_active := false
var _pending: Array=[]
var _pending_members: Dictionary={}
var preparing:=false
var _bay_candidates: Dictionary={}
var _bay_revision:=Vector2i(-1,-1)
var _recovery_cursor:=0
var _crossing_started: Dictionary={}
var exchange_stats: Dictionary={}
var _car_occupancy: Dictionary={}
var _landing_recovery: Array[Dictionary]=[]

var _group_car: Node3D
var _tried_queue_doors: Dictionary={}
var _stop_offset := 0.0 # Legacy API only; live markers already contain train displacement.
var _door_frames: Dictionary={}
var _door_window_signature:=Vector2i(-1,-1)
var _progress: Dictionary={}
var accepting_boarders:=true
var queue_places_per_door:=4
var passengers_per_car:=10
var _turns: Dictionary={}

var _next_route_attempt: Dictionary={}
var _next_recovery_tick:=0
var _path_attempts:=0
var _work_deadline:=0
var _door_cursor:=0
var _bay_refresh: Array=[]
var _crossing_refresh: Array=[]

func _route_work_available() -> bool:
    return _path_attempts<3 and Time.get_ticks_usec()<_work_deadline

func _take_door_route(door: Dictionary) -> bool:
    if not _route_work_available(): return false
    var now: int=Time.get_ticks_msec()
    if now<int(_next_route_attempt.get(door.id,0)): return false
    _next_route_attempt[door.id]=now+150+int(door.id)%4*23
    _path_attempts+=1
    return true

func begin_call() -> void:
    accepting_boarders=true
    _turns.clear()
    _progress.clear()
    _next_route_attempt.clear()
    _bay_refresh.clear()
    _crossing_refresh.clear()
    _door_window_signature=Vector2i(-1,-1)
    _bay_candidates.clear()
    _bay_revision=Vector2i(-1,-1)
    _crossing_started.clear()
    exchange_stats={"boarded":0,"alighted":0,"cancelled":0,"board_ms":0,"alight_ms":0,"max_queue_ms":0,"finish_reason":""}

func _on_crossing(person: Node3D,alighting: bool) -> void:
    var now:=Time.get_ticks_msec()
    _crossing_started[person.get_instance_id()]=now
    if not alighting:
        exchange_stats["max_queue_ms"]=maxi(int(exchange_stats.get("max_queue_ms",0)),now-int(person.get_meta("queue_entered_ms",now)))

func _crossing_done(person: Node3D,alighting: bool) -> void:
    var id:=person.get_instance_id()
    var now:=Time.get_ticks_msec()
    var phase: String="alight" if alighting else "board"
    var count: String="alighted" if alighting else "boarded"
    exchange_stats[count]=int(exchange_stats.get(count,0))+1
    exchange_stats[phase+"_ms"]=int(exchange_stats.get(phase+"_ms",0))+now-int(_crossing_started.get(id,now))
    _crossing_started.erase(id)

func _route(from: Vector3,to: Vector3,people: Array=[],region: Rect2=Rect2(),static_geometry: bool=true) -> Array[Vector3]:
    var path: Array[Vector3]=navigation.route(from,to,people,region,static_geometry,_work_deadline)
    if platform_root.has_method("note_work"): platform_root.note_work("route_"+navigation.route_resolution)
    return path

func assign(agents: Array,stop_offset: float) -> void:
    if not accepting_boarders: return
    _stop_offset=stop_offset
    var units: Dictionary={}
    for a in agents:
        if a.space!="platform" or not a.wants_board or a.state not in ["waiting","waitingNextTrain"]: continue
        if _pending_members.has(a) or Time.get_ticks_msec()<int(a.get_meta("queue_retry_at",0)): continue
        _pending_members[a]=true
        var key: int=a.group_id if a.group_id>=0 else -a.id-1
        if not units.has(key): units[key]=[]
        units[key].append(a)
    for group in units.values(): _pending.append(group)

func _assign_one() -> void:
    if _pending.is_empty() or not accepting_boarders: return
    var group: Array=_pending[0]
    var a = group[0]
    if not is_instance_valid(a) or a.space!="platform" or not a.wants_board or a.state not in ["waiting","waitingNextTrain"]:
        _advance_group(group)
        return
    var best: Dictionary={}
    var best_score:=INF
    for d in layout.doors:
        if _tried_queue_doors.has(d.id) or not layout.usable(d,not preparing) or d.enter.size()>=queue_places_per_door: continue
        var target: Vector3=platform_root.to_local(layout.landing(d,1.65))
        var score: float=a.position.distance_to(target)+float(d.enter.size())*3.0
        if is_instance_valid(_group_car) and d.car!=_group_car: score+=4.0
        if score<best_score: best=d;best_score=score
    if best.is_empty():
        a.set_meta("queue_retry_at",Time.get_ticks_msec()+350)
        _advance_group(group)
        return
    var target: Vector3=_queue_point(best,best.enter.size(),a)
    if Time.get_ticks_usec()>=_work_deadline: return
    if target.is_finite():
        var path: Array[Vector3]=_route(a.position,target)
        if navigation.route_deferred:
            if _pending.size()>1:
                _pending.push_back(_pending.pop_front())
                _group_car=null
                _tried_queue_doors.clear()
            return
        if not path.is_empty():
            _group_car=best.car
            a.set_meta("queue_target",target)
            a.set_meta("queue_entered_ms",Time.get_ticks_msec())
            a.door_id=best.id
            a.car=best.car
            a.follow(path,"queueing")
            best.enter.append(a)
            _advance_group(group)
            return
    _tried_queue_doors[best.id]=true
    if _tried_queue_doors.size()>=4:
        a.set_meta("queue_retry_at",Time.get_ticks_msec()+650)
        _advance_group(group)

func _advance_group(group: Array) -> void:
    var person = group.pop_front()
    _pending_members.erase(person)
    _tried_queue_doors.clear()
    if group.is_empty():
        _pending.pop_front()
        _group_car=null

func _queue_point(d: Dictionary, rank: int, exclude: Node3D) -> Vector3:
    var signature:=Vector2i(layout.platform_revision,navigation.revision)
    if signature!=_bay_revision:
        _bay_revision=signature
        _bay_candidates.clear()
    var normal: Vector3=layout.outward(d)
    if not _bay_candidates.has(d.id):
        var longitudinal: Vector3=d.car.global_basis.z.normalized()
        var candidates: Array[Vector3]=[]
        for place in range(8):
            var row: float=floorf(float(place)*.5)
            var world: Vector3=layout.landing(d,1.55+row*.43)
            world+=longitudinal*(-1.0 if place%2==0 else 1.0)*(1.12+row*.08)
            candidates.append(platform_root.to_local(world))
        _bay_candidates[d.id]=candidates
    for attempt in range(8):
        if Time.get_ticks_usec()>=_work_deadline: break
        var point: Vector3=_bay_candidates[d.id][(rank+attempt)%8]
        if not navigation.platform.grow(-float(exclude.radius)).has_point(Vector2(point.x,point.z)): continue
        if not navigation.clear_segment(point,point): continue
        var world:=platform_root.to_global(point)
        var occupied:=false
        for other in layout.doors:
            for person in other.enter:
                if person==exclude: continue
                var target: Vector3=person.get_meta("queue_target",person.position)
                var clearance: float=float(exclude.radius)+float(person.radius)+.14
                if target.distance_squared_to(point)<clearance*clearance: occupied=true;break
            if occupied: break
            # A bay must stay out of the approach corridor of neighbouring doors.
            if not layout.usable(other,not preparing) or other.side!=d.side: continue
            var offset: Vector3=world-other.marker.global_position
            if absf(offset.dot(other.car.global_basis.z.normalized()))<.78+float(exclude.radius) and offset.dot(normal)<2.8:
                occupied=true
                break
        if occupied: continue
        if platform_root.has_method("flow_position_clear") and not platform_root.flow_position_clear(exclude,world): continue
        return point
    return Vector3(INF,INF,INF)

func cancel_waiters() -> void:
    exchange_stats["cancelled"]=int(exchange_stats.get("cancelled",0))+_pending_members.size()
    _pending.clear()
    _pending_members.clear()
    _group_car=null
    _tried_queue_doors.clear()
    _bay_refresh.clear()
    for d in layout.doors:
        for a in d.enter.duplicate():
            if a==d.active or a.space!="platform": continue
            exchange_stats["cancelled"]+=1
            remove_from_door(a,d)
            a.car=null
            a.state="waitingNextTrain"
            a.animation.play("Idle")

func release_platform(index: int) -> void:
    for i in range(_landing_recovery.size()-1,-1,-1):
        var person: Node3D=_landing_recovery[i].person.get_ref()
        if not is_instance_valid(person) or int(person.get_meta("origin_station",-1))==index:
            _landing_recovery.remove_at(i)
    for group in _pending.duplicate():
        for person in group.duplicate():
            if is_instance_valid(person) and int(person.get_meta("origin_station",-1))!=index: continue
            group.erase(person)
            _pending_members.erase(person)
        if group.is_empty(): _pending.erase(group)
    _tried_queue_doors.clear()

func stop_boarding() -> void:
    accepting_boarders=false
    cancel_waiters()

func remove_from_door(a: Node3D,d: Dictionary,release_place: bool=true) -> void:
    if not d.is_empty():
        d.enter.erase(a)
        d.exit.erase(a)
        if d.active==a: d.active=null
    if release_place and not a.slot.is_empty():
        layout.release(a.slot)
        a.slot={}
    a.path.clear()
    a.detour.clear()
    a.remove_meta("queue_target")
    a.door_id=-1
    _progress.erase(a.get_instance_id())
    _crossing_started.erase(a.get_instance_id())
    a.remove_meta("clearing_door")

func request_alight(agents: Array) -> void:
    var changed_doors: Dictionary={}
    for a in agents:
        if a.space!="train": continue
        if not is_instance_valid(a.car) and a.get_parent() in layout.cars: a.car=a.get_parent()
        var previous: Dictionary=layout.door(int(a.door_id))
        if not previous.is_empty() and layout.usable(previous):
            if previous.active==a and a.state=="alighting": continue
            if previous.exit.has(a) and a.state in ["standingUp","exitQueued"]: continue
        var nearest: Dictionary=_exit_door(a)
        if nearest.is_empty(): continue # Keep the rider/reservation until a real door is usable.
        for d in layout.doors:
            d.exit.erase(a)
            if d.active==a: d.active=null
        a.door_id=nearest.id
        nearest.exit.append(a)
        changed_doors[nearest.id]=nearest
        var was_seated: bool=a.state in ["seated","sittingDown"]
        var standing_up: bool=a.state=="standingUp"
        a.path.clear()
        a.detour.clear()
        if not was_seated and not standing_up: a.visual.position=Vector3.ZERO
        if was_seated:
            a.state="standingUp"
            a.animation.play("Stand up (chair)",false)
        elif not standing_up:
            a.state="exitQueued"
            a.animation.play("Idle")
    for d in changed_doors.values():
        if d.exit.size()<2: continue
        # Clear standing aisle occupants first; then let seated passengers leave
        # their own seat directly into the freed aisle.
        d.exit.sort_custom(func(left,right):
            var left_seated: bool=bool(left.slot.get("seated",false))
            var right_seated: bool=bool(right.slot.get("seated",false))
            if left_seated!=right_seated: return not left_seated
            return absf(left.position.z-d.marker.position.z)<absf(right.position.z-d.marker.position.z))

func can_step(a: Node3D) -> bool:
    var d: Dictionary=layout.door(a.door_id)
    if d.is_empty() or not layout.usable(d): return false
    if not d.car.has_meta("metro_walk_lite_train"): return true # Standalone inspector.
    return WalkPortals.portal_reason(layout,d).is_empty()

func update(agents: Array,can_exchange: bool) -> void:
    if not is_instance_valid(platform_root): return
    var managed:=platform_root.has_method("begin_work")
    var started: int=platform_root.begin_work() if managed else Time.get_ticks_usec()
    _work_deadline=platform_root.route_deadline() if managed else started+1900
    _update_exchange(agents,can_exchange)
    if _route_work_available(): _recover_landing()
    if managed: platform_root.end_work(started)

func _update_exchange(agents: Array,can_exchange: bool) -> void:
    _path_attempts=0
    if not can_exchange:
        if exchange_active:
            _door_frames.clear()
            _door_window_signature=Vector2i(-1,-1)
            _next_route_attempt.clear()
            _bay_refresh.clear()
            _crossing_refresh.clear()
        exchange_active=false
        if preparing and not _pending.is_empty() and _route_work_available():
            _path_attempts+=1
            _assign_one()
        return
    _car_occupancy.clear()
    for person in agents:
        if person.space=="train" or person.state=="boarding":
            _car_occupancy[person.car]=int(_car_occupancy.get(person.car,0))+1
    var changed: bool=_doors_moved()
    if not exchange_active or changed:
        _bay_candidates.clear()
        refresh_waiting_bays()
        _crossing_refresh=layout.doors.filter(func(d):return d.active!=null and layout.usable(d))
        for door in _crossing_refresh:
            door.active.path.clear()
            door.active.detour.clear()
        exchange_active=true
    opened=true
    if layout.doors.is_empty(): return
    var doors: int=layout.doors.size()
    var next_door: int=(_door_cursor+1)%doors
    for offset in doors:
        var d: Dictionary=layout.doors[(_door_cursor+offset)%doors]
        var active=d.active
        if active!=null:
            if not is_instance_valid(active):
                d.active=null
                continue
            if not layout.usable(d):
                active.path.clear()
                active.detour.clear()
                continue
            if active.path.is_empty():
                if active.state=="boarding":
                    var inner: Vector3=d.car.to_global(Vector3(float(d.side)*.35,d.marker.position.y,d.marker.position.z))
                    if active.global_position.distance_to(inner)>.28:
                        if _take_door_route(d): _refresh_crossing(d,active,agents)
                        continue
                    finish_boarding(active,d,agents)
                elif active.state=="returning":
                    if not _outside_door(d,active):
                        if _take_door_route(d): return_to_platform(active,d)
                        continue
                    remove_from_door(active,d)
                    active.car=null
                    active.state="waitingNextTrain"
                    active.animation.play("Idle")
                elif active.state=="alighting":
                    if not _outside_door(d,active):
                        if _take_door_route(d): _refresh_crossing(d,active,agents)
                        continue
                    finish_alighting(active,d,agents,true)
            continue
        if not layout.usable(d): continue
        if not d.exit.is_empty():
            var a=d.exit[0]
            if a.state!="exitQueued" or not _take_door_route(d): continue
            var path: Array[Vector3]=_exit_path(a,d,agents)
            if path.is_empty(): continue
            a.follow(path,"alighting")
            _on_crossing(a,true)
            d.active=a
        elif accepting_boarders and not d.enter.is_empty() and _entry_ready(d,agents):
            var a: Node3D
            for waiting in d.enter:
                if waiting.state=="queued": a=waiting;break
            if a==null or not _take_door_route(d): continue
            var path: Array[Vector3]=_entry_path(a,d,agents)
            if path.is_empty(): continue
            var slot: Dictionary=layout.reserve(d.car,d.marker.position.z,a.id%6!=0)
            if slot.is_empty(): continue
            a.slot=slot
            a.follow(path,"boarding")
            _on_crossing(a,false)
            _car_occupancy[d.car]=int(_car_occupancy.get(d.car,0))+1
            d.active=a
    _door_cursor=next_door
    if _route_work_available() and not _pending.is_empty():
        _path_attempts+=1
        _assign_one()
    _refresh_door_paths(agents)
    var now: int=Time.get_ticks_msec()
    if now>=_next_recovery_tick and _route_work_available():
        _next_recovery_tick=now+180
        _recover(agents)

func finish_boarding(active: Node3D,d: Dictionary,agents: Array) -> void:
    active.reparent(d.car,true)
    active.space="train"
    active.aisle=layout.aisle_bounds(d.car)
    d.enter.erase(active)
    d.active=null
    active.remove_meta("queue_target")
    active.door_id=-1
    _turns[d.id]={"last":weakref(active)}
    _crossing_done(active,false)
    settle(active,d,agents)
    if platform_root.has_method("index_person"): platform_root.index_person(active)

func finish_alighting(active: Node3D,d: Dictionary,agents: Array,plan_onward: bool) -> void:
    layout.release(active.slot)
    active.reparent(platform_root,true)
    active.space="platform"
    active.slot={}
    active.visual.position=Vector3.ZERO
    active.wants_board=false
    if platform_root.has_method("record_alighter"): platform_root.record_alighter(active)
    _car_occupancy[d.car]=maxi(0,int(_car_occupancy.get(d.car,0))-1)
    _turns[d.id]={"last":weakref(active)}
    _crossing_done(active,true)
    active.set_meta("clearing_door",true)
    var onward: Array[Vector3]=[]
    if plan_onward and _route_work_available():
        _path_attempts+=1
        onward=_alighting_route(d,active,agents)
    if not onward.is_empty():
        active.set_meta("alight_goal",onward.back())
        active.follow(onward,"leaving")
    elif plan_onward:
        active.path.clear()
        active.detour.clear()
        active.state="leaving"
        _landing_recovery.append({"person":weakref(active),"landing":layout.landing(d,2.4),
            "forward":d.car.global_basis.z.normalized(),"attempt":0,"due":0})
    else:
        remove_from_door(active,d)
        active.car=null
        active.state="waitingNextTrain"
        active.animation.play("Idle")
    d.exit.erase(active)
    d.active=null
    if platform_root.has_method("index_person"): platform_root.index_person(active)

func _recover_landing() -> void:
    if _landing_recovery.is_empty(): return
    var now:=Time.get_ticks_msec()
    for _i in _landing_recovery.size():
        var work: Dictionary=_landing_recovery.pop_front()
        var person:=work.person.get_ref() as Node3D
        if not is_instance_valid(person) or person.is_queued_for_deletion() or person.state!="leaving" or not person.path.is_empty(): continue
        if now<int(work.due):
            _landing_recovery.append(work)
            continue
        var nav: RefCounted=person.navigation
        var contact: Array=_people([],platform_root,person,work.landing)
        var attempt: int=work.attempt
        var lateral: float=floorf(float(attempt+1)*.5)*.48*(-1.0 if attempt%2==0 else 1.0)
        var point: Vector3=platform_root.to_local(work.landing+work.forward*lateral)
        var path: Array[Vector3]=nav.route(person.position,point,contact,Rect2(),true,_work_deadline)
        _path_attempts+=1
        if platform_root.has_method("note_work"): platform_root.note_work("route_"+nav.route_resolution)
        if not path.is_empty():
            person.follow(path,"leaving")
        elif attempt<7:
            if not nav.route_deferred or int(work.get("slices",0))>=4:
                work.attempt=attempt+1
                work.slices=0
            else:
                work.slices=int(work.get("slices",0))+1
            work.due=now+160
            _landing_recovery.append(work)
        else:
            person.remove_meta("clearing_door")
            person.state="waitingNextTrain"
            person.animation.play("Idle")
            if platform_root.has_method("note_work"): platform_root.note_work("landing_routes_exhausted")
        return

func _refresh_door_paths(agents: Array) -> void:
    if not _route_work_available(): return
    if not _crossing_refresh.is_empty():
        var door: Dictionary=_crossing_refresh.pop_front()
        if door.active!=null and door.active.path.is_empty() and layout.usable(door):
            _path_attempts+=1
            _refresh_crossing(door,door.active,agents)
    if not _route_work_available() or _bay_refresh.is_empty(): return
    var work: Dictionary=_bay_refresh.pop_front()
    var d: Dictionary=work.door
    var a: Node3D=work.person
    if not is_instance_valid(a) or not d.enter.has(a) or d.active==a or not layout.usable(d): return
    var target: Vector3=_queue_point(d,int(work.rank),a)
    if not target.is_finite(): return
    var previous: Vector3=a.get_meta("queue_target",a.position)
    if (a.state=="queued" and a.position.distance_squared_to(target)<.09*.09) or (a.state=="queueing" and a.blocked_for<.6 and previous.distance_squared_to(target)<.04*.04): return
    _path_attempts+=1
    var path: Array[Vector3]=_route(a.position,target,_people(agents,platform_root,a,platform_root.to_global(target)))
    if not path.is_empty():
        a.set_meta("queue_target",target)
        a.follow(path,"queueing")
    elif navigation.route_deferred:
        _bay_refresh.append(work)

func _now() -> float:
    return float(Time.get_ticks_msec()-int(platform_root.get_tree().root.get_meta("metro_paused_msec",0)))*.001

func _entry_ready(d: Dictionary,_agents: Array) -> bool:
    var turn: Dictionary=_turns.get(d.id,{})
    if not turn.is_empty():
        var last: Node3D=turn.last.get_ref()
        if is_instance_valid(last):
            var offset: Vector3=last.global_position-d.marker.global_position
            if last.space=="platform" and offset.dot(layout.outward(d))<2.1 and absf(offset.dot(d.car.global_basis.z.normalized()))<.78: return false
            if last.space=="train" and offset.dot(layout.outward(d))>-.68 and last.state=="settling": return false
        _turns.erase(d.id)
    return int(_car_occupancy.get(d.car,0))<passengers_per_car

func settle(a: Node3D,d: Dictionary,agents: Array) -> void:
    if a.slot.is_empty(): a.slot=layout.reserve(d.car,a.position.z,a.id%4!=0)
    a.aisle=layout.aisle_bounds(d.car)
    if a.slot.is_empty(): a.state="riding";a.animation.play("Idle");return
    var point: Vector3=a.slot.position
    var path: Array[Vector3]=[Vector3(free_aisle_x(d.car,a.position.z,agents,a),a.position.y,a.position.z),Vector3(free_aisle_x(d.car,point.z,agents,a),point.y,point.z),point]
    a.set_meta("settle_until",a.clock+12.0+a.position.distance_to(point)/a.walk_speed)
    a.follow(path,"settling")

func complete(agents: Array) -> bool:
    if not opened or not _pending.is_empty(): return false
    for d in layout.doors:
        if d.active!=null or not d.enter.is_empty() or not d.exit.is_empty(): return false
    for a in agents:
        if a.state in ["boarding","alighting","queueing","queued","settling","aligningSeat","sittingDown","standingUp","exitQueued"]: return false
    return true

func refresh_waiting_bays() -> void:
    _bay_refresh.clear()
    for d in layout.doors:
        var rank:=0
        for a in d.enter.duplicate():
            if a==d.active or a.space!="platform": continue
            if not layout.usable(d):
                remove_from_door(a,d)
                a.state="waiting"
                a.car=null
                a.animation.play("Idle")
                continue
            _bay_refresh.append({"door":d,"person":a,"rank":rank})
            rank+=1

func free_aisle_x(car: Node3D,z: float,agents: Array,exclude: Node3D=null) -> float:
    var best:=0.0
    var best_clearance:=-INF
    for x in [0.0,-.35,.35]:
        var clearance:=INF
        for other in agents:
            if other==exclude or other.space!="train" or other.car!=car: continue
            if absf(other.position.z-z)>.75: continue
            clearance=minf(clearance,Vector2(float(x)-other.position.x,z-other.position.z).length()-float(other.radius))
        if clearance>best_clearance:
            best_clearance=clearance
            best=float(x)
    return best

func _doors_moved() -> bool:
    if layout.platform_selected:
        var signature:=Vector2i(layout.platform_revision,layout.open_side_mask())
        if signature==_door_window_signature: return false
        _door_window_signature=signature
        return true
    var changed:=false
    for d in layout.doors:
        var current: Dictionary={"pose":d.marker.global_transform,"usable":layout.usable(d)}
        var previous: Dictionary=_door_frames.get(d.id,{})
        if previous.is_empty() or not (previous.pose as Transform3D).is_equal_approx(current.pose) or previous.usable!=current.usable:
            changed=true
        _door_frames[d.id]=current
    return changed

func _people(agents: Array,frame: Node3D,exclude: Node3D,goal: Vector3=Vector3.INF) -> Array:
    var result: Array=[]
    var to_local_frame: Transform3D=frame.global_transform.affine_inverse()
    var origin:=exclude.global_position
    var candidates:=agents
    if platform_root.has_method("people_in_box"):
        candidates=platform_root.people_in_box(origin,goal if goal.is_finite() else origin,2.4,1.25)
    for person in candidates:
        if person==exclude or not is_instance_valid(person): continue
        var world: Vector3=person.global_position
        if absf(world.y-origin.y)>1.25: continue
        var point: Vector3=to_local_frame*world
        result.append({"position":point,"clearance":float(exclude.radius)+float(person.radius)+.04})
    return result

func _exit_door(a: Node3D,avoid: Dictionary={}) -> Dictionary:
    var best: Dictionary={}
    var score:=INF
    for d in layout.doors:
        if d.car!=a.car or not layout.usable(d): continue
        var cost: float=a.global_position.distance_to(d.marker.global_position)+float(d.exit.size())*.35
        if d==avoid: cost+=2.0
        if cost<score: score=cost;best=d
    return best

func _exit_path(a: Node3D,d: Dictionary,agents: Array) -> Array[Vector3]:
    var bridge: Vector3=_bridge_edge(d,a)
    var outside: Vector3=_outside_point(d,a)
    if not bridge.is_finite() or not outside.is_finite(): return []
    var seam: Vector3=d.marker.position
    var path: Array[Vector3]=[]
    var in_door: bool=a.position.x*float(d.side)>=absf(seam.x)-.05 and absf(a.position.z-seam.z)<.60
    if not in_door:
        var people: Array=_people(agents,d.car,a,d.marker.global_position)
        var region: Rect2=layout.aisle_bounds(d.car)
        var aisle:=Vector3(free_aisle_x(d.car,a.position.z,agents,a),a.position.y,a.position.z)
        if a.position.distance_to(aisle)>.02:
            path=_route(a.position,aisle,people,region,false)
            if path.is_empty(): return path
        var start: Vector3=aisle if not path.is_empty() else a.position
        var middle:=Vector3(0,seam.y,seam.z)
        var along: Array[Vector3]=_route(start,middle,people,region,false)
        if along.is_empty() and start.distance_to(middle)>.02: return []
        path.append_array(along)
        path.append(seam)
    # Stay above the existing gap support until the complete capsule is past
    # its outer edge. A straight descent to platform height intersects it.
    var across: float=(a.global_position-d.marker.global_position).dot(layout.outward(d))
    var edge_across: float=(bridge-d.marker.global_position).dot(layout.outward(d))
    if across<edge_across-.02: path.append(d.car.to_local(bridge))
    path.append(d.car.to_local(outside))
    return path

func _entry_path(a: Node3D,d: Dictionary,agents: Array) -> Array[Vector3]:
    var bridge: Vector3=_bridge_edge(d,a)
    var outside: Vector3=_outside_point(d,a)
    if not bridge.is_finite() or not outside.is_finite(): return []
    var path: Array[Vector3]=[]
    var across: float=(a.global_position-d.marker.global_position).dot(layout.outward(d))
    var edge_across: float=(bridge-d.marker.global_position).dot(layout.outward(d))
    var along: float=absf((a.global_position-d.marker.global_position).dot(d.car.global_basis.z.normalized()))
    if across>edge_across+.02 or along>.60:
        var approach: Vector3=platform_root.to_local(outside)
        path=_route(a.position,approach,_people(agents,platform_root,a,outside))
        if path.is_empty(): return path
        path.append(platform_root.to_local(bridge))
    elif across>=edge_across-.02:
        path.append(platform_root.to_local(bridge))
    path.append(platform_root.to_local(d.marker.global_position))
    path.append(platform_root.to_local(d.car.to_global(Vector3(float(d.side)*.35,d.marker.position.y,d.marker.position.z))))
    return path

func return_to_platform(a: Node3D,d: Dictionary) -> void:
    if a.state=="returning" and not a.path.is_empty(): return
    if not layout.usable(d): return
    var bridge:=_bridge_edge(d,a)
    var outside:=_outside_point(d,a)
    if not bridge.is_finite() or not outside.is_finite(): return
    var route: Array[Vector3]=[]
    var outward: Vector3=layout.outward(d)
    if (a.global_position-bridge).dot(outward)<-.02:
        route.append(platform_root.to_local(bridge))
    route.append(platform_root.to_local(outside))
    if a.state!="returning":
        exchange_stats["cancelled"]=int(exchange_stats.get("cancelled",0))+1
    a.follow(route,"returning")

func _refresh_crossing(d: Dictionary,a: Node3D,agents: Array) -> void:
    var path: Array[Vector3]=[]
    if a.state=="boarding" and a.space=="platform": path=_entry_path(a,d,agents)
    elif a.state=="alighting" and a.space=="train": path=_exit_path(a,d,agents)
    elif a.state=="returning": return_to_platform(a,d)
    if not path.is_empty(): a.follow(path,a.state)

func _alighting_route(d: Dictionary,a: Node3D,agents: Array) -> Array[Vector3]:
    var people: Array=_people(agents,platform_root,a,layout.landing(d,3.2))
    var first: int=int(a.get_meta("alight_detour_candidate",0))
    var checked:=0
    for offset in range(8):
        if Time.get_ticks_usec()>=_work_deadline: break
        checked+=1
        var rank:=posmod(first+offset,24)
        var world: Vector3=layout.landing(d,2.4+floorf(float(rank)/8.0)*.32)
        world+=d.car.global_basis.z.normalized()*((-1.0 if rank%2==0 else 1.0)*floorf(float(rank)/2.0)*.42)
        var point:=platform_root.to_local(world)
        if not navigation.platform.has_point(Vector2(point.x,point.z)): continue
        if not navigation.clear_segment(point,point,people): continue
        if navigation.clear_segment(a.position,point,people): return [point]
        var path: Array[Vector3]=_route(a.position,point,people)
        if not path.is_empty(): return path
    a.set_meta("alight_detour_candidate",posmod(first+checked,24))
    return []

func _recover(agents: Array) -> void:
    var now: float=_now()
    var live: Dictionary={}
    for offset in agents.size():
        var a: Node3D=agents[(_recovery_cursor+offset)%agents.size()]
        if a.state not in ["alighting","exitQueued","queueing","boarding"]: continue
        var id: int=a.get_instance_id()
        live[id]=true
        var previous: Dictionary=_progress.get(id,{})
        if previous.is_empty() or a.global_position.distance_to(previous.position)>.06:
            _progress[id]={"position":a.global_position,"at":now}
            continue
        if now-float(previous.at)<1.25 or not _route_work_available(): continue
        _path_attempts+=1
        _progress[id]={"position":a.global_position,"at":now}
        var d: Dictionary=layout.door(a.door_id)
        if a.state=="alighting" and platform_root.has_method("clear_alighting_way"):
            platform_root.clear_alighting_way(a)
        if a.space=="train" and a.state in ["alighting","exitQueued"]:
            if a.state=="exitQueued" and not d.is_empty():
                if d.active!=null and d.active!=a: continue
                if not d.exit.is_empty() and d.exit[0]!=a: continue
            var alternative: Dictionary=_exit_door(a,d)
            var local: Vector3=a.position
            if absf(local.x)<.7 and not alternative.is_empty():
                var path: Array[Vector3]=_exit_path(a,alternative,agents)
                if not path.is_empty():
                    if not d.is_empty():
                        d.exit.erase(a)
                        if d.active==a: d.active=null
                    if not alternative.exit.has(a): alternative.exit.append(a)
                    a.door_id=alternative.id
                    a.state="exitQueued"
                    a.path.clear();a.detour.clear()
            elif not d.is_empty(): _refresh_crossing(d,a,agents)
        elif a.space=="platform" and a.state=="boarding" and not d.is_empty():
            _refresh_crossing(d,a,agents)
        elif a.state=="queueing" and not d.is_empty():
            var rank: int=d.enter.find(a)
            if rank>=0 and not _bay_refresh.any(func(work):return work.person==a):
                _bay_refresh.append({"door":d,"person":a,"rank":rank})
    if not agents.is_empty(): _recovery_cursor=(_recovery_cursor+1)%agents.size()
    for id in _progress.keys():
        if not live.has(id): _progress.erase(id)

func _bridge_edge(d: Dictionary,a: Node3D) -> Vector3:
    if d.car.has_meta("metro_walk_lite_train"):
        var portal: Dictionary=WalkPortals.portal_for(d)
        if portal.is_empty() or not WalkPortals.portal_reason(layout,d).is_empty(): return Vector3.INF
        var hit: CollisionShape3D=portal.bridge
        var size: Vector3=(hit.shape as BoxShape3D).size
        var edge: Vector3=hit.to_global(Vector3(float(d.side)*size.x*.5,size.y*.5,0))
        return edge+layout.outward(d)*(float(a.radius)+.06)+Vector3.UP*.025
    # Compatible hosts may supply their own platform-to-door support.
    var point: Vector3=layout.landing(d,1.4)
    point.y=maxf(point.y,d.marker.global_position.y)
    return point

func _outside_point(d: Dictionary,a: Node3D) -> Vector3:
    var edge: Vector3=_bridge_edge(d,a)
    if not edge.is_finite(): return edge
    var across: float=(edge-d.marker.global_position).dot(layout.outward(d))+.08
    var point: Vector3=layout.landing(d,maxf(1.4,across))
    var local: Vector3=platform_root.to_local(point)
    if not navigation.platform.has_point(Vector2(local.x,local.z)): return Vector3(INF,INF,INF)
    if not navigation.clear_segment(local,local): return Vector3(INF,INF,INF)
    return point

func _outside_door(d: Dictionary,a: Node3D) -> bool:
    var edge: Vector3=_bridge_edge(d,a)
    if not edge.is_finite(): return false
    var offset: Vector3=a.global_position-d.marker.global_position
    var required: float=(edge-d.marker.global_position).dot(layout.outward(d))
    var local: Vector3=platform_root.to_local(a.global_position)
    return offset.dot(layout.outward(d))>=required-.02 and absf(offset.dot(d.car.global_basis.z.normalized()))<.60 and navigation.platform.has_point(Vector2(local.x,local.z)) and absf(local.y-navigation.height)<.10
