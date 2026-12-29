extends RefCounted
## Simple invisible constraints. No mesh faces, triangulation or render edits.
const Seats=preload("res://modules/gameplay/station_seating.gd")
const Budget=preload("res://modules/line/build_budget.gd")
const WORLD:=1<<16
const TRAIN:=1<<17
const PHYSICS_CONTRACT := "walk-portal-v3"
const REGION_CELL := 8.0
const STEP_MARGIN := 1.0
const PREFETCH_MARGIN := 4.0
var error_message:=""
var _door_layout: RefCounted
var _door_geometry_state:=Vector3i(-1,-1,-1)
var _door_updates: Dictionary={}
var _door_flush_queued:=false

static func v(a: Array) -> Vector3:
    return Vector3(float(a[0]),float(a[1]),float(a[2]))

static func array3(p: Vector3) -> Array:
    return [p.x,p.y,p.z]

static func encode(t: Transform3D) -> Array:
    return [array3(t.basis.x),array3(t.basis.y),array3(t.basis.z),array3(t.origin)]

static func decode(a: Array) -> Transform3D:
    return Transform3D(Basis(v(a[0]),v(a[1]),v(a[2])),v(a[3]))

static func box_record(box: AABB, pose: Transform3D, label: String) -> Dictionary:
    return {"kind":"box","size":array3(box.size),"pose":encode(pose*Transform3D(Basis.IDENTITY,box.get_center())),"label":label}

