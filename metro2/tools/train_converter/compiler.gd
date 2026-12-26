extends RefCounted
## Car-local bounded batching. Never mixes cars, glass, skeletons or mechanisms.
const Plan = preload("res://tools/train_converter/plan.gd")
const Runtime = preload("res://tools/train_converter/runtime.gd")
const Pool = preload("res://tools/train_converter/resource_pool.gd")
const ShaderAdapter = preload("res://tools/train_converter/shader_adapter.gd")
var source: Node3D
var adapter: Variant
var config: Dictionary
var plan: Variant
var pool: Variant
var groups: Dictionary = {}
var instance_groups: Dictionary = {}
var limitations: Array[Dictionary] = []
var serial := 0
var shaders := ShaderAdapter.new()

func compile(root: Node3D, source_adapter: Variant, settings: Dictionary, key: String) -> Resource:
    source = root
    adapter = source_adapter
    config = settings
    plan = Plan.new()
    plan.source_key = key
    plan.module_id = str(config.module_id)
    pool = Pool.new()
    pool.adapter = adapter
    var before := counts(root)
    var candidates: Array[MeshInstance3D] = []
    for node in adapter.snapshot:
        if node is MeshInstance3D and node.mesh != null:
            var reason: String = adapter.static_reason(node)
            if not reason.is_empty():
                _skip(node, reason)
                continue
            _resources(node)
            if bool(config.get("batch_static_geometry", true)):
                reason = _mesh_reason(node)
                if reason.is_empty():
                    candidates.append(node)
                else:
                    _skip(node, reason)
        elif node is CollisionShape3D:
            _collision(node)
    for node in candidates:
        if bool(config.get("instance_repeated_geometry", true)):
            _instance_candidate(node)
    var instanced: Dictionary = {}
    for key_name in instance_groups:
        var group: Array = instance_groups[key_name]
        if group.size() < int(config.get("instance_minimum", 4)):
            continue
        var first: MeshInstance3D = group[0]
        var mesh: ArrayMesh = _effective_mesh(first)
        var multi := MultiMesh.new()
        multi.transform_format = MultiMesh.TRANSFORM_3D
        multi.mesh = mesh
        multi.instance_count = group.size()
        var frame: Node3D = adapter.frame_for(first)
        for index in range(group.size()):
            var node: MeshInstance3D = group[index]
            multi.set_instance_transform(index, Runtime.relative_pose(frame,node))
            instanced[node.get_instance_id()] = true
            _record(node, frame, "TrainPreparedGeometry%05d" % serial)
        var record := _chunk(first, frame)
        record["kind"] = "instances"
        record["multimesh"] = multi
        plan.chunks.append(record)
    for node in candidates:
        if instanced.has(node.get_instance_id()):
            continue
        _batch_candidate(node)
    for key_name in groups:
        _emit_groups(groups[key_name])
    for rule in config.get("light_rules", []):
        _light_rule(rule)
    var removed_surfaces := 0
    var prepared_surfaces := 0
    for record in plan.records:
        removed_surfaces += int(record.surfaces)
    for chunk in plan.chunks:
        var mesh: Mesh = chunk.multimesh.mesh if chunk.kind == "instances" else chunk.mesh
        prepared_surfaces += mesh.get_surface_count()
    plan.summary = {"before": before, "replaced_mesh_nodes": plan.records.size(),
        "prepared_chunks": plan.chunks.size(), "resource_bindings": plan.bindings.size(),
        "projected_nodes_after_install": int(before.nodes) + plan.chunks.size(),
        "projected_nonempty_render_instances": int(before.meshes) - plan.records.size() + plan.chunks.size(),
        "projected_render_surfaces": int(before.surfaces) - removed_surfaces + prepared_surfaces,
        "collision_node_count_unchanged": true, "retained_bounds_proxies": plan.records.size(),
        "deduplicated_resource_references": pool.aliases, "light_rules": plan.lights.size(),
        "retained": limitations, "functional_retention": adapter.issues,
        "native_construction_retained": true, "fps_measured": false,
        "draw_calls_measured": false, "full_train_tested": false}
    return plan

