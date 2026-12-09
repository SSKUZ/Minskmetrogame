extends RefCounted
## Instance-only corrections. Original GLBs, leaf parents and controls are retained.
const RECIPE := "res://modules/trains/v106/visual_finish.json"

static func apply(train: Node3D,doors: Node) -> void:
    var helper = load("res://modules/trains/v106/saloon_finish.gd").new()
    var recipe: Dictionary=JSON.parse_string(FileAccess.get_file_as_string(RECIPE))
    var reference = train.get_node_or_null("OriginalV106Car02") as Node3D
    var lining = helper._reference_paint(reference,[0.679542,0.637597,0.520996],"MatchedPassengerDoorInterior")
    var ceiling = helper._reference_paint(reference,[0.783538,0.730461,0.584078],"MatchedSaloonCeiling")
    for id in recipe.head_cars:
        var car = train.get_node_or_null(str(id)) as Node3D
        if car==null or car.has_meta("clean_saloon_finish"):continue
        var fascia = car.find_child("fascia",true,false) as Node3D
        if fascia==null:continue
        var frame = fascia.get_parent() as Node3D
        helper._remove_parts(car,frame,recipe.removed_parts)
        helper._white_leaves(car,doors.get("leaves"),lining)
        helper._light_ceiling(car,frame,ceiling)
        car.set_meta("clean_saloon_finish",true)
        car.set_meta("portable_visual_recipe",RECIPE)

func _base_color(material: Material) -> Color:
    if material is BaseMaterial3D:return (material as BaseMaterial3D).albedo_color
    if material is ShaderMaterial:
        var value: Variant=(material as ShaderMaterial).get_shader_parameter("base_color")
        if value is Color:return value
    return Color(-10,-10,-10)

func _reference_paint(reference: Node3D,linear: Array,label: String) -> StandardMaterial3D:
    var paint: StandardMaterial3D
    if reference!=null:
        for node in reference.find_children("*","MeshInstance3D",true,false):
            var source = node as MeshInstance3D
            if source.mesh==null or not source.is_visible_in_tree():continue
            for surface in range(source.mesh.get_surface_count()):
                var original = source.get_active_material(surface)
                if original is StandardMaterial3D and _same_color(_base_color(original),linear):
                    paint=original.duplicate() as StandardMaterial3D
                    break
            if paint!=null:break
    if paint==null:
        paint=StandardMaterial3D.new()
        paint.albedo_color=Color(float(linear[0]),float(linear[1]),float(linear[2])).linear_to_srgb()
        paint.roughness=0.72
        paint.metallic=0.025
    paint.resource_name=label
    # Authored GLB lining is double-sided. Default back-face culling exposed
    # the blue outer skin through the ceiling and the reversed door planes.
    paint.cull_mode=BaseMaterial3D.CULL_DISABLED
    return paint

func _same_color(color: Color,linear: Array) -> bool:
    var target = Vector3(float(linear[0]),float(linear[1]),float(linear[2]))
    var converted = color.srgb_to_linear()
    return Vector3(color.r,color.g,color.b).distance_to(target)<0.004 or Vector3(converted.r,converted.g,converted.b).distance_to(target)<0.004

func _remove_parts(car: Node3D,frame: Node3D,records: Array) -> void:
    for child in car.find_children("*","MeshInstance3D",true,false):
        var source = child as MeshInstance3D
        if source.mesh==null or not source.is_visible_in_tree():continue
        var in_cab = false
        var ancestor: Node=source
        while ancestor!=car:
            if str(ancestor.name)=="OriginalCabIntegration":in_cab=true;break
            ancestor=ancestor.get_parent()
        if in_cab:continue
        var transform = frame.global_transform.affine_inverse()*source.global_transform
        var bounds: AABB=transform*source.get_aabb()
        var replacement = ArrayMesh.new()
        var changed = false
        for surface in range(source.mesh.get_surface_count()):
            var material = source.get_active_material(surface)
            var color = _base_color(material)
            var volumes: Array[AABB]=[]
            for record in records:
                if not _same_color(color,record.linear_color):continue
                var lo = Vector3(float(record.min[0]),float(record.min[1]),float(record.min[2]))
                var hi = Vector3(float(record.max[0]),float(record.max[1]),float(record.max[2]))
                var volume = AABB(lo,hi-lo).grow(0.0004)
                if volume.intersects(bounds):volumes.append(volume)
            var arrays: Array=source.mesh.surface_get_arrays(surface).duplicate(true)
            if volumes.is_empty():
                replacement.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays)
                replacement.surface_set_material(replacement.get_surface_count()-1,material)
                continue
            var vertices: PackedVector3Array=arrays[Mesh.ARRAY_VERTEX]
            var indices: PackedInt32Array=arrays[Mesh.ARRAY_INDEX] if arrays[Mesh.ARRAY_INDEX]!=null else PackedInt32Array()
            if indices.is_empty():
                indices.resize(vertices.size())
                for i in range(vertices.size()):indices[i]=i
            var kept = PackedInt32Array()
            for i in range(0,indices.size(),3):
                var a: Vector3=transform*vertices[indices[i]]
                var b: Vector3=transform*vertices[indices[i+1]]
                var c: Vector3=transform*vertices[indices[i+2]]
                var remove = false
                for volume in volumes:
                    if volume.has_point(a) and volume.has_point(b) and volume.has_point(c):remove=true;break
                if remove:changed=true
                else:
                    kept.append(indices[i]);kept.append(indices[i+1]);kept.append(indices[i+2])
            if kept.is_empty():continue
            arrays[Mesh.ARRAY_INDEX]=kept
            replacement.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays)
            replacement.surface_set_material(replacement.get_surface_count()-1,material)
        if changed:
            source.mesh=replacement
            for surface in range(replacement.get_surface_count()):source.set_surface_override_material(surface,null)
            if replacement.get_surface_count()==0:source.hide()

func _white_leaves(car: Node3D,leaves: Array,white: StandardMaterial3D) -> void:
    for leaf in leaves:
        var original = leaf.parts[0].node as Node3D
        if not car.is_ancestor_of(original):continue
        for part in leaf.parts:
            var root = part.node as Node3D
            var meshes: Array[Node]=root.find_children("*","MeshInstance3D",true,false)
            if root is MeshInstance3D:meshes.append(root)
            for node in meshes:
                var mesh = node as MeshInstance3D
                if mesh.mesh==null:continue
                if mesh.has_meta("passenger_door_livery") or str(mesh.name)=="V49DoNotLean":continue
                for surface in range(mesh.mesh.get_surface_count()):
                    var mat = mesh.get_active_material(surface)
                    # Original beige lining only: blue exterior, glass and black seals stay intact.
                    if _same_color(_base_color(mat),[0.679542,0.637597,0.520996]):
                        mesh.set_surface_override_material(surface,white)

func _light_ceiling(car: Node3D,frame: Node3D,paint: StandardMaterial3D) -> void:
    for child in car.find_children("*","MeshInstance3D",true,false):
        var source = child as MeshInstance3D
        if source.mesh==null or not source.is_visible_in_tree():continue
        var bounds: AABB=frame.global_transform.affine_inverse()*source.global_transform*source.get_aabb()
        if bounds.position.y<3.13 or bounds.end.y>3.36:continue
        for surface in range(source.mesh.get_surface_count()):
            if _same_color(_base_color(source.get_active_material(surface)),[0.783538,0.730461,0.584078]):
                source.set_surface_override_material(surface,paint)
