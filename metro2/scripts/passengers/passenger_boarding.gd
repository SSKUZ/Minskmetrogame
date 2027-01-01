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
var _bay_probe: Dictionary={}
const CROSSING_RECOVERY_LIMIT := 6
const CROSSING_STALL_SECONDS := 0.9
const CROSSING_RETRY_SECONDS := 0.45
const PLATFORM_LANDINGS := [Vector2.ZERO,Vector2(.28,-.38),Vector2(.28,.38),
    Vector2(.42,0),Vector2(.60,-.60),Vector2(.60,.60),Vector2(.80,0)]
var _recovery_cursor:=0
var _alight_requests: Dictionary={}
var _planned_exit: Dictionary={}
var _alight_cursor:=0
var _safe_door_frames: Dictionary={}
var _safe_door_tick:=-1
var _safe_door_revision:=-1
var _landing_reason:=""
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
    cancel_alighters()
    retry_clearance()
    _next_route_attempt.clear()
    _bay_refresh.clear()
    _crossing_refresh.clear()
    _door_window_signature=Vector2i(-1,-1)
    _bay_candidates.clear()
    _bay_probe.clear()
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
    _progress.erase(id)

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
    if Time.get_ticks_usec()>=_work_deadline or (not target.is_finite() and _bay_probe.has(a.get_instance_id())): return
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
    if is_instance_valid(person): _bay_probe.erase(person.get_instance_id())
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
        _bay_probe.clear()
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
    var id:=exclude.get_instance_id()
    var probe: Dictionary=_bay_probe.get(id,{})
    var first: int=int(probe.get("next",0)) if probe.get("door")==d.id and probe.get("rank")==rank else 0
    for attempt in range(first,8):
        if Time.get_ticks_usec()>=_work_deadline:
            _bay_probe[id]={"door":d.id,"rank":rank,"next":attempt}
            return Vector3.INF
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
        world=platform_landing(world)
        if not world.is_finite() or (platform_root.has_method("flow_position_clear") and not platform_root.flow_position_clear(exclude,world)):
            if attempt<7:
                _bay_probe[id]={"door":d.id,"rank":rank,"next":attempt+1}
                return Vector3.INF
            break
        _bay_probe.erase(id)
        return platform_root.to_local(world)
    _bay_probe.erase(id)
    return Vector3.INF

func cancel_waiters() -> void:
    exchange_stats["cancelled"]=int(exchange_stats.get("cancelled",0))+_pending_members.size()
    _pending.clear()
    _pending_members.clear()
    _bay_probe.clear()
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
            if is_instance_valid(person): _bay_probe.erase(person.get_instance_id())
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
    for person in agents:
        if person.space!="train" or _assigned_alighter(person): continue
        _alight_requests[person.get_instance_id()]=weakref(person)

func _assigned_alighter(person: Node3D) -> bool:
    var door: Dictionary=layout.door(person.door_id)
    if door.is_empty() or not layout.usable(door,false): return false
    return (door.active==person and person.state=="alighting") or (door.exit.has(person) and person.state in ["standingUp","exitQueued"])

func cancel_alighters() -> void:
    _alight_requests.clear()
    _planned_exit.clear()
    _alight_cursor=0

func _advance_alighters(can_exchange: bool) -> void:
    if _alight_requests.is_empty(): return
    var ids: Array=_alight_requests.keys()
    var checked:=0
    # Compute door assignments during the stop/opening transition. Only an
    # applied, passable portal can commit the stand-up and exit queue.
    for offset in ids.size():
        if checked>=4 or not _route_work_available(): break
        var id: int=ids[(_alight_cursor+offset)%ids.size()]
        checked+=1
        var a:=(_alight_requests[id] as WeakRef).get_ref() as Node3D
        if not is_instance_valid(a) or a.space!="train" or _assigned_alighter(a):
            _alight_requests.erase(id)
            _planned_exit.erase(id)
            continue
        if not is_instance_valid(a.car) and a.get_parent() in layout.cars: a.car=a.get_parent()
        var nearest: Dictionary={}
        var plan: Dictionary=_planned_exit.get(id,{})
        if int(plan.get("revision",-1))==int(layout.platform_revision):
            nearest=layout.door(int(plan.door))
        if nearest.is_empty() or (can_exchange and not _portal_status(nearest).is_empty()):
            nearest=_exit_door(a,{},can_exchange)
        if nearest.is_empty(): continue
        if not can_exchange:
            _planned_exit[id]={"revision":layout.platform_revision,"door":nearest.id}
            continue
        _alight_requests.erase(id)
        _planned_exit.erase(id)
        _queue_alighter(a,nearest)
    _alight_cursor=(_alight_cursor+checked)%ids.size()

