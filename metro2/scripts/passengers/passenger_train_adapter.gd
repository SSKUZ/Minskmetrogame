extends RefCounted
## PassengerLayout: original GLB geometry -> reusable car/door/place contract.
var doors: Array[Dictionary] = []
var places: Array[Dictionary] = []
var cars: Array[Node3D] = []
var controller: Node
var platform_selected := false
var platform_area := Rect2()
var platform_height := 1.1805
var platform_revision:=0
var _platform_navigation: RefCounted
var _platform_obstacles:=-1
var _platform_nav_revision:=-1
var _platform_door_count:=0
var _platform_car_poses: Array[Transform3D]=[]
var _places_by_car: Dictionary={}
var _aisles_by_car: Dictionary={}

func configure(train: Node3D,door_controller: Node) -> void:
    controller=door_controller
    _platform_car_poses.clear()
    _platform_navigation=null
    _platform_door_count=0
    platform_revision+=1
    doors.clear();places.clear();cars.clear()
    _places_by_car.clear()
    _aisles_by_car.clear()
    var catalog: Dictionary=JSON.parse_string(FileAccess.get_file_as_string("res://modules/passengers/v106_seats.json"))
    for car in train.get_children():
        if not str(car.name).begins_with("OriginalV106Car"): continue
        cars.append(car)
        var first_place: int=places.size()
        var seams: Dictionary = {}
        for leaf in controller.leaves:
            var moving: Node3D = leaf.parts[0].node
            if not car.is_ancestor_of(moving): continue
            var center: Vector3 = leaf.center
            var seam: float = leaf.seam
            var side: int=-1 if center.x<0.0 else 1
            var key := "%d:%d" % [side,roundi(seam*100)]
            if seams.has(key): continue
            seams[key]=true
            var marker := Marker3D.new()
            marker.name="PassengerDoor%02d" % doors.size()
            car.add_child(marker)
            marker.position=Vector3(center.x,1.033,seam)
            doors.append({"id":doors.size(),"car":car,"marker":marker,"enter":[],"exit":[],"active":null,"side":side,"available":side<0})
        # Upholstery is one merged mesh spanning both benches in the source
        # GLBs. Read anchors extracted from its actual horizontal cushion faces.
        var original: Dictionary=catalog.cars.get(str(car.name),{})
        for seat in original.get("seats",[]):
            var xyz: Array=seat.position
            var p:=Vector3(float(xyz[0]),float(xyz[1]),float(xyz[2]))
            if not clear_door(car,p,0.80):continue
            places.append({"car":car,"position":p,"height":float(seat.height),"seated":true,"used":false,"heading":float(seat.heading)})
        var car_doors: Array = doors.filter(func(d):return d.car==car and int(d.side)<0)
        car_doors.sort_custom(func(a,b):return a.marker.position.z<b.marker.position.z)
        for i in range(car_doors.size()-1):
            var z: float=(car_doors[i].marker.position.z+car_doors[i+1].marker.position.z)*0.5
            for side in [-1.0,1.0]:
                places.append({"car":car,"position":Vector3(side*0.42,1.033,z),"height":1.033,"seated":false,"used":false,"heading":0.0,"grip":_handrail_grip(car,Vector3(side*0.42,1.033,z))})
        _places_by_car[car]=places.slice(first_place)
        _aisles_by_car[car]=_build_aisle_bounds(car)

func clear_door(car: Node3D,p: Vector3,margin: float) -> bool:
    for d in doors:
        if d.car==car and absf(p.z-d.marker.position.z)<margin: return false
    return true

func select_platform(area: Rect2, height: float, navigation: RefCounted=null) -> int:
    var obstacle_count: int=navigation.obstacles.size() if navigation!=null else 0
    var nav_revision: int=navigation.revision if navigation!=null else -1
    if area==platform_area and is_equal_approx(height,platform_height) and navigation==_platform_navigation and obstacle_count==_platform_obstacles and nav_revision==_platform_nav_revision and _same_car_poses():
        platform_selected=_platform_door_count>0
        return _platform_door_count
    _platform_navigation=navigation
    _platform_obstacles=obstacle_count
    _platform_car_poses.clear()
    for car in cars: _platform_car_poses.append(car.global_transform)
    platform_revision+=1
    platform_area=area
    platform_height=height
    var count := 0
    for d in doors:
        var point: Vector3=landing(d)
        var along: Vector3=d.car.global_basis.z.normalized()*0.70
        d.available=absf(d.marker.global_position.y-height)<0.6 and area.has_point(Vector2(point.x+along.x,point.z+along.z)) and area.has_point(Vector2(point.x-along.x,point.z-along.z))
        if d.available and navigation!=null:
            d.available=navigation.clear_segment(point,landing(d,0.80))
        if d.available: count+=1
    _platform_nav_revision=navigation.revision if navigation!=null else -1
    _platform_door_count=count
    platform_selected=count>0
    return count

