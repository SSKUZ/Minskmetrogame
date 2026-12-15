extends RefCounted
## Lossless triangle batching, bounded by cell/material/render state/vertex count.
## Unsupported attributes stay on their original nodes rather than being dropped.
var groups: Dictionary = {}
var limitations: Array = []
var emitted := 0
var config: Dictionary
var root: Node3D
var output: Node3D
var animated_roots: Array[Node] = []

func compile(source: Node3D, settings: Dictionary) -> Dictionary:
    root = source
    config = settings
    output = Node3D.new()
    output.name = "PreparedStaticGeometry"
    root.add_child(output)
    for player in root.find_children("*","AnimationPlayer",true,false):
        var target: Node = player.get_node_or_null(player.root_node)
        if target!=null: animated_roots.append(target)
    var nodes: Array[Node] = root.find_children("*","GeometryInstance3D",true,false)
    for node in nodes:
        if not _static(node): continue
        if node is MultiMeshInstance3D:
            _multi(node)
        elif node is MeshInstance3D:
            _mesh(node)
    for key in groups.keys(): _flush(key)
    return {"chunks":emitted,"limitations":limitations}

func _static(node: Node) -> bool:
    if node is Node3D and (not node.is_visible_in_tree() or node.top_level): return false
    var culling = node.get("custom_aabb")
    var dependency = node.get("visibility_parent")
    if (culling is AABB and culling.size!=Vector3.ZERO) or (dependency is NodePath and not dependency.is_empty()):
        limitations.append({"node":str(root.get_path_to(node)),"retained":"custom culling/visibility dependency"})
        return false
    for animated in animated_roots:
        if animated==node or animated.is_ancestor_of(node): return false
    var path: String = str(root.get_path_to(node))
    for retained in config.get("retain_paths",[]):
        if path==retained or path.begins_with(str(retained)+"/"): return false
    var current: Node = node
    while current!=root:
        if current.get_script()!=null or current.get_meta("converter_dynamic",false): return false
        if current is AnimatableBody3D or current is RigidBody3D or current is Skeleton3D: return false
        if current.find_children("*","AnimationPlayer",true,false).size()>0: return false
        current = current.get_parent()
    return true

func _properties(node: GeometryInstance3D) -> String:
    var values: Array = []
    for key in ["layers","cast_shadow","gi_mode","material_overlay","extra_cull_margin",
        "visibility_range_begin","visibility_range_end","visibility_range_begin_margin",
        "visibility_range_end_margin","visibility_range_fade_mode","lod_bias","sorting_offset",
        "sorting_use_aabb_center","ignore_occlusion_culling","transparency"]:
        values.append(node.get(key))
    return str(values)

func _cell(point: Vector3) -> String:
    var length: float = float(config.get("chunk_metres",12.0))
    return "%d_%d_%d" % [floori(point.x/length),floori(point.y/length),floori(point.z/length)]

func _clone(node: GeometryInstance3D) -> GeometryInstance3D:
    var copy := node.duplicate(0) as GeometryInstance3D
    for child in copy.get_children(): child.free()
    copy.owner = null
    copy.name = "Chunk%d" % emitted
    output.add_child(copy)
    emitted += 1
    return copy

func _multi(node: MultiMeshInstance3D) -> void:
    var bank: MultiMesh = node.multimesh
    if bank==null or bank.mesh==null or bank.transform_format!=MultiMesh.TRANSFORM_3D: return
    var transform: Transform3D = root.global_transform.affine_inverse()*node.global_transform
    var cells: Dictionary = {}
    for i in range(bank.instance_count):
        var key := _cell(transform*bank.get_instance_transform(i)*bank.mesh.get_aabb().get_center())
        if not cells.has(key): cells[key]=[]
        cells[key].append(i)
    for key in cells:
        var indices: Array = cells[key]
        var multi := MultiMesh.new()
        multi.transform_format = MultiMesh.TRANSFORM_3D
        multi.use_colors = bank.use_colors
        multi.use_custom_data = bank.use_custom_data
        multi.mesh = bank.mesh
        multi.instance_count = indices.size()
        var active := 0
        for i in range(indices.size()):
            var original: int = int(indices[i])
            multi.set_instance_transform(i,bank.get_instance_transform(original))
            if bank.use_colors: multi.set_instance_color(i,bank.get_instance_color(original))
            if bank.use_custom_data: multi.set_instance_custom_data(i,bank.get_instance_custom_data(original))
            if bank.visible_instance_count<0 or original<bank.visible_instance_count: active+=1
        multi.visible_instance_count = active
        var copy := _clone(node) as MultiMeshInstance3D
        copy.transform = transform
        copy.multimesh = multi
    node.multimesh = null