func _queue_alighter(a: Node3D,door: Dictionary) -> void:
    var previous: Dictionary=layout.door(int(a.door_id))
    if not previous.is_empty():
        previous.exit.erase(a)
        if previous.active==a: previous.active=null
    a.door_id=door.id
    var seated: bool=bool(a.slot.get("seated",false))
    var rank: int=door.exit.size()
    for i in range(1 if door.active!=null else 0,door.exit.size()):
        var other: Node3D=door.exit[i]
        if not is_instance_valid(other): continue
        var other_seated: bool=bool(other.slot.get("seated",false))
        if (other_seated and not seated) or (other_seated==seated and absf(a.position.z-door.marker.position.z)<absf(other.position.z-door.marker.position.z)):
            rank=i
            break
    door.exit.insert(rank,a)
    var was_seated: bool=a.state in ["seated","sittingDown"]
    var already_standing: bool=a.state=="standingUp"
    a.path.clear()
    a.detour.clear()
    if was_seated:
        a.state="standingUp"
        a.animation.play("Stand up (chair)",false)
    elif not already_standing:
        a.visual.position=Vector3.ZERO
        a.state="exitQueued"
        a.animation.play("Idle")

func _portal_status(door: Dictionary) -> String:
    if door.is_empty(): return "door_unassigned"
    var tick:=Engine.get_physics_frames()
    if _safe_door_tick!=tick or _safe_door_revision!=int(layout.platform_revision):
        _safe_door_tick=tick
        _safe_door_revision=int(layout.platform_revision)
        _safe_door_frames.clear()
    var id: int=door.id
    if not _safe_door_frames.has(id):
        var reason: String="door_not_open_on_platform" if not layout.usable(door) else ""
        if reason.is_empty() and door.car.has_meta("metro_walk_lite_train"):
            reason=WalkPortals.portal_reason(layout,door)
        _safe_door_frames[id]=reason
    return str(_safe_door_frames[id])

