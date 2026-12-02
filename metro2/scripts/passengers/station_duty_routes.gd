extends RefCounted
## Geometry binding for the existing InspectionPresenter, not an inspection controller.
var layout: RefCounted
var nav: RefCounted
var people: Array = []
var ordered_cars: Array = []
var selected_doors: Array[Dictionary] = []
var valid: bool = false

func configure(existing_layout: RefCounted, platform_navigation: RefCounted, direction: int) -> bool:
    valid = false
    layout = existing_layout
    nav = platform_navigation
    ordered_cars = layout.cars.duplicate()
    if ordered_cars.size() != 4: return false
    # The physical front is derived from each car's transformed longitudinal axis.
    var axis: Vector3 = ordered_cars[0].global_basis.z.normalized()*float(direction)
    ordered_cars.sort_custom(func(a, b): return a.global_position.dot(axis) > b.global_position.dot(axis))
    selected_doors.clear()
    for car in ordered_cars:
        var choices: Array = layout.doors.filter(func(d): return d.car == car and layout.usable(d, false))
        if choices.is_empty(): return false
        choices.sort_custom(func(a,b): return a.marker.global_position.dot(axis) > b.marker.global_position.dot(axis))
        selected_doors.append(choices[0])
    valid = true
    return true

func interior_detour(start: Vector3, finish: Vector3, actor: Node3D, crowd: Array) -> Array:
    var index: int = car_at(start)
    if index < 0 or car_at(finish) != index: return []
    var car: Node3D = ordered_cars[index]
    var local: Vector3 = car.to_local(start)
    var goal: Vector3 = car.to_local(finish)
    var bounds: Rect2 = layout.aisle_bounds(car)
    var direction: float = signf(goal.z-local.z)
    for side in [-1.0,1.0]:
        var x: float = side*(bounds.size.x*.5-.035)
        var z: float = clampf(local.z+direction*.9,bounds.position.y+.1,bounds.end.y-.1)
        var a: Vector3 = car.to_global(Vector3(x,local.y,local.z))
        var b: Vector3 = car.to_global(Vector3(x,local.y,z))
        var c: Vector3 = car.to_global(Vector3(0,local.y,z))
        if actor.can_cross(start,a,crowd) and actor.can_cross(a,b,crowd) and actor.can_cross(b,c,crowd): return [a,b,c]
    return [] # Wait rather than crossing seats, poles or people.

func platform_route(start: Vector3, finish: Vector3) -> Array:
    if nav == null: return []
    var obstacles: Array = []
    for other in people:
        if not is_instance_valid(other): continue
        obstacles.append({"position":other.global_position,"clearance":.55})
    return nav.route(start, finish, obstacles)

func doorway(car_index: int) -> Dictionary:
    if not valid or car_index < 0 or car_index >= selected_doors.size(): return {}
    return selected_doors[car_index]

