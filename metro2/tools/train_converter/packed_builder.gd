extends RefCounted
## Compile the exact native consist once and save the complete derivative.
const State = preload("res://tools/train_converter/packed_state.gd")
const Geometry = preload("res://tools/train_converter/packed_geometry.gd")
var geometry := Geometry.new()
var source: Node3D
var components: Dictionary = {}
var material_ids: Dictionary = {}
var materials: Dictionary = {}
var video_slots: Array[Dictionary] = []
var material_slots: Array[Dictionary] = []
var error := ""

func prepare(native: Node3D, settings: Dictionary, snapshot: Callable) -> Dictionary:
    source = native
    var train: Node3D = source.train
    var cab: Node3D = source.cab_runtime
    var doors: Node = source.door_system
    var lighting := source.get_node_or_null("TrainInteriorLighting")
    if lighting == null or source.destination_signs == null or source.passenger_equipment == null:
        return {"error":"V106_REQUIRED_NATIVE_SERVICES_MISSING"}
    var before := census(train)
    for car in source.layout.cars:
        car.set_meta("v106_model_bounds",source.call("_get_model_bounds",car))
    _id(train,"consist")
    _id(doors,"doors")
    _id(cab,"cab")
    _id(lighting,"lighting")
    _id(source.destination_signs,"signs")
    _id(source.passenger_equipment,"equipment")
    var views: Dictionary = {}
    for branch in [train,source.destination_signs,source.passenger_equipment]:
        for view in branch.find_children("*","SubViewport",true,false):
            views[view.get_texture()] = view
    var video_error := _detach_video_materials(train,views)
    if not video_error.is_empty(): return {"error":video_error}
    for mirror in cab.get("_mirrors"): mirror.viewport.world_3d = null
    if not snapshot.call(): return {"error":"V106_PORTABLE_SOURCE_SAVE_FAILED"}
    var gangway_script := load("res://platforms/android_first_station/route_gangways.gd") as Script
    var access := JSON.parse_string(FileAccess.get_file_as_string("res://modules/gameplay/gameplay_rules.json")) as Dictionary
    if gangway_script == null or not access.get("walking",{}).has("height"):
        return {"error":"V106_INTERCAR_SOURCE_CONTRACT_MISSING"}
    var gangways: Node3D = gangway_script.new()
    gangways.process_mode = Node.PROCESS_MODE_DISABLED
    source.add_child(gangways)
    var cut_ok: bool = await gangways.call("prepare_source_geometry",source.layout,float(access.walking.height))
    var cut_error: String = gangways.get("error_message")
    gangways.free()
    if not cut_ok: return {"error":cut_error}
    _capture_bound_support(train)
    _mark_motion(train,cab,doors)
    if not error.is_empty(): return {"error":error}
    var services := {}
    for pair in [[source,"route"],[source._bogie_visuals,"bogies"],[doors,"doors"],[cab,"cab"],
            [lighting,"lighting"],[source.destination_signs,"signs"],[source.passenger_equipment,"equipment"],[source.layout,"layout"]]:
        services[pair[1]] = _capture(pair[0],pair[1])
    if not error.is_empty(): return {"error":error}
    # Every reference used by gameplay was registered before any mesh is
    # removed. A retained function point can still host a prepared batch.
    geometry.compile(train,settings)
    if not geometry.error.is_empty(): return {"error":geometry.error}
    _bind_material_slots(train)
    var after := census(train)
    if before.enabled_shapes != after.enabled_shapes or before.visible_lights != after.visible_lights:
        return {"error":"V106_NATIVE_LIGHT_OR_COLLISION_COUNT_CHANGED"}
    if after.nonempty >= before.nonempty or after.surface_slots_all > before.surface_slots_all:
        return {"error":"V106_PACKED_RENDER_OBJECTS_NOT_REDUCED"}
    var root := Node3D.new()
    root.name = "V106PreparedConsist"
    for node in [train,doors,lighting,source.destination_signs,source.passenger_equipment]:
        source.remove_child(node)
        root.add_child(node)
    for node in root.find_children("*","",true,false):
        node.scene_file_path = ""
        node.owner = root
    var summary := {"before":before,"after":after,"chunks":geometry.meshes_built,
        "instanced_objects":geometry.instanced,"removed_mesh_nodes":geometry.removed,
        "resource_aliases":geometry.pool.aliases,"reused_surfaces":geometry.reused_surfaces,
        "retained":geometry.retained_reasons,
        "source_key":settings.source_key,"version":settings.version}
    root.set_meta(State.STATE,{"schema":State.SCHEMA,"source_key":settings.source_key,
        "version":settings.version,"before":before,"after":after,"chunks":geometry.meshes_built,
        "services":services,"materials":materials,"material_slots":material_slots,"video_slots":video_slots})
    var packed := PackedScene.new()
    var result := packed.pack(root)
    root.free()
    if result != OK: return {"error":"V106_PACKED_SCENE_SAVE: "+str(result)}
    return {"scene":packed,"summary":summary}

