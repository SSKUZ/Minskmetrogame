extends RefCounted
## Static furniture and dynamic body discs share one bounded visibility graph.
const OBSTACLE_CELL_M:=6.0
const WALK_CLEARANCE_M:=.32
var obstacles: Array[Rect2]=[]:
    set(value):
        obstacles=value
        invalidate_obstacles()
var _indexed_count:=-1
var revision:=0
var route_deferred:=false
var route_resolution:="none"
var _static_segments: Dictionary={}
var _static_routes: Dictionary={}
var _searches: Dictionary={}
const SEGMENT_CACHE_SIZE := 768
const ROUTE_CACHE_SIZE := 96
const LIVE_SEARCHES := 16

func invalidate_obstacles() -> void:
    _indexed_count=-1
    revision+=1
    _static_segments.clear()
    _static_routes.clear()
    _searches.clear()

var _obstacle_cells: Dictionary={}
var _wide_obstacles: Array[int]=[]
var platform:=Rect2(-10.0,-11.0,9.1,101.0)
var platform_area:=platform
var height := 1.1805

func read_station(root: Node3D, budget: RefCounted, fallback: Rect2) -> void:
    platform_area=fallback
    var slab := root.find_child("IslandPlatform",true,false) as MeshInstance3D
    if slab!=null and slab.mesh!=null:
        var box: AABB=slab.global_transform*slab.get_aabb()
        platform_area=Rect2(box.position.x,box.position.z,box.size.x,box.size.z)
        height=box.end.y
    platform=platform_area.grow(-0.30)
    for node in root.find_children("*","CollisionShape3D",true,false):
        var collider:=node as CollisionShape3D
        if not await budget.checkpoint(): return
        if collider.disabled or collider.shape==null: continue
        var size:=Vector3.ZERO
        if collider.shape is BoxShape3D: size=collider.shape.size
        elif collider.shape is CylinderShape3D: size=Vector3((collider.shape as CylinderShape3D).radius*2.0,(collider.shape as CylinderShape3D).height,(collider.shape as CylinderShape3D).radius*2.0)
        elif collider.shape is CapsuleShape3D: size=Vector3((collider.shape as CapsuleShape3D).radius*2.0,(collider.shape as CapsuleShape3D).height,(collider.shape as CapsuleShape3D).radius*2.0)
        elif collider.shape is SphereShape3D: size=Vector3.ONE*collider.shape.radius*2.0
        if size!=Vector3.ZERO: _add_box(collider.global_transform*AABB(-size*0.5,size))
    for node in root.find_children("*","GeometryInstance3D",true,false):
        if not await budget.checkpoint(): return
        if not (node as Node3D).is_visible_in_tree(): continue
        if node is MultiMeshInstance3D:
            var multi: MultiMesh=node.multimesh
            if multi==null or multi.mesh==null: continue
            var count: int=multi.instance_count if multi.visible_instance_count<0 else mini(multi.instance_count,multi.visible_instance_count)
            for i in range(count):
                if i%32==0 and not await budget.checkpoint(): return
                var pose: Transform3D=node.global_transform*multi.get_instance_transform(i)
                _add_box(pose*multi.mesh.get_aabb())
        elif node is MeshInstance3D and node.mesh!=null:
            var mesh: Mesh=node.mesh
            var pose: Transform3D=node.global_transform
            var box: AABB=pose*mesh.get_aabb()
            if not _intersects_walkway(box): continue
            if box.size.x<8.0 and box.size.z<18.0:
                _add_box(box)
                continue
            # Static stations batch columns/furniture into larger meshes. Read
            # body-height triangle footprints once, with the existing frame budget.
            for surface in range(mesh.get_surface_count()):
                var arrays: Array=mesh.surface_get_arrays(surface)
                var vertices: PackedVector3Array=arrays[Mesh.ARRAY_VERTEX]
                var indices: PackedInt32Array=arrays[Mesh.ARRAY_INDEX] if arrays[Mesh.ARRAY_INDEX]!=null else PackedInt32Array()
                var count: int=indices.size() if not indices.is_empty() else vertices.size()
                for i in range(0,count,3):
                    if i%192==0 and not await budget.checkpoint(): return
                    var a: Vector3=pose*vertices[indices[i] if not indices.is_empty() else i]
                    var b: Vector3=pose*vertices[indices[i+1] if not indices.is_empty() else i+1]
                    var c: Vector3=pose*vertices[indices[i+2] if not indices.is_empty() else i+2]
                    _add_box(AABB(a,Vector3.ZERO).expand(b).expand(c))

