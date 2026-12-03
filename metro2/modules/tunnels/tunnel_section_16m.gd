extends "res://scripts/depot/depot_tunnel.gd"
## Existing tunnel module, upgraded in place. Shared legacy route scripts remain intact.
const PARAMETERS: String = "res://modules/tunnels/tunnel_parameters.json"
const RESOURCE_FIELDS: Array[String] = ["_shell","_floor","_rail","_sleepers","_joints","_lamp","_concrete","_rail_material","_bed_material","_contact_meshes","_contact_materials","_insulators","_rail_clips","_porcelain","_door_meshes","_steel","_wood","_seam","_glow","_cable_meshes","_cable_materials","_brackets","_bolts","_equipment_meshes","_equipment_materials","_damp_strip","_grime"]
static var _resource_bank: Dictionary = {}
static var _chunk_bank: Dictionary = {}
static var _collision_bank: Dictionary = {}
@export_enum("A", "B", "D", "E") var section_variant: String = "D"
var _rail_profile: ArrayMesh

func _ready() -> void:
    _prepare_bank()
    var section: Node3D = make_section(16.0,section_variant)
    section.name = "Section16m"
    section.position.x = center_x
    add_child(section)
    for light in section.find_children("WallLight","OmniLight3D",true,false): light.visible = true
    set_process(false)

func _prepare_bank() -> void:
    if not _resource_bank.is_empty():
        for property in RESOURCE_FIELDS: set(property,_resource_bank[property])
        _rail_profile = _resource_bank.rail_profile
        return
    super._ready()
    if is_instance_valid(_entrance_shade):
        _entrance_shade.queue_free()
        _entrance_shade = null
    _concrete = ShaderMaterial.new()
    _concrete.shader = preload("res://modules/tunnels/materials/lining.gdshader")
    _bed_material = ShaderMaterial.new()
    _bed_material.shader = preload("res://modules/tunnels/materials/bed.gdshader")
    _glow.emission_energy_multiplier = .12
    # Longitudinal tesselation catches actual headlight falloff and supports bends.
    var st: SurfaceTool = SurfaceTool.new()
    st.begin(Mesh.PRIMITIVE_TRIANGLES)
    st.set_smooth_group(0)
    for z in range(16):
        for j in range((PROFILE.size()-1)*4):
            var a: Vector2 = _smooth_profile(float(j)/4)
            var b: Vector2 = _smooth_profile(float(j+1)/4)
            for v in [Vector3(a.x,a.y,z),Vector3(a.x,a.y,z+1),Vector3(b.x,b.y,z),Vector3(b.x,b.y,z),Vector3(a.x,a.y,z+1),Vector3(b.x,b.y,z+1)]:
                st.set_uv(Vector2(v.z,v.y+absf(v.x)))
                st.add_vertex(v)
    st.index()
    st.generate_normals()
    st.generate_tangents()
    _shell = st.commit()
    # Running rail section: unchanged 95mm head, y=0 top, flanged foot and web.
    var outline: Array[Vector2] = [Vector2(-.0475,.08),Vector2(.0475,.08),Vector2(.0475,.035),Vector2(.015,.02),Vector2(.015,-.05),Vector2(.075,-.065),Vector2(.075,-.08),Vector2(-.075,-.08),Vector2(-.075,-.065),Vector2(-.015,-.05),Vector2(-.015,.02),Vector2(-.0475,.035)]
    st = SurfaceTool.new()
    st.begin(Mesh.PRIMITIVE_TRIANGLES)
    for z in range(16):
        for i in outline.size():
            var a: Vector2 = outline[i]
            var b: Vector2 = outline[(i+1)%outline.size()]
            for v in [Vector3(a.x,a.y,z),Vector3(a.x,a.y,z+1),Vector3(b.x,b.y,z),Vector3(b.x,b.y,z),Vector3(a.x,a.y,z+1),Vector3(b.x,b.y,z+1)]: st.add_vertex(v)
    st.generate_normals()
    _rail_profile = st.commit()
    for property in RESOURCE_FIELDS: _resource_bank[property] = get(property)
    _resource_bank.rail_profile = _rail_profile