func can_step(a: Node3D) -> bool:
    return _portal_status(layout.door(a.door_id)).is_empty()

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
    _advance_alighters(can_exchange)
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
    var riders: Array=platform_root.riding_people() if platform_root.has_method("riding_people") else agents
    for person in riders:
        if is_instance_valid(person) and person.space=="train":
            _car_occupancy[person.car]=int(_car_occupancy.get(person.car,0))+1
    for door in layout.doors:
        if is_instance_valid(door.active) and door.active.state=="boarding":
            _car_occupancy[door.car]=int(_car_occupancy.get(door.car,0))+1
    var changed: bool=_doors_moved()
    if not exchange_active or changed:
        refresh_waiting_bays()
        _crossing_refresh=layout.doors.filter(func(d):return d.active!=null and layout.usable(d))
        for door in _crossing_refresh:
            door.active.path.clear()
            door.active.detour.clear()
        exchange_active=true
    opened=true
    if layout.doors.is_empty(): return
    var now: int=Time.get_ticks_msec()
    if now>=_next_recovery_tick and _route_work_available():
        _next_recovery_tick=now+120
        _recover(agents)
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
            if active.state=="alighting" and has_landed(d,active):
                finish_alighting(active,d,agents,true)
                continue
            if active.path.is_empty():
                if active.state=="boarding":
                    var inner: Vector3=d.car.to_global(Vector3(float(d.side)*.35,d.marker.position.y,d.marker.position.z))
                    if active.global_position.distance_to(inner)>.28:
                        if not _progress.has(active.get_instance_id()) and _take_door_route(d): _refresh_crossing(d,active,agents)
                        continue
                    finish_boarding(active,d,agents)
                elif active.state=="returning":
                    if not has_landed(d,active):
                        if not _progress.has(active.get_instance_id()) and _take_door_route(d): return_to_platform(active,d)
                        continue
                    remove_from_door(active,d)
                    active.car=null
                    active.state="waitingNextTrain"
                    active.animation.play("Idle")
            continue
        if not layout.usable(d): continue
        if not d.exit.is_empty():
            var a=d.exit[0]
            if not is_instance_valid(a):
                d.exit.pop_front()
                continue
            if a.state!="exitQueued" or not _portal_status(d).is_empty(): continue
            var recovery: Dictionary=_progress.get(a.get_instance_id(),{})
            if bool(recovery.get("primary_failed",false)) or int(recovery.get("attempts",0))>0: continue
            if not _take_door_route(d): continue
            var path: Array[Vector3]=_exit_path(a,d,agents)
            if path.is_empty():
                if not recovery.is_empty(): recovery["primary_failed"]=true
                continue
            a.follow(path,"alighting")
            _on_crossing(a,true)
            d.active=a
        elif accepting_boarders and not d.enter.is_empty() and _portal_status(d).is_empty() and _entry_ready(d,agents):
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
    if _route_work_available() and _bay_refresh.is_empty():
        _enqueue_stalled_bay()

func _enqueue_stalled_bay() -> void:
    var door: Dictionary=layout.doors[_door_cursor]
    for i in door.enter.size():
        var person: Node3D=door.enter[i]
        if is_instance_valid(person) and person.state=="queueing" and float(person.blocked_for)>.85 and Time.get_ticks_msec()>=int(person.get_meta("queue_retry_at",0)):
            person.set_meta("queue_retry_at",Time.get_ticks_msec()+850)
            _bay_refresh.append({"door":door,"person":person,"rank":i})
            return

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
        var world: Vector3=work.landing+work.forward*lateral
        if platform_root.has_method("flow_platform_landing"):
            world=platform_root.flow_platform_landing(world,int(person.get_meta("origin_station",-1)))
        var path: Array[Vector3]=[]
        nav.route_deferred=false
        if world.is_finite(): path=nav.route(person.position,platform_root.to_local(world),contact,Rect2(),true,_work_deadline)
        _path_attempts+=1
        if platform_root.has_method("note_work"): platform_root.note_work("route_"+str(nav.route_resolution) if world.is_finite() else "landing_floor_unconfirmed")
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
        if is_instance_valid(door.active) and door.active.path.is_empty() and _portal_status(door).is_empty():
            _path_attempts+=1
            _refresh_crossing(door,door.active,agents)
    if not _route_work_available() or _bay_refresh.is_empty(): return
    var work: Dictionary=_bay_refresh.pop_front()
    var d: Dictionary=work.door
    var a: Node3D=work.person
    if not is_instance_valid(a) or not d.enter.has(a) or d.active==a or not layout.usable(d): return
    var target: Vector3=_queue_point(d,int(work.rank),a)
    if not target.is_finite():
        if _bay_probe.has(a.get_instance_id()): _bay_refresh.append(work)
        return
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
    var candidates:=agents
    if platform_root.has_method("people_near"):
        candidates=platform_root.people_near(car.to_global(Vector3(0,1.033,z)),1.35)
    for x in [0.0,-.35,.35]:
        var clearance:=INF
        for other in candidates:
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

func _exit_door(a: Node3D,avoid: Dictionary={},require_open: bool=true) -> Dictionary:
    var best: Dictionary={}
    var score:=INF
    for d in layout.doors:
        if d.car!=a.car or d==avoid or not layout.usable(d,false): continue
        if require_open and not _portal_status(d).is_empty(): continue
        var cost: float=a.global_position.distance_to(d.marker.global_position)+float(d.exit.size())*.35
        if cost<score: score=cost;best=d
    return best

