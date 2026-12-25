extends RefCounted
## Portable contract v1 plus exact source hierarchy in extensions and snapshot.
var material_ids: Dictionary = {}
var texture_ids: Dictionary = {}
var materials: Array = []
var textures: Array = []

func describe(root: Node3D, adapter: Variant, config: Dictionary, key: String, summary: Dictionary) -> Dictionary:
    var objects: Array = []
    var geometry: Array = []
    var points: Array = []
    var animations: Array = []
    for node in adapter.snapshot:
        var path := str(root.get_path_to(node))
        var item := {"path": path, "class": node.get_class()}
        if node is Node3D:
            item["local_transform_m"] = pose(node.transform)
            item["visible"] = node.visible
        if node.get_script() != null:
            item["script"] = node.get_script().resource_path
        if node is MeshInstance3D and node.mesh != null:
            var bindings: Array = []
            for surface in range(node.mesh.get_surface_count()):
                var material: Material = node.get_active_material(surface)
                if material != null:
                    bindings.append({"node_path": path, "surface": surface, "material_id": _material(material)})
            geometry.append({"id": "geometry_%d" % geometry.size(), "kind": "scene",
                "path": "portable_source.scn", "node_path": path, "status": "declared",
                "requires_initialization": false, "surface_bindings": bindings})
            item["mesh_source"] = {"scene": "portable_source.scn", "node_path": path, "property": "mesh"}
            item["skin_source"] = node.skin.resource_path if node.skin != null else ""
            item["skeleton"] = str(node.skeleton)
        if node is MultiMeshInstance3D and node.multimesh != null:
            item["multimesh_source"] = {"scene": "portable_source.scn", "node_path": path, "property": "multimesh"}
        if node is Marker3D:
            points.append({"id": path, "role": "custom", "node_path": path,
                "transform": pose(root.global_transform.affine_inverse() * node.global_transform)})
        if node is CollisionShape3D:
            item["physics"] = {"shape_class": node.shape.get_class() if node.shape != null else "",
                "shape_source": "portable_source.scn", "disabled": node.disabled}
        if node is CollisionObject3D:
            item["collision_layer"] = node.collision_layer
            item["collision_mask"] = node.collision_mask
        if node is Light3D:
            item["lighting"] = {"colour": _value(node.light_color), "energy": node.light_energy,
                "cull_mask": node.light_cull_mask, "shadows": node.shadow_enabled}
        if node is AnimationPlayer:
            for name in node.get_animation_list():
                var clip: Animation = node.get_animation(name)
                animations.append({"id": path + ":" + str(name), "source": {"path": "portable_source.scn", "symbol": path},
                    "clip_name": name, "duration_seconds": clip.length, "loop": clip.loop_mode != Animation.LOOP_NONE,
                    "retargeting": "unassessed"})
        var metadata: Dictionary = {}
        for name in node.get_meta_list():
            metadata[str(name)] = _value(node.get_meta(name))
        if not metadata.is_empty():
            item["metadata"] = metadata
        objects.append(item)
    if geometry.is_empty():
        geometry.append({"id": "source", "kind": "scene", "path": config.source_scene, "status": "adaptation_required"})
    var references: Array = []
    for path in config.get("functional_sources", []):
        references.append({"id": "source_%d" % references.size(), "path": path,
            "purpose": "other", "format": "JSON", "notes": "Original parameters retained; no inferred replacement values."})
    return {"format_version": 1,
        "module": {"id": config.module_id, "type": "train", "scene": config.source_scene, "source_commit": config.source_commit},
        "source_frame": {"engine": "Godot", "engine_version": "4.3", "metres_per_unit": 1.0,
            "handedness": "right", "up_axis": "+Y", "forward_axis": "-Z", "route_positive_axis": "+Z",
            "origin": "module_root", "matrix_layout": "column_major_4x4", "quaternion_layout": "xyzw"},
        "target_frame": {"platform": "Roblox", "studs_per_metre": null, "basis_from_source": null},
        "geometry_sources": geometry, "materials": materials, "textures": textures, "points": points, "zones": [],
        "data": {"parameters": [], "routes": [], "equipment_states": [], "animations": animations, "references": references},
        "adapter_hints": [{"id": "train_runtime", "reason": "Native Godot movement, doors, cab and passenger logic need Luau adaptation."}],
        "limitations": [{"code": "not_exported", "detail": "No Roblox/glTF export or compatibility certification performed."},
            {"code": "native_construction", "detail": "Native functional construction is retained; prepared render plan installs once after readiness."},
            {"code": "native_rendering", "detail": "Godot shaders, viewport textures, lights and shadows need target adaptation."}],
        "extensions": {"train_converter": {"schema": 1, "source_key": key, "original_sources_retained": true,
            "unmerged_geometry": "portable_source.scn", "objects": objects,
            "functional_contract": adapter.source_contract(), "summary": summary}}}

