extends "res://scripts/passengers/passenger_manager.gd"
## One shared seat/door reservation system for the whole train and all platforms.
## World-origin platform frame keeps the existing boarding paths in their own units.
var _line: Node3D
var _game: Node3D
var _platforms: Dictionary = {}
var _active_visit := ""
var _active_station := -1
var _travel_direction := 1
var _simulation: Array=[]
var _platform_cohorts: Dictionary={}
var _activity_clock := 0.0
var _spaces: Dictionary = {}
var _was_stopped := false
var _visit_serial := 0
var _next_assignment := 0
var _next_probe := 0
var _probe_index := -1
var _probe_z := NAN
var _next_person_id := 0
var _station_calls: Dictionary={}
var _dispatch_closing:=false
const WalkLite = preload("res://modules/gameplay/walk_lite.gd")
const PlatformWaiting = preload("res://scripts/passengers/platform_waiting.gd")
var platform_waiting = PlatformWaiting.new()
@export_range(0,120) var platform_population:=32
@export_range(0,120) var platform_boarders:=24
@export_range(1,24) var car_population:=10
@export_range(1,8) var boarding_queue_places:=4
var _exchange_edge:=0.0
var _exchange_side:=0
var _door_revision:=Vector2i(-1,0)
var _doors_by_car: Dictionary={}
var _terminal_arrival:=false
var _finish_at:=INF
var _finish_frame:=-1
var _finishing:=false
var _closure_started:=0.0
var _closure_deadline:=INF
var _closure_fault: Dictionary={}
var _occupant_relief: Dictionary={}
var _terminal_exits: Dictionary={}
var _next_exit_step:=0.0
var _next_settle_step:=0.0
const BuildBudget = preload("res://modules/line/build_budget.gd")

func initialize_line(line: Node3D, game: Node3D) -> void:
    _line=line
    _game=game
    layout.configure(game.train,game.door_system)
    boarding.layout=layout
    boarding.platform_root=self
    boarding.navigation=navigation
    configure_passenger_flow()

func configure_passenger_flow() -> void:
    platform_waiting.manager=self
    boarding.passengers_per_car=car_population
    boarding.queue_places_per_door=boarding_queue_places
    if is_instance_valid(layout.controller):
        layout.controller.npc_hold_side=hold_npc_door_side
        layout.controller.npc_departure_blocked=has_exchange_fault
        if not layout.controller.side_requested.is_connected(_door_side_requested):
            layout.controller.side_requested.connect(_door_side_requested)

# Dormant platforms retain only portable scalar passenger descriptors, not Nodes.
var _platform_states: Dictionary = {}
var _platform_serial:=0
var _platform_errors: Dictionary={}

