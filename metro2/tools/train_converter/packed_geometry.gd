extends RefCounted
## Lossless batches within each rigid, locally visible frame. Geometry that
## needs independent alpha sorting, LODs, animation or instance uniforms stays.
const State = preload("res://tools/train_converter/packed_state.gd")
const Pool = preload("res://tools/train_converter/resource_pool.gd")
const Wear = preload("res://tools/train_converter/shader_adapter.gd")
const CAB_SHADER := "res://scripts/cab_r36_material.gdshader"
const CAB_SHADER_SHA256 := "4fbb1c598fd106360c86836b0a91d5de2562a509e12554d5eac63b04867c62cb"
const ARRAY_CACHE := "res://generated/trains/mesh_cache/"
const ARRAY_FORMAT_VERSION := 1
const ATTRIBUTES := [Mesh.ARRAY_VERTEX, Mesh.ARRAY_NORMAL, Mesh.ARRAY_TANGENT,
    Mesh.ARRAY_COLOR, Mesh.ARRAY_TEX_UV, Mesh.ARRAY_TEX_UV2]
var pool := Pool.new()
var wear := Wear.new()
var anchors: Dictionary = {}
var retained: Dictionary = {}
var mutable_materials: Dictionary = {}
var view_materials: Dictionary = {}
var groups: Dictionary = {}
var empty_candidates: Dictionary = {}
var opaque_materials: Dictionary = {}
var known_shaders: Dictionary = {}
var retained_reasons: Dictionary = {}
var spatial_extent := 4.0
var max_vertices := 60000
var instance_minimum := 4
var meshes_built := 0
var instanced := 0
var removed := 0
var error := ""
var reused_surfaces := 0

func mutable(resource: Resource) -> bool:
    return resource.resource_local_to_scene or mutable_materials.has(resource)

func compile(train: Node3D, settings: Dictionary) -> void:
    pool.adapter = self
    DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(ARRAY_CACHE))
    spatial_extent = float(settings.chunk_metres)
    max_vertices = int(settings.max_vertices)
    instance_minimum = int(settings.instance_minimum)
    var candidates: Array[MeshInstance3D] = []
    for car in train.get_children():
        if not car is Node3D or not str(car.name).begins_with("OriginalV106Car"): continue
        anchors[car] = "car"
        for item in car.find_children("*","MeshInstance3D",true,false):
            candidates.append(item)
    for node in candidates:
        if node.mesh == null: continue
        var frame := _frame(node)
        _collect(node,frame)
    for group in groups.values():
        _compile_group(group)
        if not error.is_empty():
            pool.adapter = null
            return
    # Source nodes whose geometry was baked are gone. Delete only empty
    # structural ancestors without contracts or independently changing state.
    var descendants := train.find_children("*","Node3D",true,false)
    descendants.reverse()
    for node in descendants:
        if node.get_class() != "Node3D" or node.get_child_count() != 0: continue
        if (empty_candidates.has(node) and not anchors.has(node) and not retained.has(node)
                and node.get_script() == null and node.get_meta_list().is_empty()):
            node.free()
    # The pool must not retain its owning RefCounted compiler.
    pool.adapter = null

func _frame(node: MeshInstance3D) -> Node3D:
    var cursor := node.get_parent()
    while cursor is Node3D:
        if anchors.has(cursor) or not cursor.visible or cursor.top_level:
            return cursor
        if cursor.get_script() != null or cursor is GeometryInstance3D: return null
        cursor = cursor.get_parent()
    return null

