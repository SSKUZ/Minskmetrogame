extends RefCounted
## Shared station render compiler. Uses authored visibility/animation boundaries
## and the full object bounds. Collisions and portable scene state stay native.
const Pool = preload("res://tools/train_converter/resource_pool.gd")
const FIELDS := ["layers","cast_shadow","gi_mode","extra_cull_margin","lod_bias",
    "sorting_offset","sorting_use_aabb_center","ignore_occlusion_culling"]
const CHANNELS := [Mesh.ARRAY_VERTEX,Mesh.ARRAY_NORMAL,Mesh.ARRAY_TANGENT,
    Mesh.ARRAY_COLOR,Mesh.ARRAY_TEX_UV,Mesh.ARRAY_TEX_UV2]
var root: Node3D
var config: Dictionary
var output: Node3D
var pool := Pool.new()
var protected: Dictionary = {}
var local_lights: Array[Dictionary] = []
var emitted := 0
var collected := 0
var instance_groups := 0
var mesh_groups := 0
var singleton_groups := 0
var lights_unchanged := 0
var limitations: Dictionary = {}
var groups: Dictionary = {}
var banks: Dictionary = {}
var bank_shader_safe: Dictionary = {}
var banks_retained := 0
var bank_slots_saved := 0
var bank_slots_added_for_culling := 0

func compile(source: Node3D, settings: Dictionary) -> Dictionary:
    root = source
    config = settings
    pool.adapter = self
    var started := Time.get_ticks_usec()
    var before := census(source)
    var functional := _physical_signature()
    _discover_constraints()
    output = Node3D.new()
    output.name = "PreparedStaticGeometry"
    root.add_child(output)
    for node in root.find_children("*","GeometryInstance3D",true,false):
        if not _static(node): continue
        if node is MultiMeshInstance3D: _collect_bank(node)
        elif node is MeshInstance3D: _collect_mesh(node)
    for group in groups.values(): _bake_mesh_group(group)
    for family in banks.values(): _bake_bank_family(family)
    if output.get_child_count()==0: output.free()
    var after := census(source)
    # Break the RefCounted compiler/pool ownership cycle before returning.
    pool.adapter = null
    return {"chunks":emitted,"before":before,"after":after,"mesh_groups":mesh_groups,
        "instance_groups":instance_groups,"singleton_geometries":singleton_groups,
        "converted_nodes":collected,"material_and_mesh_aliases":pool.aliases,
        "cell_m":settings.get("chunk_metres",12.0),
        "protected_light_count":lights_unchanged,"limitations":limitations,
        "bank_families_retained_for_cost":banks_retained,"bank_surface_slots_saved":bank_slots_saved,
        "bank_surface_slots_added_for_culling":bank_slots_added_for_culling,
        "physics_and_markers_preserved":functional==_physical_signature(),
        "prepare_cpu_us":Time.get_ticks_usec()-started}

func mutable(resource: Resource) -> bool:
    # Only ordinary immutable opaque materials can be shared or batched.
    if resource.resource_local_to_scene: return true
    if resource is ShaderMaterial: return true
    if resource is BaseMaterial3D:
        return not _opaque(resource)
    return false

func _discover_constraints() -> void:
    for path in root.get_meta("prepared_runtime_state",{}):
        var target := root.get_node_or_null(NodePath(path))
        if target!=null: protected[target]=true
    for player in root.find_children("*","AnimationPlayer",true,false):
        var target: Node = player.get_node_or_null(player.root_node)
        if target==null: continue
        for name in player.get_animation_list():
            var animation: Animation = player.get_animation(name)
            for track in animation.get_track_count():
                var animated := target.get_node_or_null(NodePath(str(animation.track_get_path(track)).get_slice(":",0)))
                if animated!=null: protected[animated]=true
    for item in root.find_children("*","Light3D",true,false):
        lights_unchanged += 1
        var reach := 0.0
        if item is OmniLight3D: reach=item.omni_range
        elif item is SpotLight3D: reach=item.spot_range
        if reach<=0.0: continue
        var center: Vector3 = _pose(item).origin
        var radius := Vector3.ONE*reach
        # A conservative volume preserves the influence of a spot even with
        # a wide cone, and leaves actual light/shadow settings untouched.
        local_lights.append({"box":AABB(center-radius,radius*2.0),"mask":item.light_cull_mask})

