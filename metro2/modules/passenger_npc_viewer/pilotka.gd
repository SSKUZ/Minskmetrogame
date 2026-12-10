extends RefCounted
## Targeted instance mesh edit: retain the original rig, face, uniform and clips.
const RECIPE := "res://modules/passenger_npc_viewer/pilotka_mesh.json"

static func apply(visual: Node3D) -> void:
    if visual==null or visual.has_meta("fitted_folded_pilotka"):return
    var helper = load("res://modules/passenger_npc_viewer/pilotka.gd").new()
    var recipe: Dictionary=JSON.parse_string(FileAccess.get_file_as_string(RECIPE))
    for node in visual.find_children("*","MeshInstance3D",true,false):
        if helper._replace(visual,node as MeshInstance3D,recipe):
            visual.set_meta("fitted_folded_pilotka",RECIPE)
            return
    push_warning("Duty pilotka: original head-bound cap surfaces were not found")

func _kind(material: Material) -> int:
    if material==null:return -1
    var title = material.resource_name.to_lower()
    if "pilotka" in title:return 0
    if "brass" in title or "insignia" in title:return 1
    return -1

func _replace(visual: Node3D,source: MeshInstance3D,recipe: Dictionary) -> bool:
    if source.mesh==null:return false
    var to_model = visual.global_transform.affine_inverse()*source.global_transform
    var replacement = ArrayMesh.new()
    var removed = false
    var head_joint = -1
    for surface in range(source.mesh.get_surface_count()):
        var material = source.get_active_material(surface)
        var kind = _kind(material)
        var arrays: Array=source.mesh.surface_get_arrays(surface).duplicate(true)
        if kind<0:
            replacement.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays)
            replacement.surface_set_material(replacement.get_surface_count()-1,material)
            continue
        var vertices: PackedVector3Array=arrays[Mesh.ARRAY_VERTEX]
        var indices: PackedInt32Array=arrays[Mesh.ARRAY_INDEX] if arrays[Mesh.ARRAY_INDEX]!=null else PackedInt32Array()
        if indices.is_empty():
            indices.resize(vertices.size())
            for i in range(vertices.size()):indices[i]=i
        var bones: PackedInt32Array=arrays[Mesh.ARRAY_BONES]
        var weights: PackedFloat32Array=arrays[Mesh.ARRAY_WEIGHTS]
        var kept = PackedInt32Array()
        for i in range(0,indices.size(),3):
            var cap = true
            for j in range(3):
                var point: Vector3=to_model*vertices[indices[i+j]]
                if point.y<1.50 or point.y>1.71 or absf(point.x)>0.09 or point.z<-.09 or point.z>.15:
                    cap=false
            if not cap:
                kept.append(indices[i]);kept.append(indices[i+1]);kept.append(indices[i+2])
                continue
            removed=true
            if head_joint<0 and bones.size()==vertices.size()*4:
                var vertex = indices[i]
                var strongest = 0
                for j in range(1,4):
                    if weights[vertex*4+j]>weights[vertex*4+strongest]:strongest=j
                head_joint=bones[vertex*4+strongest]
        if not kept.is_empty():
            arrays[Mesh.ARRAY_INDEX]=kept
            replacement.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays)
            replacement.surface_set_material(replacement.get_surface_count()-1,material)
    if not removed or head_joint<0:return false
    var inverse = to_model.affine_inverse()
    for kind in range(recipe.surfaces.size()):
        var record: Dictionary=recipe.surfaces[kind]
        var arrays: Array=[]
        arrays.resize(Mesh.ARRAY_MAX)
        var points = PackedVector3Array()
        var normals = PackedVector3Array()
        var bones = PackedInt32Array()
        var weights = PackedFloat32Array()
        for i in range(record.positions.size()):
            var p: Array=record.positions[i]
            var n: Array=record.normals[i]
            points.append(inverse*Vector3(float(p[0]),float(p[1]),float(p[2])))
            normals.append((to_model.basis.transposed()*Vector3(float(n[0]),float(n[1]),float(n[2]))).normalized())
            bones.append_array(PackedInt32Array([head_joint,0,0,0]))
            weights.append_array(PackedFloat32Array([1,0,0,0]))
        arrays[Mesh.ARRAY_VERTEX]=points
        arrays[Mesh.ARRAY_NORMAL]=normals
        arrays[Mesh.ARRAY_BONES]=bones
        arrays[Mesh.ARRAY_WEIGHTS]=weights
        arrays[Mesh.ARRAY_INDEX]=PackedInt32Array(record.indices)
        replacement.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays)
        # One clean wool material for the complete cap, independent of the
        # old clothing/trim materials. Smooth recipe normals retain soft light.
        var paint := StandardMaterial3D.new()
        paint.resource_name="FittedPilotkaRedWool"
        paint.albedo_color=Color("#b31d32")
        paint.cull_mode=BaseMaterial3D.CULL_BACK
        paint.roughness=0.86
        paint.metallic=0.0
        replacement.surface_set_material(replacement.get_surface_count()-1,paint)
    source.mesh=replacement
    for surface in range(replacement.get_surface_count()):source.set_surface_override_material(surface,null)
    return true