func add_platform(station: Dictionary, instance: Node3D) -> void:
    var index: int=int(station.index)
    if _platforms.has(index): return
    _platform_serial+=1
    var token: int=_platform_serial
    _platform_errors.erase(index)
    var budget=BuildBudget.new(self,2000)
    var nav: RefCounted=shared_platform_navigation(index)
    var has_shared_navigation: bool=nav!=null
    if not has_shared_navigation: nav=Navigation.new()
    var count: int=maxi(0,int(_line.layout.get("passengers_per_platform",platform_population)))
    _platforms[index]={"navigation":nav,"ready":false,"navigation_ready":false,"token":token,
        "deadline":Time.get_ticks_msec()+180000,"placement_expected":count,"placement_done":0,
        "placement_failed":0,"placement_sides":{},"placement_target_sides":{},"placement_failed_sides":{},
        "placement_reasons":{},"placement_evidence":{},"placement_wait_max_ms":0}
    var prepared: Dictionary=instance.get_meta("metro_platform_navigation",{})
    if has_shared_navigation:
        pass # Android has already verified the scene and transformed its floor data.
    elif not prepared.is_empty():
        if not nav.read_prepared(prepared,instance.global_transform):
            _platform_errors[index]="Некорректные подготовленные данные платформы: "+str(station.module_id)
            _platforms.erase(index)
            return
    else:
        var light: Dictionary=instance.get_meta("metro_walk_lite_data",{})
        if light.is_empty():
            light=await WalkLite.new().describe_station(instance)
            instance.set_meta("metro_walk_lite_data",light)
        if not nav.read_prepared(light.get("navigation",{}),instance.global_transform):
            _platform_errors[index]="Нет безопасного описания платформы: "+str(station.module_id)
            _platforms.erase(index)
            return
    if not _platforms.has(index) or int(_platforms[index].token)!=token: return
    if not is_instance_valid(instance) or budget.cancelled:
        _platforms.erase(index)
        _platform_errors[index]="Прервана регистрация платформы: "+str(station.module_id)
        return
    _platforms[index].navigation_ready=true
    var people: Array=[]
    if _platform_states.has(index) and not _platform_states[index].is_empty():
        for saved in _platform_states[index]:
            if not await budget.checkpoint(): return
            var model_path: String=str(saved.model_path)
            var scene: PackedScene=await spawner.prepare_model(self,model_path)
            if not _platforms.has(index) or int(_platforms[index].token)!=token: return
            if scene==null: continue
            var person=spawner.create_passenger(self,scene,int(saved.id),model_path.get_file())
            person.id=int(saved.id)
            person.group_id=int(saved.group_id)
            person.walk_speed=float(saved.walk_speed)
            person.wants_board=bool(saved.wants_board)
            person.position=nav.free_point(Vector3(float(saved.position[0]),float(saved.position[1]),float(saved.position[2])))
            person.rotation.y=float(saved.heading)
            person.navigation=nav
            person.set_meta("origin_station",index)
            person.set_meta("travel_destination",int(saved.travel_destination))
            person.set_meta("stream_model",str(saved.model_path))
            person.set_meta("platform_placement_pending",true)
            person.hide()
            person.process_mode=Node.PROCESS_MODE_DISABLED
            agents.append(person)
            people.append(person)
        _platform_states.erase(index)
    var boarders: int=clampi(int(_line.layout.get("boarding_per_platform",platform_boarders)),0,count)
    if people.size()<count:
        var spawn_nav=Navigation.new()
        spawn_nav.platform=Rect2(nav.platform.position-Vector2(0,float(station.root_z)),nav.platform.size)
        spawn_nav.height=nav.height
        for obstacle in nav.obstacles:
            spawn_nav.obstacles.append(Rect2(obstacle.position-Vector2(0,float(station.root_z)),obstacle.size))
        var cohort: int=_next_person_id
        for i in range(people.size(),count):
            if not await budget.checkpoint(): return
            var model: PackedScene=await spawner.prepare_model(self,spawner.model_path(i))
            if not _platforms.has(index) or int(_platforms[index].token)!=token: return
            if model==null: continue
            var person=spawner.spawn_one(self,i,count,spawn_nav,layout.doors,_next_person_id,model)
            _next_person_id+=1
            people.append(person)
            if person.group_id>=0: person.group_id+=cohort
            person.position.z+=float(station.root_z)
            person.navigation=nav
            person.wants_board=floori(float(i+1)*boarders/count)>floori(float(i)*boarders/count)
            person.set_meta("origin_station",index)
            person.set_meta("travel_destination",-1)
            person.set_meta("stream_model",str(person.visual.scene_file_path))
            person.set_meta("platform_placement_pending",true)
            person.hide()
            person.process_mode=Node.PROCESS_MODE_DISABLED
            agents.append(person)
    var terminal_side: float=terminal_boarding_edge(index,nav)
    for person in people:
        var edge: float=signf(person.position.x-nav.platform.get_center().x)
        if terminal_side!=0.0:
            edge=terminal_side
            var width: float=maxf(1.0,absf(person.position.x-nav.platform.get_center().x))
            person.position.x=nav.platform.get_center().x+edge*width
            person.position=nav.free_point(person.position)
        person.set_meta("mini_platform_edge",edge if edge!=0.0 else 1.0)
    var entry: Dictionary=_platforms[index]
    entry.placement_expected=count
    if people.size()<count:
        entry.placement_failed=count-people.size()
        entry.placement_reasons["model_unavailable"]=count-people.size()
    for person in people:
        var edge: int=int(person.get_meta("mini_platform_edge",1))
        entry.placement_target_sides[edge]=int(entry.placement_target_sides.get(edge,0))+1
    spawner.finish_groups(people)
    if not await prepare_platform_people(index,instance,people,budget): return
    if not _platforms.has(index) or int(_platforms[index].token)!=token or not is_instance_valid(instance): return
    platform_waiting.register(index,instance,[],terminal_side)
    _platforms[index].exit_points=_station_exit_points(instance,nav) if terminal_direction(index)!=0 else []
    _platforms[index].ready=true
    _next_probe=0
    _refresh_activity()

func shared_platform_navigation(_index: int) -> RefCounted:
    return null

func prepare_platform_people(index: int,_instance: Node3D,people: Array,_budget: RefCounted) -> bool:
    var entry: Dictionary=_platforms[index]
    for person in people:
        person.remove_meta("platform_placement_pending")
        person.show()
        entry.placement_done+=1
        var edge: int=int(person.get_meta("mini_platform_edge",1))
        entry.placement_sides[edge]=int(entry.placement_sides.get(edge,0))+1
    return true

func platform_error(index: int) -> String:
    if _platforms.has(index) and not bool(_platforms[index].get("ready",false)) and Time.get_ticks_msec()>=int(_platforms[index].get("deadline",0)):
        return "Не завершена регистрация навигации платформы: "+str(_line.stations[index].module_id)
    return str(_platform_errors.get(index,""))

func retry_platform(index: int) -> void:
    if _platforms.has(index) and platform_error(index).is_empty(): return
    _platform_errors.erase(index)
    if _platforms.has(index) and not bool(_platforms[index].get("navigation_ready",false)):
        _platforms.erase(index)
    if not _platforms.has(index):
        var instance: Node3D=_line.station_instance(index)
        if is_instance_valid(instance): add_platform(_line.stations[index],instance)

func platform_navigation_ready(index: int) -> bool:
    return _platforms.has(index) and bool(_platforms[index].get("navigation_ready",false)) and is_instance_valid(_line.station_instance(index))

func platform_spawn_ready(index: int) -> bool:
    if not platform_navigation_ready(index): return false
    var instance: Node3D=_line.station_instance(index)
    var region: Dictionary=instance.get_meta("metro_walk_lite_region",{})
    return not region.is_empty() and bool(region.get("ready",false))