func _static(node: GeometryInstance3D) -> bool:
    if node.get_child_count()>0 or node.get_meta_list().size()>0:
        return _retain("functional/annotated geometry")
    if (node.custom_aabb.size!=Vector3.ZERO or not node.visibility_parent.is_empty()
            or node.visibility_range_begin!=0.0 or node.visibility_range_end!=0.0
            or node.material_overlay!=null or node.transparency!=0.0):
        return _retain("custom visibility or render state")
    var label := str(node.name).to_lower()
    for token in ["mirror","clock","spawn","marker","indicator","display","moving","doorhinge","adslot"]:
        if label.contains(token): return _retain("named runtime geometry")
    for property in node.get_property_list():
        if str(property.name).begins_with("instance_shader_parameters/"):
            return _retain("instance shader settings")
    var path: String = str(root.get_path_to(node))
    for retained in config.get("retain_paths",[]):
        if path==retained or path.begins_with(str(retained)+"/"): return _retain("profile retention")
    var current: Node = node
    while current!=root:
        if (protected.has(current) or current.get_script()!=null or current.get_meta("converter_dynamic",false)
                or current is RigidBody3D or current is AnimatableBody3D or current is Skeleton3D):
            return _retain("animated or scripted hierarchy")
        if current is Node3D and (not current.visible or current.top_level): return _retain("independent visibility")
        current=current.get_parent()
    return true

func _retain(reason: String) -> bool:
    limitations[reason]=int(limitations.get(reason,0))+1
    return false

func _pose(node: Node3D) -> Transform3D:
    # This also works for an instantiated portable source outside the tree,
    # where live station callbacks never run.
    var pose := Transform3D.IDENTITY
    var current: Node=node
    while current!=root:
        if current is Node3D: pose=current.transform*pose
        current=current.get_parent()
    return pose

func _policy(node: GeometryInstance3D) -> Array:
    var values: Array = []
    for field in FIELDS: values.append(node.get(field))
    return values

func _cell_size() -> Vector3:
    var length: float = float(config.get("chunk_metres",12.0))
    return Vector3(length*0.5,length*0.5,length)

func _cell(box: AABB, layers: int) -> String:
    return _spatial_key(box,_cell_size())+_light_scope(box,layers)

func _spatial_key(box: AABB, scale: Vector3) -> String:
    var middle := (box.get_center()/scale).floor()
    if box.size.x>scale.x or box.size.y>scale.y or box.size.z>scale.z:
        return str(middle)+str([(box.position/scale).floor(),(box.end/scale).ceil()])
    return str(middle)

func _light_scope(box: AABB, layers: int) -> String:
    var lights := PackedInt32Array()
    for i in local_lights.size():
        var light: Dictionary=local_lights[i]
        if (layers & int(light.mask))!=0 and (light.box as AABB).intersects(box):
            lights.append(i)
    return str(lights)

func _footprint(box: AABB, scale: Vector3) -> float:
    # Cost proxy for the number of local volumes exposed to this bank.
    # This is an offline comparison, independent of resolution and FPS.
    var cells := (box.size/scale).max(Vector3.ONE)
    return cells.x*cells.y*cells.z

func _opaque(paint: BaseMaterial3D) -> bool:
    return (paint.transparency==BaseMaterial3D.TRANSPARENCY_DISABLED and paint.next_pass==null
        and not paint.uv1_triplanar and not paint.uv2_triplanar and not paint.grow
        and not paint.proximity_fade_enabled and paint.distance_fade_mode==BaseMaterial3D.DISTANCE_FADE_DISABLED
        and paint.billboard_mode==BaseMaterial3D.BILLBOARD_DISABLED and not paint.no_depth_test)

