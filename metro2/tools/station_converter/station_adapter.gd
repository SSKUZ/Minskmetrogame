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

static func remove_lower_escalator_proxies(data: Dictionary) -> Dictionary:
    # The source provides one inclined box and two flat comb landings per lane.
    # MovingGroovedTreads is animated render geometry. Its legacy box records
    # were layered on top of the continuous native support at runtime.
    var paths := ["lowerescalator1/movinggroovedtreads","lowerescalator2/movinggroovedtreads"]
    var envelopes: Dictionary = {}
    var counts: Dictionary = {}
    var records: Array = data.records
    for record in records:
        var label: String = str(record.label)
        if not paths.has(label) or record.kind!="box" or bool(record.get("native_active",false)): continue
        var bounds := AABB(Walk.v(record.bounds[0]),Walk.v(record.bounds[1]))
        envelopes[label]=(envelopes[label] as AABB).merge(bounds) if envelopes.has(label) else bounds
        counts[label]=int(counts.get(label,0))+1
    for label in paths:
        if not envelopes.has(label) or not _has_lower_escalator_support(envelopes[label],records):
            return {"ready":false,"error":"LOWER_ESCALATOR_NATIVE_SUPPORT_UNCONFIRMED","lane":label}
    data.records=records.filter(func(record: Dictionary):
        return record.kind!="box" or bool(record.get("native_active",false)) or not counts.has(str(record.label)))
    return {"ready":true,"removed_visual_treads":int(counts[paths[0]])+int(counts[paths[1]])}

static func _has_lower_escalator_support(treads: AABB,records: Array) -> bool:
    var ranges: Array[Vector2] = []
    var slope := false
    var upper := false
    var lower := false
    for record in records:
        if record.kind!="box" or str(record.label)!="existing_physical_box" or not bool(record.get("native_active",false)): continue
        var bounds := AABB(Walk.v(record.bounds[0]),Walk.v(record.bounds[1]))
        var size := Walk.v(record.size)
        if absf(size.y-.12)>.015 or absf(bounds.position.x-treads.position.x)>.02 or absf(bounds.size.x-treads.size.x)>.02:
            continue
        if bounds.position.z>treads.end.z or bounds.end.z<treads.position.z: continue
        var tilt := absf(Walk.decode(record.pose).basis.z.normalized().y)
        if tilt>.2:
            if bounds.size.z<treads.size.z*.8: continue
            slope=true
        elif tilt<.01 and bounds.size.z<1.0:
            lower=lower or absf(bounds.position.z-treads.position.z)<.06
            upper=upper or absf(bounds.end.z-treads.end.z)<.06
        else: continue
        ranges.append(Vector2(bounds.position.z,bounds.end.z))
    if not slope or not upper or not lower: return false
    ranges.sort_custom(func(a: Vector2,b: Vector2): return a.x<b.x)
    var end := treads.position.z
    for interval in ranges:
        if interval.x>end+.06: return false
        end=maxf(end,interval.y)
    return end>=treads.end.z-.06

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


