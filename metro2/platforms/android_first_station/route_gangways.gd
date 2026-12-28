extends Node3D
## Private instance adaptation of the AUTHORED classic-intercar-end doors.
## The native GLBs remain unchanged. Extract/open their own door triangles with
## the existing portal clipper; do not substitute a model or teleport a player.
const Clipper = preload("res://modules/tunnel_connector/portal_geometry.gd")
var owner_route: Node3D
var links: Array[Dictionary] = []
var error_message := ""
var clipper: RefCounted = Clipper.new()

func prepare(route: Node3D) -> bool:
    owner_route = route
    process_priority = -8
    var cars: Array = route.train.layout.cars
    for i in range(cars.size()-1):
        var a: Node3D = _end(cars[i],true)
        var b: Node3D = _end(cars[i+1],false)
        if a==null or b==null:
            error_message = "AUTHORED_INTERCAR_END_MISSING: "+str(i)
            return false
        if a.global_position.distance_to(b.global_position)>2.0:
            error_message = "INTERCAR_COUPLING_GEOMETRY_MISMATCH: "+str(i)
            return false
        for pair in [[cars[i],a],[cars[i+1],b]]:
            var state: Dictionary = pair[0].get_meta("metro_walk_lite_train")
            if not await _open_original_door(pair[0],pair[1],float(state.floor),float(route.host.rules.walking.height)):
                return false
            _extend_native_floor(pair[0],pair[1])
        var body := AnimatableBody3D.new()
        body.name = "OriginalGangwayPassage%d" % i
        body.sync_to_physics = false
        body.collision_layer = 1<<17
        body.collision_mask = 0
        add_child(body)
        for part in ["Floor","Left","Right"]:
            var collision := CollisionShape3D.new()
            collision.name = part
            collision.shape = BoxShape3D.new()
            body.add_child(collision)
        links.append({"a":a,"b":b,"car_a":cars[i],"car_b":cars[i+1],"body":body,"width":0.735})
    _physics_process(0)
    await get_tree().physics_frame
    return links.size()==3

func prepare_source_geometry(layout: RefCounted, walking_height: float) -> bool:
    # CI runs the same native clipper before batching. The route still creates
    # and owns the passage collisions and hinge operation when a trip starts.
    for i in range(layout.cars.size()-1):
        for pair in [[layout.cars[i],true],[layout.cars[i+1],false]]:
            var car: Node3D = pair[0]
            var frame := _end(car,pair[1])
            var doors: Array = layout.doors.filter(func(door): return door.car == car)
            if frame == null or doors.is_empty():
                error_message = "AUTHORED_INTERCAR_END_MISSING: "+str(i)
                return false
            if not await _open_original_door(car,frame,doors[0].marker.position.y,walking_height):
                return false
    return true

func _end(car: Node3D, high: bool) -> Node3D:
    var candidates: Array[Node3D] = []
    for node in car.find_children("*","Node3D",true,false):
        var label: String = str(node.name).to_lower().replace("_","-")
        if label.begins_with("classic-intercar-end") or bool(node.get_meta("intercarEnd",false)):
            candidates.append(node)
    candidates.sort_custom(func(a,b):return a.global_position.z<b.global_position.z)
    if candidates.is_empty(): return null
    return candidates[-1] if high else candidates[0]

func _extend_native_floor(car: Node3D, end: Node3D) -> void:
    var state: Dictionary = car.get_meta("metro_walk_lite_train")
    var box: AABB = state.bounds
    var z: float = car.to_local(end.global_position).z
    var lo: float = minf(box.position.z,z)
    var hi: float = maxf(box.end.z,z)
    var body: Node3D = state.body
    var floor := body.get_node("SaloonFloor") as CollisionShape3D
    floor.position.z = (lo+hi)*0.5
    floor.shape.size.z = hi-lo
    var chosen: CollisionShape3D
    var separation := INF
    for node in body.get_children():
        if not node is CollisionShape3D or not str(node.name).begins_with("EndPartition"): continue
        var distance: float = absf(node.position.z-z)
        if distance<separation:
            separation = distance
            chosen = node
    if chosen!=null:
        chosen.set_deferred("disabled",true)
        for side in [-1,1]:
            var jamb := CollisionShape3D.new()
            var shape := BoxShape3D.new()
            shape.size = Vector3((2.7-0.735)*0.5,2.2,0.12)
            jamb.shape = shape
            jamb.position = Vector3(float(side)*(0.735*0.5+shape.size.x*0.5),float(state.floor)+1.1,z)
            body.add_child(jamb)
    state.bounds = AABB(Vector3(box.position.x,box.position.y,lo),Vector3(box.size.x,box.size.y,hi-lo))