func _collect_mesh(node: MeshInstance3D) -> void:
    var mesh: Mesh=node.mesh
    if mesh==null or mesh.get_surface_count()==0: return
    if node.skin!=null or (not node.skeleton.is_empty() and node.get_node_or_null(node.skeleton) is Skeleton3D):
        _retain("skin or skeleton")
        return
    if mesh is ArrayMesh:
        if mesh.shadow_mesh!=null or mesh.get_blend_shape_count()>0 or mesh.custom_aabb.size!=Vector3.ZERO:
            _retain("authored mesh variants")
            return
        var storage: Array=mesh.get("_surfaces")
        if storage.size()!=mesh.get_surface_count(): return
        for surface in storage:
            if surface.has("lods"):
                _retain("authored LOD ranges")
                return
    elif not mesh is PrimitiveMesh:
        return
    var parts: Array=[]
    var size := 0
    var pose := _pose(node)
    if absf(pose.basis.determinant())<0.0000001: return
    var max_vertices: int=int(config.get("max_vertices",60000))
    for i in mesh.get_surface_count():
        if mesh is ArrayMesh and mesh.surface_get_primitive_type(i)!=Mesh.PRIMITIVE_TRIANGLES: return
        var material := node.get_active_material(i)
        if material!=null and (not material is BaseMaterial3D or mutable(material)):
            _retain("transparent, locally shaded or mutable material")
            return
        var arrays: Array=mesh.surface_get_arrays(i)
        if arrays.size()!=Mesh.ARRAY_MAX or not arrays[Mesh.ARRAY_VERTEX] is PackedVector3Array: return
        if not _supported(arrays):
            _retain("unsupported vertex attributes")
            return
        var format := 0
        for field in CHANNELS:
            if arrays[field]!=null and not arrays[field].is_empty(): format |= 1<<field
        var paint: Material=pool.canonical(material)
        parts.append({"arrays":arrays,"material":paint,"signature":str([0 if paint==null else paint.get_instance_id(),format])})
        size+=arrays[Mesh.ARRAY_VERTEX].size()
        if size>max_vertices:
            _retain("large native surface")
            return
    var key := str(_policy(node))+_cell(pose*node.get_aabb(),node.layers)
    if not groups.has(key): groups[key]=[]
    groups[key].append({"node":node,"parts":parts,"pose":pose,"vertices":size})

func _supported(arrays: Array) -> bool:
    var count: int=arrays[Mesh.ARRAY_VERTEX].size()
    if count==0: return false
    for field in [Mesh.ARRAY_BONES,Mesh.ARRAY_WEIGHTS,Mesh.ARRAY_CUSTOM0,Mesh.ARRAY_CUSTOM1,
            Mesh.ARRAY_CUSTOM2,Mesh.ARRAY_CUSTOM3]:
        if arrays[field]!=null and not arrays[field].is_empty(): return false
    for field in [Mesh.ARRAY_NORMAL,Mesh.ARRAY_COLOR,Mesh.ARRAY_TEX_UV,Mesh.ARRAY_TEX_UV2,Mesh.ARRAY_TANGENT]:
        if arrays[field]==null or arrays[field].is_empty(): continue
        if arrays[field].size()!=count*(4 if field==Mesh.ARRAY_TANGENT else 1): return false
    var indices: Variant=arrays[Mesh.ARRAY_INDEX]
    if indices==null or indices.is_empty(): return count%3==0
    if indices.size()%3!=0: return false
    for index in indices:
        if index<0 or index>=count: return false
    return true

func _bake_mesh_group(items: Array) -> void:
    var selected: Array=[]
    var vertices := 0
    for item in items:
        if vertices+int(item.vertices)>int(config.get("max_vertices",60000)):
            _emit_mesh(selected)
            selected=[]
            vertices=0
        selected.append(item)
        vertices+=int(item.vertices)
    _emit_mesh(selected)

func _emit_mesh(items: Array) -> void:
    if items.is_empty(): return
    var surfaces: Dictionary={}
    for item in items:
        for part in item.parts:
            if not surfaces.has(part.signature): surfaces[part.signature]={"paint":part.material,"sources":[]}
            surfaces[part.signature].sources.append({"arrays":part.arrays,"pose":item.pose})
    if items.size()==1 and surfaces.size()==items[0].parts.size():
        _share_materials(items[0].node)
        return
    var mesh := ArrayMesh.new()
    for surface in surfaces.values():
        var count := mesh.get_surface_count()
        mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,_merge(surface.sources))
        if mesh.get_surface_count()!=count+1:
            _retain("surface assembly rejected")
            return
        mesh.surface_set_material(count,surface.paint)
    var node := MeshInstance3D.new()
    node.mesh=pool.canonical(mesh) as Mesh
    _attach(node,items[0].node)
    for item in items:
        item.node.free()
        collected+=1
    mesh_groups+=1

