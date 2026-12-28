extends RefCounted
## Passenger role lifecycle + physical presentation. All inspection stages/timers
## and departure permission continue to belong exclusively to TZ67.
const Officer = preload("res://scripts/passengers/station_duty_officer.gd")
const Routes = preload("res://scripts/passengers/station_duty_routes.gd")
const Geometry = preload("res://modules/gameplay/world_geometry.gd")
var manager: Node3D
var core: Node
var terminals: Dictionary = {}
var saved: Dictionary = {}
var _command: Dictionary = {}
var _active_station: String = ""
var _token: String = ""
var _done: String = ""
var _near: bool = false
var _nodes: Array = []
var _pause: float = 0.0
var _replan: float = 0.0
var _departing: bool = false
var _train_geometry_started: bool = false
var _train_geometry_ready: bool = false
var _warning_route_car: int = -1
var _warning_arrival: float = 0.0
var _route_retry_at:=0

func configure(owner_manager: Node3D) -> void:
    manager = owner_manager

func bind_session(session: Node) -> void:
    if is_instance_valid(core) and core.event.is_connected(_on_event): core.event.disconnect(_on_event)
    core = session
    core.set_meta("station_duty_service", self)
    if not core.event.is_connected(_on_event): core.event.connect(_on_event)

func add_platform(station: Dictionary, root: Node3D, navigation: RefCounted) -> void:
    var id: String = str(station.get("module_id", ""))
    if id not in ["uruchye", "malinovka"] or terminals.has(id): return
    var mirror: Vector3 = _mirror_wait(root, navigation, id)
    var wait: Vector3 = _waiting_position(root,navigation,mirror)
    if not wait.is_finite():
        push_error("TZ68: no safe mirror waiting point for "+id)
        return
    var actor = Officer.new()
    manager.add_child(actor)
    actor.initialize_duty(id)
    if not is_instance_valid(actor.visual):
        actor.queue_free()
        return
    actor.navigation = navigation
    actor.state = "stationDutyOfficer"
    actor.global_position = wait
    var routes = Routes.new()
    terminals[id] = {"index":int(station.index),"root":root,"nav":navigation,"actor":actor,
        "waiting":wait,"mirror":mirror,"routes":routes,"geometry_ready":false,"returning":false,"return_path":[],"return_replan":0.0}
    if saved.has(id):
        actor.restore_pose(saved[id].pose)
        terminals[id].returning = bool(saved[id].get("returning",false))
        if id == _active_station:
            _nodes = saved[id].get("nodes", []).duplicate(true)
            _pause = float(saved[id].get("pause",0))
        saved.erase(id)
    # Use the established walking collider builder. No render geometry changes.
    _prepare_geometry(id, root)

func _prepare_geometry(id: String, root: Node3D) -> void:
    var geometry = Geometry.new()
    await geometry.prepare(root, false, true)
    if not terminals.has(id) or not is_instance_valid(root): return
    terminals[id].geometry_ready = true
    # One budgeted preparation for the existing consist, shared by both officers.
    if not _train_geometry_started and not manager.layout.cars.is_empty():
        _train_geometry_started = true
        var train: Node3D = manager.layout.cars[0].get_parent()
        await Geometry.new().prepare(train, true, false)
        _train_geometry_ready = is_instance_valid(train) and train.has_meta("metro_walk_collision")