func nodes(stage: String, car_index: int, from: Vector3) -> Array:
    var door: Dictionary = doorway(car_index)
    if door.is_empty(): return []
    var car: Node3D = door.car
    var seam: Vector3 = door.marker.position
    var landing: Vector3 = layout.landing(door, .85)
    var inside: Vector3 = car.to_global(Vector3(0, seam.y, seam.z))
    var entry: Vector3 = door.marker.global_position
    var result: Array = []
    match stage:
        "enter":
            var approach: Array = platform_route(from, landing)
            if approach.is_empty(): return []
            for point in approach: result.append(_point(point, "APPROACH_DOOR", false, .0))
            result.append(_point(landing, "TURN", false, .28, inside))
            # Two short threshold steps retain the real floor height difference.
            result.append(_point(entry.lerp(landing,.38), "ENTER_TRAIN", true))
            result.append(_point(entry, "ENTER_TRAIN", true))
            result.append(_point(entry.lerp(inside,.55), "ENTER_TRAIN", true))
            result.append(_point(inside, "ENTER_TRAIN", true))
        "inspect":
            var bounds: Rect2 = layout.aisle_bounds(car)
            var ends: Array[float] = [bounds.position.y+.45, bounds.end.y-.45]
            if absf(seam.z-ends[0]) > absf(seam.z-ends[1]): ends.reverse()
            for end in ends:
                for z in [lerpf(seam.z,end,.45), end]:
                    var point: Vector3 = car.to_global(Vector3(0,seam.y,z))
                    result.append(_point(point,"INSPECT_CAR",false,.65,car.to_global(Vector3(.9,seam.y+1.25,z))))
                    result.append(_point(point,"INSPECT_CAR",false,.65,car.to_global(Vector3(-.9,seam.y+1.25,z))))
            result.append(_point(inside,"INSPECT_CAR",false,.35,entry+Vector3.UP))
        "exit":
            result.append(_point(inside,"EXIT_TRAIN",true))
            result.append(_point(inside.lerp(entry,.6),"EXIT_TRAIN",true))
            result.append(_point(entry,"EXIT_TRAIN",true))
            result.append(_point(entry.lerp(landing,.45),"EXIT_TRAIN",true))
            result.append(_point(landing,"EXIT_TRAIN",true))
        "transfer":
            var next: Dictionary = doorway(car_index+1)
            if next.is_empty(): return []
            var path: Array = platform_route(from,layout.landing(next,.85))
            for point in path: result.append(_point(point,"WALK_TO_NEXT_CAR"))
        "signal":
            var bounds: Rect2 = layout.aisle_bounds(car)
            var front: Vector3 = ordered_cars[0].global_position
            var a: Vector3 = car.to_global(Vector3(seam.x,seam.y,bounds.position.y))
            var b: Vector3 = car.to_global(Vector3(seam.x,seam.y,bounds.end.y))
            var tail: Vector3 = a if a.distance_to(front)>b.distance_to(front) else b
            var signal_point: Vector3 = nav.free_point(tail+layout.outward(door)*1.1)
            var path: Array = platform_route(from,signal_point)
            if path.is_empty(): return []
            for point in path: result.append(_point(point,"WALK",false))
            result.append(_point(signal_point,"RAISE_SIGNAL",false,1.15,front+Vector3.UP*1.5))
    for node in result:
        node["door_car"] = car_index
    return result

func car_at(point: Vector3) -> int:
    for i in ordered_cars.size():
        var car: Node3D = ordered_cars[i]
        var local: Vector3 = car.to_local(point)
        if absf(local.y-selected_doors[i].marker.position.y) > .6: continue
        if layout.aisle_bounds(car).grow(.9).has_point(Vector2(local.x,local.z)): return i
    return -1

func resume_nodes(stage: String, car_index: int, from: Vector3) -> Array:
    var current: int = car_at(from)
    if stage not in ["enter","inspect","exit"]: return nodes(stage,car_index,from)
    var prefix: Array = []
    var start: Vector3 = from
    if current >= 0 and current != car_index:
        prefix = nodes("exit",current,start)
        if prefix.is_empty(): return []
        start = prefix[-1].position
    if current != car_index and stage != "enter":
        var entry: Array = nodes("enter",car_index,start)
        if entry.is_empty(): return []
        prefix.append_array(entry)
        start = prefix[-1].position
    if current == car_index and stage == "enter":
        var door: Dictionary = doorway(car_index)
        var point: Dictionary = _point(door.car.to_global(Vector3(0,door.marker.position.y,door.marker.position.z)),"ENTER_TRAIN",true)
        point["door_car"] = car_index
        return [point]
    var remainder: Array = nodes(stage,car_index,start)
    if remainder.is_empty(): return []
    prefix.append_array(remainder)
    return prefix

func player_path(from: Vector3, player: Vector3, car_index: int) -> Array:
    var door: Dictionary = doorway(car_index)
    if door.is_empty(): return []
    var car: Node3D = door.car
    var local: Vector3 = car.to_local(player)
    var bounds: Rect2 = layout.aisle_bounds(car)
    local.x = 0
    local.y = door.marker.position.y
    local.z = clampf(local.z, bounds.position.y+.25, bounds.end.y-.25)
    var target: Vector3 = car.to_global(local)
    var offset: Vector3 = target-from
    if offset.length() > .85: target -= offset.normalized()*.8
    return [_point(target,"APPROACH_PLAYER",false,.25,player+Vector3.UP*1.4)]

func _point(position: Vector3, animation_state: String, crossing: bool = false, pause: float = 0, gaze: Vector3 = Vector3.ZERO) -> Dictionary:
    return {"position":position,"state":animation_state,"crossing":crossing,"pause":pause,"gaze":gaze}