func describe_station(root: Node3D, navigation: Dictionary={}) -> Dictionary:
    var records: Array=[]
    var bench_seats: Array=[]
    var seen: Dictionary={}
    var nodes: Array[Node]=[root]
    var inverse: Transform3D=root.global_transform.affine_inverse()
    var budget=Budget.new(root,1500)
    var floor_found:=false
    var platform_box:=AABB()
    while not nodes.is_empty():
        var node: Node=nodes.pop_back()
        if node is Node3D and node.has_meta(Seats.CAPTURE):
            var center_x: float=-5.37
            if not navigation.is_empty():
                var area: Array=navigation.get("area",[])
                if area.size()==4: center_x=float(area[0])+float(area[2])*0.5
            bench_seats.append_array(Seats.extract(node,inverse*node.global_transform,center_x))
        if node is CollisionObject3D and node.has_meta("metro_native_walk"): continue
        nodes.append_array(node.get_children())
        if not await budget.checkpoint(): return {}
        if node is CollisionShape3D and node.shape!=null and not node.disabled:
            var native: Shape3D=node.shape
            var pose: Transform3D=inverse*node.global_transform
            var record: Dictionary={}
            var dimensions:=Vector3.ZERO
            if native is BoxShape3D:
                dimensions=native.size
                record=box_record(AABB(-dimensions*0.5,dimensions),pose,"existing_physical_box")
            elif native is CylinderShape3D or native is CapsuleShape3D:
                dimensions=Vector3(native.radius*2.0,native.height,native.radius*2.0)
                record={"kind":"capsule" if native is CapsuleShape3D else "cylinder","radius":native.radius,"height":native.height,
                    "size":array3(dimensions),"pose":encode(pose),"label":"existing_physical_column"}
            if not record.is_empty():
                var bounds: AABB=pose*AABB(-dimensions*0.5,dimensions)
                record["bounds"]=[array3(bounds.position),array3(bounds.size)]
                var key: String=str(record.pose)+str(record.size)
                if not seen.has(key):
                    seen[key]=true
                    records.append(record)
            continue
        if not node is GeometryInstance3D: continue
        var ancestor: Node=node
        var visible:=true
        while ancestor!=root:
            if ancestor is Node3D and not ancestor.visible: visible=false;break
            ancestor=ancestor.get_parent()
        if not visible: continue
        var label: String=str(root.get_path_to(node)).to_lower()
        if ["light","lamp","advert","poster","cable","wire","sign","letter","clock"].any(func(word): return label.contains(word)): continue
        var mesh: Mesh
        var poses: Array[Transform3D]=[]
        if node is MeshInstance3D and node.mesh!=null and node.skin==null:
            mesh=node.mesh
            poses.append(inverse*node.global_transform)
        elif node is MultiMeshInstance3D and node.multimesh!=null:
            mesh=node.multimesh.mesh
            var count: int=node.multimesh.instance_count if node.multimesh.visible_instance_count<0 else mini(node.multimesh.instance_count,node.multimesh.visible_instance_count)
            for i in range(count):
                poses.append(inverse*node.global_transform*node.multimesh.get_instance_transform(i))
                if i%64==0 and not await budget.checkpoint(): return {}
        else: continue
        if mesh==null: continue
        var box: AABB=mesh.get_aabb()
        var semantic: bool=["platform","floor","wall","column","pillar","bench","stair","step","landing","escalator","turnstile","fence","barrier","railing","passage","contact"].any(func(word):return label.contains(word))
        var structural: bool=(box.size.x>4.0 and box.size.z>4.0 and box.size.y<0.6) or (box.size.y>1.3 and minf(box.size.x,box.size.z)<0.8)
        if not semantic and not structural: continue
        # Large batched architecture cannot be represented by its enclosing box.
        # Its body-height furniture footprints come from prepared navigation.
        if not mesh is PrimitiveMesh and not label.contains("islandplatform") and not (box.size.y<0.35 or minf(box.size.x,box.size.z)<0.18): continue
        for pose in poses:
            if absf(pose.basis.determinant())<0.0000001: continue
            var bounds: AABB=pose*box
            if bounds.size.length()<0.08: continue
            var record: Dictionary=box_record(box,pose,label)
            if mesh is CylinderMesh:
                record["kind"]="cylinder"
                record["radius"]=maxf(mesh.top_radius,mesh.bottom_radius)
                record["height"]=mesh.height
            if label.contains("islandplatform"):
                floor_found=true
                platform_box=bounds
            var key: String=str(record.pose)+str(record.size)
            if seen.has(key): continue
            seen[key]=true
            record["bounds"]=[array3(bounds.position),array3(bounds.size)]
            if bounds.position.y>=0.10 and bounds.end.y<=0.32 and bounds.size.x<=0.18 and (absf(bounds.get_center().x-2.472)<0.12 or absf(bounds.get_center().x+13.212)<0.12):
                record["electric"]=true
            records.append(record)
    if not navigation.is_empty():
        var height: float=float(navigation.height)
        for values in navigation.get("obstacles",[]):
            var obstacle:=AABB(Vector3(float(values[0]),height+0.08,float(values[1])),Vector3(float(values[2]),1.65,float(values[3])))
            var covered:=false
            for record in records:
                var existing:=AABB(v(record.bounds[0]),v(record.bounds[1]))
                var footprint:=Rect2(existing.position.x,existing.position.z,existing.size.x,existing.size.z)
                if existing.end.y>height+0.15 and footprint.encloses(Rect2(obstacle.position.x,obstacle.position.z,obstacle.size.x,obstacle.size.z)): covered=true;break
            if covered: continue
            var record: Dictionary=box_record(obstacle,Transform3D.IDENTITY,"prepared_navigation_obstacle")
            record["bounds"]=[array3(obstacle.position),array3(obstacle.size)]
            records.append(record)
    if navigation.is_empty() and floor_found:
        var area:=Rect2(platform_box.position.x,platform_box.position.z,platform_box.size.x,platform_box.size.z)
        var walk: Rect2=area.grow(-0.30)
        var obstacles: Array=[]
        for record in records:
            var obstacle:=AABB(v(record.bounds[0]),v(record.bounds[1]))
            if obstacle.end.y<platform_box.end.y+0.15 or obstacle.position.y>platform_box.end.y+1.65: continue
            if obstacle.size.x>8.0 or obstacle.size.z>18.0: continue
            obstacles.append([obstacle.position.x,obstacle.position.z,obstacle.size.x,obstacle.size.z])
        navigation={"height":platform_box.end.y,"area":[area.position.x,area.position.y,area.size.x,area.size.y],
            "walk":[walk.position.x,walk.position.y,walk.size.x,walk.size.y],"obstacles":obstacles}
    var result: Dictionary={"schema":1,"units":"metres","records":records,"floor_verified":floor_found,"navigation":navigation,"bench_seats":bench_seats}
    verify_floor(result)
    return result

