extends RefCounted
## V106 contract adapter. Native constructors/doors/cab stay authoritative.
var issues: Array[Dictionary] = []
var protected_nodes: Dictionary = {}
var mutable_resources: Dictionary = {}
var moving_roots: Array[Node] = []
var rigid_leaf_frames: Dictionary = {}
var cars: Array[Node3D] = []
var visited: Dictionary = {}
var root: Node3D
var config: Dictionary
var snapshot: Array[Node] = []
var state_depth := 0
var unsupported_state := false

func initialize(source: Node3D, settings: Dictionary, tree: SceneTree) -> Dictionary:
    root = source
    config = settings
    # Compilation is a resource-preparation operation in an isolated CI stage.
    # There is no station, player, trip authority, input or running game scene.
    root.process_mode = Node.PROCESS_MODE_DISABLED
    tree.root.add_child(root)
    var deadline: int = Time.get_ticks_msec() + int(settings.get("construction_timeout_seconds", 180)) * 1000
    while true:
        if _has_property(root, "failure") and not str(root.get("failure")).is_empty():
            return {"ready": false, "error": str(root.get("failure"))}
        var consist := root.get("train") as Node3D
        var doors := root.get("door_system") as Node
        var cab := root.get("cab_runtime") as Node
        if consist != null and doors != null and bool(doors.get("validated")) and cab != null and bool(cab.get("ready_for_play")):
            cars.clear()
            for child in consist.get_children():
                if child is Node3D and str(child.name).begins_with("OriginalV106Car"):
                    cars.append(child)
            if cars.size() == int(settings.get("expected_cars", 4)) and (not _has_property(root, "assembled") or bool(root.get("assembled"))):
                break
        if Time.get_ticks_msec() > deadline:
            return {"ready": false, "error": "TRAIN_CONSTRUCTION_TIMEOUT"}
        await tree.process_frame
    var controller: Node = root.get("door_system")
    if controller.get("leaves").size() != int(settings.get("expected_door_leaves", 64)):
        return {"ready": false, "error": "TRAIN_DOOR_CONTRACT_CHANGED"}
    snapshot = [root]
    snapshot.append_array(root.find_children("*", "", true, false))
    _discover(controller, root.get("cab_runtime"))
    if unsupported_state:
        return {"ready": false, "error": "TRAIN_RUNTIME_STATE_GRAPH_REQUIRES_ADAPTER"}
    return {"ready": true}

func _discover(doors: Node, cab: Node) -> void:
    for leaf in doors.get("leaves"):
        if bool(config.get("batch_rigid_door_panels",false)) and not leaf.parts.is_empty():
            var frame: Node3D=leaf.parts[0].node
            # Only the native leaf's own rigid hierarchy; attached trim parts,
            # decals, animated roots and cab-lazy subtrees keep their guards.
            if frame!=null and not frame is GeometryInstance3D and frame.get_script()==null and not frame.top_level:
                rigid_leaf_frames[frame]=true
        for field in ["parts", "decals"]:
            for part in leaf.get(field, []):
                _protect_tree(part.node, "independent door movement")
    _protect_tree(cab, "native cab controls, mirrors and animated equipment")
    # CAB_B lazily classifies the imported rear frame when the player enters.
    # Keep that exact frame; baking it now would invalidate its mesh discovery.
    for mirror in cab.get("_mirrors"):
        if bool(mirror.get("rear", false)) and mirror.get("frame") is Node:
            _protect_tree(mirror.frame, "rear cab lazy initialization")
    for node in snapshot:
        if node is Skeleton3D or node is RigidBody3D or node is AnimatableBody3D or node is BoneAttachment3D:
            _protect_tree(node, "independent physical/animated hierarchy")
        if node.get_meta("bogie_visual", false) or node.get_meta("converter_dynamic", false):
            _protect_tree(node, "independent bogie/mechanism")
        if node is AnimationPlayer:
            var target := node.get_node_or_null(node.root_node)
            if target != null:
                for animation_name in node.get_animation_list():
                    var animation: Animation = node.get_animation(animation_name)
                    for track in range(animation.get_track_count()):
                        var path: NodePath = animation.track_get_path(track)
                        var animated := target.get_node_or_null(NodePath(str(path).get_slice(":", 0)))
                        if animated != null:
                            _protect_tree(animated, "animation target")
        if node.get_script() != null:
            _scan_state(node)
    for path in config.get("retain_paths", []):
        var retained := root.get_node_or_null(NodePath(path))
        if retained != null:
            _protect_tree(retained, "explicit retention")

func _protect_tree(node: Node, reason: String) -> void:
    if not moving_roots.has(node):
        moving_roots.append(node)
        issues.append({"node_path": str(root.get_path_to(node)), "detail": reason})