func _merge(sources: Array) -> Array:
    var result: Array=[]
    result.resize(Mesh.ARRAY_MAX)
    for field in CHANNELS:
        var channel: Variant=sources[0].arrays[field]
        if channel!=null and not channel.is_empty(): result[field]=channel.slice(0,0)
    var indices := PackedInt32Array()
    for entry in sources:
        var arrays: Array=entry.arrays
        var pose: Transform3D=entry.pose
        var normal_matrix := pose.basis.inverse().transposed()
        var flip := pose.basis.determinant()<0.0
        var vertices: PackedVector3Array=result[Mesh.ARRAY_VERTEX]
        var offset := vertices.size()
        for vertex in arrays[Mesh.ARRAY_VERTEX]: vertices.append(pose*vertex)
        result[Mesh.ARRAY_VERTEX]=vertices
        if result[Mesh.ARRAY_NORMAL]!=null:
            var normals: PackedVector3Array=result[Mesh.ARRAY_NORMAL]
            for normal in arrays[Mesh.ARRAY_NORMAL]: normals.append((normal_matrix*normal).normalized())
            result[Mesh.ARRAY_NORMAL]=normals
        if result[Mesh.ARRAY_TANGENT]!=null:
            var tangents: PackedFloat32Array=result[Mesh.ARRAY_TANGENT]
            var values: PackedFloat32Array=arrays[Mesh.ARRAY_TANGENT]
            for i in range(0,values.size(),4):
                var tangent := (pose.basis*Vector3(values[i],values[i+1],values[i+2])).normalized()
                if result[Mesh.ARRAY_NORMAL]!=null:
                    var normal: Vector3=result[Mesh.ARRAY_NORMAL][offset+int(i/4)]
                    tangent=(tangent-normal*normal.dot(tangent)).normalized()
                tangents.append_array(PackedFloat32Array([tangent.x,tangent.y,tangent.z,
                    -values[i+3] if flip else values[i+3]]))
            result[Mesh.ARRAY_TANGENT]=tangents
        for field in [Mesh.ARRAY_COLOR,Mesh.ARRAY_TEX_UV,Mesh.ARRAY_TEX_UV2]:
            if result[field]!=null:
                var output_array: Variant=result[field]
                output_array.append_array(arrays[field])
                result[field]=output_array
        var original: Variant=arrays[Mesh.ARRAY_INDEX]
        var indexed: bool=original!=null and not original.is_empty()
        var count: int=original.size() if indexed else arrays[Mesh.ARRAY_VERTEX].size()
        for i in range(0,count,3):
            var a: int=offset+(int(original[i]) if indexed else i)
            var b: int=offset+(int(original[i+1]) if indexed else i+1)
            var c: int=offset+(int(original[i+2]) if indexed else i+2)
            indices.append(a)
            indices.append(c if flip else b)
            indices.append(b if flip else c)
    result[Mesh.ARRAY_INDEX]=indices
    return result

func _collect_bank(node: MultiMeshInstance3D) -> void:
    var bank := node.multimesh
    if bank==null or bank.mesh==null or bank.instance_count<1: return
    if (bank.transform_format!=MultiMesh.TRANSFORM_3D or bank.custom_aabb.size!=Vector3.ZERO
            or (bank.visible_instance_count>=0 and bank.visible_instance_count!=bank.instance_count)):
        _retain("authored bounds, instance format or active count")
        return
    var override := node.material_override
    if not _bank_material_safe(override): return
    for i in bank.mesh.get_surface_count():
        if not _bank_material_safe(bank.mesh.surface_get_material(i)): return
    var pose := _pose(node)
    if pose.basis.determinant()<=0.0: return
    var mesh := pool.canonical(bank.mesh) as Mesh
    var paint := pool.canonical(override) as Material
    var signature := str([mesh.get_instance_id(),0 if paint==null else paint.get_instance_id(),
        bank.use_colors,bank.use_custom_data,_policy(node)])
    if not banks.has(signature):
        banks[signature]={"mesh":mesh,"material":paint,"colors":bank.use_colors,
            "custom":bank.use_custom_data,"sources":[],"instances":[],"source_work":0.0}
    var family: Dictionary=banks[signature]
    family.sources.append(node)
    var source_bounds := mesh.get_aabb()
    var extent := AABB()
    for index in bank.instance_count:
        var transform := pose*bank.get_instance_transform(index)
        var bounds := transform*source_bounds
        extent=bounds if index==0 else extent.merge(bounds)
        family.instances.append({"pose":transform,"bounds":bounds,"lights":_light_scope(bounds,node.layers),
            "color":bank.get_instance_color(index) if bank.use_colors else Color.WHITE,
            "custom":bank.get_instance_custom_data(index) if bank.use_custom_data else Color(0,0,0,0)})
    family.source_work+=bank.instance_count*_footprint(extent,_cell_size())