func _capture_bound_support(train: Node3D) -> void:
    # Save the convex support of the same original instance AABBs used for
    # camera/tunnel bounds. Runtime only transforms the extreme points of
    # each rigid car/coupler, including when a passenger starts on a curve.
    for frame in train.get_children():
        if not frame is Node3D: continue
        var points := PackedVector3Array()
        var inverse: Transform3D = frame.global_transform.affine_inverse()
        for mesh in frame.find_children("*","MeshInstance3D",true,false):
            if mesh.mesh == null: continue
            var box: AABB = mesh.get_aabb()
            var pose: Transform3D = inverse * mesh.global_transform
            for i in 8: points.append(pose * box.get_endpoint(i))
        if points.is_empty(): continue
        var arrays: Array = []
        arrays.resize(Mesh.ARRAY_MAX)
        arrays[Mesh.ARRAY_VERTEX] = points
        var support := ArrayMesh.new()
        support.add_surface_from_arrays(Mesh.PRIMITIVE_POINTS,arrays)
        var hull := support.create_convex_shape(true,false)
        frame.set_meta("v106_bound_support",hull.points if hull!=null else points)

func _mark_motion(train: Node3D, cab: Node3D, doors: Node) -> void:
    for car in source.layout.cars:
        _id(car,"car/"+str(car.name).right(2))
    geometry.anchors[cab.model] = "cab"
    for id in cab.moving:
        geometry.anchors[cab.moving[id]] = "control"
    for node in cab.get("_gauge_needles"): geometry.anchors[node] = "instrument"
    for id in ["Left","Right"]:
        var wiper: Node3D = cab.model.find_child("Wiper_"+id,true,false)
        if wiper != null: geometry.anchors[wiper] = "wiper"
    for mirror in cab.get("_mirrors"):
        geometry.anchors[mirror.pivot] = "mirror"
        if mirror.rear:
            geometry.anchors[mirror.frame] = "rear_frame"
            mirror.frame.set_meta("v106_prepared_rear_lining",true)
    for entry in source.cab_presenter.rear_lining_changes():
        entry.node.set_meta("v106_rear_driver_visible",entry.driver)
    for leaf in doors.leaves:
        var frame := leaf.parts[0].node as Node3D
        geometry.anchors[frame] = "door_leaf"
        var center: Vector3 = leaf.center
        # The side, seam and direction are authored in car-local metres.
        var car: Node = frame
        while car != train and not source.layout.cars.has(car): car = car.get_parent()
        _id(frame,"door/%s/%d/%d/%d" % [str(car.name),int(signf(center.x)),
            roundi(float(leaf.seam)*1000.0),int(leaf.direction)])
        _attach_rigid_trim(leaf,frame)
        for part in leaf.parts: geometry.anchors[part.node] = "door_leaf"
        for decal in leaf.decals: geometry.anchors[decal.node] = "door_decal"
    for item in train.find_children("*","Node3D",true,false):
        var label := str(item.name).to_lower().replace("_","-")
        if item.name == &"OriginalIntercarDoorHinge": geometry.anchors[item] = "intercar_leaf"
        if label.begins_with("classic-intercar-end") or item.get_meta("intercarEnd",false):
            geometry.anchors[item] = "intercar_end"
        if item.has_meta("bogie_visual"): geometry.anchors[item] = "bogie"
        if item.has_meta("converter_dynamic") or item.has_meta("functional_point"):
            geometry.anchors[item] = "functional"
        if item is Skeleton3D or item is BoneAttachment3D or item is PhysicsBody3D:
            _retain_tree(item)
    for player in train.find_children("*","AnimationPlayer",true,false):
        var target: Node = player.get_node_or_null(player.root_node)
        if target == null: continue
        for name in player.get_animation_list():
            var animation: Animation = player.get_animation(name)
            for track in animation.get_track_count():
                var path := NodePath(str(animation.track_get_path(track)).get_slice(":",0))
                var animated := target.get_node_or_null(path)
                if animated != null: _retain_tree(animated)

func _attach_rigid_trim(leaf: Dictionary, frame: Node3D) -> void:
    if frame is GeometryInstance3D: return
    var base_axis: Vector3 = frame.get_parent().global_basis * leaf.parts[0].slide_axis
    for i in range(leaf.parts.size()-1,0,-1):
        var part: Dictionary = leaf.parts[i]
        var node := part.node as MeshInstance3D
        if node == null or node.top_level or node.get_child_count()!=0 or node.get_script()!=null: continue
        var axis: Vector3 = node.get_parent().global_basis * part.slide_axis
        if not axis.is_equal_approx(base_axis): continue
        node.reparent(frame,true)
        leaf.parts.remove_at(i)

func _retain_tree(node: Node) -> void:
    geometry.retained[node] = true
    for child in node.find_children("*","Node3D",true,false): geometry.retained[child] = true

