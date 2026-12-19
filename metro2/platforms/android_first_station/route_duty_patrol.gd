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
            if not actor.can_cross(start,finish,[]): continue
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