# Portable station-local rectangles derived from the original mesh/furniture.
func portable_data() -> Dictionary:
    var boxes: Array=[]
    for box in obstacles: boxes.append([box.position.x,box.position.y,box.size.x,box.size.y])
    return {"height":height,"area":[platform_area.position.x,platform_area.position.y,platform_area.size.x,platform_area.size.y],
        "walk":[platform.position.x,platform.position.y,platform.size.x,platform.size.y],"obstacles":boxes}

func read_prepared(data: Dictionary, pose: Transform3D) -> bool:
    if not data.has("area") or not data.has("walk") or not data.has("height"): return false
    if data.area.size()!=4 or data.walk.size()!=4: return false
    var local_height: float=float(data.height)
    platform_area=_prepared_rect(data.area,local_height,pose)
    platform=_prepared_rect(data.walk,local_height,pose)
    height=(pose*Vector3(0,local_height,0)).y
    if platform.size.x<=0.0 or platform.size.y<=0.0 or not is_finite(height): return false
    obstacles.clear()
    invalidate_obstacles()
    for values in data.get("obstacles",[]):
        if values.size()!=4: return false
        obstacles.append(_prepared_rect(values,local_height,pose))
    return true

func _prepared_rect(values: Array, local_height: float, pose: Transform3D) -> Rect2:
    var box: AABB=pose*AABB(Vector3(float(values[0]),local_height,float(values[1])),Vector3(float(values[2]),0,float(values[3])))
    return Rect2(box.position.x,box.position.z,box.size.x,box.size.z)

func _intersects_walkway(box: AABB) -> bool:
    return box.end.y>height+0.15 and box.position.y<height+1.65 and platform_area.intersects(Rect2(box.position.x,box.position.z,box.size.x,box.size.z).grow(0.02))

func _add_box(box: AABB) -> void:
    if not _intersects_walkway(box) or box.size.x>8.0 or box.size.z>18.0: return
    var shape:=Rect2(box.position.x,box.position.z,maxf(box.size.x,0.02),maxf(box.size.z,0.02))
    for i in range(obstacles.size()-1,-1,-1):
        if not obstacles[i].grow(0.06).intersects(shape): continue
        var combined: Rect2=shape.merge(obstacles[i])
        if combined.size.x>8.0 or combined.size.y>18.0: continue
        shape=combined
        obstacles.remove_at(i)
    obstacles.append(shape)
    invalidate_obstacles()

func free_point(point: Vector3) -> Vector3:
    point.x=clampf(point.x,platform.position.x,platform.end.x-0.001)
    point.z=clampf(point.z,platform.position.y,platform.end.y-0.001)
    point.y=height
    if not _point_blocked(Vector2(point.x,point.z)): return point
    var nearest:=point
    var best:=INF
    for radius in range(1,11):
        for direction in range(16):
            var angle: float=float(direction)*TAU/16.0
            var candidate:=point+Vector3(cos(angle),0,sin(angle))*float(radius)*0.35
            if not platform.has_point(Vector2(candidate.x,candidate.z)): continue
            if _point_blocked(Vector2(candidate.x,candidate.z)): continue
            var distance: float=point.distance_squared_to(candidate)
            if distance<best: best=distance;nearest=candidate
        if is_finite(best): return nearest
    return nearest


func _index_obstacles() -> void:
    if _indexed_count==obstacles.size(): return
    invalidate_obstacles()
    _indexed_count=obstacles.size()
    _obstacle_cells.clear()
    _wide_obstacles.clear()
    for i in obstacles.size():
        var box: Rect2=obstacles[i].grow(.38)
        var begin:=Vector2i((box.position/OBSTACLE_CELL_M).floor())
        var end:=Vector2i((box.end/OBSTACLE_CELL_M).floor())
        if (end.x-begin.x+1)*(end.y-begin.y+1)>64:
            _wide_obstacles.append(i)
            continue
        for x in range(begin.x,end.x+1):
            for z in range(begin.y,end.y+1):
                var key:=Vector2i(x,z)
                if not _obstacle_cells.has(key): _obstacle_cells[key]=[]
                _obstacle_cells[key].append(i)

func _obstacles_near(area: Rect2) -> Array:
    _index_obstacles()
    var begin:=Vector2i((area.position/OBSTACLE_CELL_M).floor())
    var end:=Vector2i((area.end/OBSTACLE_CELL_M).floor())
    if begin==end and _wide_obstacles.is_empty():
        return _obstacle_cells.get(begin,[])
    var indices: Dictionary={}
    for i in _wide_obstacles: indices[i]=true
    for x in range(begin.x,end.x+1):
        for z in range(begin.y,end.y+1):
            for i in _obstacle_cells.get(Vector2i(x,z),[]): indices[i]=true
    var result: Array=indices.keys()
    result.sort() # Preserve the authored obstacle order and equal-cost routes.
    return result