func _mesh(node: MeshInstance3D) -> void:
    var mesh: Mesh = node.mesh
    if mesh==null or node.skin!=null or (mesh is ArrayMesh and (mesh as ArrayMesh).get_blend_shape_count()>0): return
    # Imported resources may contain LODs/compression not accessible through
    # the generic Mesh API. Retain them intact; no unverified format promise.
    if not mesh is ArrayMesh and not mesh is PrimitiveMesh: return
    if not mesh.resource_path.is_empty() and not mesh.resource_path.contains("::"):
        limitations.append({"node":str(root.get_path_to(node)),"retained":"external mesh / imported LOD contract"})
        return
    var transform: Transform3D = root.global_transform.affine_inverse()*node.global_transform
    if absf(transform.basis.determinant())<0.0000001: return
    for surface in range(mesh.get_surface_count()):
        if mesh is ArrayMesh and (mesh as ArrayMesh).surface_get_primitive_type(surface)!=Mesh.PRIMITIVE_TRIANGLES: return
        var arrays: Array = mesh.surface_get_arrays(surface)
        if arrays.size()!=Mesh.ARRAY_MAX or arrays[Mesh.ARRAY_VERTEX]==null: return
        for channel in [Mesh.ARRAY_BONES,Mesh.ARRAY_WEIGHTS,Mesh.ARRAY_CUSTOM0,Mesh.ARRAY_CUSTOM1,Mesh.ARRAY_CUSTOM2,Mesh.ARRAY_CUSTOM3]:
            if arrays[channel]!=null and arrays[channel].size()>0:
                limitations.append({"node":str(root.get_path_to(node)),"retained":"skinning/custom vertex format"})
                return
        var material: Material = node.get_active_material(surface)
        if material is BaseMaterial3D and material.transparency==BaseMaterial3D.TRANSPARENCY_ALPHA:
            return # Retain transparent object sorting/identity.
    for surface in range(mesh.get_surface_count()):
        _surface(node,surface,transform)
    node.mesh = null

