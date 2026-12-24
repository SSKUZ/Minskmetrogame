extends "res://scripts/passengers/station_duty_service.gd"
## Reuse the prepared native floor and already verified V106 walking surfaces.
## Never run a second collision/geometry builder over a converted station.
const Patrol = preload("res://platforms/android_first_station/route_duty_patrol.gd")
func _prepare_geometry(id: String,root: Node3D) -> void:
    if not terminals.has(id): return
    var data: Dictionary=root.get_meta("metro_walk_lite_data",{})
    terminals[id].geometry_ready=preload("res://modules/gameplay/walk_lite.gd").verify_floor(data)

func add_platform(station: Dictionary,root: Node3D,navigation: RefCounted) -> void:
    super.add_platform(station,root,navigation)
    var id: String=str(station.module_id)
    if not terminals.has(id) or terminals[id].routes is Patrol: return
    var route=Patrol.new()
    route.actor=terminals[id].actor
    route.game=manager._game
    terminals[id].routes=route
    terminals[id]["patrol_approach"]=[]
    terminals[id]["patrol_replan"]=0.0
    terminals[id]["patrol_ready"]=false

func check_ready() -> bool:
    if not is_instance_valid(core): return false
    var id: String=str(core.route.trip.get("station",""))
    if not terminals.has(id): return false
    var entry: Dictionary=terminals[id]
    if not entry.routes.configure(manager.layout,entry.nav,int(core.route.trip.direction)): return false
    if not bool(entry.get("patrol_ready",false)): return false
    return entry.actor.global_position.distance_to(entry.routes.home)<.04 and entry.actor.velocity_mps<.04

func present(data: Dictionary) -> bool:
    if not super.present(data): return false
    var entry: Dictionary=terminals[_active_station]
    var stage: String=str(data.get("stage","waiting"))
    entry.actor.walk_speed=.85 if stage=="enter" else (1.25 if stage=="exit" else 1.05)
    return true

func _wait_or_return(entry: Dictionary,dt: float) -> void:
    var waiting: bool=is_instance_valid(core) and core.inspection.stage=="waiting" and str(core.route.trip.get("station",""))==str(entry.actor.station_id) and absf(manager.speed)<.05
    if not waiting:
        super._wait_or_return(entry,dt)
        if bool(entry.returning) and (entry.actor.blocked or (entry.return_path.is_empty() and entry.actor.global_position.distance_to(entry.waiting)>.04)):
            _yield_passenger(entry,entry.waiting)
        return
    var actor=entry.actor
    entry.patrol_ready=false
    if not bool(entry.geometry_ready) or not _train_geometry_ready or not entry.routes.configure(manager.layout,entry.nav,int(core.route.trip.direction)):
        actor.velocity_mps=0
        actor.set_duty_state("WATCH_TRAIN")
        actor.animate(dt)
        return
    # Position beside the actual leading cab while NPCs are still alighting.
    # This approach is not part of the timed check and never enters a wagon.
    actor.walk_speed=1.05
    if actor.global_position.distance_to(entry.routes.home)>.025:
        entry.patrol_replan=float(entry.patrol_replan)-dt
        if (entry.patrol_approach.is_empty() or actor.blocked) and float(entry.patrol_replan)<=0:
            entry.routes.people=_people(actor)
            entry.patrol_approach=entry.routes.platform_route(actor.global_position,entry.routes.home)
            entry.patrol_replan=.7
            if entry.patrol_approach.is_empty(): _yield_passenger(entry,entry.routes.home)
        actor.set_duty_state("WALK")
        if not entry.patrol_approach.is_empty():
            if actor.move_towards(entry.patrol_approach[0],dt,_people(actor)): entry.patrol_approach.pop_front()
        else:
            actor.velocity_mps=move_toward(actor.velocity_mps,0,dt*2.8)
    else:
        entry.patrol_approach.clear()
        actor.velocity_mps=move_toward(actor.velocity_mps,0,dt*2.8)
        var along: Vector3=entry.routes.turn_point-entry.routes.home
        var heading: float=atan2(along.x,along.z)
        actor.global_rotation.y=rotate_toward(actor.global_rotation.y,heading,dt*1.6)
        var turned: bool=absf(angle_difference(actor.global_rotation.y,heading))<.10
        actor.set_duty_state("WATCH_TRAIN" if turned else "TURN")
        if not turned: actor._turn_phase+=dt*4.5
        entry.patrol_ready=turned and actor.velocity_mps<.04
    actor.animate(dt,entry.routes.cab_gaze,true)

func _detour(entry: Dictionary,goal: Vector3) -> void:
    var count: int=_nodes.size()
    super._detour(entry,goal)
    # A real detour takes priority. An occupied endpoint has no visibility-
    # graph route: ask its passenger to yield instead of retrying it forever.
    if _nodes.size()<=count: _yield_passenger(entry,goal)

func update(delta: float) -> void:
    super.update(delta)
    if not terminals.has(_active_station) or _command.is_empty(): return
    var entry: Dictionary=terminals[_active_station]
    var stage: String=str(_command.get("stage","waiting"))
    if stage=="complete":
        _yield_passenger(entry,entry.actor.global_position)
    elif _done!=_token and _nodes.is_empty() and entry.routes.valid and stage in ["enter","exit"]:
        var goal: Vector3=entry.routes.turn_point if stage=="enter" else entry.routes.home
        _yield_passenger(entry,goal)

func _yield_passenger(entry: Dictionary,goal: Vector3) -> void:
    var actor: Node3D=entry.actor
    if str(actor.station_id)!="malinovka": return
    var now: float=float(manager.clock)
    if now<float(entry.get("patrol_yield_after",0.0)): return
    entry["patrol_yield_after"]=now+.7
    var start:=Vector2(actor.global_position.x,actor.global_position.z)
    var finish:=Vector2(goal.x,goal.z)
    var chosen: Node3D
    var best:=INF
    for person in manager.agents:
        if not is_instance_valid(person) or person.space!="platform": continue
        if person.state not in ["waiting","waitingNextTrain","queueing","queued","leaving"]: continue
        if manager._yielding.has(person.get_instance_id()): continue
        if absf(person.global_position.y-actor.global_position.y)>1.4: continue
        var position:=Vector2(person.global_position.x,person.global_position.z)
        var clearance: float=float(actor.radius)+float(person.radius)+.10
        if entry.nav.distance_to_segment(position,start,finish)>=clearance: continue
        var distance: float=position.distance_squared_to(start)
        if distance<best: best=distance;chosen=person
    if is_instance_valid(chosen):
        # Reuse the same bounded, collision-checked step as player/NPC contact.
        # Its original navigation path and behaviour remain intact.
        manager.bump(chosen,actor)
