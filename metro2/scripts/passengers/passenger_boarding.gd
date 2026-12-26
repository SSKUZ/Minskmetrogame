extends RefCounted
## Existing per-door queues and seat reservations; one assignment unit per frame.
var layout: RefCounted
var navigation: RefCounted
var platform_root: Node3D
var opened := false
var exchange_active := false
var _pending: Array=[]
var _stop_offset := 0.0 # Legacy API only; live markers already contain train displacement.
var _door_frames: Dictionary={}
var _door_window_signature:=Vector2i(-1,-1)
var _progress: Dictionary={}
var _next_route_attempt: Dictionary={}
var _next_recovery_tick:=0
var _path_attempts:=0
var _work_deadline:=0
var _door_cursor:=0
var _bay_refresh: Array=[]
var _crossing_refresh: Array=[]

func _route_work_available() -> bool:
    return _path_attempts<3 and (_path_attempts==0 or Time.get_ticks_usec()<_work_deadline)

func _take_door_route(door: Dictionary) -> bool:
    if not _route_work_available(): return false
    var now: int=Time.get_ticks_msec()
    if now<int(_next_route_attempt.get(door.id,0)): return false
    _next_route_attempt[door.id]=now+150+int(door.id)%4*23
    _path_attempts+=1
    return true

func assign(agents: Array,stop_offset: float) -> void:
    _stop_offset=stop_offset
    var units: Dictionary={}
    for a in agents:
        if a.space!="platform" or not a.wants_board or a.state not in ["waiting","waitingNextTrain"]: continue
        if _pending.any(func(unit):return unit.has(a)): continue
        var key: int=a.group_id if a.group_id>=0 else -a.id-1
        if not units.has(key): units[key]=[]
        units[key].append(a)
    for group in units.values(): _pending.append(group)

func _assign_one() -> void:
    if _pending.is_empty(): return
    var group: Array=_pending.pop_front()
    var group_car: Node3D
    for a in group:
        if not is_instance_valid(a) or a.space!="platform" or not a.wants_board: continue
        var choices: Array=[]
        for d in layout.doors:
            if not layout.usable(d): continue
            var target: Vector3=platform_root.to_local(layout.landing(d,1.65))
            var score: float=a.position.distance_to(target)+float(d.enter.size())*2.0+float(d.exit.size())*3.0
            if is_instance_valid(group_car) and d.car!=group_car: score+=12.0
            choices.append({"door":d,"score":score})
        choices.sort_custom(func(left,right):return float(left.score)<float(right.score))
        for choice in choices:
            var d: Dictionary=choice.door
            var slot: Dictionary=layout.reserve(d.car,d.marker.position.z,a.id%4!=0)
            if slot.is_empty(): continue
            var target: Vector3=_queue_point(d,d.enter.size(),a)
            var path: Array[Vector3]=navigation.route(a.position,target)
            if path.is_empty(): layout.release(slot);continue
            group_car=d.car
            a.set_meta("queue_target",target)
            a.slot=slot
            a.door_id=d.id
            a.car=d.car
            a.follow(path,"queueing")
            d.enter.append(a)
            break
        # If capacity is temporarily reserved, the line retries unassigned
        # waiters after alighters have cleared. No extra passenger is admitted.

func _queue_point(d: Dictionary, rank: int, exclude: Node3D=null) -> Vector3:
    var result:=Vector3.ZERO
    for attempt in range(32):
        var place: int=rank+attempt
        var point: Vector3=layout.landing(d,1.65+float(int(place/2))*0.35)
        point+=d.car.global_basis.z.normalized()*(-1.0 if place%2==0 else 1.0)*(1.4+float(int(place/2))*0.7)
        point=platform_root.to_local(point)
        result=navigation.free_point(point)
        var occupied:=false
        for other in layout.doors:
            for person in other.enter:
                if person==exclude: continue
                var target: Vector3=person.get_meta("queue_target",person.position)
                if target.distance_squared_to(result)<0.31: occupied=true;break
            if occupied: break
        if not occupied: return result
    return result

func cancel_waiters() -> void:
    _pending.clear()
    for d in layout.doors:
        for a in d.enter.duplicate():
            if a==d.active or a.space!="platform": continue
            layout.release(a.slot)
            a.slot={}
            a.path.clear();a.detour.clear()
            a.state="waiting"
            a.door_id=-1
            a.car=null
            a.animation.play("Idle")
            d.enter.erase(a)

func request_alight(agents: Array) -> void:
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
        var was_seated: bool=a.state in ["seated","sittingDown"]
        var standing_up: bool=a.state=="standingUp"
        a.path.clear()
        a.detour.clear()
        a.visual.position=Vector3.ZERO
        if was_seated:
            a.state="standingUp"
            a.animation.play("Stand up (chair)",false)
        elif not standing_up:
            a.state="exitQueued"
            a.animation.play("Idle")
    for d in layout.doors:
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
    return not d.is_empty() and layout.usable(d)

