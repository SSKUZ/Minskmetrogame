extends RefCounted
## Generic configuration adapter. Extend for other initialisation contracts,
## rather than changing the geometry compiler or a station's source generator.
const Walk = preload("res://modules/gameplay/walk_lite.gd")
const Stairs = preload("res://tools/station_converter/stair_collisions.gd")

func initialize(root: Node3D, config: Dictionary, tree: SceneTree) -> bool:
    tree.root.add_child(root)
    # Includes deferred contact-rail replacement in the current Station Base.
    # An asynchronous module may expose its existing BuildBudget via metadata.
    await tree.process_frame
    await tree.process_frame
    var work = root.get_meta("metro_line_work") if root.has_meta("metro_line_work") else null
    if work!=null:
        var deadline: int = Time.get_ticks_msec()+180000
        while work.pending.has(root.get_instance_id()):
            if Time.get_ticks_msec()>deadline: return false
            await tree.process_frame
        work.release_sources()
    return root.is_node_ready()

func capture(root: Node3D, config: Dictionary) -> Dictionary:
    var state: Dictionary = {}
    for path in config.get("runtime_state",{}):
        var node := root.get_node_or_null(NodePath(path))
        if node==null: return {"ready":false,"error":"RUNTIME_STATE_NODE_MISSING: "+str(path)}
        var fields: Dictionary = {}
        for property in config.runtime_state[path]:
            fields[property] = node.get(property)
        state[path] = fields
    return {"ready":true,"state":state}

func navigation(root: Node3D, config: Dictionary) -> Dictionary:
    var marker := root.get_node_or_null(NodePath(config.get("platform_marker","PassengerAnchors/PlatformCentre"))) as Node3D
    if marker==null: return {}
    var center := root.to_local(marker.global_position)
    var proof: Dictionary = {}
    var envelope := AABB()
    var found := false
    var best_area := 0.0
    var inverse := root.global_transform.affine_inverse()
    for body in root.find_children("*","StaticBody3D",true,false):
        for hit in body.get_children():
            if not hit is CollisionShape3D or hit.disabled: continue
            var bounds := AABB()
            var kind := "box"
            if hit.shape is BoxShape3D:
                bounds=AABB(-hit.shape.size*0.5,hit.shape.size)
            elif hit.shape is ConcavePolygonShape3D:
                var faces: PackedVector3Array=hit.shape.get_faces()
                if faces.is_empty(): continue
                bounds=AABB(faces[0],Vector3.ZERO)
                for vertex in faces: bounds=bounds.expand(vertex)
                kind="native_static"
            else: continue
            var frame: Transform3D=inverse*hit.global_transform
            var box: AABB=frame*bounds
            if box.size.x<0.7 or box.size.z<1.0 or box.size.y>0.4 or absf(box.end.y-center.y)>0.15: continue
            envelope=envelope.merge(box) if found else box
            found=true
            if box.size.x*box.size.z<=best_area: continue
            best_area=box.size.x*box.size.z
            proof=Walk.box_record(bounds,frame,"existing_physical_box" if kind=="box" else "existing_physical_trimesh")
            proof["kind"]=kind
            proof["bounds"]=[Walk.array3(box.position),Walk.array3(box.size)]
            proof["native_active"]=true
    if not found: return {}
    # Only navigation uses the envelope. The real slab/trimesh remains the
    # floor collider; no physical bounding box fills wells or open passages.
    return {"height":center.y,"area":[envelope.position.x,envelope.position.z,envelope.size.x,envelope.size.z],
        "walk":[envelope.position.x+0.35,envelope.position.z+0.35,envelope.size.x-0.7,envelope.size.z-0.7],
        "obstacles":[],"native_slab_record":proof}