static func verify_floor(data: Dictionary) -> bool:
    if bool(data.get("floor_verified",false)): return true
    var navigation: Dictionary=data.get("navigation",{})
    if not navigation.has("height") or not navigation.has("area"): return false
    var area: Array=navigation.area
    if area.size()!=4: return false
    var footprint:=Rect2(float(area[0]),float(area[1]),float(area[2]),float(area[3]))
    var height: float=float(navigation.height)
    var supports:=false
    for record in data.get("records",[]):
        # Split structural slabs are real floor too. Verify their recorded
        # native boxes, not a node name or the enclosing bounds of a mesh.
        if str(record.get("label",""))!="existing_physical_box": continue
        var bounds:=AABB(v(record.bounds[0]),v(record.bounds[1]))
        if bounds.size.x<0.8 or bounds.size.z<1.0 or bounds.size.y>0.6: continue
        if absf(bounds.end.y-height)>0.12: continue
        if footprint.intersects(Rect2(bounds.position.x,bounds.position.z,bounds.size.x,bounds.size.z)):
            supports=true
            break
    if not supports: return false
    var safe_records: Array=[]
    for record in data.records:
        var bounds:=AABB(v(record.bounds[0]),v(record.bounds[1]))
        var native: bool=str(record.get("label",""))=="existing_physical_box"
        # A batched floor AABB can bridge the real interchange opening. Use
        # the authored structural slabs instead; never fill the hole.
        var broad_floor: bool=bounds.size.x>0.8 and bounds.size.z>1.0 and bounds.size.y<0.6 and absf(bounds.end.y-height)<0.12
        if not native and broad_floor: continue
        safe_records.append(record)
    data.records=safe_records
    data.floor_verified=true
    return true

