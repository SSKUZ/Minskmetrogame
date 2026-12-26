extends RefCounted
## Install a precompiled plan once, after the ORIGINAL constructor has finished.
## No triangulation, material hashing, hierarchy scans or passenger reconstruction.
const Plan = preload("res://tools/train_converter/plan.gd")
const RENDER_FIELDS := ["layers", "cast_shadow", "gi_mode", "material_overlay",
    "extra_cull_margin", "visibility_range_begin", "visibility_range_end",
    "visibility_range_begin_margin", "visibility_range_end_margin",
    "visibility_range_fade_mode", "lod_bias", "sorting_offset",
    "sorting_use_aabb_center", "ignore_occlusion_culling", "transparency"]

static func install(root: Node3D, plan: Variant) -> Dictionary:
    if not plan is Plan or plan.schema != 1 or plan.source_key.is_empty():
        return {"ready": false, "error": "TRAIN_PLAN_INVALID"}
    if root.has_meta("train_prepared_key"):
        return {"ready": root.get_meta("train_prepared_key") == plan.source_key,
            "error": "TRAIN_PLAN_ALREADY_INSTALLED"}
    # Validate the WHOLE operation before writing anything. A changed constructor
    # leaves the original complete native train available instead of half a train.
    var nodes: Dictionary = {}
    var rejected: Dictionary = {}
    var retained: Dictionary = {}
    var valid_bindings: Array = []
    var valid_lights: Array = []
    for record in plan.records:
        if not record.has("chunk"):
            return _conflict(str(record.path))
        var node := locate(root, record) as MeshInstance3D
        var frame := _locate_frame(root,record,"frame")
        if node == null or node.mesh == null or frame == null or node.mesh.get_surface_count() != int(record.surfaces) or not relative_pose(frame,node).is_equal_approx(record.pose) or not node.mesh.get_aabb().is_equal_approx(record.bounds) or node.visible != bool(record.visible):
            rejected[str(record.chunk)] = str(record.path)
        else:
            nodes[str(record.path)] = node
    for record in plan.chunks:
        var parent := _locate_frame(root,record,"parent")
        if parent == null or parent.has_node(NodePath(record.name)):
            rejected[str(record.name)] = str(record.parent)
    for record in plan.records:
        if rejected.has(str(record.chunk)):
            retained[str(record.path)] = true
    for binding in plan.bindings:
        if retained.has(str(binding.path)):
            continue
        var node := locate(root, binding)
        if node == null or node.get_class() != str(binding.node_class):
            continue
        if binding.kind == "surface":
            if not node is MeshInstance3D or node.mesh == null or int(binding.surface) >= node.mesh.get_surface_count():
                continue
        elif node.get(str(binding.property)) == null:
            continue
        valid_bindings.append(binding)
    for record in plan.lights:
        if root.get_node_or_null(NodePath(record.path)) is Light3D:
            valid_lights.append(record)
    var pending: Array[Dictionary] = []
    for record in plan.chunks:
        if rejected.has(str(record.name)): continue
        var parent := _locate_frame(root,record,"parent")
        if parent == null or parent.has_node(NodePath(record.name)):
            _discard(pending)
            return _conflict(str(record.parent))
        var chunk: GeometryInstance3D
        if record.kind == "instances":
            var instances := MultiMeshInstance3D.new()
            instances.multimesh = record.multimesh
            chunk = instances
        else:
            var mesh := MeshInstance3D.new()
            mesh.mesh = record.mesh
            chunk = mesh
        chunk.name = str(record.name)
        chunk.transform = record.pose
        for field in record.render:
            chunk.set(field, record.render[field])
        pending.append({"parent": parent, "node": chunk})
    if pending.is_empty() and not plan.chunks.is_empty():
        return {"ready":false,"error":"TRAIN_PLAN_NO_COMPATIBLE_CHUNKS","retained_chunks":rejected.size(),"first_conflict":str(rejected.values().front())}
    for binding in valid_bindings:
        var node := locate(root, binding)
        if binding.kind == "surface":
            (node as MeshInstance3D).set_surface_override_material(int(binding.surface), binding.resource)
        else:
            node.set(str(binding.property), binding.resource)
    for item in pending:
        item.parent.add_child(item.node)
    for record in plan.records:
        if retained.has(str(record.path)): continue
        var node: MeshInstance3D = nodes[str(record.path)]
        # Preserve its identity, transform, children, names and authored AABB for
        # later navigation/bounds lookups. A zero-surface proxy submits no draw.
        var proxy := ArrayMesh.new()
        proxy.custom_aabb = record.bounds
        proxy.resource_name = "PreparedBoundsOnly"
        node.mesh = proxy
        node.material_override = null
        for index in range(node.get_surface_override_material_count()):
            node.set_surface_override_material(index, null)
        node.set_meta("train_prepared_source_bounds", record.bounds)
    for record in valid_lights:
        var light := root.get_node(NodePath(record.path)) as Light3D
        for field in record.properties:
            light.set(field, record.properties[field])
    root.set_meta("train_prepared_key", plan.source_key)
    root.set_meta("train_prepared_summary", plan.summary)
    return {"ready":true,"chunks":pending.size(),"retained_chunks":rejected.size(),"source_key":plan.source_key,
        "first_conflict":str(rejected.values().front()) if not rejected.is_empty() else ""}

static func _locate_frame(root: Node3D,record: Dictionary,field: String) -> Node3D:
    var path: String=str(record[field])
    var steps=record.get(field+"_locator")
    if steps is Array:
        return locate(root,{"path":path,"locator":steps}) as Node3D
    return root.get_node_or_null(NodePath(path)) as Node3D

static func _conflict(path: String) -> Dictionary:
    return {"ready": false, "error": "TRAIN_PLAN_SOURCE_CONFLICT: " + path}

static func locator(root: Node, node: Node) -> Array:
    var steps: Array = []
    var current := node
    while current != root and current != null:
        steps.push_front({"name": str(current.name), "index": current.get_index(), "class": current.get_class()})
        current = current.get_parent()
    return steps

static func locate(root: Node, description: Dictionary) -> Node:
    var current: Node = root
    for step in description.get("locator", []):
        var child: Node
        # Godot's @Type@N names contain a process-wide counter. Preserve native
        # names and resolve only those generated segments by authored child order.
        if str(step.name).begins_with("@"):
            if int(step.index) >= current.get_child_count():
                return null
            child = current.get_child(int(step.index))
        else:
            child = current.get_node_or_null(NodePath(str(step.name)))
        if child == null or child.get_class() != str(step["class"]):
            return null
        current = child
    if not description.has("locator"):
        return root.get_node_or_null(NodePath(str(description.path)))
    return current

static func _discard(pending: Array[Dictionary]) -> void:
    for item in pending:
        item.node.free()

static func relative_pose(frame: Node3D,node: Node3D) -> Transform3D:
    # Car-local composition avoids world-coordinate cancellation on a long line.
    var pose:=Transform3D.IDENTITY
    var current: Node=node
    while current!=null and current!=frame:
        if current is Node3D: pose=current.transform*pose
        current=current.get_parent()
    return pose if current==frame else frame.global_transform.affine_inverse()*node.global_transform