func _collect(node: MeshInstance3D, frame: Node3D) -> void:
    var reason := _retention(node,frame)
    if not reason.is_empty():
        retained_reasons[reason] = int(retained_reasons.get(reason,0))+1
        _share_source_resources(node)
        return
    var transform := _relative_pose(frame,node)
    var box := transform * node.get_aabb()
    var center := box.get_center()
    var role := str(anchors.get(frame,"attached"))
    if role == "car" or role == "rear_frame":
        # Distinguish the underframe, side shells and interior; the native
        # render layers still select the relevant passes for every camera.
        if box.end.y < 0.9: role = "underframe"
        elif absf(center.x) >= 1.22 and box.size.x < 0.40:
            role = "side_left" if center.x < 0.0 else "side_right"
        else: role = "body_and_saloon"
    var policy: Array = []
    for field in State.RENDER_FIELDS: policy.append(node.get(field))
    var rear: Variant = node.get_meta("v106_rear_driver_visible") if node.has_meta("v106_rear_driver_visible") else null
    var cell := floori(center.z / spatial_extent) if role in ["underframe","side_left","side_right","body_and_saloon"] else floori(center.z / 2.0) if role == "cab" else 0
    var span := Vector2i.ZERO
    if box.size.z > spatial_extent:
        span = Vector2i(floori(box.position.z/spatial_extent),ceili(box.end.z/spatial_extent))
    var key := str([frame.get_instance_id(),role,cell,span,node.visible,rear,policy])
    if not groups.has(key): groups[key] = {"frame":frame,"role":role,"items":[]}
    var parts: Array = []
    var total := 0
    for s in node.mesh.get_surface_count():
        var arrays: Array = node.mesh.surface_get_arrays(s)
        var paint := _paint(node,node.get_active_material(s))
        if paint is ShaderMaterial and not _is_native_cab_shader(paint.shader):
            paint = wear.rebase(paint,transform)
        paint = pool.canonical(paint)
        var channels := 0
        for attribute in ATTRIBUTES:
            if arrays[attribute] != null and not arrays[attribute].is_empty(): channels |= 1 << attribute
        parts.append({"material":paint,"arrays":arrays,"channels":channels})
        total += arrays[Mesh.ARRAY_VERTEX].size()
    if total > max_vertices:
        _share_source_resources(node)
        retained_reasons["large source"] = int(retained_reasons.get("large source",0))+1
        return
    groups[key].items.append({"node":node,"id":node.get_instance_id(),"parts":parts,"pose":transform,"vertices":total,"bounds":box})

func _retention(node: MeshInstance3D, frame: Node3D) -> String:
    if frame == null or retained.has(node) or anchors.has(node) or node.get_child_count() != 0 or node.get_script() != null:
        return "functional geometry"
    if node.top_level or node.skin != null or not node.skeleton.is_empty() and node.get_node_or_null(node.skeleton) is Skeleton3D:
        return "independent skin or pose"
    if node.visibility_range_begin != 0.0 or node.visibility_range_end != 0.0 or not node.visibility_parent.is_empty() or node.custom_aabb.size != Vector3.ZERO:
        return "authored culling"
    if node.material_overlay != null or node.transparency != 0.0:
        return "overlay or transparency"
    for property in node.get_property_list():
        if str(property.name).begins_with("instance_shader_parameters/"):
            return "instance shader uniforms"
    for key in node.get_meta_list():
        if key != &"v106_rear_driver_visible": return "source metadata"
    var mesh: Mesh = node.mesh
    if mesh.get_surface_count() == 0: return "empty source"
    if mesh is ArrayMesh:
        if mesh.get_blend_shape_count() != 0 or mesh.shadow_mesh != null or mesh.custom_aabb.size != Vector3.ZERO:
            return "authored mesh variant"
        var storage: Array = mesh.get("_surfaces")
        if storage.size() != mesh.get_surface_count(): return "unsupported mesh storage"
        for surface in storage:
            if surface.has("lods"): return "authored LOD"
    elif not mesh is PrimitiveMesh:
        return "unsupported mesh type"
    var pose := _relative_pose(frame,node)
    if absf(pose.basis.determinant()) < 0.0000001: return "singular pose"
    for s in mesh.get_surface_count():
        if mesh is ArrayMesh and mesh.surface_get_primitive_type(s) != Mesh.PRIMITIVE_TRIANGLES:
            return "non-triangle surface"
        var material := _paint(node,node.get_active_material(s))
        if view_materials.has(material): return "live display"
        if material is BaseMaterial3D:
            if material.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
                return "independent glass or alpha sorting"
            if material.next_pass != null or material.uv1_triplanar or material.uv2_triplanar or material.grow_enabled \
                    or material.proximity_fade_enabled or material.distance_fade_mode != BaseMaterial3D.DISTANCE_FADE_DISABLED \
                    or material.billboard_mode != BaseMaterial3D.BILLBOARD_DISABLED:
                return "material depends on its original frame"
        elif material is ShaderMaterial:
            if material.shader == null or material.next_pass != null:
                return "shader contract"
            if not _is_native_cab_shader(material.shader) and wear.rebase(material,pose) == null:
                return "shader contract"
        elif material != null: return "unknown material"
        var arrays := mesh.surface_get_arrays(s)
        if arrays.size() != Mesh.ARRAY_MAX or not arrays[Mesh.ARRAY_VERTEX] is PackedVector3Array:
            return "unsupported vertex format"
        for channel in [Mesh.ARRAY_CUSTOM0,Mesh.ARRAY_CUSTOM1,Mesh.ARRAY_CUSTOM2,Mesh.ARRAY_CUSTOM3,Mesh.ARRAY_BONES,Mesh.ARRAY_WEIGHTS]:
            if arrays[channel] != null and not arrays[channel].is_empty(): return "custom vertex channels"
        var length: int = arrays[Mesh.ARRAY_VERTEX].size()
        for channel in [Mesh.ARRAY_NORMAL,Mesh.ARRAY_COLOR,Mesh.ARRAY_TEX_UV,Mesh.ARRAY_TEX_UV2]:
            if arrays[channel] != null and not arrays[channel].is_empty() and arrays[channel].size() != length:
                return "invalid vertex channel"
        if arrays[Mesh.ARRAY_TANGENT] != null and not arrays[Mesh.ARRAY_TANGENT].is_empty() and arrays[Mesh.ARRAY_TANGENT].size() != length*4:
            return "invalid tangent channel"
        var indices: Variant = arrays[Mesh.ARRAY_INDEX]
        if (length if indices == null or indices.is_empty() else indices.size()) % 3 != 0:
            return "invalid triangles"
    return ""

