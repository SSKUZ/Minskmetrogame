extends "res://scripts/passengers/station_duty_routes.gd"
## Short platform-only waypoints for the existing TZ67 inspection stages.
## Original officer, animation, swept collision checks and stage tokens remain.
var actor: Node3D
var game: Node3D
var home:=Vector3.INF
var turn_point:=Vector3.INF
var cab_gaze:=Vector3.ZERO
var _head_pose:=Transform3D.IDENTITY
var _head: Node3D

func configure(existing_layout: RefCounted,platform_navigation: RefCounted,direction: int) -> bool:
    var leading: Node3D=game.cab_presenter.leading_car()
    if not is_instance_valid(leading): return false
    if valid and _head==leading and nav==platform_navigation and _head_pose.is_equal_approx(leading.global_transform): return true
    if not super.configure(existing_layout,platform_navigation,direction): return false
    valid=false
    var index: int=ordered_cars.find(leading)
    if index<0: return false
    ordered_cars.push_front(ordered_cars.pop_at(index))
    selected_doors.push_front(selected_doors.pop_at(index))
    var centre:=Vector3.ZERO
    for car in ordered_cars: centre+=car.global_position
    centre/=float(ordered_cars.size())
    var forward: Vector3=(leading.global_position-centre).normalized()
    forward.y=0
    forward=forward.normalized()
    var choices: Array=layout.doors.filter(func(d):return d.car==leading and layout.usable(d,false))
    choices.sort_custom(func(a,b):return a.marker.global_position.dot(forward)>b.marker.global_position.dot(forward))
    if choices.is_empty(): return false
    var door: Dictionary=choices[0]
    selected_doors[0]=door
    var look: Vector3=game.cab_presenter.leading_position()
    if not look.is_finite(): look=door.marker.global_position+forward*2.5
    cab_gaze=Vector3(look.x,nav.height+1.5,look.z)
    # A few metres at a relaxed outward pace, then a slightly brisker return.
    # Choose only a real open strip of this platform, never a car bounding box.
    for length in [4.9,4.2,3.5]:
        for offset in [1.65,2.0,2.35]:
            var start: Vector3=nav.free_point(layout.landing(door,float(offset))+forward*1.25)
            var finish: Vector3=start-forward*float(length)
            if not nav.platform.has_point(Vector2(finish.x,finish.z)): continue
            if not nav.clear_segment(start,finish): continue
            if not _static_corridor_clear(start,finish): continue
            home=start
            turn_point=finish
            _head=leading
            _head_pose=leading.global_transform
            valid=true
            return true
    home=Vector3.INF
    turn_point=Vector3.INF
    return false

func nodes(stage: String,_car_index: int,from: Vector3) -> Array:
    if not valid: return []
    var result: Array=[]
    match stage:
        "enter","exit":
            var goal: Vector3=turn_point if stage=="enter" else home
            for point in platform_route(from,goal):
                result.append(_point(point,"WALK",false))
        "inspect":
            var door: Dictionary=selected_doors[0]
            var gaze: Vector3=from-layout.outward(door)*2.0+Vector3.UP*1.35
            result.append(_point(from,"INSPECT_CAR",false,.25,gaze))
        "signal":
            result.append(_point(home,"RAISE_SIGNAL",false,1.0,cab_gaze))
    return result

func resume_nodes(stage: String,car_index: int,from: Vector3) -> Array:
    # Never use the original enter/inspect/exit chains through the saloons.
    return nodes(stage,car_index,from)

func _static_corridor_clear(start: Vector3,finish: Vector3) -> bool:
    if not actor.is_inside_tree() or actor.get_world_3d()==null: return false
    # Temporary people must not invalidate the static patrol definition.
    # Exclusions apply only to this planning probe; walking keeps all bodies.
    var excluded: Array[RID]=actor.collision_exclusions.duplicate()
    var player:=game.line.host.player as CollisionObject3D
    if is_instance_valid(player): excluded.append(player.get_rid())
    var probe:=PhysicsShapeQueryParameters3D.new()
    probe.shape=actor._body_shape
    probe.collide_with_areas=false
    probe.collision_mask=(1<<16)|(1<<17)
    probe.exclude=excluded
    probe.margin=.015
    probe.transform=Transform3D(Basis.IDENTITY,start+Vector3(0,.86,0))
    probe.motion=finish-start
    var space: PhysicsDirectSpaceState3D=actor.get_world_3d().direct_space_state
    var fractions: PackedFloat32Array=space.cast_motion(probe)
    if fractions.is_empty() or fractions[0]<.999: return false
    probe.transform.origin=finish+Vector3(0,.86,0)
    probe.motion=Vector3.ZERO
    return space.intersect_shape(probe,1).is_empty()

func platform_route(start: Vector3,finish: Vector3) -> Array:
    if nav==null: return []
    var obstacles: Array=[]
    for other in people:
        if not is_instance_valid(other) or absf(other.global_position.y-start.y)>1.4: continue
        obstacles.append({"position":other.global_position,
            "clearance":float(actor.radius)+float(other.radius)+.10})
    var player: Node3D=game.line.host.player
    if is_instance_valid(player) and player.active and absf(player.global_position.y-start.y)<1.4:
        obstacles.append({"position":player.global_position,
            "clearance":float(actor.radius)+float(player.rules.radius)+.10})
    return nav.route(start,finish,obstacles)
