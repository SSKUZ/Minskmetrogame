extends RefCounted
## Platform ambient life. Existing boarding remains the only doorway authority.
const Seats=preload("res://modules/gameplay/station_seating.gd")
var manager: Node3D
var clock: float=0.0
var next_tick: float=0.0
var waiting_by_station: Dictionary={}

func register(index: int,station: Node3D,places: Array=[],terminal_edge: float=0.0) -> void:
    if places.is_empty(): places=Seats.runtime_places(station)
    var metrics: Array=[]
    for place in places:
        var forward: Vector3=(station.global_basis*place.forward).normalized()
        var seat: Vector3=manager.to_local(station.to_global(place.position))
        var local_height:=Vector3(place.position.x,place.height,place.position.z)
        metrics.append({"place":place,"point":seat,"approach":seat+forward*.74,
            "forward":forward,"height":manager.to_local(station.to_global(local_height)).y})
    waiting_by_station[index]={"seats":metrics,"terminal_edge":terminal_edge}

func release(index: int) -> void:
    for person in manager.agents:
        if int(person.get_meta("origin_station",-1))==index:
            release_seat(person)
    waiting_by_station.erase(index)

func release_seat(person: Node3D) -> void:
    if not person.has_meta("station_bench"): return
    var bench: Dictionary=person.get_meta("station_bench")
    bench.place.used=false
    person.remove_meta("station_bench")
    manager.bench_changed(person)
    person.slot={}

func before_exchange(index: int,edge: float) -> void:
    for person in manager.platform_people(index):
        if person.space!="platform": continue
        if not manager.can_board_at(person,index,edge): continue
        if person.state=="ambientWalk":
            person.path.clear()
            person.detour.clear()
            person.state="waiting"
            person.animation.play("Idle")
        if not person.has_meta("station_bench"): continue
        if person.state=="benchApproach":
            person.path.clear()
            person.detour.clear()
            release_seat(person)
            person.state="waiting"
        elif person.state=="seated" and manager.work_available():
            var started: int=manager.begin_work()
            if manager.flow_position_clear(person,person.global_position):
                person.state="benchStanding"
                person.animation.play("Stand up (chair)",false)
            manager.end_work(started)

func update(delta: float) -> void:
    clock+=delta
    if clock<next_tick: return
    next_tick=clock+.20
    var offered: Dictionary={}
    for person in manager.simulation_agents():
        if person.space!="platform": continue
        var index: int=int(person.get_meta("origin_station",-1))
        if not waiting_by_station.has(index): continue
        if person.state=="benchApproach":
            if person.path.is_empty() or clock>float(person.get_meta("bench_deadline",0.0)):
                var bench: Dictionary=person.get_meta("station_bench")
                if person.position.distance_to(bench.approach)<.15:
                    person.state="aligningSeat"
                    person.animation.play("Idle")
                else:
                    person.path.clear()
                    person.detour.clear()
                    release_seat(person)
                    person.state="waiting"
            continue
        if person.state=="benchStanding":
            if person.animation.finished():
                release_seat(person)
                person.state="waiting"
                person.animation.play("Idle")
            continue
        if person.state=="ambientWalk" and person.path.is_empty():
            person.state="waiting"
            person.animation.play("Idle")
        if person.state not in ["waiting","waitingNextTrain"] or not person.path.is_empty(): continue
        if manager.boarding_window_at(index): continue
        if person.wants_board and not offered.has(index) and manager.work_available() and clock>=float(person.get_meta("bench_retry",0.0)):
            offered[index]=true
            person.set_meta("bench_retry",clock+3.0+float(person.id%5)*.4)
            var started: int=manager.begin_work()
            var seated:=_offer_bench(person,waiting_by_station[index])
            manager.end_work(started)
            if seated: continue
        var due: float=float(person.get_meta("platform_next_move",5.0+float(person.id%17)*.65))
        if clock<due: continue
        person.set_meta("platform_next_move",clock+14.0+float(person.id%11)*1.7)
        var peer_ref: WeakRef=person.get_meta("social_peer",null)
        var peer: Node3D=peer_ref.get_ref() if peer_ref!=null else null
        if is_instance_valid(peer) and peer.space=="platform" and person.position.distance_squared_to(peer.position)<4.0:
            var offset: Vector3=peer.position-person.position
            person.set_meta("platform_heading",atan2(offset.x,offset.z))
        else:
            person.set_meta("platform_heading",float((person.id+int(clock/10.0))%8)*PI*.25)
        if person.id%4!=0 or not manager.work_available(): continue
        var z_step: float=.55 if (person.id+int(clock))%2==0 else -.55
        var goal: Vector3=person.position+Vector3(0,0,z_step)
        var started: int=manager.begin_work()
        if person.navigation.platform.grow(-.35).has_point(Vector2(goal.x,goal.z)) and person.navigation.clear_segment(person.position,goal) and manager.flow_position_clear(person,manager.to_global(goal)):
            var path: Array[Vector3]=[goal]
            person.follow(path,"ambientWalk")
        manager.end_work(started)

func _offer_bench(person: Node3D,entry: Dictionary) -> bool:
    var nearby: Array=[]
    var nav: RefCounted=person.navigation
    var deadline: int=manager.route_deadline()
    for candidate in entry.seats:
        if Time.get_ticks_usec()>=deadline: break
        if candidate.place.used: continue
        var seat: Vector3=candidate.point
        var approach: Vector3=candidate.approach
        var terminal_edge: float=entry.terminal_edge
        if terminal_edge!=0.0 and signf(approach.x-nav.platform_area.get_center().x)!=terminal_edge: continue
        if not nav.platform.grow(-.30).has_point(Vector2(approach.x,approach.z)): continue
        if not nav.clear_segment(approach,approach): continue
        if not manager.bench_place_available(person,candidate.place,seat,approach): continue
        var ranked: Dictionary=candidate.duplicate()
        ranked["distance"]=person.position.distance_squared_to(approach)
        nearby.append(ranked)
    # Ambient passengers may reserve a seat before reaching it. Keep one
    # candidate available for the player on benches with multiple places;
    # never evict a seated passenger or modify the boarding reservations.
    if entry.seats.size()>1 and nearby.size()<2: return false
    nearby.sort_custom(func(a,b):return float(a.distance)<float(b.distance))
    for selected in nearby.slice(0,6):
        if Time.get_ticks_usec()>=deadline: return false
        if not manager.flow_position_clear(person,manager.to_global(selected.approach)): continue
        if not manager.flow_platform_floor(manager.to_global(selected.approach)): continue
        var path: Array[Vector3]=nav.route(person.position,selected.approach,[],Rect2(),true,deadline)
        manager.note_work("route_"+nav.route_resolution)
        if nav.route_deferred:
            person.set_meta("bench_retry",clock+.45)
            return false
        if path.is_empty(): continue
        selected.place.used=true
        person.set_meta("station_bench",selected)
        manager.bench_changed(person)
        person.set_meta("bench_deadline",clock+minf(32.0,sqrt(float(selected.distance))/person.walk_speed+7.0))
        person.slot={"seated":true,"height":selected.height,"heading":atan2(selected.forward.x,selected.forward.z)}
        person.follow(path,"benchApproach")
        return true
    return false