func _mesh_reason(node: MeshInstance3D) -> String:
    var mesh: Mesh = node.mesh
    if node.skin != null or not node.skeleton.is_empty() and node.get_node_or_null(node.skeleton) is Skeleton3D:
        return "skin/skeleton contract retained"
    if not mesh is ArrayMesh and not mesh is PrimitiveMesh:
        return "unsupported mesh representation"
    if mesh is ArrayMesh:
        if mesh.get_blend_shape_count() > 0:
            return "blend shapes retained"
        # Godot stores imported LODs in its internal surface records. Do not
        # silently discard them via surface_get_arrays(). Unknown storage stays.
        var records: Variant = mesh.get("_surfaces")
        if records == null:
            records = mesh.get("surfaces")
        if not records is Array:
            return "LOD storage cannot be proved lossless"
        for record in records:
            if not record is Dictionary or not record.get("lods", {}).is_empty():
                return "imported LODs retained"
    if node.custom_aabb.size != Vector3.ZERO or not node.visibility_parent.is_empty():
        return "custom visibility/culling contract retained"
    if node.visibility_range_begin != 0.0 or node.visibility_range_end != 0.0:
        return "distance visibility depends on original node origin"
    if node.material_overlay != null or node.transparency != 0.0:
        return "overlay/instance transparency retained"
    for property in node.get_property_list():
        if str(property.name).begins_with("instance_shader_parameters/"):
            return "instance shader uniforms retained"
    var frame: Node3D = adapter.frame_for(node)
    var transform: Transform3D = Runtime.relative_pose(frame,node)
    if absf(transform.basis.determinant()) < 0.0000001:
        return "singular source transform"
    for surface in range(mesh.get_surface_count()):
        if mesh is ArrayMesh and mesh.surface_get_primitive_type(surface) != Mesh.PRIMITIVE_TRIANGLES:
            return "non-triangle surface retained"
        var material: Material = node.get_active_material(surface)
        if adapter.mutable(material):
            return "runtime-controlled material retained"
        if material is ShaderMaterial:
            if adapter.rigid_leaf_frames.has(frame) or not bool(config.get("rebase_known_wear_shader", true)) or shaders.rebase(material, transform) == null:
                return "custom shader local coordinates retained"
        if material is BaseMaterial3D:
            if material.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
                return "glass/alpha sorting retained"
            if material.uv1_triplanar or material.uv2_triplanar or material.grow_enabled or material.proximity_fade_enabled or material.distance_fade_mode != BaseMaterial3D.DISTANCE_FADE_DISABLED:
                return "material depends on original object frame"
            if material.next_pass != null:
                return "multipass material retained"
        elif material != null and not material is ShaderMaterial:
            return "unknown material contract"
        var arrays: Array = mesh.surface_get_arrays(surface)
        if arrays.size() != Mesh.ARRAY_MAX or arrays[Mesh.ARRAY_VERTEX] == null:
            return "incomplete vertex data"
        var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
        for channel in [Mesh.ARRAY_BONES, Mesh.ARRAY_WEIGHTS, Mesh.ARRAY_CUSTOM0,
            Mesh.ARRAY_CUSTOM1, Mesh.ARRAY_CUSTOM2, Mesh.ARRAY_CUSTOM3]:
            if arrays[channel] != null and arrays[channel].size() > 0:
                return "custom/skinned vertex channels retained"
        for channel in [Mesh.ARRAY_NORMAL, Mesh.ARRAY_COLOR, Mesh.ARRAY_TEX_UV, Mesh.ARRAY_TEX_UV2]:
            if arrays[channel] != null and not arrays[channel].is_empty() and arrays[channel].size() != vertices.size():
                return "invalid source attribute count"
        if arrays[Mesh.ARRAY_TANGENT] != null and not arrays[Mesh.ARRAY_TANGENT].is_empty() and arrays[Mesh.ARRAY_TANGENT].size() != vertices.size() * 4:
            return "invalid source tangent count"
        if arrays[Mesh.ARRAY_INDEX] != null:
            if arrays[Mesh.ARRAY_INDEX].size() % 3 != 0:
                return "invalid triangle index count"
            for index in arrays[Mesh.ARRAY_INDEX]:
                if index < 0 or index >= vertices.size():
                    return "invalid triangle index"
        elif vertices.size() % 3 != 0:
            return "invalid non-indexed triangle count"
    return "empty mesh" if mesh.get_surface_count() == 0 else ""

func _resources(node: MeshInstance3D) -> void:
    if bool(config.get("immutable_mesh_deduplication", true)):
        var canonical: Resource = pool.canonical(node.mesh)
        if canonical != node.mesh:
            _binding(node, "mesh", canonical)
    if not bool(config.get("immutable_material_deduplication", true)):
        return
    for surface in range(node.mesh.get_surface_count()):
        var material: Material = node.get_active_material(surface)
        var canonical: Resource = pool.canonical(material)
        if canonical != material:
            plan.bindings.append({"path": str(source.get_path_to(node)), "node_class": node.get_class(),
                "locator": Runtime.locator(source, node),
                "kind": "surface", "surface": surface, "resource": canonical})