func platform_ready(index: int) -> bool:
    # Rail/platform service readiness is independent of population failures.
    return _platforms.has(index) and bool(_platforms[index].get("ready",false)) and is_instance_valid(_line.station_instance(index))

func platform_population_ready(index: int) -> bool:
    return platform_population_status(index).get("state")=="complete"

func platform_population_status(index: int) -> Dictionary:
    var entry: Dictionary=_platforms.get(index,{})
    if entry.is_empty(): return {"state":"unrequested"}
    var requested: int=entry.placement_expected
    var placed: int=entry.placement_done
    var pending: int=entry.get("placement_requests",[]).size()
    var state: String="pending"
    if bool(entry.ready):
        if pending>0: state="placing"
        elif placed==requested: state="complete"
        elif placed>0: state="partial"
        else: state="failed"
    return {"state":state,"service_ready":entry.ready,"requested":requested,"placed":placed,
        "pending":pending,"failed":entry.placement_failed,"navigation_ready":platform_navigation_ready(index),
        "physics_ready":platform_spawn_ready(index),"target_by_side":entry.placement_target_sides,
        "placed_by_side":entry.placement_sides,"failed_by_side":entry.placement_failed_sides,
        "reasons_by_side":entry.placement_reasons,"samples":entry.placement_evidence,"max_wait_ms":entry.placement_wait_max_ms}

func bench_changed(_person: Node3D) -> void:
    pass

func terminal_direction(index: int) -> int:
    if index<0 or index>=_line.stations.size(): return 0
    var station_id: String=str(_line.stations[index].module_id)
    if station_id not in ["malinovka","uruchye"]: return 0
    if index==0: return -1
    return 1 if index==_line.stations.size()-1 else 0

func terminal_boarding_edge(index: int,nav: RefCounted) -> float:
    var direction: int=-terminal_direction(index)
    if direction==0: return 0.0
    var dispatch: Dictionary
    if is_instance_valid(_line.gameplay) and not _line.gameplay.rules.is_empty(): dispatch=_line.gameplay.rules.dispatch
    else:
        var rules: Dictionary=JSON.parse_string(FileAccess.get_file_as_string("res://modules/gameplay/gameplay_rules.json"))
        dispatch=rules.dispatch
    return signf(float(dispatch.track_x[str(direction)])-nav.platform_area.get_center().x)

func can_board_at(person: Node3D,index: int,edge: float) -> bool:
    return person.space=="platform" and not person.has_meta("platform_placement_pending") and person.wants_board and int(person.get_meta("origin_station",-1))==index and float(person.get_meta("mini_platform_edge",edge))==edge and int(person.get_meta("alighted_call",-1))!=_visit_serial

func boarding_window_at(index: int) -> bool:
    return _active_station==index and _was_stopped and not _dispatch_closing and (exchange_enabled or boarding.preparing)

func complete() -> bool:
    return not departure_exchange_pending() and doors_clear()

func can_unload_platform(index: int) -> bool:
    if _platforms.has(index) and not bool(_platforms[index].get("ready",true)) and platform_error(index).is_empty(): return false
    if index!=_active_station: return true
    if not doors_clear(): return false
    for door in layout.doors:
        if not door.exit.is_empty(): return false
    for person in agents:
        if person.space=="train" and person.state in ["standingUp","exitQueued"]: return false
    return true

func remove_platform(index: int) -> void:
    if not _platforms.has(index) or not can_unload_platform(index): return
    platform_waiting.release(index)
    boarding.release_platform(index)
    var old_navigation: RefCounted=_platforms[index].navigation
    var saved: Array=[]
    for person in agents.duplicate():
        if person.space=="train":
            # Seat/car/destination and boarding state stay untouched.
            if person.navigation==old_navigation: person.navigation=Navigation.new()
            continue
        if int(person.get_meta("origin_station",-1))!=index: continue
        if bool(person.get_meta("terminal_alighter",false)):
            _deactivate_person(person)
            continue
        var model_path: String=str(person.get_meta("stream_model",""))
        if model_path.is_empty(): model_path=str(Spawner.MODELS[posmod(person.id,Spawner.MODELS.size())])
        saved.append({"id":person.id,"model_path":model_path,"group_id":person.group_id,
            "walk_speed":person.walk_speed,"wants_board":person.wants_board,
            "travel_destination":int(person.get_meta("travel_destination",-1)),
            "position":[person.position.x,person.position.y,person.position.z],"heading":person.rotation.y})
        for door in layout.doors:
            door.enter.erase(person)
            door.exit.erase(person)
            if door.active==person: door.active=null
        agents.erase(person)
        _spaces.erase(person.id)
        person.path.clear()
        person.detour.clear()
        person.navigation=null
        person.car=null
        person.slot.clear()
        person.queue_free()
    _platform_states[index]=saved
    if navigation==old_navigation: navigation=Navigation.new()
    if boarding.navigation==old_navigation: boarding.navigation=navigation
    _platforms.erase(index)
    _terminal_exits.erase(index)
    if _active_station==index:
        exchange_enabled=false
        boarding.exchange_active=false
        boarding.opened=false
        _active_station=-1
        _active_visit=""
    _refresh_activity()