func is_selected_navigation(navigation: RefCounted) -> bool:
    return platform_selected and navigation!=null and _platform_navigation==navigation

func _same_car_poses() -> bool:
    if _platform_car_poses.size()!=cars.size(): return false
    for i in cars.size():
        var pose: Transform3D=cars[i].global_transform
        var previous: Transform3D=_platform_car_poses[i]
        # Absolute metres: relative equality on kilometre-scale Z can hide drift.
        if pose.origin.distance_squared_to(previous.origin)>.001*.001 or not pose.basis.is_equal_approx(previous.basis): return false
    return true

func outward(d: Dictionary) -> Vector3:
    var axis: Vector3=d.car.global_basis.x*float(d.side)
    axis.y=0.0
    return axis.normalized()

func landing(d: Dictionary, distance: float=1.15) -> Vector3:
    var point: Vector3=d.marker.global_position+outward(d)*distance
    point.y=platform_height
    return point

func open_side_mask() -> int:
    if not is_instance_valid(controller): return 0
    return (1 if float(controller.side_open[-1])>=.99 else 0)|(2 if float(controller.side_open[1])>=.99 else 0)

func usable(d: Dictionary, require_open: bool=true) -> bool:
    if not bool(d.get("available",true)): return false
    return not require_open or (is_instance_valid(controller) and float(controller.side_open[int(d.get("side",-1))])>=0.99)

func door(id: int) -> Dictionary:
    return doors[id] if id>=0 and id<doors.size() else {}

func reserve(car: Node3D,near_z: float,seated: bool) -> Dictionary:
    for preference in [seated,not seated]:
        var best: Dictionary={}
        var distance:=INF
        for place in _places_by_car.get(car,[]):
            if bool(place.seated)!=preference: continue
            var away: float=absf(place.position.z-near_z)
            if away>=distance or not space_for(place): continue
            best=place
            distance=away
        if not best.is_empty():
            best.used=true
            return best
    return {}

func space_for(place: Dictionary, own: Dictionary={}) -> bool:
    if place.used and place!=own: return false
    for other in _places_by_car.get(place.car,[]):
        if not other.used or other==own: continue
        var distance: Vector3=place.position-other.position
        if Vector2(distance.x,distance.z).length_squared()<.49*.49: return false
        if place.seated and not other.seated and signf(other.position.x)==signf(place.position.x) and absf(distance.z)<.7: return false
        if not place.seated and ((not other.seated and absf(distance.z)<.9) or (other.seated and signf(other.position.x)==signf(place.position.x) and absf(distance.z)<.7)): return false
    return true

func release(slot: Dictionary) -> void:
    if not slot.is_empty(): slot.used=false

func aisle_bounds(car: Node3D) -> Rect2:
    return _aisles_by_car.get(car,Rect2())

func _build_aisle_bounds(car: Node3D) -> Rect2:
    var lo:=INF
    var hi:=-INF
    for d in doors:
        if d.car==car:
            lo=minf(lo,d.marker.position.z);hi=maxf(hi,d.marker.position.z)
    for p in places:
        if p.car==car:
            lo=minf(lo,p.position.z);hi=maxf(hi,p.position.z)
    return Rect2(-0.43,lo-0.3,0.86,hi-lo+0.6)

func _handrail_grip(car: Node3D,place: Vector3) -> Vector3:
    var nearest := Vector3(place.x,2.20,place.z)
    var score := INF
    for node in car.find_children("*","MeshInstance3D",true,false):
        var mesh := node as MeshInstance3D
        if mesh.mesh==null: continue
        var box: AABB=car.global_transform.affine_inverse()*mesh.global_transform*mesh.get_aabb()
        var center := box.get_center()
        if absf(center.x)>1.25 or center.y<1.7 or center.y>2.9: continue
        var vertical := box.size.y>0.65 and box.size.x<0.16 and box.size.z<0.16
        var longitudinal := box.size.z>0.8 and box.size.x<0.16 and box.size.y<0.16
        if not vertical and not longitudinal: continue
        var target := Vector3(center.x,clampf(2.20,box.position.y,box.end.y),clampf(place.z,box.position.z,box.end.z))
        var distance := Vector3(place.x,2.20,place.z).distance_squared_to(target)
        if distance<score: score=distance;nearest=target
    return nearest