func _new_section() -> Node3D:
    var section: Node3D = super._new_section()
    for child in section.get_children():
        if child is MeshInstance3D and child.mesh == _rail:
            child.mesh = _rail_profile
            child.position.x = signf(child.position.x)*Route.RAIL_CENTER
    var light: OmniLight3D = section.get_node("WallLight") as OmniLight3D
    light.light_energy = .09
    light.omni_range = 8
    light.omni_attenuation = 1.8
    light.visible = false # The existing pool selects at most two nearby fixtures.
    # Fine cast-concrete longitudinal panel reveals, joined in shared geometry.
    var seams: SurfaceTool = SurfaceTool.new()
    seams.begin(Mesh.PRIMITIVE_TRIANGLES)
    for side in [-1,1]:
        for y in [1.0,2.1,3.2]: _append_box(seams,Vector3(.012,.012,16),Vector3(side*3.13,y,8))
    _mesh(section,"PanelReveals",seams.commit(),_seam,Vector3.ZERO)
    return section

func _variant(section: Node3D, variant: String, length_m: float = 16.0) -> void:
    for name in ["ServiceCabinet","JunctionBox","TechnicalDoor","TransformerEnclosure"]:
        section.get_node(name).visible = variant == "E"
    if variant in ["B","C","D","E"]:
        var details: SurfaceTool = SurfaceTool.new()
        details.begin(Mesh.PRIMITIVE_TRIANGLES)
        for side in [-1,1]:
            _append_box(details,Vector3(.34,.035,16),Vector3(side*2.88,3.05,8))
            for z in range(0,16,2): _append_box(details,Vector3(.4,.055,.05),Vector3(side*2.9,3.0,float(z)))
            for x in range(3): _append_box(details,Vector3(.027,.027,16),Vector3(side*(2.76+float(x)*.07),3.10,8))
        _mesh(section,"AdditionalCableTray",details.commit(),_steel,Vector3.ZERO)
    if variant in ["D","E"]:
        # Flat technical interior blends to the unchanged arch at BOTH ends,
        # including a clipped short connector, so no portal cracks are introduced.
        section.get_node("ConcreteArch").hide()
        section.get_node("ConcreteJoints").hide()
        var technical: SurfaceTool = SurfaceTool.new()
        technical.begin(Mesh.PRIMITIVE_TRIANGLES)
        technical.set_smooth_group(0)
        var z: float = 0
        while z<length_m:
            var end: float = minf(length_m,z+1)
            for i in range((PROFILE.size()-1)*4):
                var a: Vector2 = _smooth_profile(float(i)/4)
                var b: Vector2 = _smooth_profile(float(i+1)/4)
                for point in [_technical_point(a,z,length_m),_technical_point(a,end,length_m),_technical_point(b,z,length_m),_technical_point(b,z,length_m),_technical_point(a,end,length_m),_technical_point(b,end,length_m)]:
                    technical.set_uv(Vector2(point.z,point.y+absf(point.x)))
                    technical.add_vertex(point)
            z = end
        technical.generate_normals()
        technical.generate_tangents()
        _mesh(section,"TechnicalLiningAndSoffit",technical.commit(),_concrete,Vector3.ZERO)

func _technical_point(point: Vector2, station: float, length_m: float) -> Vector3:
    var blend: float = smoothstep(0, minf(2.0,length_m*.5),minf(station,length_m-station))
    var target: Vector2 = Vector2(point.x*3.01/3.15,5.8 if point.y>3.25 else point.y)
    var p: Vector2 = point.lerp(target,blend)
    return Vector3(p.x,p.y,station)

func _own(root: Node, node: Node) -> void:
    for child in node.get_children():
        child.owner = root
        _own(root,child)

func _chunk(length_m: float, variant: String) -> PackedScene:
    var key: String = "%.4f:%s" % [length_m,variant]
    if _chunk_bank.has(key): return _chunk_bank[key]
    var source: Node3D = _new_section()
    _variant(source,variant,length_m)
    var result: Node3D = source
    if length_m < 16.0:
        result = _bake(source,length_m,[],0)
        _sections.erase(source)
        source.free()
    _own(result,result)
    var packed: PackedScene = PackedScene.new()
    if packed.pack(result) != OK: return null
    if result.get_parent() != null: result.get_parent().remove_child(result)
    _sections.erase(result)
    result.free()
    _chunk_bank[key] = packed
    return packed