func update(agents: Array,can_exchange: bool) -> void:
    if not can_exchange:
        if exchange_active:
            _door_frames.clear()
            _door_window_signature=Vector2i(-1,-1)
            _next_route_attempt.clear()
            _bay_refresh.clear()
            _crossing_refresh.clear()
        exchange_active=false
        return
    _path_attempts=0
    _work_deadline=Time.get_ticks_usec()+1900
    var changed: bool=_doors_moved()
    if not exchange_active or changed:
        refresh_waiting_bays()
        _crossing_refresh=layout.doors.filter(func(d):return d.active!=null and layout.usable(d))
        exchange_active=true
    opened=true
    if layout.doors.is_empty(): return
    var doors: int=layout.doors.size()
    var next_door: int=(_door_cursor+1)%doors
    var car_exits: Dictionary={}
    for d in layout.doors:
        if not d.exit.is_empty() or (d.active!=null and d.active.state=="alighting"):
            car_exits[d.car]=true
    for offset in doors:
        var d: Dictionary=layout.doors[(_door_cursor+offset)%doors]
        var active=d.active
        if active!=null:
            if not layout.usable(d): continue
            if active.path.is_empty():
                if active.state=="boarding":
                    var inner: Vector3=d.car.to_global(Vector3(float(d.side)*.35,d.marker.position.y,d.marker.position.z))
                    if active.global_position.distance_to(inner)>.28:
                        if _take_door_route(d): _refresh_crossing(d,active,agents)
                        continue
                    active.reparent(d.car,true)
                    active.space="train"
                    active.aisle=layout.aisle_bounds(d.car)
                    d.enter.erase(active)
                    d.active=null
                    settle(active,d,agents)
                elif active.state=="alighting":
                    if not _outside_door(d,active):
                        if _take_door_route(d): _refresh_crossing(d,active,agents)
                        continue
                    if not _route_work_available(): continue
                    _path_attempts+=1
                    layout.release(active.slot)
                    active.reparent(platform_root,true)
                    active.space="platform"
                    active.slot={}
                    active.visual.position=Vector3.ZERO
                    active.wants_board=false
                    var onward: Array[Vector3]=_alighting_route(d,active,agents)
                    if not onward.is_empty():
                        active.set_meta("alight_goal",onward.back())
                        active.follow(onward,"leaving")
                    else:
                        active.path.clear()
                        active.detour.clear()
                        active.state="leaving" # Recovery below keeps the doorway occupied.
                    d.exit.erase(active)
                    d.active=null
            continue
        if not layout.usable(d): continue
        var car_exiting: bool=car_exits.has(d.car)
        if not d.exit.is_empty():
            var a=d.exit[0]
            if a.state!="exitQueued" or not _take_door_route(d): continue
            var path: Array[Vector3]=_exit_path(a,d,agents)
            if path.is_empty(): continue
            a.follow(path,"alighting")
            d.active=a
        elif not car_exiting and not d.enter.is_empty():
            var a=d.enter[0]
            if a.state!="queued" or a.slot.is_empty() or not _take_door_route(d): continue
            var path: Array[Vector3]=_entry_path(a,d,agents)
            if path.is_empty(): continue
            a.follow(path,"boarding")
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

func _refresh_door_paths(agents: Array) -> void:
    if not _route_work_available(): return
    if not _crossing_refresh.is_empty():
        var door: Dictionary=_crossing_refresh.pop_front()
        if door.active!=null and layout.usable(door):
            _path_attempts+=1
            _refresh_crossing(door,door.active,agents)
    if not _route_work_available() or _bay_refresh.is_empty(): return
    var work: Dictionary=_bay_refresh.pop_front()
    var d: Dictionary=work.door
    var a: Node3D=work.person
    if not is_instance_valid(a) or not d.enter.has(a) or d.active==a or not layout.usable(d): return
    var target: Vector3=_queue_point(d,int(work.rank),a)
    var previous: Vector3=a.get_meta("queue_target",a.position)
    if (a.state=="queued" and a.position.distance_squared_to(target)<.09*.09) or (a.state=="queueing" and a.blocked_for<.6 and previous.distance_squared_to(target)<.04*.04): return
    _path_attempts+=1
    var path: Array[Vector3]=navigation.route(a.position,target,_people(agents,platform_root,a))
    if not path.is_empty():
        a.set_meta("queue_target",target)
        a.follow(path,"queueing")