func prepare_region(root: Node3D, point: Vector3, radius: float=18.0) -> bool:
    if not is_instance_valid(root) or not root.is_inside_tree():
        error_message="Не загружена станция"
        return false
    var data: Dictionary=root.get_meta("metro_walk_lite_data",{})
    if data.is_empty() or not bool(data.get("floor_verified",false)):
        error_message="Нет подготовленного описания пола платформы"
        return false
    var local := Vector3(region_cell(root,point))*REGION_CELL
    var area:=AABB(local-Vector3.ONE*radius,Vector3.ONE*radius*2.0)
    var state: Dictionary=root.get_meta("metro_walk_lite_region",{})
    if _has_region(state,area): return true
    if not state.is_empty() and bool(state.get("building",false)):
        while is_instance_valid(root) and root.is_inside_tree() and bool(state.building):
            await root.get_tree().process_frame
        if not is_instance_valid(root) or not root.is_inside_tree(): return false
        if _has_region(state,area): return true
    if state.is_empty():
        var body:=StaticBody3D.new()
        body.name="LightWalkingConstraints"
        body.collision_layer=WORLD
        body.collision_mask=0
        body.set_meta("metro_native_walk",true)
        root.add_child(body)
        state={"body":body,"parts":{},"ready":false,"areas":[],"pending_area":AABB()}
        root.set_meta("metro_walk_lite_region",state)
    state.building=true
    state.pending_area=area
    var budget=Budget.new(root,1500)
    if not state.has("record_index"):
        var new_index: Dictionary=await _index_walk_records(data.records,budget)
        if new_index.is_empty() or not is_instance_valid(root):
            state.building=false
            state.pending_area=AABB()
            return false
        state.record_index=new_index
    var candidates: Dictionary={}
    var index: Dictionary=state.record_index
    for i in index.long_records: candidates[i]=true
    for slot in range(floori(area.position.z/REGION_CELL),floori(area.end.z/REGION_CELL)+1):
        for i in index.cells.get(slot,[]): candidates[i]=true
    for i in candidates:
        var record: Dictionary=data.records[i]
        var bounds: AABB=index.bounds[i]
        if not area.intersects(bounds) or state.parts.has(i): continue
        var collision:=CollisionShape3D.new()
        if record.kind=="capsule":
            var shape:=CapsuleShape3D.new()
            shape.radius=float(record.radius)
            shape.height=float(record.height)
            collision.shape=shape
        elif record.kind=="cylinder":
            var shape:=CylinderShape3D.new()
            shape.radius=float(record.radius)
            shape.height=float(record.height)
            collision.shape=shape
        else:
            var shape:=BoxShape3D.new()
            shape.size=v(record.size).max(Vector3.ONE*0.015)
            collision.shape=shape
        var pose: Transform3D=decode(record.pose)
        var scale:=Vector3(pose.basis.x.length(),pose.basis.y.length(),pose.basis.z.length())
        if collision.shape is BoxShape3D: collision.shape.size*=scale
        elif collision.shape is CylinderShape3D or collision.shape is CapsuleShape3D:
            collision.shape.radius*=maxf(scale.x,scale.z)
            collision.shape.height*=scale.y
        collision.transform=Transform3D(pose.basis.orthonormalized(),pose.origin)
        var part: Node=collision
        if bool(record.get("electric",false)):
            var hazard:=StaticBody3D.new()
            hazard.name="OriginalContactRailLimit"
            hazard.collision_layer=1<<18
            hazard.collision_mask=0
            hazard.set_meta("metro_electric",true)
            state.body.add_child(hazard)
            hazard.add_child(collision)
            part=hazard
        else: state.body.add_child(collision)
        collision.set_meta("metro_walk_source",str(record.get("label","")))
        collision.set_meta("metro_walk_record",i)
        state.parts[i]={"node":part,"bounds":bounds}
        if not await budget.checkpoint():
            state.building=false
            state.pending_area=AABB()
            return false
    # Keep the old shapes and ready window live until the replacement reaches
    # physics. Whole source shapes can straddle cell edges.
    await root.get_tree().physics_frame
    if not is_instance_valid(root) or not root.is_inside_tree():
        state.building=false
        state.pending_area=AABB()
        return false
    var areas: Array = [area]
    if not state.areas.is_empty(): areas.append(state.areas[0])
    var retained: Array[AABB] = []
    for window in areas: retained.append((window as AABB).grow(STEP_MARGIN))
    for i in state.parts.keys():
        var bounds: AABB = state.parts[i].bounds
        if not retained[0].intersects(bounds) and (retained.size()==1 or not retained[1].intersects(bounds)):
            state.parts[i].node.queue_free()
            state.parts.erase(i)
    state.areas=areas
    state.ready=true
    state.building=false
    state.pending_area=AABB()
    state.revision=int(state.get("revision",0))+1
    return true

func _index_walk_records(records: Array,budget: RefCounted) -> Dictionary:
    var cells: Dictionary={}
    var bounds_by_record: Dictionary={}
    var long_records: Array[int]=[]
    for i in records.size():
        if i%128==0 and not await budget.checkpoint(): return {}
        var record: Dictionary=records[i]
        # Never turn an exact retained trimesh or an active native shape into a box.
        if record.kind=="native_static" or bool(record.get("native_active",false)): continue
        var bounds:=AABB(v(record.bounds[0]),v(record.bounds[1]))
        bounds_by_record[i]=bounds
        var first:=floori(bounds.position.z/REGION_CELL)
        var last:=floori(bounds.end.z/REGION_CELL)
        if last-first>48:
            long_records.append(i)
            continue
        for slot in range(first,last+1):
            if not cells.has(slot): cells[slot]=[]
            cells[slot].append(i)
    return {"cells":cells,"bounds":bounds_by_record,"long_records":long_records}

static func region_cell(root: Node3D,point: Vector3) -> Vector3i:
    return Vector3i((root.to_local(point)/REGION_CELL).round())

func _has_region(state: Dictionary, area: AABB) -> bool:
    for window in state.get("areas",[]):
        if (window as AABB).encloses(area): return true
    return false

