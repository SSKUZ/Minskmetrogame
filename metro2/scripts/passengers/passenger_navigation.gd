extends RefCounted
## Static furniture and dynamic body discs share one bounded visibility graph.
const OBSTACLE_CELL_M:=6.0
const WALK_CLEARANCE_M:=.32
var obstacles: Array[Rect2]=[]:
    set(value):
        obstacles=value
        _indexed_count=-1
var _indexed_count:=-1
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
    _indexed_count=-1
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
    _indexed_count=-1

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
        var query:=Rect2(start,Vector2.ZERO).expand(finish)
        for i in _obstacles_near(query):
            var box: Rect2=obstacles[i].grow(WALK_CLEARANCE_M)
            if not query.intersects(box,true): continue
            if box.has_point(start) or box.has_point(finish): return false
            var top_right:=Vector2(box.end.x,box.position.y)
            var bottom_left:=Vector2(box.position.x,box.end.y)
            if Geometry2D.segment_intersects_segment(start,finish,box.position,top_right)!=null or Geometry2D.segment_intersects_segment(start,finish,top_right,box.end)!=null or Geometry2D.segment_intersects_segment(start,finish,box.end,bottom_left)!=null or Geometry2D.segment_intersects_segment(start,finish,bottom_left,box.position)!=null:
                return false
    for person in people:
        var center:=Vector2(person.position.x,person.position.z)
        var clearance: float=person.clearance
        # An agent already close to someone may back away without teleporting.
        if start.distance_to(center)<clearance and (finish-start).dot(start-center)>=0:continue
        if distance_to_segment(center,start,finish)<clearance:return false
    return true

func route(a: Vector3,b: Vector3,people: Array=[],region: Rect2=Rect2(),use_static: bool=true) -> Array[Vector3]:
    var bounds:=platform if region.size==Vector2.ZERO else region
    if not bounds.has_point(Vector2(b.x,b.z)): return []
    if clear_segment(a,b,people,use_static):return [b]
    var nodes: Array[Vector3]=[a,b]
    if use_static:
        var corridor:=Rect2(Vector2(a.x,a.z),Vector2.ZERO).expand(Vector2(b.x,b.z)).grow(1.6)
        var corners: Dictionary={}
        for i in _obstacles_near(corridor):
            var shape: Rect2=obstacles[i]
            if not shape.intersects(corridor):continue
            var box:=shape.grow(0.38)
            for point in [box.position,Vector2(box.end.x,box.position.y),box.end,Vector2(box.position.x,box.end.y)]:
                if not bounds.has_point(point) or corners.has(point) or _point_blocked(point): continue
                corners[point]=true
        var direction:=Vector2(b.x-a.x,b.z-a.z)
        var start:=Vector2(a.x,a.z)
        var finish:=start+direction
        var sections: Dictionary={}
        for corner_key in corners:
            var point: Vector2=corner_key
            # Keep alternatives along the whole route, including both sides
            # of long corridors, instead of filling the graph at one end.
            var section:=floori((point-start).dot(direction.normalized())/3.0)
            var key:=Vector2i(section,1 if direction.cross(point-start)>=0.0 else -1)
            var score: float=point.distance_to(start)+point.distance_to(finish)
            if not sections.has(key) or score<float(sections[key].score):
                sections[key]={"point":point,"score":score}
        var ranked: Array=sections.values()
        ranked.sort_custom(func(left,right):return float(left.score)<float(right.score))
        for candidate in ranked.slice(0,40):
            var point: Vector2=candidate.point
            nodes.append(Vector3(point.x,a.y,point.y))
        # Retain exact corners of small nearby obstacles within each band.
        var closest: Array=corners.keys()
        closest.sort_custom(func(left,right):return start.distance_squared_to(left)<start.distance_squared_to(right))
        for point in closest.slice(0,8):
            var corner:=Vector3(point.x,a.y,point.y)
            if not nodes.has(corner): nodes.append(corner)
    var nearby: Array=people.filter(func(person):return distance_to_segment(Vector2(person.position.x,person.position.z),Vector2(a.x,a.z),Vector2(b.x,b.z))<float(person.clearance)+0.25)
    nearby.sort_custom(func(left,right):return a.distance_squared_to(left.position)<a.distance_squared_to(right.position))
    for person in nearby.slice(0,3):
        var center: Vector3=person.position
        var radius: float=float(person.clearance)/cos(PI/8.0)+0.035
        for i in range(8):
            var angle:=float(i)*TAU/8.0
            var point:=Vector3(center.x+cos(angle)*radius,a.y,center.z+sin(angle)*radius)
            var footprint:=Vector2(point.x,point.z)
            if bounds.has_point(footprint) and (not use_static or not _point_blocked(footprint)): nodes.append(point)
    var costs: Array[float]=[]
    var previous: Array[int]=[]
    var visited: Array[bool]=[]
    for i in nodes.size():costs.append(INF);previous.append(-1);visited.append(false)
    costs[0]=0.0
    for _iteration in nodes.size():
        var best: int=-1
        var estimate:=INF
        for i in nodes.size():
            if visited[i] or not is_finite(costs[i]): continue
            var total:=costs[i]+nodes[i].distance_to(b)
            if total<estimate: best=i;estimate=total
        if best<0 or best==1: break
        visited[best]=true
        if best!=0 and clear_segment(nodes[best],b,people,use_static):
            costs[1]=costs[best]+nodes[best].distance_to(b)
            previous[1]=best
            break
        for i in range(2,nodes.size()):
            if visited[i]: continue
            var cost:=costs[best]+nodes[best].distance_to(nodes[i])
            if cost>=costs[i] or not clear_segment(nodes[best],nodes[i],people,use_static): continue
            costs[i]=cost;previous[i]=best
    var result: Array[Vector3]=[]
    if costs[1]==INF:return result
    var index:=1
    while index!=0:result.push_front(nodes[index]);index=previous[index]
    return result