func settle(a: Node3D,d: Dictionary,agents: Array) -> void:
    if a.slot.is_empty(): a.slot=layout.reserve(d.car,a.position.z,a.id%4!=0)
    a.aisle=layout.aisle_bounds(d.car)
    if a.slot.is_empty(): a.state="riding";a.animation.play("Idle");return
    var point: Vector3=a.slot.position
    var path: Array[Vector3]=[Vector3(free_aisle_x(d.car,a.position.z,agents,a),a.position.y,a.position.z),Vector3(free_aisle_x(d.car,point.z,agents,a),point.y,point.z),point]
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
                layout.release(a.slot)
                a.slot={}
                a.path.clear()
                a.detour.clear()
                a.state="waiting"
                a.car=null
                a.door_id=-1
                d.enter.erase(a)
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

func _people(agents: Array,frame: Node3D,exclude: Node3D) -> Array:
    var result: Array=[]
    for person in agents:
        if person==exclude or not is_instance_valid(person): continue
        result.append({"position":frame.to_local(person.global_position),"clearance":float(exclude.radius)+float(person.radius)+.04})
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
        var people: Array=_people(agents,d.car,a)
        var region: Rect2=layout.aisle_bounds(d.car)
        var aisle:=Vector3(free_aisle_x(d.car,a.position.z,agents,a),a.position.y,a.position.z)
        if a.position.distance_to(aisle)>.02:
            path=navigation.route(a.position,aisle,people,region,false)
            if path.is_empty(): return path
        var start: Vector3=aisle if not path.is_empty() else a.position
        var middle:=Vector3(0,seam.y,seam.z)
        var along: Array[Vector3]=navigation.route(start,middle,people,region,false)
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
        path=navigation.route(a.position,approach,_people(agents,platform_root,a))
        if path.is_empty(): return path
        path.append(platform_root.to_local(bridge))
    elif across>=edge_across-.02:
        path.append(platform_root.to_local(bridge))
    path.append(platform_root.to_local(d.marker.global_position))
    path.append(platform_root.to_local(d.car.to_global(Vector3(float(d.side)*.35,d.marker.position.y,d.marker.position.z))))
    return path

func _refresh_crossing(d: Dictionary,a: Node3D,agents: Array) -> void:
    var path: Array[Vector3]=[]
    if a.state=="boarding" and a.space=="platform": path=_entry_path(a,d,agents)
    elif a.state=="alighting" and a.space=="train": path=_exit_path(a,d,agents)
    if not path.is_empty(): a.follow(path,a.state)

func _alighting_route(d: Dictionary,a: Node3D,agents: Array) -> Array[Vector3]:
    var people: Array=_people(agents,platform_root,a)
    var candidates: Array[Vector3]=[]
    for rank in range(24):
        var world: Vector3=layout.landing(d,1.7+float(rank/8)*.25)
        world+=d.car.global_basis.z.normalized()*((-1.0 if rank%2==0 else 1.0)*(1.2+float(rank/2)*.35))
        var point: Vector3=navigation.free_point(platform_root.to_local(world))
        if not navigation.platform.has_point(Vector2(point.x,point.z)): continue
        if not navigation.clear_segment(point,point,people): continue
        if navigation.clear_segment(a.position,point,people): return [point]
        candidates.append(point)
    if candidates.is_empty(): return []
    var first: int=int(a.get_meta("alight_detour_candidate",0))%candidates.size()
    for attempt in mini(2,candidates.size()):
        var path: Array[Vector3]=navigation.route(a.position,candidates[(first+attempt)%candidates.size()],people)
        if not path.is_empty():
            a.remove_meta("alight_detour_candidate")
            return path
    a.set_meta("alight_detour_candidate",first+2)
    return []

func _recover(agents: Array) -> void:
    var now: float=float(Time.get_ticks_msec()-int(platform_root.get_tree().root.get_meta("metro_paused_msec",0)))/1000.0
    var live: Dictionary={}
    for a in agents:
        if a.state not in ["alighting","exitQueued","queueing","boarding","leaving"]: continue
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
        elif a.space=="platform" and a.state=="leaving" and not d.is_empty():
            var path: Array[Vector3]=_alighting_route(d,a,agents)
            if not path.is_empty():
                a.set_meta("alight_goal",path.back())
                a.follow(path,"leaving")
        elif a.space=="platform" and a.state=="boarding" and not d.is_empty():
            _refresh_crossing(d,a,agents)
        elif a.state=="queueing" and not d.is_empty():
            var rank: int=d.enter.find(a)
            if rank>=0 and not _bay_refresh.any(func(work):return work.person==a):
                _bay_refresh.append({"door":d,"person":a,"rank":rank})
    for id in _progress.keys():
        if not live.has(id): _progress.erase(id)

func _bridge_edge(d: Dictionary,a: Node3D) -> Vector3:
    var data: Dictionary=d.car.get_meta("metro_walk_lite_train",{})
    for portal in data.get("portals",[]):
        if int(portal.door.id)!=int(d.id): continue
        var hit: CollisionShape3D=portal.bridge
        if hit.disabled or not hit.shape is BoxShape3D: return Vector3(INF,INF,INF)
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