func _point_blocked(point: Vector2) -> bool:
    for i in _obstacles_near(Rect2(point,Vector2.ZERO)):
        if obstacles[i].grow(.34).has_point(point): return true
    return false

static func distance_to_segment(p: Vector2,a: Vector2,b: Vector2) -> float:
    var delta:=b-a
    var t:=clampf((p-a).dot(delta)/maxf(delta.length_squared(),0.000001),0,1)
    return p.distance_to(a+delta*t)

func clear_segment(a: Vector3,b: Vector3,people: Array=[],use_static: bool=true) -> bool:
    var start:=Vector2(a.x,a.z)
    var finish:=Vector2(b.x,b.z)
    if use_static:
        _index_obstacles()
        var key:=Vector4(start.x,start.y,finish.x,finish.y)
        if not _static_segments.has(key):
            if _static_segments.size()>=SEGMENT_CACHE_SIZE: _static_segments.clear()
            _static_segments[key]=_clear_static(start,finish)
        if not bool(_static_segments[key]): return false
    for person in people:
        var center:=Vector2(person.position.x,person.position.z)
        var clearance: float=person.clearance
        # An agent already close to someone may back away without teleporting.
        if start.distance_to(center)<clearance and (finish-start).dot(start-center)>=0:continue
        if distance_to_segment(center,start,finish)<clearance:return false
    return true

func _clear_static(start: Vector2,finish: Vector2) -> bool:
    var query:=Rect2(start,Vector2.ZERO).expand(finish)
    for i in _obstacles_near(query):
        var box: Rect2=obstacles[i].grow(WALK_CLEARANCE_M)
        if not query.intersects(box,true): continue
        if box.has_point(start) or box.has_point(finish): return false
        var top_right:=Vector2(box.end.x,box.position.y)
        var bottom_left:=Vector2(box.position.x,box.end.y)
        if Geometry2D.segment_intersects_segment(start,finish,box.position,top_right)!=null or Geometry2D.segment_intersects_segment(start,finish,top_right,box.end)!=null or Geometry2D.segment_intersects_segment(start,finish,box.end,bottom_left)!=null or Geometry2D.segment_intersects_segment(start,finish,bottom_left,box.position)!=null:
            return false
    return true

func route(a: Vector3,b: Vector3,people: Array=[],region: Rect2=Rect2(),use_static: bool=true,deadline: int=0) -> Array[Vector3]:
    route_deferred=false
    route_resolution="outside_region"
    var bounds:=platform if region.size==Vector2.ZERO else region
    if not bounds.has_point(Vector2(b.x,b.z)): return []
    if use_static: _index_obstacles()
    var cacheable: bool=use_static and people.is_empty()
    var key: Array=[a,b,bounds,revision]
    var job_key: Array=key if cacheable else [a,b,bounds,revision,use_static,people]
    if cacheable and _static_routes.has(key):
        route_resolution="reused"
        return _static_routes[key].duplicate()
    if clear_segment(a,b,people,use_static):
        route_resolution="direct"
        if cacheable: _remember_route(key,[b])
        return [b]
    # Dynamic work is resumed only for identical contact positions and radii.
    # Completed results are shared only when they depend on static geometry.
    var job: Dictionary=_searches.get(job_key,{})
    if job.is_empty():
        if _over_deadline(deadline): return _defer_route()
        job=_start_search(a,b,use_static)
    if not _solve_search(job,bounds,people,use_static,deadline):
        if _searches.size()>=LIVE_SEARCHES and not _searches.has(job_key):
            _searches.erase(_searches.keys()[0])
        _searches[job_key]=job
        return _defer_route()
    _searches.erase(job_key)
    var result: Array[Vector3]=[]
    var index: int=1 if not job.costs.is_empty() and is_finite(job.costs[1]) else 0
    while index>0:
        result.push_front(job.nodes[index])
        index=job.previous[index]
    route_resolution="unreachable" if result.is_empty() else "solved"
    if cacheable: _remember_route(key,result)
    return result

func _over_deadline(deadline: int) -> bool:
    return deadline>0 and Time.get_ticks_usec()>=deadline

func _defer_route() -> Array[Vector3]:
    route_deferred=true
    route_resolution="deferred"
    return []

func _remember_route(key: Array,points: Array[Vector3]) -> void:
    if _static_routes.size()>=ROUTE_CACHE_SIZE: _static_routes.erase(_static_routes.keys()[0])
    _static_routes[key]=points.duplicate()