func _binding(node: Node, property: String, resource: Resource) -> void:
    plan.bindings.append({"path": str(source.get_path_to(node)), "node_class": node.get_class(),
        "locator": Runtime.locator(source, node),
        "kind": "property", "property": property, "resource": resource})

func _collision(node: CollisionShape3D) -> void:
    if node.shape == null or not bool(config.get("exact_box_collisions", true)) or adapter.mutable(node.shape) or adapter.protected_nodes.has(node.get_instance_id()):
        return
    var shape: Resource = pool.canonical(node.shape)
    if node.shape is ConvexPolygonShape3D:
        var points: PackedVector3Array = node.shape.points
        if points.size() == 8:
            var bounds := AABB(points[0], Vector3.ZERO)
            for point in points:
                bounds = bounds.expand(point)
            var corners: Dictionary = {}
            for point in points:
                if (point.x != bounds.position.x and point.x != bounds.end.x) or (point.y != bounds.position.y and point.y != bounds.end.y) or (point.z != bounds.position.z and point.z != bounds.end.z):
                    return
                corners[point] = true
            if corners.size() == 8 and bounds.get_center() == Vector3.ZERO and bounds.size.x > 0.0 and bounds.size.y > 0.0 and bounds.size.z > 0.0:
                var box := BoxShape3D.new()
                box.size = bounds.size
                box.margin = node.shape.margin
                shape = pool.canonical(box)
    # Never changes the node transform, layers, mask, disabled state or opening.
    if shape != node.shape:
        _binding(node, "shape", shape)

func _instance_candidate(node: MeshInstance3D) -> void:
    var mesh_key: String = pool.signature(node.mesh)
    if mesh_key.is_empty():
        return
    var materials: Array = []
    for surface in range(node.mesh.get_surface_count()):
        if node.get_active_material(surface) is ShaderMaterial:
            return # Rebased car-space shader needs baked vertices, not instances.
        var key: String = pool.signature(node.get_active_material(surface))
        if key.is_empty():
            return
        materials.append(key)
    var frame: Node3D = adapter.frame_for(node)
    var transform: Transform3D = Runtime.relative_pose(frame,node)
    var key := str(source.get_path_to(frame)) + _cell(transform * node.mesh.get_aabb().get_center()) + mesh_key + str(materials) + str(_render(node))
    if not instance_groups.has(key):
        instance_groups[key] = []
    instance_groups[key].append(node)

func _effective_mesh(node: MeshInstance3D) -> ArrayMesh:
    var mesh := ArrayMesh.new()
    for surface in range(node.mesh.get_surface_count()):
        mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, node.mesh.surface_get_arrays(surface))
        mesh.surface_set_material(surface, pool.canonical(node.get_active_material(surface)))
    return mesh

func _batch_candidate(node: MeshInstance3D) -> void:
    var frame: Node3D = adapter.frame_for(node)
    # Keep whole source objects in a spatial group. Large individual skins are
    # not cut into more draws just to claim a smaller cell size.
    var pose: Transform3D = Runtime.relative_pose(frame,node)
    var total := 0
    for surface in range(node.mesh.get_surface_count()):
        total += node.mesh.surface_get_arrays(surface)[Mesh.ARRAY_VERTEX].size()
    if total > int(config.get("max_vertices", 60000)):
        _skip(node, "large source mesh retained without increasing draws")
        return
    # One bank per format/material layout/render policy/car/cell. Effective
    # material overrides are written into the generated resources.
    var key := str(source.get_path_to(frame)) + _cell(pose * node.mesh.get_aabb().get_center()) + str(_render(node))
    var signature: Array = []
    for surface in range(node.mesh.get_surface_count()):
        var arrays: Array = node.mesh.surface_get_arrays(surface)
        var material: Resource = _effective_material(node, surface)
        var channels := ""
        for channel in range(arrays.size()):
            if arrays[channel] != null and arrays[channel].size() > 0:
                channels += str(channel) + ":"
        signature.append([material.get_instance_id() if material != null else 0, channels])
    key += str(signature)
    if not groups.has(key):
        groups[key] = []
    groups[key].append({"node": node, "frame": frame, "pose": pose, "vertices": total})