func covers(root: Node3D, point: Vector3, margin: float=STEP_MARGIN) -> bool:
    if not is_instance_valid(root): return false
    if root.has_meta("metro_walk_lite_train"):
        var state: Dictionary=root.get_meta("metro_walk_lite_train")
        var bounds: AABB=state.bounds
        return bounds.grow(.20).has_point(root.to_local(point))
    var state: Dictionary=root.get_meta("metro_walk_lite_region",{})
    if not bool(state.get("ready",false)): return false
    var local := root.to_local(point)
    for window in state.areas:
        if (window as AABB).grow(-margin).has_point(local): return true
    return false

func region_reason(root: Node3D,point: Vector3,margin: float=STEP_MARGIN) -> String:
    if not is_instance_valid(root): return "station_not_resident"
    var data: Dictionary=root.get_meta("metro_walk_lite_data",{})
    if not bool(data.get("floor_verified",false)): return "station_physics_missing"
    if covers(root,point,margin): return ""
    var state: Dictionary=root.get_meta("metro_walk_lite_region",{})
    return "walk_region_building" if bool(state.get("building",false)) else "walk_region_outside_coverage"

func region_snapshot(root: Node3D,point: Vector3) -> Dictionary:
    if not is_instance_valid(root): return {"reason":"station_not_resident"}
    var state: Dictionary = root.get_meta("metro_walk_lite_region",{})
    return {"station":str(root.get("station_id")),"local":str(root.to_local(point)),
        "section":str(region_cell(root,point)),"reason":region_reason(root,point),
        "ready_areas":str(state.get("areas",[])),"pending_area":str(state.get("pending_area",AABB())),
        "revision":int(state.get("revision",0))}

static func portal_for(door: Dictionary) -> Dictionary:
    var car: Node3D=door.car
    var state: Dictionary=car.get_meta("metro_walk_lite_train",{})
    return state.get("portals_by_id",{}).get(door.id,{})

static func portal_reason(layout: RefCounted,door: Dictionary) -> String:
    if not layout.platform_selected or not layout.usable(door): return "door_not_open_on_platform"
    var portal:=portal_for(door)
    if portal.is_empty(): return "door_physics_missing"
    var body:=portal.blocker.get_parent() as CollisionObject3D
    if not is_instance_valid(body) or not body.is_inside_tree() or (body.collision_layer & TRAIN)==0: return "door_physics_inactive"
    if int(portal.get("applied_revision",-1))!=int(layout.platform_revision): return "door_physics_pending"
    if not bool(portal.get("opened",false)): return str(portal.get("reason","door_physics_closed"))
    if not portal.blocker.disabled or portal.bridge.disabled: return "door_physics_closed"
    return ""

static func matches_portal(door: Dictionary,previous: Vector3,point: Vector3,radius: float) -> bool:
    var car: Node3D=door.car
    var a:=car.to_local(previous)
    var b:=car.to_local(point)
    var marker: Vector3=door.marker.position
    if absf(b.z-marker.z)>0.73 or absf(b.y-marker.y)>0.65: return false
    var side: float=float(door.side)
    return b.x*side>0.0 and maxf(a.x*side,b.x*side)+radius>=1.10

static func approaches_portal(door: Dictionary,previous: Vector3,point: Vector3,radius: float) -> bool:
    var car: Node3D=door.car
    var a:=car.to_local(previous)
    var b:=car.to_local(point)
    var side: float=float(door.side)
    # A platform-side step parallel to the train does not use a doorway.
    return (absf(a.x-b.x)>.001 and minf(a.x*side,b.x*side)<=absf(door.marker.position.x)+radius
            and matches_portal(door,previous,point,radius))

func _box(parent: Node3D, name: String, center: Vector3, size: Vector3) -> CollisionShape3D:
    var collision:=CollisionShape3D.new()
    collision.name=name
    var shape:=BoxShape3D.new()
    shape.size=size.max(Vector3.ONE*0.02)
    collision.shape=shape
    collision.position=center
    parent.add_child(collision)
    return collision