func _is_native_cab_shader(shader: Shader) -> bool:
    if shader.resource_path != CAB_SHADER: return false
    if not known_shaders.has(shader):
        known_shaders[shader] = shader.code.sha256_text() == CAB_SHADER_SHA256
    return known_shaders[shader]

func _paint(node: MeshInstance3D, original: Material) -> Material:
    if not original is BaseMaterial3D or mutable(original) or view_materials.has(original):
        return original
    # Only a constant, fully covered alpha face that already writes depth,
    # has normal blend ordering and never casts shadows can use opaque draw.
    if (original.transparency != BaseMaterial3D.TRANSPARENCY_ALPHA
            or original.albedo_color.a != 1.0 or original.albedo_texture != null
            or original.vertex_color_use_as_albedo or original.refraction_enabled
            or original.blend_mode != BaseMaterial3D.BLEND_MODE_MIX or original.no_depth_test
            or original.depth_draw_mode != BaseMaterial3D.DEPTH_DRAW_ALWAYS
            or original.render_priority != 0 or original.next_pass != null
            or original.proximity_fade_enabled or original.distance_fade_mode != BaseMaterial3D.DISTANCE_FADE_DISABLED
            or node.transparency != 0.0 or node.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF):
        return original
    if not opaque_materials.has(original):
        var opaque := original.duplicate() as BaseMaterial3D
        opaque.transparency = BaseMaterial3D.TRANSPARENCY_DISABLED
        opaque_materials[original] = opaque
    return opaque_materials[original]

func _share_source_resources(node: MeshInstance3D) -> void:
    if node.skin != null: return
    # Read effective overrides before sharing the immutable mesh resource.
    for s in node.mesh.get_surface_count():
        var original := node.get_active_material(s)
        var canonical := pool.canonical(_paint(node,original)) as Material
        if canonical != original:
            if node.material_override != null: node.material_override = canonical
            else: node.set_surface_override_material(s,canonical)
    var canonical_mesh := pool.canonical(node.mesh) as Mesh
    if canonical_mesh != node.mesh: node.mesh = canonical_mesh