func update_service(station: Dictionary, velocity: float, change: float) -> void:
    speed=velocity
    acceleration=change
    if absf(velocity)>=.05:
        exchange_enabled=false
        boarding.preparing=false
        if _was_stopped:
            if _exchange_side!=0 and not _dispatch_closing: close_boarding_window(0.0)
            boarding.cancel_waiters()
            boarding.cancel_alighters()
        if _finishing: _finish_exchange_if_due()
        if not _finishing: _exchange_side=0
        _was_stopped=false
        return
    var direction: int=int(_game.cab_runtime.direction)
    if direction==0: direction=_travel_direction
    if not _was_stopped or direction!=_travel_direction:
        _visit_serial+=1
        _probe_z=NAN
        _reset_exchange_window()
    _travel_direction=direction
    _was_stopped=true
    if _exchange_side!=0 and boarding.opened and not _dispatch_closing and not bool(_game.door_system.side_targets[_exchange_side]):
        # A manual close request is already in progress. Resolve real NPC
        # conflicts now so the controller never reopens a door for an NPC.
        close_boarding_window(0.0)
    if not _closure_fault.is_empty(): return
    if _dispatch_closing:
        exchange_enabled=_finishing and layout.doors.any(func(d):return layout.usable(d))
        if _finishing: _finish_exchange_if_due()
        return
    if Time.get_ticks_msec()>=_next_probe or not is_finite(_probe_z) or absf(float(_game.distance)-_probe_z)>0.02:
        _next_probe=Time.get_ticks_msec()+250
        _probe_z=float(_game.distance)
        _probe_index=-1
        var candidates: Array=[]
        if not station.is_empty(): candidates.append(int(station.index))
        for key in _platforms:
            if not candidates.has(int(key)): candidates.append(int(key))
        for candidate in candidates:
            if not platform_ready(candidate): continue
            var nav_bounds: Rect2=_platforms[candidate].navigation.platform_area
            if _probe_z+_game._train_bounds.end.z<nav_bounds.position.y-2.0 or _probe_z+_game._train_bounds.position.z>nav_bounds.end.y+2.0: continue
            var nav: RefCounted=_platforms[candidate].navigation
            if layout.select_platform(nav.platform_area,nav.height,nav)>0:
                _probe_index=candidate
                break
    var index: int=_probe_index if platform_ready(_probe_index) else -1
    exchange_enabled=index>=0 and layout.doors.any(func(d):return layout.usable(d))
    if index<0:
        boarding.preparing=false
        return
    var visit := "%d:%d:%d" % [index,_travel_direction,_visit_serial]
    if visit!=_active_visit:
        boarding.cancel_waiters()
        boarding.begin_call()
        _active_visit=visit
        _active_station=index
        navigation=_platforms[index].navigation
        boarding.navigation=navigation
        boarding.exchange_active=false
        boarding.opened=false
        _next_assignment=0
        _terminal_arrival=terminal_direction(index)==_travel_direction
        _exchange_edge=signf(float(_game.track_x)-navigation.platform_area.get_center().x)
        for door in layout.doors:
            if layout.usable(door,false):
                _exchange_side=int(door.side)
                break
        if int(_station_calls.get(index,-1))!=_visit_serial:
            if _station_calls.has(index):
                for person in platform_people(index):
                    if person.space=="platform" and not bool(person.get_meta("terminal_alighter",false)):
                        person.wants_board=int(person.get_meta("alighted_call",-1))!=_visit_serial
            _station_calls[index]=_visit_serial
    boarding.preparing=not exchange_enabled and not _terminal_arrival
    if exchange_enabled and not boarding.exchange_active: _next_assignment=0
    if Time.get_ticks_msec()<_next_assignment: return
    _next_assignment=Time.get_ticks_msec()+450
    var alighters: Array=[]
    var waiters: Array=[]
    var next: int=index+_travel_direction
    var takes_passengers: bool=not _terminal_arrival and next>=0 and next<_line.stations.size()
    if takes_passengers: platform_waiting.before_exchange(index,_exchange_edge)
    for person in _train_indexed.values():
        if not is_instance_valid(person): continue
        if person.space=="train":
            person.navigation=navigation
            if str(person.get_meta("boarded_visit",""))==_active_visit: continue
            var target: int=int(person.get_meta("travel_destination",index))
            var direction_at_boarding: int=int(person.get_meta("destination_direction",_travel_direction))
            if not _terminal_arrival and direction_at_boarding!=_travel_direction and target!=index and takes_passengers:
                target=_destination(person,index)
                person.set_meta("travel_destination",target)
                person.set_meta("destination_direction",_travel_direction)
            if _terminal_arrival or target<0 or (index-target)*_travel_direction>=0:
                person.set_meta("travel_destination",index)
                alighters.append(person)
    if takes_passengers:
        for person in platform_people(index):
            if not can_board_at(person,index,_exchange_edge) or person.state not in ["waiting","waitingNextTrain"]: continue
            person.navigation=navigation
            person.set_meta("travel_destination",_destination(person,index))
            person.set_meta("destination_direction",_travel_direction)
            waiters.append(person)
    boarding.request_alight(alighters)
    boarding.assign(waiters,0.0)