func _mirror_wait(root: Node3D, nav: RefCounted, id: String) -> Vector3:
    var mirrors: Array[Node3D] = []
    for node in root.find_children("*", "Node3D", true, false):
        var label: String = str(node.name).to_lower()
        if label.contains("mirror") and not label.contains("camera") and not label.contains("reflection"):
            if nav.platform_area.grow(.5).has_point(Vector2(node.global_position.x,node.global_position.z)):
                mirrors.append(node)
    # Uruchye arrivals face increasing Z, Malinovka decreasing Z.
    # Root transforms and the actual mirror nodes determine the waiting pose.
    mirrors.sort_custom(func(a,b):return root.to_local(a.global_position).z > root.to_local(b.global_position).z if id=="uruchye" else root.to_local(a.global_position).z < root.to_local(b.global_position).z)
    var point: Vector3
    if mirrors.is_empty():
        # Some historical terminal assets have no mirror node. Keep the officer
        # present at the surveyed platform head; do not invent a mirror asset.
        var connection: Node3D = root.get_node_or_null("Connections/Entry" if id=="uruchye" else "Connections/Exit") as Node3D
        if connection == null: return Vector3(INF,INF,INF)
        point = nav.free_point(connection.global_position)
        push_warning("TZ68: "+id+" has no mirror node; using its platform-head connection")
    else: point = mirrors[0].global_position
    point.y = nav.height
    var inward: Vector3 = Vector3(nav.platform.get_center().x-point.x,0,nav.platform.get_center().y-point.z).normalized()
    return nav.free_point(point+inward*.9)

func _waiting_position(root: Node3D,nav: RefCounted,mirror: Vector3) -> Vector3:
    var explicit:=root.find_child("StationDutyWaiting",true,false) as Node3D
    var centre: Vector2=nav.platform.get_center()
    var candidates: Array[Vector3]=[]
    if explicit!=null: candidates.append(nav.free_point(explicit.global_position))
    if mirror.is_finite():
        var inward: float=signf(centre.x-mirror.x)
        var along: float=signf(centre.y-mirror.z)
        if along==0.0: along=1.0
        for offset in [Vector3(inward*.5,0,along*1.9),Vector3(inward*.7,0,along*2.6),Vector3(0,0,-along*1.7),Vector3(inward*1.2,0,along*.8),Vector3(inward*2.0,0,along*1.5)]:
            candidates.append(mirror+offset)
        candidates.append(mirror)
    for point in candidates:
        if not nav.platform.grow(-.32).has_point(Vector2(point.x,point.z)) or not nav.clear_segment(point,point): continue
        if manager.has_method("flow_platform_floor") and not manager.flow_platform_floor(point): continue
        var occupied: bool=false
        for person in manager.agents:
            var delta: Vector3=person.global_position-point
            if absf(delta.y)<1.4 and Vector2(delta.x,delta.z).length()<.83:
                occupied=true
                break
        if not occupied: return point
    return Vector3(INF,INF,INF)

func actors() -> Array:
    var result: Array = []
    for entry in terminals.values():
        if is_instance_valid(entry.actor): result.append(entry.actor)
    return result

func can_unload(index: int) -> bool:
    for id in terminals:
        var entry: Dictionary = terminals[id]
        if int(entry.index) != index: continue
        if id == _active_station and (not _command.is_empty() and str(_command.get("stage","waiting")) != "waiting"): return false
        if bool(entry.returning) or observed(entry.actor): return false
    return true

func remove_platform(index: int) -> void:
    for id in terminals.keys():
        var entry: Dictionary = terminals[id]
        if int(entry.index) != index: continue
        saved[id] = {"pose":entry.actor.saved_pose(),"nodes":_nodes.duplicate(true) if id==_active_station else [],"pause":_pause,"returning":entry.returning}
        entry.actor.queue_free()
        terminals.erase(id)

func observed(actor: Node3D) -> bool:
    var camera: Camera3D = manager.get_viewport().get_camera_3d()
    if camera == null: return true
    # Conservative: never unload an officer potentially visible in the current view.
    if camera.global_position.distance_to(actor.global_position)<12: return true
    for p in [actor.global_position,actor.global_position+Vector3.UP*1.65]:
        if camera.is_position_in_frustum(p): return true
    return false