func _compile_group(group: Dictionary) -> void:
    var instancing: Dictionary = {}
    var skipped: Dictionary = {}
    for item in group.items:
        # Keep high vertex-count identical details instanced only inside a
        # compact cell. Mutable/viewport materials and baked shaders cannot
        # safely use this path.
        if item.vertices < 192 or item.pose.basis.determinant() <= 0.0: continue
        var source: MeshInstance3D = item.node
        if source.has_meta("v106_rear_driver_visible"): continue
        var mesh_key := pool.signature(source.mesh)
        if mesh_key.is_empty(): continue
        var key: Array = [mesh_key]
        for part in item.parts:
            if part.material is ShaderMaterial:
                key.clear()
                break
            var material_key := pool.signature(part.material)
            if material_key.is_empty():
                key.clear()
                break
            key.append(material_key)
        if not key.is_empty():
            var signature := str(key)
            if not instancing.has(signature): instancing[signature] = []
            instancing[signature].append(item)
    for items in instancing.values():
        if items.size() < instance_minimum: continue
        var box: AABB = items[0].bounds
        for item in items: box = box.merge(item.bounds)
        if maxf(box.size.z,maxf(box.size.x,box.size.y)) > spatial_extent: continue
        _instantiate_group(group,items)
        for item in items: skipped[item.id] = true
    var selected: Array = []
    var length := 0
    for item in group.items:
        if skipped.has(item.id): continue
        if length + int(item.vertices) > max_vertices:
            _emit(group,selected)
            if not error.is_empty(): return
            selected = []
            length = 0
        selected.append(item)
        length += int(item.vertices)
    _emit(group,selected)

func _instantiate_group(group: Dictionary, items: Array) -> void:
    var first: Dictionary = items[0]
    var multi := MultiMesh.new()
    multi.transform_format = MultiMesh.TRANSFORM_3D
    var mesh := ArrayMesh.new()
    for part in first.parts:
        mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,part.arrays)
        mesh.surface_set_material(mesh.get_surface_count()-1,part.material)
    multi.mesh = pool.canonical(mesh) as Mesh
    multi.instance_count = items.size()
    for i in items.size():
        multi.set_instance_transform(i,items[i].pose)
    var result := MultiMeshInstance3D.new()
    result.multimesh = multi
    _replace(group,items,result)
    instanced += items.size()

func _emit(group: Dictionary, items: Array) -> void:
    if items.is_empty(): return
    var banks: Dictionary = {}
    var source_surfaces := 0
    for item in items:
        for part in item.parts:
            source_surfaces += 1
            var paint: Material = part.material
            var id := 0 if paint == null else paint.get_instance_id()
            # Keep full ObjectID precision on all 64-bit platforms.
            var key := str([id,part.channels])
            if not banks.has(key):
                banks[key] = {"material":paint,"arrays":[]}
            banks[key].arrays.append({"data":part.arrays,"pose":item.pose})
    if items.size() < 2 and banks.size() == source_surfaces:
        _share_source_resources(items[0].node)
        return
    var mesh := ArrayMesh.new()
    for bank in banks.values():
        var arrays := _cached_arrays(bank.arrays)
        var before := mesh.get_surface_count()
        mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays)
        if mesh.get_surface_count() != before+1:
            error = "V106_SURFACE_COMPILATION_FAILED: "+str(group.role)
            return
        mesh.surface_set_material(before,bank.material)
    var result := MeshInstance3D.new()
    result.mesh = pool.canonical(mesh) as Mesh
    _replace(group,items,result)

func _cached_arrays(sources: Array) -> Array:
    if sources.size() < 2: return _merge_arrays(sources)
    # Material and car identity are deliberately excluded. Equal geometry with
    # a different paint or owner reuses the same transformed vertex arrays.
    var hash_context := HashingContext.new()
    hash_context.start(HashingContext.HASH_SHA256)
    hash_context.update(var_to_bytes([ARRAY_FORMAT_VERSION, sources]))
    var key := hash_context.finish().hex_encode()
    var path := ARRAY_CACHE+key+".bin"
    if FileAccess.file_exists(path):
        var cached := FileAccess.open_compressed(path,FileAccess.READ)
        if cached != null:
            var record: Variant = cached.get_var(false)
            cached.close()
            if (record is Array and record.size() == 3 and record[0] == key
                    and record[2] is Array and record[2].size() == Mesh.ARRAY_MAX
                    and _array_digest(record[2]) == record[1]):
                reused_surfaces += 1
                return record[2]
    var arrays := _merge_arrays(sources)
    var temporary := path+".tmp"
    var output := FileAccess.open_compressed(temporary,FileAccess.WRITE)
    if output != null:
        output.store_var([key,_array_digest(arrays),arrays],false)
        output.close()
        DirAccess.rename_absolute(ProjectSettings.globalize_path(temporary),ProjectSettings.globalize_path(path))
    return arrays