func prepare_train(service: Node) -> bool:
    var layout=service.line.passengers.layout
    for car in layout.cars:
        if car.has_meta("metro_walk_lite_train"): continue
        var doors: Array=layout.doors.filter(func(d):return d.car==car)
        # Static interior bounds work without the removed mesh-door scanner.
        # Cab entry/exit is handled by the independent authored-marker adapter.
        if doors.is_empty():
            var seats: Array=layout.places.filter(func(p): return p.car==car)
            var lo_static: float=-8.0
            var hi_static: float=8.0
            if not seats.is_empty():
                lo_static=INF
                hi_static=-INF
                for place in seats:
                    lo_static=minf(lo_static,float(place.position.z)-0.7)
                    hi_static=maxf(hi_static,float(place.position.z)+0.7)
            var floor_static: float=1.033
            var body_static:=AnimatableBody3D.new()
            body_static.name="LightCarConstraints"
            body_static.sync_to_physics=false
            body_static.collision_layer=TRAIN
            body_static.collision_mask=0
            body_static.set_meta("metro_native_walk",true)
            _box(body_static,"SaloonFloor",Vector3(0,floor_static-0.07,(lo_static+hi_static)*0.5),Vector3(2.7,0.14,hi_static-lo_static))
            for end in [lo_static,hi_static]:
                _box(body_static,"EndPartition",Vector3(0,floor_static+1.1,end),Vector3(2.7,2.2,0.12))
            car.add_child(body_static)
            car.set_meta("metro_walk_lite_train",{"body":body_static,"floor":floor_static,"bounds":AABB(Vector3(-1.34,floor_static,lo_static),Vector3(2.68,2.2,hi_static-lo_static)),"portals":[]})
            continue
        var lo:=INF
        var hi:=-INF
        for door in doors:
            lo=minf(lo,door.marker.position.z-0.95)
            hi=maxf(hi,door.marker.position.z+0.95)
        for place in layout.places:
            if place.car!=car: continue
            lo=minf(lo,float(place.position.z)-0.45)
            hi=maxf(hi,float(place.position.z)+0.45)
        var floor: float=float(doors[0].marker.position.y)
        var body:=AnimatableBody3D.new()
        body.name="LightCarConstraints"
        body.sync_to_physics=false
        body.collision_layer=TRAIN
        body.collision_mask=0
        body.set_meta("metro_native_walk",true)
        # Assemble the small constraint hierarchy off-tree, then attach once.
        # No meshes, passenger doors or their animations are rebuilt here.
        _box(body,"SaloonFloor",Vector3(0,floor-0.07,(lo+hi)*0.5),Vector3(2.7,0.14,hi-lo))
        for end in [lo,hi]: _box(body,"EndPartition",Vector3(0,floor+1.1,end),Vector3(2.7,2.2,0.12))
        var portals: Array=[]
        var portals_by_id: Dictionary={}
        for side in [-1,1]:
            var openings: Array=doors.filter(func(d):return int(d.side)==side)
            openings.sort_custom(func(a,b):return a.marker.position.z<b.marker.position.z)
            var cursor: float=lo
            for door in openings:
                var z: float=door.marker.position.z
                if z-0.73>cursor:
                    _box(body,"SideWall",Vector3(side*1.34,floor+1.1,(cursor+z-0.73)*0.5),Vector3(0.12,2.2,z-0.73-cursor))
                var blocker: CollisionShape3D=_box(body,"PassengerDoorBlocker",Vector3(side*1.34,floor+1.1,z),Vector3(0.12,2.2,1.46))
                var bridge: CollisionShape3D=_box(body,"DoorGapSupport",Vector3(side*1.7,floor-0.06,z),Vector3(1.3,0.10,1.32))
                bridge.disabled=true
                var portal: Dictionary={"door":door,"blocker":blocker,"bridge":bridge}
                portals.append(portal)
                portals_by_id[door.id]=portal
                cursor=z+0.73
            if hi>cursor: _box(body,"SideWall",Vector3(side*1.34,floor+1.1,(cursor+hi)*0.5),Vector3(0.12,2.2,hi-cursor))
        for place in layout.places:
            if place.car!=car or not place.seated: continue
            _box(body,"OriginalSeatLimit",Vector3(place.position.x,(floor+float(place.height))*0.5,place.position.z),Vector3(0.53,maxf(0.15,float(place.height)-floor),0.52))
        car.add_child(body)
        car.set_meta("metro_walk_lite_train",{"body":body,"floor":floor,"bounds":AABB(Vector3(-1.34,floor,lo),Vector3(2.68,2.2,hi-lo)),"portals":portals,"portals_by_id":portals_by_id})
    _door_geometry_state=Vector3i(-1,-1,-1)
    update_doors(service)
    return true