func present(data: Dictionary) -> bool:
    if not is_instance_valid(core): return false
    var station: String = str(core.route.trip.get("station", ""))
    if not terminals.has(station): return false
    var entry: Dictionary = terminals[station]
    # Physical completion is retained for every view; visual=false never hides the actor.
    _active_station = station
    var stage: String = str(data.get("stage", "waiting"))
    var token: String = str(data.get("token", ""))
    if stage != "waiting" and (token != _token or not entry.routes.valid):
        if not entry.routes.configure(manager.layout,entry.nav,int(core.route.trip.direction)):
            _command.clear()
            entry.actor.velocity_mps = 0
            return false
    if token != _token:
        _token = token
        _done = ""
        _near = false
        _nodes.clear()
        _pause = 0
        _replan = 0
        _route_retry_at=0
        _warning_route_car = -1
        _warning_arrival = 0
    _command = data.duplicate(true)
    return true

func doorway_occupied() -> bool:
    for actor in actors():
        for door in manager.layout.doors:
            if not is_instance_valid(door.car): continue
            var point: Vector3 = door.car.to_local(actor.global_position)
            if absf(point.y-door.marker.position.y) < .6 and absf(point.z-door.marker.position.z) < .65 and absf(point.x-door.marker.position.x) < .55:
                return true
    return false

func guard_doors(controller: Node) -> void:
    if absf(manager.speed) > .05: return
    for actor in actors():
        for door in manager.layout.doors:
            var point: Vector3 = door.car.to_local(actor.global_position)
            if absf(point.y-door.marker.position.y)<.6 and absf(point.z-door.marker.position.z)<.65 and absf(point.x-door.marker.position.x)<.55:
                controller.side_targets[int(door.side)] = true
                controller.target_open = true

func evidence() -> Dictionary:
    var valid: bool = terminals.has(_active_station) and is_instance_valid(core)
    return {"inspector_at_player":valid and _near,"inspector_stage_done":_done if valid else "",
        "inspector_observed":true} # Physical presentation always supplies real completion, even from the cab.

func update(delta: float) -> void:
    var dt: float = minf(delta,.08)
    var camera: Camera3D=manager.get_viewport().get_camera_3d()
    for id in terminals:
        var entry: Dictionary = terminals[id]
        var actor = entry.actor
        if not is_instance_valid(actor): continue
        if (id != _active_station or _command.is_empty()) and camera != null and camera.global_position.distance_to(actor.global_position)>180 and not bool(entry.returning): continue
        if id != _active_station or _command.is_empty() or str(_command.get("stage","waiting")) == "waiting":
            _wait_or_return(entry,dt)
            continue
        if not bool(entry.geometry_ready) or not _train_geometry_ready:
            actor.set_duty_state("WATCH_TRAIN")
            actor.animate(dt)
            continue
        var stage: String = str(_command.stage)
        var looking: Vector3 = Vector3.ZERO
        var look: bool = false
        if stage in ["warning", "eviction"]:
            actor.velocity_mps = 0
            actor.set_duty_state("WARN_PLAYER")
            var player: Node3D = _player()
            if is_instance_valid(player): looking = player.global_position+Vector3.UP*1.4; look = true
        elif stage == "complete":
            actor.velocity_mps = 0
            actor.set_duty_state("HOLD_SIGNAL")
        elif _done != _token:
            if stage == "approach_player":
                _approach_player(entry,dt)
            else:
                var now:=Time.get_ticks_msec()
                if _nodes.is_empty() and now>=_route_retry_at:
                    var started: int=manager.begin_work()
                    entry.routes.people = _people(actor)
                    _nodes = entry.routes.resume_nodes(stage,int(_command.get("car",0)),actor.global_position)
                    manager.end_work(started)
                    if _nodes.is_empty(): _route_retry_at=now+350
                if not _nodes.is_empty() and _advance(entry,dt): _done = _token
        else:
            actor.velocity_mps = 0
        if not _nodes.is_empty():
            looking = _nodes[0].get("gaze",Vector3.ZERO)
            look = looking != Vector3.ZERO
        actor.animate(dt,looking,look)