func _records(node: Node, pose: Transform3D, result: Array, visible_parent: bool = true) -> void:
    var visible_here: bool = visible_parent
    if node is Node3D:
        pose *= node.transform
        visible_here = visible_here and node.visible
    if not visible_here: return
    if node is MeshInstance3D and node.mesh != null:
        result.append({"mesh":node.mesh,"pose":pose,"material":node.material_override})
    elif node is MultiMeshInstance3D and node.multimesh != null:
        var multi: MultiMesh = node.multimesh
        for i in multi.instance_count: result.append({"mesh":multi.mesh,"pose":pose*multi.get_instance_transform(i),"material":node.material_override})
    for child in node.get_children(): _records(child,pose,result,visible_here)

func _cut(poly: Array, bound: float, lower: bool = false) -> Array:
    var result: Array = []
    for i in poly.size():
        var a: Dictionary = poly[i]
        var b: Dictionary = poly[(i+1)%poly.size()]
        var da: float = a.p.z if lower else bound-a.p.z
        var db: float = b.p.z if lower else bound-b.p.z
        if da>=-.00001: result.append(a)
        if (da>=0)!=(db>=0):
            var f: float = da/(da-db)
            result.append({"p":a.p.lerp(b.p,f),"n":a.n.lerp(b.n,f).normalized(),"uv":a.uv.lerp(b.uv,f)})
    return result

func frame_at(frames: Array, station: float) -> Transform3D:
    for i in range(1,frames.size()):
        if station <= float(frames[i].s):
            var f: float = clampf((station-float(frames[i-1].s))/maxf(.001,float(frames[i].s)-float(frames[i-1].s)),0,1)
            var a: Transform3D = frames[i-1].pose
            var b: Transform3D = frames[i].pose
            return Transform3D(a.basis.slerp(b.basis,f),a.origin.lerp(b.origin,f))
    return frames[-1].pose

func _bake(source: Node3D, length_m: float, frames: Array, offset: float) -> Node3D:
    var result: Node3D = Node3D.new()
    var records: Array = []
    _records(source,Transform3D.IDENTITY,records)
    var batches: Dictionary = {}
    for record in records:
        var mesh: Mesh = record.mesh
        var pose: Transform3D = record.pose
        for surface in mesh.get_surface_count():
            var material: Material = record.material if record.material != null else mesh.surface_get_material(surface)
            var key: int = material.get_instance_id() if material != null else 0
            if not batches.has(key):
                var tool: SurfaceTool = SurfaceTool.new()
                tool.begin(Mesh.PRIMITIVE_TRIANGLES)
                batches[key] = {"tool":tool,"material":material,"count":0}
            var arrays: Array = mesh.surface_get_arrays(surface)
            var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
            var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
            var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] if arrays[Mesh.ARRAY_INDEX]!=null else PackedInt32Array()
            var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV] if arrays[Mesh.ARRAY_TEX_UV]!=null else PackedVector2Array()
            var count: int = indices.size() if not indices.is_empty() else vertices.size()
            for j in range(0,count,3):
                var poly: Array = []
                for k in range(3):
                    var index: int = indices[j+k] if not indices.is_empty() else j+k
                    poly.append({"p":pose*vertices[index],"n":(pose.basis.inverse().transposed()*normals[index]).normalized(),"uv":uvs[index] if not uvs.is_empty() else Vector2(vertices[index].z,vertices[index].y+vertices[index].x*.31)})
                poly = _cut(_cut(poly,0,true),length_m)
                for k in range(1,poly.size()-1):
                    for v in [poly[0],poly[k],poly[k+1]]:
                        var position: Vector3 = v.p
                        var normal: Vector3 = v.n
                        if not frames.is_empty():
                            var frame: Transform3D = frame_at(frames,offset+position.z)
                            position = frame*Vector3(position.x,position.y,0)
                            normal = frame.basis*normal
                        batches[key].tool.set_normal(normal.normalized())
                        batches[key].tool.set_uv(v.uv)
                        batches[key].tool.add_vertex(position)
                        batches[key].count = int(batches[key].count)+1
    for batch in batches.values():
        if int(batch.count)==0: continue
        batch.tool.generate_tangents()
        var instance: MeshInstance3D = MeshInstance3D.new()
        instance.mesh = batch.tool.commit()
        instance.material_override = batch.material
        instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
        result.add_child(instance)
    return result

