extends RefCounted
## Platform ambient life. Existing boarding remains the only doorway authority.
const Seats=preload("res://platforms/android_first_station/route_station_seating.gd")
var manager: Node3D
var clock: float=0.0
var next_tick: float=0.0
var waiting_by_station: Dictionary={}

func register(index: int,station: Node3D) -> void:
    waiting_by_station[index]={"seats":Seats.runtime_places(station),"station":weakref(station)}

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
    person.slot={}

func before_exchange(index: int,direction: int,edge: float) -> void:
    if index<0 or (index==0 and direction<0) or (index==manager._line.stations.size()-1 and direction>0): return
    for person in manager.agents:
        if int(person.get_meta("origin_station",-1))!=index or person.space!="platform": continue
        if not person.wants_board or (index!=0 and float(person.get_meta("mini_platform_edge",edge))!=edge): continue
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
        elif person.state=="seated":
            person.state="benchStanding"
            person.animation.play("Stand up (chair)",false)

func update(delta: float) -> void:
    clock+=delta
    if clock<next_tick: return
    next_tick=clock+.20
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
        if manager.exchange_enabled and manager._active_station==index: continue
        var due: float=float(person.get_meta("platform_next_move",5.0+float(person.id%17)*.65))
        if clock<due: continue
        person.set_meta("platform_next_move",clock+14.0+float(person.id%11)*1.7)
        if person.id%5==1 and _offer_bench(person,waiting_by_station[index]): continue
        var peer_ref: WeakRef=person.get_meta("social_peer",null)
        var peer: Node3D=peer_ref.get_ref() if peer_ref!=null else null
        if is_instance_valid(peer) and peer.space=="platform" and person.position.distance_squared_to(peer.position)<4.0:
            var offset: Vector3=peer.position-person.position
            person.set_meta("platform_heading",atan2(offset.x,offset.z))
        else:
            person.set_meta("platform_heading",float((person.id+int(clock/10.0))%8)*PI*.25)
        if person.id%4!=0: continue
        var z_step: float=.55 if (person.id+int(clock))%2==0 else -.55
        var goal: Vector3=person.position+Vector3(0,0,z_step)
        if person.navigation.platform.grow(-.35).has_point(Vector2(goal.x,goal.z)) and person.navigation.clear_segment(person.position,goal) and manager.body_clear(person,manager.to_global(goal)):
            var path: Array[Vector3]=[goal]
            person.follow(path,"ambientWalk")

func _offer_bench(person: Node3D,entry: Dictionary) -> bool:
    var station: Node3D=entry.station.get_ref()
    if not is_instance_valid(station): return false
    var selected: Dictionary={}
    var best: float=16.0
    var nav: RefCounted=person.navigation
    for place in entry.seats:
        if place.used: continue
        var forward: Vector3=(station.global_basis*place.forward).normalized()
        var seat: Vector3=manager.to_local(station.to_global(place.position))
        var approach: Vector3=seat+forward*.74
        var distance: float=person.position.distance_squared_to(approach)
        if distance>=best or not nav.platform.grow(-.30).has_point(Vector2(approach.x,approach.z)): continue
        if not nav.clear_segment(person.position,approach) or not manager.body_clear(person,manager.to_global(approach)): continue
        selected={"place":place,"point":seat,"approach":approach,"forward":forward,
            "height":manager.to_local(station.to_global(Vector3(place.position.x,place.height,place.position.z))).y}
        best=distance
    if selected.is_empty(): return false
    selected.place.used=true
    person.set_meta("station_bench",selected)
    person.set_meta("bench_deadline",clock+9.0)
    person.slot={"seated":true,"height":selected.height,"heading":atan2(selected.forward.x,selected.forward.z)}
    var path: Array[Vector3]=[selected.approach]
    person.follow(path,"benchApproach")
    return true