func update_doors(service: Node) -> void:
    var layout=service.line.passengers.layout
    var mask: int=0
    if absf(float(service.train.speed))<.05 and layout.platform_selected:
        mask=layout.open_side_mask()
    var geometry:=Vector3i(layout.platform_revision if mask!=0 else -1,mask,layout.cars.size())
    if _door_layout==layout and geometry==_door_geometry_state: return
    _door_layout=layout
    _door_geometry_state=geometry
    for car in layout.cars:
        var state: Dictionary=car.get_meta("metro_walk_lite_train",{})
        if state.is_empty(): continue
        for portal in state.portals:
            var door: Dictionary=portal.door
            var revision: int=layout.platform_revision if mask!=0 else -1
            var opened: bool=mask!=0 and layout.usable(door)
            var reason: String="door_not_open_on_platform"
            if opened:
                var outside: Vector3=car.to_local(layout.landing(door,0.80))
                var inner:=Vector3(float(door.side)*1.10,float(state.floor),door.marker.position.z)
                var outer:=Vector3(outside.x,outside.y,inner.z)
                var run: Vector3=outer-inner
                var reachable: bool=run.x*float(door.side)>.05 and absf(run.y)<=absf(run.x)*tan(deg_to_rad(48.0))
                opened=reachable
                reason="" if reachable else "door_support_geometry_invalid"
                if reachable:
                    # Align the top surface to the two floor datums. Thickness
                    # extends down along the surface normal, including on a slope.
                    var tilt:=atan(run.y/run.x)
                    var size:=Vector3(run.length(),0.10,1.32)
                    var centre: Vector3=(inner+outer)*.5-Vector3.UP.rotated(Vector3.BACK,tilt)*size.y*.5
                    portal["support"]={"size":size,"centre":centre,"tilt":tilt}
            if portal.get("opened",null)!=opened or int(portal.get("revision",-2))!=revision:
                portal.opened=opened
                portal.revision=revision
                portal.reason=reason
                _queue_door_collision(portal)

func _queue_door_collision(portal: Dictionary) -> void:
    if not is_instance_valid(portal.blocker): return
    var blocker: CollisionShape3D=portal.blocker
    _door_updates[blocker.get_instance_id()]=portal
    if not _door_flush_queued:
        _door_flush_queued=true
        call_deferred("_flush_door_collisions")

func _flush_door_collisions() -> void:
    var pending := _door_updates
    _door_updates={}
    _door_flush_queued=false
    for portal in pending.values():
        if not is_instance_valid(portal.blocker) or not is_instance_valid(portal.bridge): continue
        var opened: bool=portal.opened
        var blocker: CollisionShape3D=portal.blocker
        var bridge: CollisionShape3D=portal.bridge
        if opened:
            var support: Dictionary=portal.support
            var shape := bridge.shape as BoxShape3D
            if not shape.size.is_equal_approx(support.size): shape.size=support.size
            if not bridge.position.is_equal_approx(support.centre): bridge.position=support.centre
            if not is_equal_approx(bridge.rotation.z,float(support.tilt)): bridge.rotation.z=float(support.tilt)
        if blocker.disabled!=opened: blocker.disabled=opened
        if bridge.disabled==opened: bridge.disabled=not opened
        portal.applied_revision=portal.revision