func make_section(length_m: float = 100.0, variant: String = "A", frames: Array = []) -> Node3D:
    if length_m<=0 or variant not in ["A","B","C","D","E"]: return null
    if variant=="C" and frames.is_empty(): return null
    if not frames.is_empty():
        if frames.size()<2 or absf(float(frames[0].s))>.001 or absf(float(frames[-1].s)-length_m)>.001: return null
        for i in frames.size():
            if not frames[i].pose is Transform3D: return null
            if absf(frames[i].pose.basis.determinant()-1.0)>.01: return null
            if i>0 and (float(frames[i].s)<=float(frames[i-1].s) or float(frames[i].s)-float(frames[i-1].s)>2.01): return null
    var section: Node3D = Node3D.new()
    section.name = "LogicalTunnel%dm" % int(length_m)
    section.set_meta("length_m",length_m)
    section.set_meta("variant",variant)
    section.set_meta("unique",variant in ["C","D","E"])
    var offset: float = 0
    while offset<length_m-.0001:
        var size: float = minf(16,length_m-offset)
        var packed: PackedScene = _chunk(size,variant)
        if packed == null: section.free();return null
        var chunk: Node3D = packed.instantiate() as Node3D
        if not frames.is_empty():
            var warped: Node3D = _bake(chunk,size,frames,offset)
            chunk.free()
            chunk = warped
        else: chunk.position.z = offset
        chunk.name = "Chunk%03d" % int(offset)
        section.add_child(chunk)
        offset += size
    var connections: Node3D = Node3D.new()
    connections.name = "Connections"
    section.add_child(connections)
    for label in ["Entry","Exit"]:
        var point: Marker3D = Marker3D.new()
        point.name = label
        point.transform = frame_at(frames,length_m if label=="Entry" else 0) if not frames.is_empty() else Transform3D(Basis.IDENTITY,Vector3(0,0,length_m if label=="Entry" else 0))
        connections.add_child(point)
    _collision(section,length_m,frames,variant)
    return section

func _collision(section: Node3D, length_m: float, frames: Array, variant: String) -> void:
    var key: String = "%s:%.4f:%s" % [variant,length_m,str(frames)]
    var shape: ConcavePolygonShape3D = _collision_bank.get(key,null) as ConcavePolygonShape3D
    if shape == null:
        var faces: PackedVector3Array = PackedVector3Array()
        var profile: Array = PROFILE.duplicate()
        profile.append(profile[0]) # Includes the native track foundation support.
        var station: float = 0
        while station<length_m:
            var end: float = minf(length_m,station+2)
            for i in range(1,profile.size()):
                var a: Vector2 = profile[i-1]
                var b: Vector2 = profile[i]
                for v in [Vector3(a.x,a.y,station),Vector3(b.x,b.y,station),Vector3(a.x,a.y,end),Vector3(b.x,b.y,station),Vector3(b.x,b.y,end),Vector3(a.x,a.y,end)]:
                    var point: Vector3 = v
                    if variant in ["D","E"]:
                        var chunk_start: float = floorf(minf(v.z,length_m-.0001)/16)*16
                        var local: Vector3 = _technical_point(Vector2(v.x,v.y),v.z-chunk_start,minf(16,length_m-chunk_start))
                        point = Vector3(local.x,local.y,v.z)
                    faces.append(frame_at(frames,point.z)*Vector3(point.x,point.y,0) if not frames.is_empty() else point)
            station = end
        shape = ConcavePolygonShape3D.new()
        shape.backface_collision = true
        shape.set_faces(faces)
        _collision_bank[key] = shape
    var body: StaticBody3D = StaticBody3D.new()
    body.name = "TunnelWalkBounds"
    body.collision_layer = 1<<16
    body.collision_mask = 0
    var collider: CollisionShape3D = CollisionShape3D.new()
    collider.shape = shape
    body.add_child(collider)
    section.add_child(body)