func _id(node: Node, hint: String) -> String:
    if node.has_meta(State.ID): return str(node.get_meta(State.ID))
    var id := hint
    if components.has(id) and components[id] != node:
        error = "V106_COMPONENT_ID_CONFLICT: "+id
        return id
    components[id] = node
    node.set_meta(State.ID,id)
    geometry.retained[node] = true
    return id

func _capture(object: Object, service: String) -> Dictionary:
    var fields := {}
    var available: Dictionary = {}
    for property in object.get_property_list(): available[str(property.name)] = true
    for field in State.FIELDS[service]:
        var label: String = service+"/"+field
        if not available.has(field):
            error = "V106_SOURCE_INTERFACE_CHANGED: "+label
            return {}
        fields[field] = _encode(object.get(field),label)
    return fields

func _encode(value: Variant, id: String) -> Variant:
    if value is Node:
        if not source.is_ancestor_of(value):
            error = "V106_EXTERNAL_COMPONENT_REFERENCE: "+id
        return ["node",_id(value,id)]
    if value is Material: return ["material",_material(value)]
    if value is Dictionary:
        var pairs: Array = []
        for key in value:
            var suffix := str(key) if key is String or key is StringName or key is int else str(pairs.size())
            pairs.append([_encode(key,id+"/"+suffix+"/key"),_encode(value[key],id+"/"+suffix)])
        return ["dictionary",pairs]
    if value is Array:
        var elements: Array = []
        for index in value.size(): elements.append(_encode(value[index],id+"/"+str(index)))
        return ["array",elements]
    if value is Object or value is Callable or value is Signal or typeof(value) == TYPE_RID:
        error = "V106_UNSUPPORTED_BINDING: "+id
    return value

func _material(paint: Material) -> String:
    if not material_ids.has(paint):
        var id := "material/%04d" % material_ids.size()
        material_ids[paint] = id
        materials[id] = paint
        geometry.mutable_materials[paint] = true
    return material_ids[paint]

func _detach_video_materials(train: Node3D, views: Dictionary) -> String:
    var visited: Dictionary = {}
    for node in train.find_children("*","MeshInstance3D",true,false):
        if node.mesh == null: continue
        var paints: Array = [node.material_override,node.material_overlay]
        for s in node.mesh.get_surface_count():
            paints.append(node.mesh.surface_get_material(s))
            paints.append(node.get_surface_override_material(s))
        for paint in paints:
            if not paint is BaseMaterial3D or visited.has(paint): continue
            visited[paint] = true
            for property in ["albedo_texture","emission_texture"]:
                var texture: Variant = paint.get(property)
                if not texture is ViewportTexture: continue
                var viewport: SubViewport = views.get(texture)
                if viewport == null: return "V106_VIEWPORT_TEXTURE_SOURCE_MISSING"
                geometry.view_materials[paint] = true
                var id := _id(viewport,"viewport/%04d" % components.size())
                video_slots.append({"view":id,"material":_material(paint),"property":property})
                paint.set(property,null)
    return ""

func _bind_material_slots(train: Node3D) -> void:
    for node in train.find_children("*","MeshInstance3D",true,false):
        if node.mesh == null: continue
        if node.material_override != null:
            _add_slot(node,-1,node.material_override)
        else:
            for surface in node.mesh.get_surface_count():
                _add_slot(node,surface,node.get_active_material(surface))

func _add_slot(node: MeshInstance3D, surface: int, paint: Material) -> void:
    if not material_ids.has(paint): return
    var id := _id(node,"render/%04d" % components.size())
    material_slots.append({"node":id,"slot":surface,"material":material_ids[paint]})

static func census(train: Node3D) -> Dictionary:
    var stats := {"nodes":0,"meshes":0,"multimeshes":0,"nonempty":0,"visible_nonempty":0,
        "surface_slots_all":0,"mesh_surface_slots":0,"enabled_shapes":0,"visible_lights":0,"materials":0}
    var materials_seen: Dictionary = {}
    var nodes: Array[Node] = [train]
    nodes.append_array(train.find_children("*","",true,false))
    for node in nodes:
        stats.nodes += 1
        if node is CollisionShape3D: stats.enabled_shapes += int(node.shape != null and not node.disabled)
        if node is Light3D: stats.visible_lights += int(node.is_visible_in_tree())
        var mesh: Mesh
        if node is MeshInstance3D:
            stats.meshes += 1
            mesh = node.mesh
        elif node is MultiMeshInstance3D and node.multimesh != null:
            stats.multimeshes += 1
            mesh = node.multimesh.mesh
        if mesh == null or mesh.get_surface_count() == 0: continue
        stats.nonempty += 1
        stats.surface_slots_all += mesh.get_surface_count()
        if node.is_visible_in_tree():
            stats.visible_nonempty += 1
            stats.mesh_surface_slots += mesh.get_surface_count()
        for surface in mesh.get_surface_count():
            var paint: Material = node.get_active_material(surface) if node is MeshInstance3D else mesh.surface_get_material(surface)
            if paint != null: materials_seen[paint] = true
    stats.materials = materials_seen.size()
    return stats