func _surface(node: MeshInstance3D, surface: int, transform: Transform3D) -> void:
    var arrays: Array = node.mesh.surface_get_arrays(surface)
    var material: Material = node.get_active_material(surface)
    # Keep MODEL_MATRIX/local-triplanar semantics for custom shaders. Such
    # triangles still partition spatially, but only within this original node.
    var local_frame: bool = material is ShaderMaterial
    if material is BaseMaterial3D:
        local_frame = material.uv1_triplanar and not material.uv1_world_triplanar
    var path: String = str(root.get_path_to(node))
    var format := ""
    for i in range(Mesh.ARRAY_MAX):
        if arrays[i]!=null and arrays[i].size()>0: format+=str(i)+":"
    var policy: String = path+":"+str(surface) if local_frame else "world"
    var signature: String = str(material.get_instance_id() if material!=null else 0)+_properties(node)+format+policy
    var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
    var indices := PackedInt32Array()
    if arrays[Mesh.ARRAY_INDEX]!=null: indices=arrays[Mesh.ARRAY_INDEX]
    if indices.is_empty():
        for i in range(vertices.size()): indices.append(i)
    var normal_basis := transform.basis.inverse().transposed()
    for triangle in range(0,indices.size(),3):
        if triangle+2>=indices.size(): break
        var ids: Array = [indices[triangle],indices[triangle+1],indices[triangle+2]]
        var center: Vector3 = (vertices[ids[0]]+vertices[ids[1]]+vertices[ids[2]])/3.0
        var key: String = signature+_cell(transform*center)
        if not groups.has(key): _group(key,node,material,transform if local_frame else Transform3D.IDENTITY)
        if groups[key].arrays[Mesh.ARRAY_VERTEX].size()+3>int(config.get("max_vertices",60000)):
            _flush(key)
            _group(key,node,material,transform if local_frame else Transform3D.IDENTITY)
        var group: Dictionary = groups[key]
        if not local_frame and transform.basis.determinant()<0: ids.reverse()
        for index in ids:
            var vertex_key: String = path+":"+str(surface)+":"+str(index)
            if not group.remap.has(vertex_key):
                group.remap[vertex_key]=group.arrays[Mesh.ARRAY_VERTEX].size()
                group.arrays[Mesh.ARRAY_VERTEX].append(vertices[index] if local_frame else transform*vertices[index])
                for channel in [Mesh.ARRAY_NORMAL,Mesh.ARRAY_COLOR,Mesh.ARRAY_TEX_UV,Mesh.ARRAY_TEX_UV2]:
                    if arrays[channel]==null or arrays[channel].is_empty(): continue
                    var value = arrays[channel][index]
                    if channel==Mesh.ARRAY_NORMAL and not local_frame: value=(normal_basis*value).normalized()
                    if group.arrays[channel]==null: group.arrays[channel]=arrays[channel].slice(0,0)
                    group.arrays[channel].append(value)
                if arrays[Mesh.ARRAY_TANGENT]!=null and not arrays[Mesh.ARRAY_TANGENT].is_empty():
                    if group.arrays[Mesh.ARRAY_TANGENT]==null: group.arrays[Mesh.ARRAY_TANGENT]=PackedFloat32Array()
                    var offset: int = index*4
                    var tangent := Vector3(arrays[Mesh.ARRAY_TANGENT][offset],arrays[Mesh.ARRAY_TANGENT][offset+1],arrays[Mesh.ARRAY_TANGENT][offset+2])
                    var w: float = arrays[Mesh.ARRAY_TANGENT][offset+3]
                    if not local_frame:
                        tangent=(transform.basis*tangent).normalized()
                        if arrays[Mesh.ARRAY_NORMAL]!=null and not arrays[Mesh.ARRAY_NORMAL].is_empty():
                            var normal: Vector3 = (normal_basis*arrays[Mesh.ARRAY_NORMAL][index]).normalized()
                            tangent=(tangent-normal*normal.dot(tangent)).normalized()
                        w*=signf(transform.basis.determinant())
                    group.arrays[Mesh.ARRAY_TANGENT].append_array(PackedFloat32Array([tangent.x,tangent.y,tangent.z,w]))
            group.arrays[Mesh.ARRAY_INDEX].append(group.remap[vertex_key])

func _group(key: String,node: MeshInstance3D,material: Material,transform: Transform3D) -> void:
    var arrays: Array = []
    arrays.resize(Mesh.ARRAY_MAX)
    arrays[Mesh.ARRAY_VERTEX]=PackedVector3Array()
    arrays[Mesh.ARRAY_INDEX]=PackedInt32Array()
    groups[key]={"arrays":arrays,"material":material,"prototype":node,"transform":transform,"remap":{}}

func _flush(key: String) -> void:
    var group: Dictionary = groups[key]
    var mesh := ArrayMesh.new()
    mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,group.arrays)
    mesh.surface_set_material(0,group.material)
    var copy := _clone(group.prototype) as MeshInstance3D
    copy.transform = group.transform
    copy.mesh = mesh
    copy.material_override = null
    for surface in range(copy.get_surface_override_material_count()): copy.set_surface_override_material(surface,null)
    groups.erase(key)