func _advance(entry: Dictionary, dt: float) -> bool:
    if _nodes.is_empty(): return false
    var actor = entry.actor
    var node: Dictionary = _nodes[0]
    actor.set_duty_state(str(node.state))
    var door: Dictionary = entry.routes.doorway(int(node.get("door_car",_command.get("car",0))))
    if bool(node.get("crossing",false)):
        if door.is_empty() or not manager.layout.usable(door) or absf(manager.speed)>.05:
            actor.velocity_mps = 0
            return false
        if door.active != null or not door.exit.is_empty() or not door.enter.is_empty():
            actor.velocity_mps = 0
            return false
    var position: Vector3 = node.position
    var distance: float = actor.global_position.distance_to(position)
    if distance > .025:
        var reached: bool = actor.move_towards(position,dt,_people(actor))
        if not reached:
            _replan -= dt
            if actor.blocked and _replan <= 0 and not bool(node.get("crossing",false)) and manager.work_available():
                _replan = .7
                var started: int=manager.begin_work()
                _detour(entry,position)
                manager.end_work(started)
            return false
    else: actor.velocity_mps = move_toward(actor.velocity_mps,0,dt*2.8)
    # Inspection glances, door orientation, and signal lifting are real poses.
    var gaze: Vector3 = node.get("gaze",Vector3.ZERO)
    if gaze != Vector3.ZERO and str(node.state) in ["TURN","RAISE_SIGNAL"]:
        var offset: Vector3 = gaze-actor.global_position
        var target: float = atan2(offset.x,offset.z)
        actor.global_rotation.y = rotate_toward(actor.global_rotation.y,target,dt*1.4)
        if absf(angle_difference(actor.global_rotation.y,target)) > .10:
            actor.set_duty_state("TURN")
            actor._turn_phase += dt*4
            return false
    _pause += dt
    if _pause < float(node.get("pause",0)): return false
    _pause = 0
    _nodes.pop_front()
    return _nodes.is_empty()

func _detour(entry: Dictionary, goal: Vector3) -> void:
    var actor = entry.actor
    var nav: RefCounted = entry.nav
    var path: Array = []
    var platform: bool = nav.platform.has_point(Vector2(actor.global_position.x,actor.global_position.z)) and nav.platform.has_point(Vector2(goal.x,goal.z))
    if platform:
        entry.routes.people = _people(actor)
        path = entry.routes.platform_route(actor.global_position,goal)
        if path.size() < 2: return
        path = path.slice(0,path.size()-1)
    else:
        path = entry.routes.interior_detour(actor.global_position,goal,actor,_people(actor))
    if path.is_empty(): return
    var replacement: Array = []
    for p in path: replacement.append({"position":p,"state":"WALK","crossing":false,"pause":0,"gaze":Vector3.ZERO})
    replacement.append_array(_nodes)
    _nodes = replacement

func _people(actor: Node3D) -> Array:
    var result: Array=manager.people_near(actor.global_position,6.0)
    for other in actors():
        if other != actor: result.append(other)
    return result

func _player() -> Node3D:
    # The existing host player is explicitly attached; never substitute a camera.
    var attached: Node3D = core.get_meta("station_duty_player",null) as Node3D if is_instance_valid(core) else null
    if is_instance_valid(attached): return attached
    return manager.get_tree().get_first_node_in_group("metro_player") as Node3D