func _material(material: Material) -> String:
    var handle := material.get_instance_id()
    if material_ids.has(handle):
        return material_ids[handle]
    var id := "material_%d" % material_ids.size()
    material_ids[handle] = id
    var item := {"id": id, "source_path": material.resource_path, "source_class": material.get_class()}
    if material is BaseMaterial3D:
        item["albedo"] = _value(material.albedo_color)
        item["metallic"] = material.metallic
        item["roughness"] = material.roughness
        item["emission"] = [material.emission.r, material.emission.g, material.emission.b]
        item["emission_energy"] = material.emission_energy_multiplier
        item["double_sided"] = material.cull_mode == BaseMaterial3D.CULL_DISABLED
        item["alpha_mode"] = "opaque" if material.transparency == BaseMaterial3D.TRANSPARENCY_DISABLED else "blend"
        var bindings: Dictionary = {}
        for property in material.get_property_list():
            var value: Variant = material.get(property.name)
            if value is Texture2D:
                bindings[str(property.name)] = _texture(value)
        item["texture_bindings"] = bindings
    elif material is ShaderMaterial:
        var parameters: Dictionary = {}
        if material.shader != null:
            for uniform in material.shader.get_shader_uniform_list():
                parameters[str(uniform.name)] = _value(material.get_shader_parameter(uniform.name))
        item["shader"] = {"path": material.shader.resource_path if material.shader != null else "",
            "parameters": parameters, "adaptation": "required"}
    materials.append(item)
    return id

func _texture(texture: Texture2D) -> String:
    var handle := texture.get_instance_id()
    if texture_ids.has(handle):
        return texture_ids[handle]
    var id := "texture_%d" % texture_ids.size()
    texture_ids[handle] = id
    var kind := "viewport" if texture is ViewportTexture else "file" if not texture.resource_path.is_empty() else "procedural"
    var item := {"id": id, "source": kind, "usage": "other",
        "parameters": {"width": texture.get_width(), "height": texture.get_height()}}
    if kind == "file":
        item["path"] = texture.resource_path
    textures.append(item)
    return id

func _value(value: Variant) -> Variant:
    if value is Texture2D:
        return {"texture_id": _texture(value)}
    if value is Node:
        return {"native_node_name": str(value.name)}
    if value is Resource:
        return {"source_path": value.resource_path, "source_class": value.get_class(), "retained_in_snapshot": true}
    if value is Array:
        var output: Array = []
        for item in value:
            output.append(_value(item))
        return output
    if value is Dictionary:
        var output: Dictionary = {}
        for key in value:
            output[str(key)] = _value(value[key])
        return output
    match typeof(value):
        TYPE_NIL, TYPE_BOOL, TYPE_INT, TYPE_FLOAT, TYPE_STRING:
            return value
        TYPE_STRING_NAME, TYPE_NODE_PATH:
            return str(value)
        TYPE_VECTOR3:
            return [value.x, value.y, value.z]
        TYPE_VECTOR2:
            return [value.x, value.y]
        TYPE_VECTOR4, TYPE_QUATERNION:
            return [value.x, value.y, value.z, value.w]
        TYPE_COLOR:
            return [value.r, value.g, value.b, value.a]
        TYPE_TRANSFORM3D:
            return pose(value)
        TYPE_AABB:
            return {"position": _value(value.position), "size": _value(value.size)}
    return {"native_variant": var_to_str(value)}

static func pose(value: Transform3D) -> Array:
    return [value.basis.x.x, value.basis.x.y, value.basis.x.z, 0.0,
        value.basis.y.x, value.basis.y.y, value.basis.y.z, 0.0,
        value.basis.z.x, value.basis.z.y, value.basis.z.z, 0.0,
        value.origin.x, value.origin.y, value.origin.z, 1.0]