static func _array_digest(arrays: Array) -> String:
    var hash_context := HashingContext.new()
    hash_context.start(HashingContext.HASH_SHA256)
    hash_context.update(var_to_bytes(arrays))
    return hash_context.finish().hex_encode()

func _merge_arrays(sources: Array) -> Array:
    var merged: Array = []
    merged.resize(Mesh.ARRAY_MAX)
    var first: Array = sources[0].data
    for channel in ATTRIBUTES:
        if first[channel] != null and not first[channel].is_empty():
            merged[channel] = first[channel].slice(0,0)
    var indices := PackedInt32Array()
    for source in sources:
        var pose: Transform3D = source.pose
        var normal_basis := pose.basis.inverse().transposed()
        var reverse := pose.basis.determinant() < 0.0
        var data: Array = source.data
        var offset: int = merged[Mesh.ARRAY_VERTEX].size()
        var vertices: PackedVector3Array = data[Mesh.ARRAY_VERTEX]
        var positions: PackedVector3Array = merged[Mesh.ARRAY_VERTEX]
        for vertex in vertices: positions.append(pose * vertex)
        merged[Mesh.ARRAY_VERTEX] = positions
        if merged[Mesh.ARRAY_NORMAL] != null:
            var normals: PackedVector3Array = merged[Mesh.ARRAY_NORMAL]
            for normal in data[Mesh.ARRAY_NORMAL]: normals.append((normal_basis * normal).normalized())
            merged[Mesh.ARRAY_NORMAL] = normals
        if merged[Mesh.ARRAY_TANGENT] != null:
            var output: PackedFloat32Array = merged[Mesh.ARRAY_TANGENT]
            var tangents: PackedFloat32Array = data[Mesh.ARRAY_TANGENT]
            for i in range(0,tangents.size(),4):
                var tangent := (pose.basis * Vector3(tangents[i],tangents[i+1],tangents[i+2])).normalized()
                output.append(tangent.x)
                output.append(tangent.y)
                output.append(tangent.z)
                output.append(-tangents[i+3] if reverse else tangents[i+3])
            merged[Mesh.ARRAY_TANGENT] = output
        for channel in [Mesh.ARRAY_COLOR,Mesh.ARRAY_TEX_UV,Mesh.ARRAY_TEX_UV2]:
            if merged[channel] != null:
                var output: Variant = merged[channel]
                output.append_array(data[channel])
                merged[channel] = output
        var original: Variant = data[Mesh.ARRAY_INDEX]
        var indexed: bool = original != null and not original.is_empty()
        var count: int = original.size() if indexed else vertices.size()
        for i in range(0,count,3):
            var a: int = offset + (int(original[i]) if indexed else i)
            var b: int = offset + (int(original[i+1]) if indexed else i+1)
            var c: int = offset + (int(original[i+2]) if indexed else i+2)
            indices.append(a)
            indices.append(c if reverse else b)
            indices.append(b if reverse else c)
    merged[Mesh.ARRAY_INDEX] = indices
    return merged

func _replace(group: Dictionary, items: Array, result: GeometryInstance3D) -> void:
    var reference: MeshInstance3D = items[0].node
    for field in State.RENDER_FIELDS: result.set(field,reference.get(field))
    result.visible = reference.visible
    if reference.has_meta("v106_rear_driver_visible"):
        result.set_meta("v106_rear_driver_visible",reference.get_meta("v106_rear_driver_visible"))
    result.set_meta("v106_render_role",group.role)
    result.name = "Chunk_%s_%05d" % [group.role,meshes_built]
    group.frame.add_child(result)
    meshes_built += 1
    for item in items:
        var ancestor: Node = item.node.get_parent()
        while ancestor != group.frame and ancestor != null:
            empty_candidates[ancestor] = true
            ancestor = ancestor.get_parent()
        item.node.free()
        removed += 1

static func _relative_pose(frame: Node3D,node: Node3D) -> Transform3D:
    var pose := Transform3D.IDENTITY
    var current := node
    while current != frame:
        pose = current.transform * pose
        current = current.get_parent() as Node3D
    return pose