func patch_prepared(root: Node3D,config: Dictionary) -> Dictionary:
    # Patch retained physics/runtime resources; never re-run geometry construction
    # or mesh batching over an already converted station.
    var data: Dictionary=(root.get_meta("metro_walk_lite_data",{}) as Dictionary).duplicate(true)
    if data.is_empty() or not Walk.verify_floor(data): return {"ready":false,"error":"PREPARED_WALK_DATA_MISSING"}
    var inverse: Transform3D=root.global_transform.affine_inverse()
    var old_ramps: Array[AABB]=[]
    for body in root.find_children("*","StaticBody3D",true,false):
        if not body.has_meta("prepared_stair_flight"): continue
        for hit in body.get_children():
            if hit is CollisionShape3D and hit.shape is BoxShape3D:
                old_ramps.append(inverse*hit.global_transform*AABB(-hit.shape.size*.5,hit.shape.size))
        body.get_parent().remove_child(body)
        body.free()
    var kept: Array=[]
    var central:=AABB(Vector3(-8.40,1.34,34.0),Vector3(6.10,1.60,13.4))
    for record in data.records:
        var bounds:=AABB(Walk.v(record.bounds[0]),Walk.v(record.bounds[1]))
        var obsolete: bool=bool(record.get("prepared_stair_flight",false)) or bool(record.get("tz115_access_limit",false))
        for ramp in old_ramps:
            if bounds.position.distance_to(ramp.position)<.01 and bounds.size.distance_to(ramp.size)<.01: obsolete=true;break
        if obsolete: continue
        if str(config.module_id)=="mihalovo" and not record.get("native_active",false) and record.kind=="box" and central.intersects(bounds):
            var label: String=str(record.get("label",""))
            # Composite render bounds and old navigation envelopes are not
            # solid walls. Native shaft/walls/columns and small trim stay intact.
            if label.contains("vaultsections") or label=="prepared_navigation_obstacle" or (bounds.size.x>2.65 and bounds.size.z>3.0 and bounds.size.y>1.5): continue
        kept.append(record)
    data.records=kept
    var result: Dictionary=Stairs.apply(root,_prepared_flights(config),data,48.0)
    if not result.get("ready",false): return result
    _access_boundaries(root,config,data)
    if str(config.module_id)=="malinovka":
        _prepare_edge_guards(root,data)
        _restore_birdsong(root)
    if str(config.module_id)=="institut_kultury" and not root.get_meta("tz115_direction_signs_swapped",false):
        _swap_direction_finishes(root)
        root.set_meta("tz115_direction_signs_swapped",true)
    if config.get("bake_navigation",false):
        var obstacles: Array=[]
        var floor_y: float=float(data.navigation.height)
        for record in data.records:
            if record.kind=="native_static" and not record.get("convex",false): continue
            var bounds:=AABB(Walk.v(record.bounds[0]),Walk.v(record.bounds[1]))
            if bounds.end.y<=floor_y+.16 or bounds.position.y>=floor_y+1.6: continue
            if bounds.size.x<.12 or bounds.size.z<.12: continue
            obstacles.append([bounds.position.x,bounds.position.z,bounds.size.x,bounds.size.z])
        data.navigation.obstacles=obstacles
    root.set_meta("metro_walk_lite_data",data)
    return {"ready":true,"stairs":result.flights}

func _prepared_flights(config: Dictionary) -> Array:
    if not config.has("stair_layout"): return config.get("stair_flights",[])
    var layout: Dictionary=JSON.parse_string(FileAccess.get_file_as_string(config.stair_layout))
    var datum: Dictionary=config.stair_datum
    if layout.has("stair_geometry"):
        return Stairs.from_layout(layout,Vector3(float(datum.x),float(datum.y),0),str(config.tread_body_pattern))
    var normalized: Dictionary={"stair_geometry":{"steps":layout.stairs_per_end,"run_m":layout.stair_run_m,"rise_m":layout.stair_rise_m,"landing_m":layout.stair_landing_m,"width_m":layout.stair_width_m},"stairs":[]}
    var flights: Array=[]
    for index in range(layout.stairs.size()):
        var stair: Dictionary=layout.stairs[index].duplicate(true)
        stair.id=str(index)
        normalized.stairs=[stair]
        flights.append_array(Stairs.from_layout(normalized,Vector3(float(datum.x)+float(stair.get("centre_offset_x_m",0)),float(datum.y),0),str(config.tread_body_pattern)))
    return flights

func _restore_birdsong(root: Node3D) -> void:
    var bird: Node3D=root.get_node_or_null("SixCarvedColumnRobinSong") as Node3D
    if bird==null:
        bird=Node3D.new();bird.name="SixCarvedColumnRobinSong"
        bird.set_script(load("res://modules/stations/malinovka/column_birdsong.gd"))
        root.add_child(bird)
    var layout: Dictionary=JSON.parse_string(FileAccess.get_file_as_string("res://modules/stations/malinovka/art/station_layout.json"))
    var columns: Array[Vector3]=[]
    for row in layout.column_rows_relative_x_m:
        for z in layout.carved_column_z_m: columns.append(Vector3(-5.37+float(row),2.6805,float(z)))
    bird.set("columns",columns)
    bird.set_meta("metro_prepared_static",true)
    var state: Dictionary=root.get_meta("prepared_runtime_state",{})
    state["SixCarvedColumnRobinSong"]={"columns":columns}
    root.set_meta("prepared_runtime_state",state)

func _swap_direction_finishes(root: Node3D) -> void:
    for node in root.find_children("*","GeometryInstance3D",true,false):
        var mesh: Mesh=node.mesh if node is MeshInstance3D else (node.multimesh.mesh if node is MultiMeshInstance3D and node.multimesh!=null else null)
        if mesh==null: continue
        for surface in range(mesh.get_surface_count()):
            var paint: Material=node.get_active_material(surface) if node is MeshInstance3D else (node.material_override if node.material_override!=null else mesh.surface_get_material(surface))
            if not paint is StandardMaterial3D or paint.albedo_texture==null: continue
            var name: String=paint.albedo_texture.resource_path.get_file()
            if name not in ["wall_route_track1.svg","wall_route_track2.svg"]: continue
            var replacement: StandardMaterial3D=paint.duplicate() as StandardMaterial3D
            replacement.albedo_texture=load("res://modules/stations/institut_kultury/art/"+("wall_route_track2.svg" if name=="wall_route_track1.svg" else "wall_route_track1.svg"))
            if node.material_override!=null:
                node.material_override=replacement
                break
            elif node is MeshInstance3D: node.set_surface_override_material(surface,replacement)
            else:
                node.multimesh=node.multimesh.duplicate()
                node.multimesh.mesh=mesh.duplicate()
                node.multimesh.mesh.surface_set_material(surface,replacement)
                mesh=node.multimesh.mesh