func prepare_collisions(root: Node3D, config: Dictionary) -> Dictionary:
    # Source-sized furniture shapes declared by the module adapter, independent
    # of merged render banks. No aggregate bounds or replacement visual models.
    for description in config.get("physical_boxes",[]):
        var body := StaticBody3D.new()
        body.name = "PreparedSource_"+str(description.id)
        body.position = Walk.v(description.position)
        body.collision_layer = Walk.WORLD
        body.collision_mask = 0
        body.set_meta("portable_collision",description)
        var shape := BoxShape3D.new()
        shape.size = Walk.v(description.size)
        var hit := CollisionShape3D.new()
        hit.shape=shape
        body.add_child(hit)
        root.add_child(body)
    var bounds: Dictionary = {}
    var inverse := root.global_transform.affine_inverse()
    for body in root.find_children("*","StaticBody3D",true,false):
        if body.collision_layer==0: continue
        body.collision_layer |= Walk.WORLD
        body.disable_mode = CollisionObject3D.DISABLE_MODE_KEEP_ACTIVE
        for hit in body.get_children():
            if not hit is CollisionShape3D or hit.disabled: continue
            var size := Vector3.ZERO
            if hit.shape is BoxShape3D: size=hit.shape.size
            elif hit.shape is CylinderShape3D: size=Vector3(hit.shape.radius*2,hit.shape.height,hit.shape.radius*2)
            if size==Vector3.ZERO: continue
            var box: AABB = inverse*hit.global_transform*AABB(-size*0.5,size)
            bounds[str(box.position.snapped(Vector3.ONE*0.001))+str(box.size.snapped(Vector3.ONE*0.001))] = true
    root.set_meta("android_native_collision_bounds",bounds)
    root.set_meta("android_native_collision_world",true)
    var nav := navigation(root,config)
    if nav.is_empty(): return {"ready":false,"error":"SOURCE_PLATFORM_NOT_CONFIRMED"}
    var walker := Walk.new()
    var data: Dictionary = await walker.describe_station(root,nav)
    if not Walk.verify_floor(data):
        data.get("records",[]).append(nav.native_slab_record)
    if not Walk.verify_floor(data): return {"ready":false,"error":"SOURCE_WALKING_FLOOR_NOT_CONFIRMED"}
    var flights: Array = config.get("stair_flights",[])
    if config.has("stair_layout"):
        var layout: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(config.stair_layout))
        var datum: Dictionary = config.stair_datum
        flights = Stairs.from_layout(layout,Vector3(float(datum.x),float(datum.y),0),str(config.tread_body_pattern))
    var rules: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://modules/gameplay/gameplay_rules.json"))
    var player_rules: Dictionary = rules.get("walking",{})
    var result := Stairs.apply(root,flights,data,float(player_rules.get("max_slope_degrees",48.0)))
    if not result.ready: return result
    # Bake primitive shape resources/poses, but retain the existing bounded
    # walking-region activator. Android need not keep every collision active.
    for record in data.records:
        if record.get("native_active",false) or record.kind=="native_static": continue
        var shape: Shape3D
        if record.kind=="capsule":
            var capsule := CapsuleShape3D.new()
            capsule.radius=float(record.radius);capsule.height=float(record.height)
            shape=capsule
        elif record.kind=="cylinder":
            var cylinder := CylinderShape3D.new()
            cylinder.radius=float(record.radius);cylinder.height=float(record.height)
            shape=cylinder
        else:
            var box := BoxShape3D.new()
            box.size=Walk.v(record.size).max(Vector3.ONE*0.015)
            shape=box
        var pose: Transform3D=Walk.decode(record.pose)
        var scale:=Vector3(pose.basis.x.length(),pose.basis.y.length(),pose.basis.z.length())
        if shape is BoxShape3D: shape.size*=scale
        elif shape is CylinderShape3D or shape is CapsuleShape3D:
            shape.radius*=maxf(scale.x,scale.z);shape.height*=scale.y
        record["prepared_shape"]=shape
        record["prepared_pose"]=Transform3D(pose.basis.orthonormalized(),pose.origin)
    if config.has("bench_seats"):
        data["bench_seats"]=config.bench_seats.duplicate(true)
    if config.get("bake_navigation",false):
        # Bake existing physical footprints for the existing flat NPC navigator.
        # Keep each rectangle separate: merging L-shaped/disconnected geometry
        # would close an otherwise open passage. Concave render skins are NOT
        # represented by their encompassing box.
        var obstacles: Array=[]
        var floor_y: float=float(nav.height)
        for record in data.records:
            if record.kind=="native_static" and not record.get("convex",false): continue
            var box := AABB(Walk.v(record.bounds[0]),Walk.v(record.bounds[1]))
            if box.end.y<=floor_y+0.16 or box.position.y>=floor_y+1.6: continue
            if box.size.x<0.12 or box.size.z<0.12: continue
            obstacles.append([box.position.x,box.position.z,box.size.x,box.size.z])
        data.navigation["obstacles"]=obstacles
    root.remove_meta("android_native_collision_bounds")
    root.set_meta("metro_walk_lite_data",data)
    return {"ready":true,"stairs":result.flights}

func freeze(root: Node3D, config: Dictionary) -> void:
    var nodes: Array[Node] = [root]
    nodes.append_array(root.find_children("*","",true,false))
    for node in nodes:
        var script: Script = node.get_script()
        if script==null: continue
        if script.resource_path in config.get("guarded_scripts",[]):
            node.set_meta("metro_prepared_static",true)
        if script.resource_path in config.get("construction_scripts",[]):
            node.set_script(null)
