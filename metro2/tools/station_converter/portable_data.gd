extends RefCounted
## Geometry lives losslessly in portable_source.scn. JSON describes its
## hierarchy, standard resources, physics, lights and functional sidecars.
const Walk = preload("res://modules/gameplay/walk_lite.gd")
var resources: Dictionary = {}
var keys: Dictionary = {}

func describe(root: Node3D, config: Dictionary, source_key: String, stairs: Array) -> Dictionary:
    var objects: Array = []
    var nodes: Array[Node] = [root]
    nodes.append_array(root.find_children("*","",true,false))
    var inverse := root.global_transform.affine_inverse()
    for node in nodes:
        var item: Dictionary = {"path":str(root.get_path_to(node)),"class":node.get_class()}
        if node is Node3D:
            item["transform_m"] = Walk.encode(inverse*node.global_transform)
            item["local_transform_m"] = Walk.encode(node.transform)
            item["visible"] = node.visible
        if node.get_script()!=null: item["script_source"]=node.get_script().resource_path
        if node is MeshInstance3D and node.mesh!=null:
            item["mesh"] = _resource(node.mesh)
            item["materials"] = []
            for surface in range(node.mesh.get_surface_count()): item.materials.append(_resource(node.get_active_material(surface)))
            item["geometry_source"] = {"scene":"portable_source.scn","node":item.path,"property":"mesh"}
            item["skin"] = _resource(node.skin)
            item["skeleton"] = str(node.skeleton)
        if node is MultiMeshInstance3D and node.multimesh!=null:
            item["multimesh"] = _resource(node.multimesh)
            item["geometry_source"] = {"scene":"portable_source.scn","node":item.path,"property":"multimesh"}
        if node is CollisionShape3D:
            item["shape"] = _resource(node.shape)
            item["disabled"] = node.disabled
        if node is CollisionObject3D:
            item["collision_layer"] = node.collision_layer
            item["collision_mask"] = node.collision_mask
        if node is Light3D:
            item["lighting"] = _properties(node,["light_color","light_energy","light_indirect_energy","light_size",
                "light_cull_mask","shadow_enabled","shadow_bias","shadow_normal_bias","omni_range","omni_attenuation",
                "spot_range","spot_attenuation","spot_angle","spot_angle_attenuation"])
        if node is Marker3D: item["functional_point"] = true
        var metadata: Dictionary = {}
        for key in node.get_meta_list():
            if str(key).begins_with("metro_walk") or str(key).begins_with("android_native"): continue
            metadata[str(key)] = _value(node.get_meta(key))
        if not metadata.is_empty(): item["metadata"]=metadata
        objects.append(item)
    var walking = _value(root.get_meta("metro_walk_lite_data",{}))
    return {"schema":"metro2.station-prepared/1","module_id":config.module_id,
        "converter_version":"1.0.0","source_commit":config.source_commit,"source_key":source_key,
        "coordinate_system":config.coordinate_system,"source_scene":config.source_scene,
        "original_sources_retained":true,"unmerged_geometry":"portable_source.scn","objects":objects,
        "resources":resources,"stairs":stairs,"walking_physics":walking,"functional_sources":config.get("functional_sources",[]),
        "loader_contract":"native_callback_with_prepared_walk_data_v1",
        "roblox":{"geometry_format_planned":"glTF2/GLB","functional_format":"JSON",
            "export_implemented":false,"luau_required":true,"scale_conversion":"not assigned",
            "limitations":["Godot shaders, viewport mirrors and light/shadow settings require target adaptation",
                "Animation, skin and custom mesh formats are retained, not certified as exportable"]}}

func _properties(object: Object, wanted: Array) -> Dictionary:
    var result: Dictionary = {}
    for property in object.get_property_list():
        if str(property.name) in wanted: result[str(property.name)]=_value(object.get(property.name))
    return result

func _resource(resource: Resource) -> String:
    if resource==null: return ""
    var instance: int = resource.get_instance_id()
    if keys.has(instance): return keys[instance]
    var key := "r"+str(keys.size())
    keys[instance]=key
    resources[key]={"class":resource.get_class(),"source_path":resource.resource_path}
    var properties: Dictionary = {}
    if resource is Mesh:
        properties["surface_count"]=resource.get_surface_count()
        properties["surfaces"]=[]
        for i in range(resource.get_surface_count()):
            var arrays: Array = resource.surface_get_arrays(i)
            var channels: Array = []
            for channel in range(arrays.size()):
                if arrays[channel]!=null and arrays[channel].size()>0: channels.append(channel)
            properties.surfaces.append({"channels":channels,"material":_resource(resource.surface_get_material(i))})
    elif resource is MultiMesh:
        properties=_properties(resource,["transform_format","instance_count","visible_instance_count","use_colors","use_custom_data"])
        properties["mesh"]=_resource(resource.mesh)
        properties["instance_data"]="retained in portable_source.scn"
    elif resource is Texture2D:
        properties={"width":resource.get_width(),"height":resource.get_height()}
    else:
        for property in resource.get_property_list():
            if not (int(property.usage)&PROPERTY_USAGE_STORAGE): continue
            var name: String = str(property.name)
            if name in ["script","resource_path","resource_name","resource_local_to_scene"]: continue
            properties[name]=_value(resource.get(name))
        if resource is ShaderMaterial and resource.shader!=null:
            properties["shader_code"]=resource.shader.code
            properties["uniforms"]={}
            for uniform in resource.shader.get_shader_uniform_list():
                properties.uniforms[str(uniform.name)] = _value(resource.get_shader_parameter(uniform.name))
    resources[key]["properties"]=properties
    return key

func _value(value):
    match typeof(value):
        TYPE_NIL,TYPE_BOOL,TYPE_INT,TYPE_FLOAT,TYPE_STRING: return value
        TYPE_STRING_NAME,TYPE_NODE_PATH: return str(value)
        TYPE_VECTOR2: return [value.x,value.y]
        TYPE_VECTOR3: return [value.x,value.y,value.z]
        TYPE_VECTOR4: return [value.x,value.y,value.z,value.w]
        TYPE_COLOR: return [value.r,value.g,value.b,value.a]
        TYPE_BASIS: return [Walk.array3(value.x),Walk.array3(value.y),Walk.array3(value.z)]
        TYPE_TRANSFORM3D: return Walk.encode(value)
        TYPE_AABB: return [Walk.array3(value.position),Walk.array3(value.size)]
        TYPE_DICTIONARY:
            var output: Dictionary = {}
            for key in value: output[str(key)]=_value(value[key])
            return output
        TYPE_OBJECT:
            if value is Resource: return {"resource":_resource(value)}
            if value is Node: return {"node_name":str(value.name)}
            return {"retained_by_source":true,"type":value.get_class() if value!=null else "null"}
    if value is Array or typeof(value) in [TYPE_PACKED_BYTE_ARRAY,TYPE_PACKED_INT32_ARRAY,TYPE_PACKED_INT64_ARRAY,
        TYPE_PACKED_FLOAT32_ARRAY,TYPE_PACKED_FLOAT64_ARRAY,TYPE_PACKED_STRING_ARRAY,TYPE_PACKED_VECTOR2_ARRAY,
        TYPE_PACKED_VECTOR3_ARRAY,TYPE_PACKED_COLOR_ARRAY,TYPE_PACKED_VECTOR4_ARRAY]:
        var array: Array = []
        for element in value: array.append(_value(element))
        return array
    return {"encoded_variant":var_to_str(value)}