func _exit_path(a: Node3D,d: Dictionary,agents: Array,landing: int=0,checked_landing: Vector3=Vector3.INF) -> Array[Vector3]:
    var bridge: Vector3=_bridge_edge(d,a)
    var outside: Vector3=checked_landing if checked_landing.is_finite() else _outside_point(d,a,landing)
    if not bridge.is_finite() or not outside.is_finite(): return []
    if not checked_landing.is_finite() and platform_root.has_method("flow_position_clear") and not platform_root.flow_position_clear(a,outside):
        _landing_reason="landing_capsule_blocked"
        return []
    var seam: Vector3=d.marker.position
    var path: Array[Vector3]=[]
    var beyond_bridge: bool=(a.global_position-bridge).dot(layout.outward(d))>=-.02
    var in_door: bool=beyond_bridge or (a.position.x*float(d.side)>=absf(seam.x)-.05 and absf(a.position.z-seam.z)<.60)
    if not in_door:
        var people: Array=_people(agents,d.car,a,d.marker.global_position)
        var middle:=Vector3(0,seam.y,seam.z)
        # One aisle search per attempt. The moving capsule validates the seat
        # exit and jamb independently, including an alternate start/door.
        var start: Vector3=a.position
        if absf(start.x)>.62:
            var aisle:=Vector3(free_aisle_x(d.car,start.z,agents,a),start.y,start.z)
            if not navigation.clear_segment(start,aisle,people,false): return []
            start=aisle
        if start.distance_to(middle)>.02:
            path=_route(start,middle,people,layout.aisle_bounds(d.car),false)
            if path.is_empty(): return path
        if start!=a.position: path.push_front(start)
        path.append(seam)
    # Stay above the existing gap support until the complete capsule is past
    # its outer edge. A straight descent to platform height intersects it.
    _append_outward(path,d,a,bridge,outside,landing,d.car)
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
        world=platform_landing(world)
        if not world.is_finite(): continue
        var point:=platform_root.to_local(world)
        if not navigation.platform.has_point(Vector2(point.x,point.z)): continue
        if not navigation.clear_segment(point,point,people): continue
        if navigation.clear_segment(a.position,point,people): return [point]
        var path: Array[Vector3]=_route(a.position,point,people)
        if not path.is_empty(): return path
    a.set_meta("alight_detour_candidate",posmod(first+checked,24))
    return []

func retry_clearance() -> void:
    _progress.clear()
    _next_recovery_tick=0

func recovery_status(person: Node3D,door: Dictionary) -> Dictionary:
    return {"npc":person.id,"state":person.state,"space":person.space,"position":str(person.global_position),
        "waypoint":str(person.path[0]) if not person.path.is_empty() else "",
        "obstruction":person.motion_obstruction.duplicate(),"blocked_seconds":person.blocked_for,
        "attempts":int(_progress.get(person.get_instance_id(),{}).get("attempts",0)),
        "recovery":str(_progress.get(person.get_instance_id(),{}).get("reason","")),
        "portal":_portal_status(door),"car":str(door.car.name) if not door.is_empty() else ""}

func _recover(agents: Array) -> void:
    if layout.doors.is_empty(): return
    var count: int=layout.doors.size()
    for offset in count:
        var door: Dictionary=layout.doors[(_recovery_cursor+offset)%count]
        if not _portal_status(door).is_empty(): continue
        var person: Node3D=door.active
        if not is_instance_valid(person) and not door.exit.is_empty():
            person=door.exit[0]
        if not is_instance_valid(person) or person.state not in ["alighting","exitQueued","returning","boarding"]: continue
        if not _recover_crossing(person,door,agents): continue
        _recovery_cursor=(_recovery_cursor+offset+1)%count
        return # One physical recovery attempt per visit to the work queue.
    _recovery_cursor=(_recovery_cursor+1)%count