func _destination(person: Node3D,index: int) -> int:
    return clampi(index+_travel_direction*(1+posmod(person.id+_visit_serial,4)),0,_line.stations.size()-1)

func hold_npc_door_side(side: int) -> bool:
    if side!=_exchange_side or not _was_stopped: return false
    return has_exchange_fault() or not doors_clear()

func guard_doors(_doors: Node) -> void:
    # Player and technical interlocks are evaluated independently by the host.
    pass

func doors_clear() -> bool:
    return doorway_occupant().is_empty()

func doorway_occupant() -> Dictionary:
    if _exchange_side==0: return {}
    for door in layout.doors:
        if int(door.side)!=_exchange_side: continue
        for person in people_near(door.marker.global_position,1.3,1.1):
            if occupied_door(person)==door: return {"door":door,"person":person}
    return {}

func occupied_door(person: Node3D) -> Dictionary:
    if _exchange_side==0 or not is_instance_valid(person) or person.has_meta("platform_placement_pending"): return {}
    if person.space=="platform" and person.state!="boarding" and int(person.get_meta("origin_station",-1))!=_active_station: return {}
    var revision:=Vector2i(layout.platform_revision,_exchange_side)
    if revision!=_door_revision:
        _door_revision=revision
        _doors_by_car.clear()
        for door in layout.doors:
            if int(door.side)!=_exchange_side: continue
            if not _doors_by_car.has(door.car): _doors_by_car[door.car]=[]
            _doors_by_car[door.car].append(door)
    var world: Vector3=person.global_position
    var radius: float=float(person.radius)
    if person.space=="train":
        if not is_instance_valid(person.car): return {}
        return _door_at(person.car.to_local(world),radius,_doors_by_car.get(person.car,[]))
    for car in _doors_by_car:
        var occupied: Dictionary=_door_at(car.to_local(world),radius,_doors_by_car[car])
        if not occupied.is_empty(): return occupied
    return {}

func _door_at(point: Vector3,radius: float,doors: Array) -> Dictionary:
    for door in doors:
        var marker: Vector3=door.marker.position
        var portal:=WalkLite.portal_for(door)
        if not portal.is_empty(): marker.x=portal.blocker.position.x
        var offset: Vector3=point-marker
        if absf(offset.x)<.14+radius and absf(offset.z)<.64+radius and absf(offset.y)<.8:
            return door
    return {}

func simulation_agents() -> Array:
    return _simulation

func platform_people(index: int) -> Array:
    return _platform_cohorts.get(index,[])

func _refresh_activity() -> void:
    _simulation.clear()
    _platform_cohorts.clear()
    var viewer: Camera3D=get_viewport().get_camera_3d()
    var camera_z: float=viewer.global_position.z if is_instance_valid(viewer) else _game.camera.global_position.z
    var train_z: float=float(_game.distance)
    for person in agents:
        if person.has_meta("platform_placement_pending"): continue
        var active: bool=person.space=="train" or not person.path.is_empty() or person.state in ["boarding","alighting","returning","sittingDown","aligningSeat","benchStanding"]
        if person.space=="platform":
            var index: int=int(person.get_meta("origin_station",-1))
            if index>=0 and index<_line.stations.size():
                if not _platform_cohorts.has(index): _platform_cohorts[index]=[]
                _platform_cohorts[index].append(person)
                var stop: float=float(_line.stations[index].stop_z)
                active=active or absf(train_z-stop)<340.0 or absf(camera_z-stop)<340.0
        var mode: int=Node.PROCESS_MODE_INHERIT if active else Node.PROCESS_MODE_DISABLED
        if person.process_mode!=mode: person.process_mode=mode
        if active: _simulation.append(person)
    _sync_index(agents)

func prepare_spatial_index(_active: Array) -> void:
    # Platform residents remain in place between their own walking steps.
    # Riders inherit a changing world transform even when they are seated.
    for person in _train_indexed.values():
        if is_instance_valid(person) and not person.is_queued_for_deletion():
            index_person(person)

func _physics_process(delta: float) -> void:
    _activity_clock-=delta
    if _activity_clock<=0.0:
        _activity_clock=0.2
        _refresh_activity()
    super._physics_process(delta)
    if work_available(): _update_terminal_exits()
    if work_available(): _finish_stalled_settling()
    platform_waiting.update(delta)
    for person in _simulation:
        var old: String=str(_spaces.get(person.id,"platform"))
        if old==str(person.space): continue
        _spaces[person.id]=str(person.space)
        if person.space=="train":
            person.set_meta("was_on_train",true)
            person.set_meta("boarded_visit",_active_visit)
        elif person.state in ["leaving","waitingNextTrain"] and bool(person.get_meta("was_on_train",false)):
            record_alighter(person)

func retire_virtual_service() -> void:
    # Only the offscreen, unoccupied consist is reused. Platform cohorts persist.
    boarding.cancel_waiters()
    for door in layout.doors:
        door.enter.clear()
        door.exit.clear()
        door.active=null
    for person in agents.duplicate():
        if person.space!="train": continue
        if not person.slot.is_empty(): layout.release(person.slot)
        agents.erase(person)
        _simulation.erase(person)
        _spaces.erase(person.id)
        person.queue_free()
    boarding.exchange_active=false
    boarding.opened=false
    boarding.preparing=false
    _active_visit=""
    _active_station=-1
    _exchange_side=0
    _finishing=false
    _was_stopped=false
    _next_probe=0