func _open_original_door(car: Node3D, frame: Node3D, floor: float, walking_height: float) -> bool:
    if frame.has_meta("android_original_door_open"): return true
    # Width comes from the source GLB classic-intercar-end doorClearWidth.
    # Height clears the unchanged native character, retaining the header/frame.
    var width := 0.735
    var height: float = walking_height+0.12
    var volume := AABB(Vector3(-width*0.5,floor+0.01,-0.12),Vector3(width,height,0.24))
    var planes: Array[Plane] = []
    for axis in range(3):
        var normal := Vector3.ZERO
        normal[axis] = 1
        planes.append(Plane(normal,volume.end[axis]))
        planes.append(Plane(-normal,-volume.position[axis]))
    var pivot := Node3D.new()
    pivot.name = "OriginalIntercarDoorHinge"
    frame.add_child(pivot)
    pivot.position = Vector3(-width*0.5,floor,0)
    var extracted := 0
    var candidates: Array[Node] = car.find_children("*","MeshInstance3D",true,false)
    for candidate in candidates:
        var source := candidate as MeshInstance3D
        if source.mesh==null or source.skin!=null or not source.visible: continue
        var pose: Transform3D = frame.global_transform.affine_inverse()*source.global_transform
        if not (pose*source.get_aabb()).intersects(volume): continue
        var kept := ArrayMesh.new()
        var opened := ArrayMesh.new()
        var changed := false
        for surface in range(source.mesh.get_surface_count()):
            var arrays: Array = source.mesh.surface_get_arrays(surface)
            var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
            var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] if arrays[Mesh.ARRAY_INDEX]!=null else PackedInt32Array()
            var count: int = vertices.size() if indices.is_empty() else indices.size()
            var rest := SurfaceTool.new()
            var leaf := SurfaceTool.new()
            rest.begin(Mesh.PRIMITIVE_TRIANGLES)
            leaf.begin(Mesh.PRIMITIVE_TRIANGLES)
            var rest_count := 0
            var leaf_count := 0
            for i in range(0,count,3):
                var polygon: Array = []
                for k in range(3):
                    var index: int = i+k if indices.is_empty() else indices[i+k]
                    var record := {"p":pose*vertices[index]}
                    for channel in [Mesh.ARRAY_NORMAL,Mesh.ARRAY_TEX_UV,Mesh.ARRAY_TEX_UV2,Mesh.ARRAY_COLOR]:
                        if arrays[channel]!=null and not arrays[channel].is_empty(): record[channel]=arrays[channel][index]
                    if record.has(Mesh.ARRAY_NORMAL): record[Mesh.ARRAY_NORMAL]=(pose.basis.inverse().transposed()*record[Mesh.ARRAY_NORMAL]).normalized()
                    if arrays[Mesh.ARRAY_TANGENT]!=null and not arrays[Mesh.ARRAY_TANGENT].is_empty():
                        var tangents: PackedFloat32Array = arrays[Mesh.ARRAY_TANGENT]
                        var tangent: Vector3 = (pose.basis*Vector3(tangents[index*4],tangents[index*4+1],tangents[index*4+2])).normalized()
                        record[Mesh.ARRAY_TANGENT] = Vector4(tangent.x,tangent.y,tangent.z,tangents[index*4+3])
                    polygon.append(record)
                var inside: Array = polygon
                for plane in planes: inside=clipper._clip(inside,plane,true)
                if inside.size()>=3:
                    changed = true
                    leaf_count += _emit(leaf,inside)
                    for piece in clipper._subtract(polygon,planes): rest_count+=_emit(rest,piece)
                else:
                    rest_count += _emit(rest,polygon)
                if i%6144==0: await get_tree().process_frame
            var material: Material = source.get_active_material(surface)
            if rest_count>0:
                rest.index()
                rest.commit(kept)
                kept.surface_set_material(kept.get_surface_count()-1,material)
            if leaf_count>0:
                leaf.index()
                leaf.commit(opened)
                opened.surface_set_material(opened.get_surface_count()-1,material)
        if not changed: continue
        source.mesh = kept
        for surface in range(kept.get_surface_count()): source.set_surface_override_material(surface,null)
        source.global_transform = frame.global_transform
        _rebind_material_frame(source,car)
        if kept.get_surface_count()==0: source.hide()
        var door := MeshInstance3D.new()
        door.name = "ExtractedOriginalIntercarDoor"
        door.mesh = opened
        door.layers = source.layers
        pivot.add_child(door)
        door.position = -pivot.position
        extracted += opened.get_surface_count()
    if extracted==0:
        pivot.queue_free()
        error_message = "ORIGINAL_INTERCAR_DOOR_GEOMETRY_UNRESOLVED: "+str(car.name)
        return false
    pivot.rotation.y = 0.0 # Original doors stay closed until passenger interaction.
    for door in pivot.get_children(): _rebind_material_frame(door,car)
    frame.set_meta("android_original_door_open",true)
    return true