func _start_search(a: Vector3,b: Vector3,use_static: bool) -> Dictionary:
    var start:=Vector2(a.x,a.z)
    var finish:=Vector2(b.x,b.z)
    var corridor:=Rect2(start,Vector2.ZERO).expand(finish).grow(1.6)
    var nodes: Array[Vector3]=[a,b]
    return {"a":a,"b":b,"start":start,"finish":finish,"axis":(finish-start).normalized(),"corridor":corridor,
        "obstacles":_obstacles_near(corridor) if use_static else [],"scan":0,"corners":{},"sections":{},
        "nodes":nodes,"costs":[],"previous":[],"visited":[],
        "best":-1,"edge":2}

func _solve_search(job: Dictionary,bounds: Rect2,people: Array,use_static: bool,deadline: int) -> bool:
    if job.costs.is_empty():
        while int(job.scan)<job.obstacles.size():
            if int(job.scan)%8==0 and _over_deadline(deadline): return false
            var shape: Rect2=obstacles[job.obstacles[job.scan]]
            job.scan+=1
            if not shape.intersects(job.corridor): continue
            var box:=shape.grow(.38)
            for point in [box.position,Vector2(box.end.x,box.position.y),box.end,Vector2(box.position.x,box.end.y)]:
                if not bounds.has_point(point) or job.corners.has(point) or _point_blocked(point): continue
                job.corners[point]=true
                var from_start: Vector2=point-job.start
                var section:=floori(from_start.dot(job.axis)/3.0)
                var key:=Vector2i(section,1 if (job.axis as Vector2).cross(from_start)>=0.0 else -1)
                var score: float=point.distance_to(job.start)+point.distance_to(job.finish)
                if not job.sections.has(key) or score<float(job.sections[key].score):
                    job.sections[key]={"point":point,"score":score}
        if _over_deadline(deadline): return false
        _finish_graph(job,bounds,people,use_static)
    var count: int=job.nodes.size()
    while not job.costs.is_empty():
        if _over_deadline(deadline): return false
        if int(job.best)<0:
            var best: int=-1
            var estimate:=INF
            for i in count:
                if job.visited[i] or not is_finite(job.costs[i]): continue
                var total: float=job.costs[i]+job.nodes[i].distance_to(job.b)
                if total<estimate: best=i;estimate=total
            if best<0 or best==1: return true
            job.best=best
            job.visited[best]=true
            job.edge=2
            if best!=0 and clear_segment(job.nodes[best],job.b,people,use_static):
                job.costs[1]=job.costs[best]+job.nodes[best].distance_to(job.b)
                job.previous[1]=best
                return true
        while int(job.edge)<count:
            var i: int=job.edge
            if i%4==0 and _over_deadline(deadline): return false
            job.edge+=1
            if job.visited[i]: continue
            var cost: float=job.costs[job.best]+job.nodes[job.best].distance_to(job.nodes[i])
            if cost>=job.costs[i] or not clear_segment(job.nodes[job.best],job.nodes[i],people,use_static): continue
            job.costs[i]=cost
            job.previous[i]=job.best
        job.best=-1
    return false

func _finish_graph(job: Dictionary,bounds: Rect2,people: Array,use_static: bool) -> void:
    var a: Vector3=job.a
    var ranked: Array=job.sections.values()
    ranked.sort_custom(func(left,right):return float(left.score)<float(right.score))
    for candidate in ranked.slice(0,40):
        var point: Vector2=candidate.point
        job.nodes.append(Vector3(point.x,a.y,point.y))
    var closest: Array=job.corners.keys()
    var start: Vector2=job.start
    var finish: Vector2=job.finish
    closest.sort_custom(func(left,right):return start.distance_squared_to(left)<start.distance_squared_to(right))
    for point in closest.slice(0,8):
        var corner:=Vector3(point.x,a.y,point.y)
        if not job.nodes.has(corner): job.nodes.append(corner)
    var nearby: Array=people.filter(func(person):return distance_to_segment(Vector2(person.position.x,person.position.z),start,finish)<float(person.clearance)+.25)
    nearby.sort_custom(func(left,right):return a.distance_squared_to(left.position)<a.distance_squared_to(right.position))
    for person in nearby.slice(0,3):
        var center: Vector3=person.position
        var radius: float=float(person.clearance)/cos(PI/8.0)+.035
        for i in range(8):
            var angle:=float(i)*TAU/8.0
            var point:=Vector3(center.x+cos(angle)*radius,a.y,center.z+sin(angle)*radius)
            var footprint:=Vector2(point.x,point.z)
            if bounds.has_point(footprint) and (not use_static or not _point_blocked(footprint)): job.nodes.append(point)
    var costs: Array[float]=[]
    var previous: Array[int]=[]
    var visited: Array[bool]=[]
    for i in job.nodes.size():
        costs.append(INF)
        previous.append(-1)
        visited.append(false)
    costs[0]=0.0
    job.costs=costs
    job.previous=previous
    job.visited=visited