func close_boarding_window(grace: float=-1.0) -> void:
    if _exchange_side==0 or has_exchange_fault(): return
    if not _dispatch_closing:
        _dispatch_closing=true
        boarding.preparing=false
        boarding.stop_boarding()
        if grace<0.0:
            var dispatch: Dictionary=_line.gameplay.rules.dispatch
            grace=minf(float(dispatch.boarding_grace_seconds),float(dispatch.door_closing_lead_seconds))
        _finish_at=clock+grace
        _closure_started=clock
        _closure_deadline=clock+maxf(grace,float(_line.gameplay.rules.dispatch.operation_timeout_seconds))
        _finishing=true
    elif grace==0.0 and _finishing:
        _finish_at=clock
    _finish_exchange_if_due()

func departure_exchange_pending() -> bool:
    return has_exchange_fault() or _finishing or (_terminal_arrival and _exchange_side!=0 and _has_alighters())

func _has_alighters() -> bool:
    for person in _train_indexed.values():
        if is_instance_valid(person) and person.space=="train" and (_terminal_arrival or int(person.get_meta("travel_destination",-1))==_active_station):
            if str(person.get_meta("boarded_visit",""))!=_active_visit or _terminal_arrival: return true
    return false

func _finish_exchange_if_due() -> void:
    if not _finishing: return
    var frame: int=Engine.get_physics_frames()
    if _finish_frame==frame: return
    _finish_frame=frame
    if clock<_finish_at:
        if _has_alighters(): return
        if layout.doors.any(func(d):return d.active!=null) or not doors_clear(): return
    for door in layout.doors:
        var person: Node3D=door.active
        if not is_instance_valid(person): continue
        var across: float=(person.global_position-door.marker.global_position).dot(layout.outward(door))
        if person.state in ["boarding","returning"] and not layout.usable(door) and occupied_door(person).is_empty():
            if across<-.20: boarding.finish_boarding(person,door,_simulation)
            else:
                boarding.remove_from_door(person,door)
                person.car=null
                person.state="waitingNextTrain"
                person.animation.play("Idle")
                boarding.exchange_stats["cancelled"]+=1
            return
        if person.state=="boarding":
            if across>=-.20 and clock>=float(person.get_meta("door_yield_at",0.0)) and work_available():
                person.set_meta("door_yield_at",clock+.45)
                var started:=begin_work()
                boarding.return_to_platform(person,door)
                end_work(started)
            _wait_for_clearance("boarder_clearing_door",door,person)
            return
        if person.state=="returning":
            if occupied_door(person).is_empty() and boarding.has_landed(door,person):
                boarding.remove_from_door(person,door)
                person.car=null
                person.state="waitingNextTrain"
                person.animation.play("Idle")
            else:
                _wait_for_clearance("boarder_returning",door,person)
            return
        if person.state=="alighting":
            if occupied_door(person).is_empty() and boarding.has_landed(door,person):
                boarding.finish_alighting(person,door,_simulation,true)
                return
            if not layout.usable(door) and across>float(person.radius)+.25 and occupied_door(person).is_empty():
                boarding.finish_alighting(person,door,_simulation,false)
                return
            if not _terminal_arrival and across<-.12 and float(person.blocked_for)>.85 and clock>=_finish_at and clock>=float(person.get_meta("door_yield_at",0.0)) and work_available():
                person.set_meta("door_yield_at",clock+.45)
                var inward:=Vector3(float(door.side)*.35,door.marker.position.y,door.marker.position.z)
                var started:=begin_work()
                var clear: bool=flow_position_clear(person,door.car.to_global(inward))
                end_work(started)
                if clear:
                    boarding.remove_from_door(person,door,false)
                    person.set_meta("clearing_door",true)
                    person.follow([inward],"clearingCarDoor")
                    boarding.exchange_stats["cancelled"]+=1
                    return
            if across>=-.30 or not occupied_door(person).is_empty():
                _wait_for_clearance("alighter_clearing_door",door,person)
                return
    if _terminal_arrival and _has_alighters():
        for person in _train_indexed.values():
            if not is_instance_valid(person) or person.space!="train": continue
            _wait_for_clearance("terminal_alighters_pending",layout.door(person.door_id),person)
            break
        return
    var blocked:=doorway_occupant()
    if not blocked.is_empty():
        _clear_idle_occupant(blocked.person,blocked.door)
        _wait_for_clearance("npc_in_doorway",blocked.door,blocked.person)
        return
    # Incomplete alighters still fully inside the car retain their places.
    # No normal close path reparents or teleports somebody across the sill.
    for door in layout.doors:
        if door.exit.is_empty(): continue
        var person: Node3D=door.exit[0]
        if not is_instance_valid(person):
            door.exit.pop_front()
            return
        if person.state=="standingUp":
            _wait_for_clearance("alighter_standing",door,person)
            return
        boarding.remove_from_door(person,door,false)
        boarding.settle(person,door,_simulation)
        boarding.exchange_stats["cancelled"]+=1
        return
    exchange_enabled=false
    boarding.exchange_active=false
    _finishing=false
    boarding.exchange_stats["finish_reason"]="clear"