func _bank_material_safe(material: Material) -> bool:
    if material==null: return true
    if material is BaseMaterial3D: return _opaque(material) and not material.resource_local_to_scene
    if material is ShaderMaterial and material.shader!=null and material.next_pass==null and not material.resource_local_to_scene:
        var shader: Shader=material.shader
        if not bank_shader_safe.has(shader):
            var code := shader.code
            var safe := true
            # The full instance transform and per-instance data survive. Keep
            # vertex deformation, cross-object textures and order-dependent
            # fragment programmes on their original renderer instances.
            for token in ["#include","vertex(","vertex (","INSTANCE_ID","NODE_POSITION",
                    "ALPHA","hint_screen_texture","hint_depth_texture","blend_add","blend_sub","blend_mul","discard"]:
                if code.contains(token):
                    safe=false
                    break
            bank_shader_safe[shader]=safe
        if bank_shader_safe[shader]: return true
    return _retain("custom or sorted MultiMesh material")

func _bank_partition(family: Dictionary, scale: Vector3, layers: int, shift: Vector3) -> Array:
    var cells: Dictionary = {}
    for item in family.instances:
        var bounds: AABB = item.bounds
        var key := _spatial_key(AABB(bounds.position+shift,bounds.size),scale)+str(item.lights)
        if not cells.has(key):
            cells[key]={"items":[],"bounds":bounds,"lights":item.lights}
        var cell: Dictionary = cells[key]
        cell.items.append(item)
        cell.bounds=(cell.bounds as AABB).merge(bounds)
    for cell in cells.values():
        # A combined AABB can touch another local light, even when none of the
        # member bounds do. Preserve the authored local lighting in that case.
        if _light_scope(cell.bounds,layers)!=cell.lights: return []
    return cells.values()

func _bank_cost(cells: Array, scale: Vector3) -> Vector2:
    var work := 0.0
    var singletons := 0
    for cell in cells:
        work+=cell.items.size()*_footprint(cell.bounds,scale)
        if cell.items.size()==1: singletons+=1
    return Vector2(work,singletons)

func _worth_submitting(cost: Vector2, groups: int, sources: int, source_work: float) -> bool:
    if groups<sources: return cost.x<=source_work
    if groups==sources: return cost.x<source_work
    # Extra submissions must buy a substantial culling benefit. Sparse splits
    # still keep their authored bank instead of promoting isolated instances.
    return cost.x*2.0<=source_work and cost.y*2.0<=groups