func _scan_state(object: Object) -> void:
    if visited.has(object.get_instance_id()):
        return
    visited[object.get_instance_id()] = true
    for property in object.get_property_list():
        if int(property.usage) & PROPERTY_USAGE_SCRIPT_VARIABLE:
            _scan_value(object.get(property.name))

func _scan_value(value: Variant) -> void:
    if state_depth > 64:
        unsupported_state = true
        return
    state_depth += 1
    if value is Node:
        # A direct mesh reference can be modified by a controller later. A
        # reference to the train/car container does NOT mark every child mutable.
        if value is GeometryInstance3D or value is CollisionShape3D or value is Light3D:
            protected_nodes[value.get_instance_id()] = true
    elif value is Resource:
        mutable_resources[value.get_instance_id()] = true
    elif value is RefCounted and value.get_script() != null:
        _scan_state(value)
    elif value is Array:
        for child in value:
            _scan_value(child)
    elif value is Dictionary:
        for key in value:
            _scan_value(key)
            _scan_value(value[key])
    elif value is Callable and value.is_valid():
        _scan_value(value.get_object())
        for argument in value.get_bound_arguments():
            _scan_value(argument)
    state_depth -= 1

func frame_for(node: Node) -> Node3D:
    if not rigid_leaf_frames.is_empty():
        var parent: Node=node.get_parent()
        while parent!=null and parent!=root:
            if rigid_leaf_frames.has(parent): return parent as Node3D
            parent=parent.get_parent()
    for car in cars:
        if car == node or car.is_ancestor_of(node):
            return car
    return null # Couplers are posed independently; never merge across cars.

func static_reason(node: Node) -> String:
    if protected_nodes.has(node.get_instance_id()):
        return "referenced by native runtime state"
    var frame := frame_for(node)
    if frame == null:
        return "outside a known rigid car frame"
    for moving in moving_roots:
        if moving==frame and rigid_leaf_frames.has(frame): continue
        if node == moving or moving.is_ancestor_of(node):
            return "independent mechanism or retained subtree"
    var ancestor: Node = node
    while ancestor != frame:
        if ancestor == null:
            return "car hierarchy changed"
        if ancestor.get_script() != null:
            return "scripted geometry requires an explicit immutable adapter"
        if ancestor is Node3D and (not ancestor.visible or ancestor.top_level):
            return "hidden/top-level source may be revealed or moved later"
        ancestor = ancestor.get_parent()
    return ""

func mutable(resource: Resource) -> bool:
    return resource != null and (resource.resource_local_to_scene or mutable_resources.has(resource.get_instance_id()))

func source_contract() -> Dictionary:
    var door_data: Array = []
    for leaf in root.get("door_system").get("leaves"):
        var parts: Array = []
        for part in leaf.parts:
            parts.append({"path": str(root.get_path_to(part.node)), "origin_m": _v(part.origin), "slide_axis": _v(part.slide_axis)})
        door_data.append({"parts": parts, "center_m": _v(leaf.center), "seam_m": leaf.seam, "direction": leaf.direction})
    var car_data: Array = []
    for car in cars:
        car_data.append({"path": str(root.get_path_to(car)), "local_transform": _pose(car.transform)})
    return {"cars": car_data, "doors": door_data, "units": "metres",
        "source_scene": config.source_scene, "source_commit": config.source_commit,
        "door_parameters_source": "res://scripts/v33_door_controller.gd",
        "functional_sources": config.get("functional_sources", [])}

func runtime_script(parent: String, plan_path: String) -> String:
    var text := "extends " + JSON.stringify(parent) + "\n"
    text += "## Generated from an exact source request; native mechanics stay authoritative.\n"
    text += "const TrainPreparedRuntime = preload(\"res://tools/train_converter/runtime.gd\")\n"
    text += "const TrainPreparedPlan = preload(" + JSON.stringify(plan_path) + ")\n\n"
    text += "func _attach_fourth_car(third_car: Node3D, third_bounds: AABB) -> void:\n"
    text += "    super._attach_fourth_car(third_car, third_bounds)\n"
    text += "    var result: Dictionary = TrainPreparedRuntime.install(self, TrainPreparedPlan)\n"
    text += "    if not result.get(\"ready\", false):\n"
    text += "        push_warning(str(result.get(\"error\", \"TRAIN_PREPARED_UNAVAILABLE\")))\n"
    return text

static func _has_property(object: Object, wanted: String) -> bool:
    for property in object.get_property_list():
        if str(property.name) == wanted:
            return true
    return false

static func _v(point: Vector3) -> Array:
    return [point.x, point.y, point.z]

static func _pose(pose: Transform3D) -> Array:
    return [_v(pose.basis.x), _v(pose.basis.y), _v(pose.basis.z), _v(pose.origin)]