func _wait_for_clearance(reason: String,door: Dictionary,person: Node3D) -> void:
    boarding.exchange_stats["finish_reason"]=reason
    if clock<_closure_deadline: return
    _closure_fault={"code":"NPC_DOOR_CLEARANCE_TIMEOUT","station":_active_station,"side":_exchange_side,
        "door_id":door.get("id",-1),"reason":reason,
        "elapsed_ms":roundi((clock-_closure_started)*1000.0),
        "crossing":boarding.recovery_status(person,door),
        "doorway_yield_attempts":int(_occupant_relief.get(person.get_instance_id(),0))}
    boarding.exchange_stats["finish_reason"]=_closure_fault.code
    boarding.exchange_active=false
    exchange_enabled=false
    _finishing=false
    if is_instance_valid(_line.gameplay) and is_instance_valid(_line.gameplay.ui):
        _line.gameplay.ui.notice("Дверной проём не освобождён. Освободите проход и повторите команду.")
    push_warning("V106: "+str(_closure_fault))

func _clear_idle_occupant(person: Node3D,door: Dictionary) -> void:
    if clock<float(person.get_meta("door_yield_at",0.0)) or not work_available(): return
    if not person.path.is_empty() and float(person.blocked_for)<.65: return
    if person.state not in ["waiting","waitingNextTrain","riding","leaving","clearingCarDoor"]: return
    var id:=person.get_instance_id()
    var attempt: int=_occupant_relief.get(id,0)
    if attempt>=5: return
    _occupant_relief[id]=attempt+1
    person.set_meta("door_yield_at",clock+.45)
    var started:=begin_work()
    var frame:=person.get_parent() as Node3D
    var on_platform: bool=person.space=="platform"
    var offset: float=[0.0,-.45,.45,-.75,.75][attempt]
    var world: Vector3
    if on_platform:
        world=layout.landing(door,1.85+absf(offset)*.35)+door.car.global_basis.z.normalized()*offset
        world.y=navigation.height
        world=boarding.platform_landing(world)
    else:
        world=door.car.to_global(Vector3(float(door.side)*.35,door.marker.position.y,door.marker.position.z+offset))
    if world.is_finite():
        var target:=frame.to_local(world)
        var usable: bool=not on_platform or person.navigation.platform.has_point(Vector2(target.x,target.z))
        if usable and person.navigation.clear_segment(person.position,target,[],on_platform) and flow_position_clear(person,world):
            person.set_meta("clearing_door",true)
            person.follow([target],"leaving" if on_platform else "clearingCarDoor")
    end_work(started)

func has_exchange_fault() -> bool:
    return not _closure_fault.is_empty()

func exchange_fault() -> Dictionary:
    return _closure_fault.duplicate()

func retry_exchange_clearance() -> void:
    if not has_exchange_fault() or not _was_stopped: return
    _closure_fault.clear()
    _occupant_relief.clear()
    boarding.retry_clearance()
    _dispatch_closing=false
    close_boarding_window(0.0)

func _door_side_requested(side: int) -> void:
    if side==_exchange_side and layout.platform_selected: retry_exchange_clearance()

func exchange_block_reason() -> String:
    if has_exchange_fault(): return str(_closure_fault.code)+"/"+str(_closure_fault.reason)
    if not _finishing and doors_clear(): return ""
    return str(boarding.exchange_stats.get("finish_reason","npc_in_doorway"))

func flow_position_clear(person: Node3D,world: Vector3) -> bool:
    for other in people_near(world,1.1):
        if other==person: continue
        var offset: Vector3=other.global_position-world
        if absf(offset.y)<1.25 and Vector2(offset.x,offset.z).length() < float(person.radius)+float(other.radius)+.04: return false
    return true

func flow_platform_floor(_world: Vector3) -> bool:
    # The common line uses the authored floor/nav description. Hosts with
    # stand-alone physics layers may additionally verify the physical surface.
    return true

func bench_place_available(person: Node3D,place: Dictionary,point: Vector3,approach: Vector3) -> bool:
    for other in platform_people(int(person.get_meta("origin_station",-1))):
        if other==person or not other.has_meta("station_bench"): continue
        var reserved: Dictionary=other.get_meta("station_bench")
        var clearance: float=float(person.radius)+float(other.radius)+.04
        if reserved.place==place or reserved.point.distance_to(point)<clearance or reserved.approach.distance_to(approach)<clearance:
            return false
    return true

func record_alighter(person: Node3D) -> void:
    person.wants_board=false
    person.set_meta("origin_station",_active_station)
    person.set_meta("travel_destination",_active_station)
    person.set_meta("was_on_train",false)
    person.set_meta("alighted_call",_visit_serial)
    person.set_meta("mini_platform_edge",_exchange_edge)
    if _terminal_arrival:
        person.set_meta("terminal_alighter",true)
        if not _terminal_exits.has(_active_station): _terminal_exits[_active_station]=[]
        if not _terminal_exits[_active_station].has(person): _terminal_exits[_active_station].append(person)