func _emit(tool: SurfaceTool, polygon: Array) -> int:
    var count := 0
    for i in range(1,polygon.size()-1):
        for record in [polygon[0],polygon[i],polygon[i+1]]:
            if record.has(Mesh.ARRAY_NORMAL): tool.set_normal(record[Mesh.ARRAY_NORMAL])
            if record.has(Mesh.ARRAY_TEX_UV): tool.set_uv(record[Mesh.ARRAY_TEX_UV])
            if record.has(Mesh.ARRAY_TEX_UV2): tool.set_uv2(record[Mesh.ARRAY_TEX_UV2])
            if record.has(Mesh.ARRAY_COLOR): tool.set_color(record[Mesh.ARRAY_COLOR])
            if record.has(Mesh.ARRAY_TANGENT):
                var tangent: Vector4 = record[Mesh.ARRAY_TANGENT]
                tool.set_tangent(Plane(Vector3(tangent.x,tangent.y,tangent.z).normalized(),tangent.w))
            tool.add_vertex(record.p)
            count += 1
    return count

func _rebind_material_frame(mesh: MeshInstance3D, car: Node3D) -> void:
    for surface in range(mesh.mesh.get_surface_count()):
        var original: Material = mesh.get_active_material(surface)
        if original is ShaderMaterial and typeof(original.get_shader_parameter("mesh_to_car"))==TYPE_TRANSFORM3D:
            var material := original.duplicate() as ShaderMaterial
            material.set_shader_parameter("mesh_to_car",car.global_transform.affine_inverse()*mesh.global_transform)
            mesh.set_surface_override_material(surface,material)

func _physics_process(_delta: float) -> void:
    var passenger: Node3D = owner_route.host.player if is_instance_valid(owner_route.host.player) else null
    for link in links:
        for frame in [link.a, link.b]:
            var hinge := frame.get_node_or_null("OriginalIntercarDoorHinge") as Node3D
            if hinge != null:
                var nearby: bool = passenger != null and passenger.global_position.distance_to(frame.global_position) < 1.65
                hinge.rotation.y = move_toward(hinge.rotation.y, PI * 0.5 if nearby else 0.0, _delta * 2.5)
        var floor: float = float(link.car_a.get_meta("metro_walk_lite_train").floor)
        var a: Vector3 = link.a.to_global(Vector3(0,floor,0))
        var b: Vector3 = link.b.to_global(Vector3(0,floor,0))
        var tangent: Vector3 = (b-a).normalized()
        var right: Vector3 = Vector3.UP.cross(tangent).normalized()
        var body: Node3D = link.body
        body.global_transform = Transform3D(Basis(right,tangent.cross(right).normalized(),tangent),(a+b)*0.5)
        var length: float = a.distance_to(b)+0.16
        var floor_shape := body.get_node("Floor") as CollisionShape3D
        floor_shape.shape.size = Vector3(float(link.width),0.12,length)
        floor_shape.position.y = -0.06
        for side in [-1,1]:
            var wall := body.get_node("Left" if side<0 else "Right") as CollisionShape3D
            wall.shape.size = Vector3(0.06,2.1,length)
            wall.position = Vector3(float(side)*(float(link.width)+0.06)*0.5,1.05,0)

func covers(point: Vector3) -> bool:
    for link in links:
        var local: Vector3 = link.body.to_local(point)
        var floor_shape: CollisionShape3D = link.body.get_node("Floor")
        if absf(local.x)<float(link.width)*0.5 and local.z>=-floor_shape.shape.size.z*0.5 and local.z<=floor_shape.shape.size.z*0.5 and local.y>-0.15 and local.y<2.1:
            return true
    return false

func transfer() -> bool:
    var player: CharacterBody3D = owner_route.host.player
    if not is_instance_valid(player) or not is_instance_valid(player.aboard): return false
    for link in links:
        if player.aboard!=link.car_a and player.aboard!=link.car_b: continue
        if not covers(player.global_position): continue
        var z: float = link.body.to_local(player.global_position).z
        var next: Node3D = link.car_b if z>0 else link.car_a
        if next!=player.aboard:
            var velocity: Vector3 = player.velocity
            player.attach_car(next)
            player.velocity = velocity
        return true
    return false