func _recover_crossing(a: Node3D,d: Dictionary,agents: Array) -> bool:
    var now:=_now()
    var id:=a.get_instance_id()
    var status: Dictionary=_progress.get(id,{})
    if status.is_empty():
        _progress[id]={"position":a.global_position,"since":now,"due":now,"attempts":0,
            "reason":"waiting_for_progress","route_slices":0}
        # Let the regular exit queue start an unblocked rider immediately.
        return false
    if a.global_position.distance_squared_to(status.position)>.07*.07:
        status.position=a.global_position
        status.since=now
        return false
    var attempt: int=status.attempts
    if attempt>=CROSSING_RECOVERY_LIMIT or now<float(status.due) or now-float(status.since)<CROSSING_STALL_SECONDS:
        return false
    if not _route_work_available(): return false
    _path_attempts+=1
    navigation.route_deferred=false
    status.due=now+CROSSING_RETRY_SECONDS
    status.reason="replan"
    var path: Array[Vector3]=[]
    if a.state in ["alighting","exitQueued"]:
        var door: Dictionary=d
        # Only a passenger still inside the aisle can change doors. A useful
        # replacement is installed atomically, never discarded after planning.
        if attempt in [1,3] and absf(a.position.x)<.70:
            var alternate: Dictionary=_exit_door(a,d)
            if not alternate.is_empty() and not is_instance_valid(alternate.active) and alternate.exit.is_empty():
                door=alternate
        var landing: int=posmod(attempt+1,PLATFORM_LANDINGS.size())
        var target: Vector3=_outside_point(door,a,landing)
        navigation.route_deferred=false
        var landing_clear: bool=target.is_finite() and _route_work_available()
        if landing_clear and platform_root.has_method("flow_position_clear"):
            landing_clear=platform_root.flow_position_clear(a,target)
            if not landing_clear: status.reason="landing_capsule_blocked"
        if landing_clear and _route_work_available():
            if platform_root.has_method("clear_alighting_way"):
                var bridge: Vector3=_bridge_edge(door,a)
                if bridge.is_finite(): platform_root.clear_alighting_way(a,target,_landing_ramp_end(door,a,bridge,landing))
            path=_exit_path(a,door,agents,landing,target)
        if not path.is_empty():
            if door!=d:
                d.exit.erase(a)
                if d.active==a: d.active=null
                a.door_id=door.id
                door.exit.push_front(a)
            if a.state=="exitQueued": _on_crossing(a,true)
            door.active=a
            a.follow(path,"alighting")
            status.reason="alternate_door" if door!=d else "alternate_landing"
        elif not target.is_finite():
            status.reason=_landing_reason
        elif navigation.route_deferred:
            status.reason="route_deferred"
        elif str(status.reason)=="replan":
            status.reason="aisle_route_or_budget"
    elif a.state=="returning":
        var target:=_outside_point(d,a,posmod(attempt+1,PLATFORM_LANDINGS.size()))
        var bridge:=_bridge_edge(d,a)
        if target.is_finite() and bridge.is_finite():
            _append_outward(path,d,a,bridge,target,posmod(attempt+1,PLATFORM_LANDINGS.size()),platform_root)
            a.follow(path,"returning")
            status.reason="alternate_return"
    elif a.state=="boarding":
        navigation.route_deferred=false
        path=_entry_path(a,d,agents)
        if not path.is_empty() and attempt<2: a.follow(path,"boarding")
        elif attempt>=2:
            a.path.clear()
            return_to_platform(a,d)
            status.reason="return_to_platform"
    if navigation.route_deferred and int(status.route_slices)<4:
        status.route_slices=int(status.route_slices)+1
        status.due=now+.10
    else:
        status.route_slices=0
        status.attempts=attempt+1
        if int(status.attempts)>=CROSSING_RECOVERY_LIMIT and path.is_empty(): status.reason="alternatives_exhausted/"+str(status.reason)
    exchange_stats["last_recovery"]=recovery_status(a,layout.door(a.door_id))
    exchange_stats["last_recovery"]["door_id"]=a.door_id
    exchange_stats["recovery_attempts"]=int(exchange_stats.get("recovery_attempts",0))+1
    return true