func _approach_player(entry: Dictionary, dt: float) -> void:
    var actor = entry.actor
    var player: Node3D = _player()
    if player == null: return
    var target_car: int = entry.routes.car_at(player.global_position)
    if target_car < 0: return
    # Approach through real exit/platform/entry chains if the player is in another car.
    if _nodes.is_empty() and _warning_route_car != target_car:
        var current: int = entry.routes.car_at(actor.global_position)
        var start: Vector3 = actor.global_position
        if current >= 0 and current != target_car:
            _nodes.append_array(entry.routes.nodes("exit",current,start))
            if _nodes.is_empty(): return
            start = _nodes[-1].position
        if current != target_car:
            var enter: Array = entry.routes.nodes("enter",target_car,start)
            if enter.is_empty(): _nodes.clear();return
            _nodes.append_array(enter)
        _nodes.append_array(entry.routes.player_path(_nodes[-1].position if not _nodes.is_empty() else start,player.global_position,target_car))
        _warning_route_car = target_car
    if not _nodes.is_empty():
        # Crossings during warning route use the matching target door index.
        var original: int = int(_command.get("car",0))
        var node_position: Vector3 = _nodes[0].position
        var nearest: int = target_car
        var distance: float = INF
        for i in entry.routes.selected_doors.size():
            var d: Dictionary = entry.routes.selected_doors[i]
            var candidate: float = d.marker.global_position.distance_squared_to(node_position)
            if candidate < distance: distance = candidate; nearest = i
        _command.car = nearest
        var completed: bool = _advance(entry,dt)
        _command.car = original
        if not completed: return
    var delta: Vector3 = player.global_position-actor.global_position
    if Vector2(delta.x,delta.z).length() > 1.15:
        _warning_route_car = -1
        return
    _warning_arrival += dt
    actor.set_duty_state("WARN_PLAYER")
    actor.velocity_mps = 0
    var heading: float = atan2(delta.x,delta.z)
    actor.global_rotation.y = rotate_toward(actor.global_rotation.y,heading,dt*1.4)
    _near = _warning_arrival >= .25 and absf(angle_difference(actor.global_rotation.y,heading)) < .2
    if _near: _done = _token

func _wait_or_return(entry: Dictionary, dt: float) -> void:
    var actor = entry.actor
    if bool(entry.returning):
        actor.set_duty_state("LOWER_SIGNAL" if actor.signal_blend > .01 else "RETURN_TO_WAITING")
        if actor.signal_blend <= .01:
            entry.return_replan = float(entry.return_replan)-dt
            if float(entry.return_replan)<=0 and (entry.return_path.is_empty() or actor.blocked) and manager.work_available():
                var started: int=manager.begin_work()
                entry.routes.people = _people(actor)
                entry.return_path = entry.routes.platform_route(actor.global_position,entry.waiting)
                entry.return_replan = .7
                manager.end_work(started)
            if not entry.return_path.is_empty():
                if actor.move_towards(entry.return_path[0],dt,_people(actor)): entry.return_path.pop_front()
            if actor.global_position.distance_to(entry.waiting)<.04 and entry.return_path.is_empty():
                entry.returning = false
                actor.set_duty_state("IDLE")
        actor.animate(dt)
        return
    var train: Node3D=manager.layout.cars.front() if not manager.layout.cars.is_empty() else null
    var door_controller: Node=manager.layout.controller
    var watching: bool=is_instance_valid(train) and train.is_visible_in_tree() and absf(train.global_position.z-actor.global_position.z)<115.0
    var phase: String="waiting"
    if watching:
        phase="approach" if absf(manager.speed)>.05 else "stopped"
        if is_instance_valid(door_controller) and door_controller.target_open: phase="passengers"
        elif is_instance_valid(door_controller) and door_controller.openness>.05: phase="dispatch"
    var focus: Vector3=train.global_position+Vector3.UP*1.55 if watching else entry.waiting
    actor.observe_platform(entry.waiting,focus,_people(actor),dt,watching,phase,entry.mirror)

func _on_event(kind: String, data: Dictionary) -> void:
    if kind == "terminal_arrived":
        var station: String = str(data.get("station",""))
        if terminals.has(station): terminals[station].actor.set_duty_state("WATCH_TRAIN")
    elif kind == "depot_departing":
        _departing = true
    elif kind == "tail_cleared":
        if _departing and str(data.get("station","")) == _active_station: _return_after_departure()
    elif kind == "session_ended":
        _return_after_departure()

func _return_after_departure() -> void:
    if terminals.has(_active_station):
        terminals[_active_station].returning = true
        terminals[_active_station].return_path = []
    _command.clear()
    _nodes.clear()
    _token = ""
    _done = ""
    _near = false
    _departing = false