func _prepare_edge_guards(root: Node3D,data: Dictionary) -> void:
    var area: Array=data.navigation.area
    var edges: Array[float]=[float(area[0]),float(area[0])+float(area[2])]
    var floor_y: float=float(data.navigation.height)
    var inverse: Transform3D=root.global_transform.affine_inverse()
    # Retain edge protection, but identify thin existing invisible edge guards
    # so runtime can open only the real door-width intervals, at the actual stop.
    for body in root.find_children("*","StaticBody3D",true,false):
        for hit in body.get_children():
            if not hit is CollisionShape3D or hit.disabled or not hit.shape is BoxShape3D: continue
            var bounds: AABB=inverse*hit.global_transform*AABB(-hit.shape.size*.5,hit.shape.size)
            if bounds.size.x>.32 or bounds.size.z<20.0 or bounds.size.y<.45: continue
            if bounds.position.y>floor_y+.18 or bounds.end.y<floor_y+.5: continue
            if minf(absf(bounds.get_center().x-edges[0]),absf(bounds.get_center().x-edges[1]))>.25: continue
            hit.set_meta("metro_platform_edge_guard",{"position":Walk.array3(bounds.position),"size":Walk.array3(bounds.size)})
    # The same guard can originate in the bounded walking table rather than in
    # a native source body. Materialize it once, never as a duplicated full wall.
    var kept: Array=[]
    for record in data.records:
        var bounds:=AABB(Walk.v(record.bounds[0]),Walk.v(record.bounds[1]))
        var edge: bool=record.kind=="box" and not record.get("native_active",false) and bounds.size.x<=.32 and bounds.size.z>=20.0 and bounds.size.y>=.45 and bounds.position.y<=floor_y+.18 and bounds.end.y>=floor_y+.5 and minf(absf(bounds.get_center().x-edges[0]),absf(bounds.get_center().x-edges[1]))<=.25
        if edge:
            var body:=StaticBody3D.new();body.name="PreparedPlatformEdgeGuard"
            body.collision_layer=Walk.WORLD;body.collision_mask=0
            var shape:=BoxShape3D.new();shape.size=bounds.size
            var hit:=CollisionShape3D.new();hit.shape=shape;hit.position=bounds.get_center()
            hit.set_meta("metro_platform_edge_guard",{"position":Walk.array3(bounds.position),"size":Walk.array3(bounds.size)})
            body.add_child(hit);root.add_child(body)
        else: kept.append(record)
    data.records=kept

func finalize_fresh_collisions(root: Node3D,config: Dictionary) -> void:
    if str(config.module_id)!="malinovka": return
    var data: Dictionary=root.get_meta("metro_walk_lite_data",{})
    _access_boundaries(root,config,data)
    _prepare_edge_guards(root,data)
    root.set_meta("metro_walk_lite_data",data)

func _access_boundaries(root: Node3D,config: Dictionary,data: Dictionary) -> void:
    for old in root.find_children("*","StaticBody3D",true,false):
        if old.get_meta("tz115_access_limit",false):
            old.get_parent().remove_child(old);old.free()
    for boundary in config.get("access_boundaries",[]):
        var body:=StaticBody3D.new()
        body.name="DevelopedPassengerAreaLimit"
        body.set_meta("tz115_access_limit",true)
        body.position=Walk.v(boundary.position)
        body.collision_layer=Walk.WORLD
        body.collision_mask=0
        body.set_meta("portable_collision",boundary)
        var shape:=BoxShape3D.new();shape.size=Walk.v(boundary.size)
        var hit:=CollisionShape3D.new();hit.shape=shape;body.add_child(hit);root.add_child(body)
        var pose:=Transform3D(Basis.IDENTITY,body.position)
        var record: Dictionary=Walk.box_record(AABB(-shape.size*.5,shape.size),pose,"existing_physical_box")
        var bounds: AABB=pose*AABB(-shape.size*.5,shape.size)
        record["bounds"]=[Walk.array3(bounds.position),Walk.array3(bounds.size)]
        record["native_active"]=true
        record["tz115_access_limit"]=true
        data.records.append(record)