func _emit_groups(items: Array) -> void:
    var batch: Array = []
    var size := 0
    for item in items:
        if size + int(item.vertices) > int(config.get("max_vertices", 60000)):
            _emit(batch)
            batch = []
            size = 0
        batch.append(item)
        size += int(item.vertices)
    _emit(batch)

func _emit(items: Array) -> void:
    if items.size() < int(config.get("minimum_batch_surfaces", 2)):
        return
    var first: MeshInstance3D = items[0].node
    var mesh := ArrayMesh.new()
    # SurfaceTool preserves indices/UVs/colours and transforms normals/tangents.
    # Mirrored/non-conformal transforms are retained rather than risking winding.
    for item in items:
        if item.pose.basis.determinant() <= 0.0 or not item.pose.basis.is_conformal():
            _skip(item.node, "mirrored/non-conformal transform retained")
            return
    for surface in range(first.mesh.get_surface_count()):
        var tool := SurfaceTool.new()
        tool.begin(Mesh.PRIMITIVE_TRIANGLES)
        tool.set_material(_effective_material(first, surface))
        for item in items:
            tool.append_from(item.node.mesh, surface, item.pose)
        tool.commit(mesh)
    var record := _chunk(first, items[0].frame)
    record["mesh"] = mesh
    plan.chunks.append(record)
    for item in items:
        _record(item.node, item.frame, str(record.name))

func _record(node: MeshInstance3D, frame: Node3D, chunk_name: String) -> void:
    plan.records.append({"chunk": chunk_name, "path": str(source.get_path_to(node)), "frame": str(source.get_path_to(frame)),
        "locator": Runtime.locator(source, node), "frame_locator": Runtime.locator(source,frame),
        "pose": Runtime.relative_pose(frame,node),
        "bounds": node.mesh.get_aabb(), "surfaces": node.mesh.get_surface_count(), "visible": node.visible})

func _effective_material(node: MeshInstance3D, surface: int) -> Resource:
    var material: Material = node.get_active_material(surface)
    if material is ShaderMaterial:
        var frame: Node3D = adapter.frame_for(node)
        var transform: Transform3D = Runtime.relative_pose(frame,node)
        var rebased: ShaderMaterial = shaders.rebase(material, transform)
        if rebased != null:
            return pool.canonical(rebased)
    return pool.canonical(material)

func _chunk(node: MeshInstance3D, frame: Node3D) -> Dictionary:
    var record := {"name": "TrainPreparedGeometry%05d" % serial,
        "parent": str(source.get_path_to(frame)), "parent_locator": Runtime.locator(source,frame), "kind": "mesh",
        "pose": Transform3D.IDENTITY, "render": _render(node)}
    serial += 1
    return record

func _cell(point: Vector3) -> String:
    var metres: float = float(config.get("chunk_metres", 4.0))
    return ":%d:%d:%d:" % [floori(point.x / metres), floori(point.y / metres), floori(point.z / metres)]

func _render(node: GeometryInstance3D) -> Dictionary:
    var result: Dictionary = {}
    for field in Runtime.RENDER_FIELDS:
        result[field] = node.get(field)
    return result

func _light_rule(rule: Dictionary) -> void:
    var light := source.get_node_or_null(NodePath(str(rule.get("path", "")))) as Light3D
    if light == null or str(rule.get("source_reason", "")).is_empty():
        limitations.append({"node_path": str(rule.get("path", "")), "detail": "explicit light rule lacks source/reason"})
        return
    var properties: Dictionary = {}
    # Light count, colour, energy and visibility remain native. Optional bounded
    # shadow settings are explicit; no automatic loss of saloon illumination.
    for field in ["shadow_enabled", "distance_fade_enabled", "distance_fade_begin",
        "distance_fade_shadow", "distance_fade_length"]:
        if rule.has(field):
            properties[field] = rule[field]
    if not properties.is_empty():
        plan.lights.append({"path": str(source.get_path_to(light)), "properties": properties})

func _skip(node: Node, reason: String) -> void:
    limitations.append({"node_path": str(source.get_path_to(node)), "detail": reason})

static func counts(root: Node) -> Dictionary:
    var result := {"nodes": 0, "meshes": 0, "surfaces": 0, "collision_shapes": 0, "lights": 0}
    var nodes: Array[Node] = [root]
    nodes.append_array(root.find_children("*", "", true, false))
    for node in nodes:
        result.nodes += 1
        if node is MeshInstance3D and node.mesh != null:
            result.meshes += 1
            result.surfaces += node.mesh.get_surface_count()
        if node is CollisionShape3D:
            result.collision_shapes += 1
        if node is Light3D:
            result.lights += 1
    return result