func _append_outward(path: Array[Vector3],door: Dictionary,person: Node3D,bridge: Vector3,landing: Vector3,choice: int,frame: Node3D) -> void:
    var normal: Vector3=layout.outward(door)
    if (person.global_position-bridge).dot(normal)<-.02:
        path.append(frame.to_local(_landing_ramp_end(door,person,bridge,choice)))
    path.append(frame.to_local(landing))

func _landing_ramp_end(door: Dictionary,person: Node3D,bridge: Vector3,choice: int) -> Vector3:
    # Keep the capsule inside the native train/edge aperture until the ramp end.
    var limit:=maxf(0.0,.62-float(person.radius))
    var along: Vector3=door.car.global_basis.z.normalized()
    var offset: Vector2=PLATFORM_LANDINGS[choice]
    return bridge+along*clampf(offset.y,-limit,limit)

func _bridge_edge(d: Dictionary,a: Node3D) -> Vector3:
    if not _portal_status(d).is_empty(): return Vector3.INF
    if d.car.has_meta("metro_walk_lite_train"):
        var portal: Dictionary=WalkPortals.portal_for(d)
        var hit: CollisionShape3D=portal.bridge
        var size: Vector3=(hit.shape as BoxShape3D).size
        var edge: Vector3=hit.to_global(Vector3(float(d.side)*size.x*.5,size.y*.5,0))
        return edge+layout.outward(d)*(float(a.radius)+.06)+Vector3.UP*.025
    # Compatible hosts may supply their own platform-to-door support.
    var point: Vector3=layout.landing(d,1.4)
    point.y=maxf(point.y,d.marker.global_position.y)
    return point

func _outside_point(d: Dictionary,a: Node3D,landing: int=0) -> Vector3:
    _landing_reason=_portal_status(d)
    if not _landing_reason.is_empty(): return Vector3.INF
    var edge: Vector3=_bridge_edge(d,a)
    if not edge.is_finite():
        _landing_reason="bridge_missing"
        return edge
    var across: float=(edge-d.marker.global_position).dot(layout.outward(d))+.08
    var offset: Vector2=PLATFORM_LANDINGS[landing]
    var centre: Vector3=layout.landing(d,maxf(1.4,across)+offset.x)
    var point: Vector3=centre+d.car.global_basis.z.normalized()*offset.y
    point.y=centre.y
    var local: Vector3=platform_root.to_local(point)
    if not navigation.platform.has_point(Vector2(local.x,local.z)): _landing_reason="landing_outside_navigation"
    else:
        # Validate the actual segment used by the walker. The former target
        # at the unshifted door centre could reject a clear off-axis landing.
        var start: Vector3=centre
        if a.space=="train":
            start=_landing_ramp_end(d,a,edge,landing)
            if (a.global_position-edge).dot(layout.outward(d))>=-.02: start=a.global_position
        if not navigation.clear_segment(platform_root.to_local(start),local): _landing_reason="landing_navigation_obstacle"
    if not _landing_reason.is_empty(): return Vector3.INF
    point=platform_landing(point)
    if not point.is_finite(): _landing_reason="landing_floor_unconfirmed"
    return point

func platform_landing(point: Vector3) -> Vector3:
    if platform_root.has_method("flow_platform_landing"): return platform_root.flow_platform_landing(point)
    if platform_root.has_method("flow_platform_floor") and not platform_root.flow_platform_floor(point): return Vector3.INF
    return point

func has_landed(d: Dictionary,a: Node3D) -> bool:
    var edge: Vector3=_bridge_edge(d,a)
    if not edge.is_finite(): return false
    var offset: Vector3=a.global_position-d.marker.global_position
    var required: float=(edge-d.marker.global_position).dot(layout.outward(d))
    var local: Vector3=platform_root.to_local(a.global_position)
    if offset.dot(layout.outward(d))<required-.02 or absf(local.y-navigation.height)>.18: return false
    if not navigation.platform.has_point(Vector2(local.x,local.z)): return false
    var probe:=Vector3(a.global_position.x,navigation.height,a.global_position.z)
    var floor:=platform_landing(probe)
    return floor.is_finite() and absf(a.global_position.y-floor.y)<.045