func _bake_bank_family(family: Dictionary) -> void:
    var sources: Array = family.sources
    var prototype: MultiMeshInstance3D = sources[0]
    var scale := _cell_size()
    var source_work: float = family.source_work
    var work_limit := source_work
    var selected: Array = []
    var standard := _bank_partition(family,scale,prototype.layers,Vector3.ZERO)
    if not standard.is_empty():
        var local := _bank_cost(standard,scale)
        if _worth_submitting(local,standard.size(),sources.size(),source_work):
            selected=standard
            work_limit=local.x
    # Offset a grid seam before making cells larger. Compare every accepted
    # plan against the fine partition so a long dense bank can still be split.
    for grid in [[scale,scale*0.5],[scale*2.0,Vector3.ZERO]]:
        var candidate := _bank_partition(family,grid[0],prototype.layers,grid[1])
        if candidate.is_empty(): continue
        var cost := _bank_cost(candidate,scale)
        if cost.x>work_limit or not _worth_submitting(cost,candidate.size(),sources.size(),source_work): continue
        if not selected.is_empty() and candidate.size()>=selected.size(): continue
        selected=candidate
        work_limit=cost.x
    if selected.is_empty():
        banks_retained+=1
        return
    var slot_delta: int = (sources.size()-selected.size())*(family.mesh as Mesh).get_surface_count()
    bank_slots_saved+=maxi(0,slot_delta)
    bank_slots_added_for_culling+=maxi(0,-slot_delta)
    for cell in selected:
        var items: Array = cell.items
        var node: GeometryInstance3D
        if items.size()==1 and not family.colors and not family.custom and items[0].pose.basis.determinant()>0.0:
            var single := MeshInstance3D.new()
            single.mesh=family.mesh
            single.transform=items[0].pose
            node=single
            singleton_groups+=1
        else:
            var bank := MultiMesh.new()
            bank.transform_format=MultiMesh.TRANSFORM_3D
            bank.use_colors=family.colors
            bank.use_custom_data=family.custom
            bank.mesh=family.mesh
            bank.instance_count=items.size()
            for index in items.size():
                var item: Dictionary=items[index]
                bank.set_instance_transform(index,item.pose)
                if bank.use_colors: bank.set_instance_color(index,item.color)
                if bank.use_custom_data: bank.set_instance_custom_data(index,item.custom)
            bank.custom_aabb=cell.bounds
            var multi := MultiMeshInstance3D.new()
            multi.multimesh=bank
            node=multi
            instance_groups+=1
        node.material_override=family.material
        _attach(node,prototype)
    for node in sources:
        node.free()
        collected+=1

func _share_materials(node: MeshInstance3D) -> void:
    if node.material_override!=null:
        node.material_override=pool.canonical(node.material_override) as Material
    else:
        for i in node.mesh.get_surface_count():
            var paint := node.get_active_material(i)
            var shared := pool.canonical(paint) as Material
            if shared!=paint: node.set_surface_override_material(i,shared)

func _attach(node: GeometryInstance3D, reference: GeometryInstance3D) -> void:
    for field in FIELDS: node.set(field,reference.get(field))
    node.name="Chunk%d" % emitted
    output.add_child(node)
    emitted+=1

func _physical_signature() -> Dictionary:
    var result: Dictionary={}
    for node in root.find_children("*","Node3D",true,false):
        if node is CollisionShape3D:
            result[root.get_path_to(node)]=[node.transform,node.shape,node.disabled]
        elif node is CollisionObject3D:
            result[root.get_path_to(node)]=[node.transform,node.collision_layer,node.collision_mask,node.disable_mode]
        elif node is Marker3D or node is NavigationRegion3D or node.has_meta("functional_point"):
            result[root.get_path_to(node)]=[node.transform,node.get_script()]
    return result

static func census(source: Node3D) -> Dictionary:
    var data := {"render_objects":0,"mesh_nodes":0,"multimesh_nodes":0,"single_instance_banks":0,
        "instances":0,"surfaces":0,"materials":0,"lights":0,"shadow_lights":0}
    var materials_seen: Dictionary={}
    for node in source.find_children("*","Node3D",true,false):
        if node is Light3D:
            data.lights+=1
            if node.shadow_enabled: data.shadow_lights+=1
        var mesh: Mesh
        if node is MeshInstance3D and node.mesh!=null:
            mesh=node.mesh
            data.mesh_nodes+=1
        elif node is MultiMeshInstance3D and node.multimesh!=null and node.multimesh.mesh!=null:
            mesh=node.multimesh.mesh
            data.multimesh_nodes+=1
            data.instances+=node.multimesh.instance_count
            if node.multimesh.instance_count==1: data.single_instance_banks+=1
        if mesh==null: continue
        data.render_objects+=1
        data.surfaces+=mesh.get_surface_count()
        for i in mesh.get_surface_count():
            var paint: Material=node.material_override
            if paint==null: paint=node.get_active_material(i) if node is MeshInstance3D else mesh.surface_get_material(i)
            if paint!=null: materials_seen[paint]=true
    data.materials=materials_seen.size()
    return data