func _finish_stalled_settling() -> void:
    if clock<_next_settle_step: return
    _next_settle_step=clock+.25
    for person in _simulation:
        if person.state!="settling" or person.clock<float(person.get_meta("settle_until",INF)): continue
        if not occupied_door(person).is_empty(): continue
        if not person.aisle.has_point(Vector2(person.position.x,person.position.z)): continue
        # The rider has already cleared the doorway and stands on the car floor.
        boarding.remove_from_door(person,{})
        person.state="riding"
        person.animation.play("Idle")
        return

func _station_exit_points(root: Node3D,nav: RefCounted) -> Array[Vector3]:
    var points: Array[Vector3]=[]
    var anchors:=root.get_node_or_null("PassengerAnchors")
    if anchors!=null:
        for marker in anchors.get_children():
            if marker is Marker3D and str(marker.get_meta("portable_role","")) in ["exit","stairs","station_exit"]:
                points.append(nav.free_point(to_local(marker.global_position)))
    var data: Dictionary=root.get_meta("metro_walk_lite_data",{})
    for record in data.get("records",[]):
        var label: String=str(record.get("label","")).to_lower()
        if not ("stairs" in label or "stair" in label or "landing" in label) or not record.has("bounds"): continue
        var bounds: Array=record.bounds
        var origin: Vector3=WalkLite.v(bounds[0])
        var size: Vector3=WalkLite.v(bounds[1])
        var world: Vector3=root.to_global(origin+Vector3(size.x*.5,size.y,size.z*.5))
        if absf(world.y-nav.height)>.35: continue
        var point: Vector3=nav.free_point(to_local(world))
        if absf(world.z-point.z)>2.0: continue
        if not points.any(func(other: Vector3):return other.distance_squared_to(point)<3.0):
            points.append(point)
    if points.is_empty():
        var area: Rect2=nav.platform.grow(-.6)
        for end in [area.position.y,area.end.y]:
            points.append(nav.free_point(Vector3(area.get_center().x,nav.height,end)))
    return points

func _update_terminal_exits() -> void:
    if clock<_next_exit_step or _terminal_exits.is_empty(): return
    _next_exit_step=clock+.25
    for index in _terminal_exits.keys():
        var leaving: Array=_terminal_exits[index]
        for person in leaving.duplicate():
            if not is_instance_valid(person) or person.is_queued_for_deletion():
                leaving.erase(person)
                continue
            if person.state=="stationExit":
                if person.path.is_empty() or clock>float(person.get_meta("exit_walk_until",0.0)):
                    person.path.clear()
                    person.detour.clear()
                    person.state="exitCleared"
                    person.animation.play("Idle")
                    leaving.erase(person)
                continue
            if person.state=="leaving" and not person.path.is_empty(): continue
            if clock<float(person.get_meta("exit_retry_at",0.0)): continue
            if not _platforms.has(index): break
            if not work_available(): return
            var started:=begin_work()
            var targets: Array=_platforms[index].exit_points.duplicate()
            var from: Vector3=person.position
            targets.sort_custom(func(a,b):return from.distance_squared_to(a)<from.distance_squared_to(b))
            for point in targets:
                if not flow_position_clear(person,to_global(point)) or not flow_platform_floor(to_global(point)): continue
                var path: Array[Vector3]=person.navigation.route(from,point,[],Rect2(),true,route_deadline())
                note_work("route_"+person.navigation.route_resolution)
                if person.navigation.route_deferred: break
                if path.is_empty(): continue
                person.set_meta("exit_walk_until",clock+from.distance_to(point)/person.walk_speed+12.0)
                person.follow(path,"stationExit")
                break
            end_work(started)
            if person.navigation.route_deferred:
                person.set_meta("exit_retry_at",clock+.25)
                break
            person.set_meta("exit_retry_at",clock+3.0)
            if person.state!="stationExit" and int(person.get_meta("exit_attempts",0))>=2:
                # The alighter has cleared the doors and remains off the train.
                person.state="exitCleared"
                person.animation.play("Idle")
                leaving.erase(person)
            else:
                person.set_meta("exit_attempts",int(person.get_meta("exit_attempts",0))+1)
            break # One new route per tick for each active terminal.
        if leaving.is_empty(): _terminal_exits.erase(index)

func _deactivate_person(person: Node3D) -> void:
    boarding.remove_from_door(person,layout.door(person.door_id))
    agents.erase(person)
    _simulation.erase(person)
    _spaces.erase(person.id)
    person.hide()
    var body:=person.get_node_or_null("PassengerPhysicalBody") as CollisionObject3D
    if body!=null: body.collision_layer=0
    person.process_mode=Node.PROCESS_MODE_DISABLED
    person.queue_free()

func open_boarding_window() -> void:
    if _was_stopped and _exchange_side!=0 and (not _dispatch_closing or _finishing): return
    _reset_exchange_window()

func _reset_exchange_window() -> void:
    _occupant_relief.clear()
    _dispatch_closing=false
    boarding.preparing=false
    _exchange_side=0
    _active_visit=""
    _next_probe=0
    _terminal_arrival=false
    _finishing=false
    _finish_at=INF
    _next_assignment=0
