extends RefCounted
## Native ArrayMesh data only. No CSG, generated imagery or exporter dependency.
const LENGTH := 16.0
var _mirrors: Dictionary = {}
var _transition := Vector4(8.5,12.0,13.0,16.0)

func build_connector(root: Node3D, source: Node3D, binding: Dictionary, profile: Array[Vector2], half_width: float, top: float) -> void:
    var zones: Array=binding.get("profile_transition_m",[8.5,12.0,13.0,LENGTH])
    _transition=Vector4(float(zones[0]),float(zones[1]),float(zones[2]),float(zones[3]))
    var mouth: Dictionary = binding.station_mouth
    root.set_meta("station_mouth",mouth.duplicate(true))
    root.set_meta("technical_rectangle",Vector3(half_width*2,top-profile[0].y,1.0))
    # Keep the existing short bindings unchanged. A longer under-concourse loft
    # is split into 8 m objects so mobile per-object light selection stays local.
    var chunk_length: float=8.0 if _transition.w>32.0 else _transition.w
    for chunk in range(ceili(_transition.w/chunk_length)):
        var first_step: int=int(float(chunk)*chunk_length*2.0)
        var last_step: int=mini(ceili(_transition.w*2.0),int(float(chunk+1)*chunk_length*2.0))
        var lining := SurfaceTool.new()
        lining.begin(Mesh.PRIMITIVE_TRIANGLES)
        lining.set_smooth_group(0)
        for step in range(first_step,last_step):
            var z1 := minf(_transition.w,float(step+1)*.5)
            var z0 := maxf(float(step)*.5,float(mouth.retain_depth))
            if z1<=z0: continue
            for i in range(profile.size()-1):
                var a := _lining_point(i,z0,mouth,profile,half_width,top)
                var b := _lining_point(i+1,z0,mouth,profile,half_width,top)
                var c := _lining_point(i,z1,mouth,profile,half_width,top)
                var d := _lining_point(i+1,z1,mouth,profile,half_width,top)
                _quad(lining,a,c,b,d)
        lining.generate_normals()
        lining.generate_tangents()
        var label: String="RectangularPortalToNativeProfile" if _transition.w<=32.0 else "RectangularPortalToNativeProfile%02d" % chunk
        _mesh(root,label,lining.commit(),source.get("_concrete"))
    # A station may provide its own exact trackwork, while retaining this
    # universal shell and connection geometry. Other station bindings are unchanged.
    if binding.has("trackwork_builder"): return
    # The rail head, web and foot morph from the exact authored station sections
    # to the exact TZ69 section over 2 m. Datum and gauge remain constant.
    var station_outline: Array[Vector2] = [Vector2(-.034,0),Vector2(.034,0),Vector2(.034,-.029),Vector2(.0405,-.029),Vector2(.0405,-.051),Vector2(.0105,-.051),Vector2(.0105,-.150),Vector2(.0725,-.150),Vector2(.0725,-.182),Vector2(-.0725,-.182),Vector2(-.0725,-.150),Vector2(-.0105,-.150),Vector2(-.0105,-.051),Vector2(-.0405,-.051),Vector2(-.0405,-.029),Vector2(-.034,-.029)]
    var tunnel_outline: Array[Vector2] = [Vector2(-.0475,0),Vector2(.0475,0),Vector2(.0475,-.045),Vector2(.0475,-.045),Vector2(.015,-.060),Vector2(.015,-.060),Vector2(.015,-.130),Vector2(.075,-.145),Vector2(.075,-.160),Vector2(-.075,-.160),Vector2(-.075,-.145),Vector2(-.015,-.130),Vector2(-.015,-.060),Vector2(-.015,-.060),Vector2(-.0475,-.045),Vector2(-.0475,-.045)]
    for rail_x in [-.8075,.8075]:
        var rail := SurfaceTool.new()
        rail.begin(Mesh.PRIMITIVE_TRIANGLES)
        for step in range(32):
            var z0 := float(step)*.5
            var z1 := z0+.5
            for i in range(station_outline.size()):
                var j := (i+1)%station_outline.size()
                var a: Vector2 = station_outline[i].lerp(tunnel_outline[i],smoothstep(0,2,z0))
                var b: Vector2 = station_outline[j].lerp(tunnel_outline[j],smoothstep(0,2,z0))
                var c: Vector2 = station_outline[i].lerp(tunnel_outline[i],smoothstep(0,2,z1))
                var d: Vector2 = station_outline[j].lerp(tunnel_outline[j],smoothstep(0,2,z1))
                _quad(rail,Vector3(rail_x+a.x,a.y,z0),Vector3(rail_x+c.x,c.y,z1),Vector3(rail_x+b.x,b.y,z0),Vector3(rail_x+d.x,d.y,z1))
        rail.generate_normals()
        _mesh(root,"MatchedRunningRail",rail.commit(),source.get("_rail_material"))
    var foundation := SurfaceTool.new()
    foundation.begin(Mesh.PRIMITIVE_TRIANGLES)
    for step in range(32):
        var z0 := float(step)*.5
        var z1 := z0+.5
        var a := _foundation_profile(z0,binding.track)
        var b := _foundation_profile(z1,binding.track)
        var ca: Array[Vector2] = [Vector2(-a.x,a.y),Vector2(a.x,a.y),Vector2(a.x,a.z),Vector2(-a.x,a.z)]
        var cb: Array[Vector2] = [Vector2(-b.x,b.y),Vector2(b.x,b.y),Vector2(b.x,b.z),Vector2(-b.x,b.z)]
        for i in range(4):
            var j := (i+1)%4
            _quad(foundation,Vector3(ca[i].x,ca[i].y,z0),Vector3(cb[i].x,cb[i].y,z1),Vector3(ca[j].x,ca[j].y,z0),Vector3(cb[j].x,cb[j].y,z1))
    foundation.generate_normals()
    _mesh(root,"ContinuousTrackFoundation",foundation.commit(),source.get("_bed_material"))
    var aprons := SurfaceTool.new()
    aprons.begin(Mesh.PRIMITIVE_TRIANGLES)
    for step in range(32):
        var z0 := float(step)*.5
        var z1 := z0+.5
        var a := _foundation_profile(z0,binding.track)
        var b := _foundation_profile(z1,binding.track)
        var outer_a := maxf(a.x,absf(_lining_point(0,z0,mouth,profile,half_width,top).x)+.01)
        var outer_b := maxf(b.x,absf(_lining_point(0,z1,mouth,profile,half_width,top).x)+.01)
        for side in [-1.0,1.0]:
            var inner_near := Vector3(side*a.x,a.y,z0)
            var inner_far := Vector3(side*b.x,b.y,z1)
            var outer_near := Vector3(side*outer_a,a.y,z0)
            var outer_far := Vector3(side*outer_b,b.y,z1)
            if side>0: _quad(aprons,inner_near,inner_far,outer_near,outer_far)
            else: _quad(aprons,outer_near,outer_far,inner_near,inner_far)
    aprons.generate_normals()
    _mesh(root,"ClosedFoundationShoulders",aprons.commit(),source.get("_bed_material"))
    # Native TZ69 conductor includes both metal sections, cover, brackets and
    # insulators. Its exact 0..16 m extent meets the next section without overlap.
    var contacts: Array = source.get("_contact_meshes")
    var materials: Array = source.get("_contact_materials")
    for i in range(contacts.size()): _mesh(root,"ContinuousContactRail%d" % i,contacts[i],materials[i])
    var native_ties: MultiMesh = source.get("_sleepers")
    var ties := native_ties.duplicate() as MultiMesh
    for i in range(ties.instance_count):
        var pose := ties.get_instance_transform(i)
        var blend := smoothstep(0,2,pose.origin.z)
        pose.origin.y = lerpf(-.28,-.22,blend)
        pose.basis = Basis.from_scale(Vector3(lerpf(2.72/2.3,1,blend),lerpf(.20/.12,1,blend),lerpf(.285/.23,1,blend)))
        ties.set_instance_transform(i,pose)
    _multi(root,"NativeSleepers",ties,source.get("_wood"))
    var native_clips: MultiMesh = source.get("_rail_clips")
    var clips := native_clips.duplicate() as MultiMesh
    for i in range(clips.instance_count):
        var pose := clips.get_instance_transform(i)
        pose.origin.y = lerpf(-.176,-.145,smoothstep(0,2,pose.origin.z))
        clips.set_instance_transform(i,pose)
    _multi(root,"NativeRailFastenings",clips,source.get("_steel"))
    _multi(root,"NativeContactInsulators",source.get("_insulators"),source.get("_porcelain"))

func _lining_point(i: int,z: float,mouth: Dictionary,profile: Array[Vector2],width: float,top: float) -> Vector3:
    var t := float(i)/float(profile.size()-1)
    var station := _rectangle_point(t,float(mouth.half_width),float(mouth.top_y),float(mouth.floor_y),float(mouth.crown_rise)*clampf(1.0-z/1.1,0,1))
    var rectangle := _rectangle_point(t,width,top,profile[0].y,0)
    # Retain the whole authored short throat. Expansion starts beyond all
    # existing gallery/portal structure, not underneath a staircase landing.
    var p := station.lerp(rectangle,smoothstep(_transition.x,_transition.y,z))
    p = p.lerp(profile[i],smoothstep(_transition.z,_transition.w,z))
    return Vector3(p.x,p.y,z)

func _rectangle_point(t: float,width: float,top: float,bottom: float,crown: float) -> Vector2:
    if t<.25: return Vector2(-width,lerpf(bottom,top,t*4))
    if t>.75: return Vector2(width,lerpf(top,bottom,(t-.75)*4))
    var x := lerpf(-width,width,(t-.25)*2)
    return Vector2(x,top+crown*(1-pow(x/width,2)))

func _foundation_profile(z: float,track: Dictionary) -> Vector3:
    var blend := smoothstep(8.5,12,z)
    return Vector3(lerpf(float(track.foundation_width)*.5,3.16,blend),lerpf(float(track.foundation_top_y),-.29,smoothstep(0,2,z)),lerpf(float(track.foundation_bottom_y),-.47,smoothstep(0,2,z)))

func _quad(tool: SurfaceTool,a: Vector3,b: Vector3,c: Vector3,d: Vector3) -> void:
    for triangle in [[a,b,c],[c,b,d]]:
        if (triangle[1]-triangle[0]).cross(triangle[2]-triangle[0]).length_squared()<.000000000001: continue
        for v in triangle:
            tool.set_uv(Vector2(v.z,v.y+absf(v.x)))
            tool.add_vertex(v)

func _mesh(root: Node3D,label: String,mesh: Mesh,material: Material) -> void:
    var node := MeshInstance3D.new()
    node.name = label
    node.mesh = mesh
    node.material_override = material
    root.add_child(node)

func _multi(root: Node3D,label: String,mesh: MultiMesh,material: Material) -> void:
    var node := MultiMeshInstance3D.new()
    node.name = label
    node.multimesh = mesh
    node.material_override = material
    root.add_child(node)

func subtract(mesh: Mesh,pose: Transform3D,volumes: Array[AABB],host: Node = null) -> ArrayMesh:
    var bounds: AABB = pose*mesh.get_aabb()
    var eligible: Array[AABB] = []
    for volume in volumes:
        # Whole source instances that span the platform/stair concourse are
        # outside this adapter. In particular, never shave a landing's edge
        # merely because its side face touches an external throat.
        if volume.intersects(bounds) and bounds.position.x>=volume.position.x-.00001 and bounds.end.x<=volume.end.x+.00001:
            eligible.append(volume)
    if eligible.is_empty(): return null
    var result := ArrayMesh.new()
    var changed := false
    var inverse := pose.affine_inverse()
    for surface in range(mesh.get_surface_count()):
        if mesh is ArrayMesh and (mesh as ArrayMesh).surface_get_primitive_type(surface)!=Mesh.PRIMITIVE_TRIANGLES: return null
        var arrays := mesh.surface_get_arrays(surface)
        var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
        if vertices.is_empty(): return null
        var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] if arrays[Mesh.ARRAY_INDEX]!=null else PackedInt32Array()
        var count := vertices.size() if indices.is_empty() else indices.size()
        var output := SurfaceTool.new()
        output.begin(Mesh.PRIMITIVE_TRIANGLES)
        var emitted := 0
        for index in range(0,count,3):
            if index>0 and index%6144==0 and host!=null:
                await host.get_tree().process_frame
            var polygon: Array = []
            for k in range(3):
                var v := index+k if indices.is_empty() else int(indices[index+k])
                var record: Dictionary = {"p":pose*vertices[v]}
                for channel in [Mesh.ARRAY_NORMAL,Mesh.ARRAY_TEX_UV,Mesh.ARRAY_TEX_UV2,Mesh.ARRAY_COLOR]:
                    if arrays[channel]!=null and not arrays[channel].is_empty(): record[channel]=arrays[channel][v]
                if arrays[Mesh.ARRAY_TANGENT]!=null and not arrays[Mesh.ARRAY_TANGENT].is_empty():
                    var tangents: PackedFloat32Array = arrays[Mesh.ARRAY_TANGENT]
                    record[Mesh.ARRAY_TANGENT]=Vector4(tangents[v*4],tangents[v*4+1],tangents[v*4+2],tangents[v*4+3])
                polygon.append(record)
            var triangle := AABB(polygon[0].p,Vector3.ZERO).expand(polygon[1].p).expand(polygon[2].p)
            var pieces: Array = [polygon]
            for volume in eligible:
                if not volume.intersects(triangle): continue
                var planes: Array[Plane] = []
                for axis in range(3):
                    var normal := Vector3.ZERO
                    normal[axis]=1
                    planes.append(Plane(normal,volume.end[axis]))
                    planes.append(Plane(-normal,-volume.position[axis]))
                var next: Array = []
                for piece in pieces:
                    var cut := _subtract(piece,planes)
                    if cut.size()!=1 or cut[0]!=piece: changed=true
                    next.append_array(cut)
                pieces=next
            for piece in pieces:
                for k in range(1,piece.size()-1):
                    for record in [piece[0],piece[k],piece[k+1]]:
                        if record.has(Mesh.ARRAY_NORMAL): output.set_normal((record[Mesh.ARRAY_NORMAL] as Vector3).normalized())
                        if record.has(Mesh.ARRAY_TEX_UV): output.set_uv(record[Mesh.ARRAY_TEX_UV])
                        if record.has(Mesh.ARRAY_TEX_UV2): output.set_uv2(record[Mesh.ARRAY_TEX_UV2])
                        if record.has(Mesh.ARRAY_COLOR): output.set_color(record[Mesh.ARRAY_COLOR])
                        if record.has(Mesh.ARRAY_TANGENT):
                            var tangent: Vector4=record[Mesh.ARRAY_TANGENT]
                            output.set_tangent(Plane(Vector3(tangent.x,tangent.y,tangent.z).normalized(),tangent.w))
                        output.add_vertex(inverse*record.p)
                        emitted += 1
        # Preserve the source surface index as a name for material overrides
        # when preceding surfaces were completely removed by the portal cut.
        if emitted>0:
            output.index()
            output.commit(result)
            result.surface_set_material(result.get_surface_count()-1,mesh.surface_get_material(surface))
            result.surface_set_name(result.get_surface_count()-1,str(surface))
    return result if changed else null

func _subtract(polygon: Array,planes: Array[Plane]) -> Array:
    var inside: Array=polygon
    var outside: Array=[]
    for plane in planes:
        var part := _clip(inside,plane,false)
        if part.size()>=3: outside.append(part)
        inside=_clip(inside,plane,true)
        if inside.size()<3: break
    return outside

func _clip(polygon: Array,plane: Plane,keep_inside: bool) -> Array:
    var result: Array=[]
    if polygon.is_empty(): return result
    var previous: Dictionary=polygon[-1]
    var d0 := plane.distance_to(previous.p)
    var before: bool=d0<=0 if keep_inside else d0>0
    for current in polygon:
        var d1 := plane.distance_to(current.p)
        var after: bool=d1<=0 if keep_inside else d1>0
        if before!=after:
            var vertex: Dictionary={}
            var weight := d0/(d0-d1)
            for key in previous: vertex[key]=previous[key].lerp(current[key],weight)
            result.append(vertex)
        if after: result.append(current)
        previous=current
        d0=d1
        before=after
    return result

func copy_instances(source: MultiMesh,indices: Array[int],mesh: Mesh) -> MultiMesh:
    var result := MultiMesh.new()
    result.transform_format=source.transform_format
    result.use_colors=source.use_colors
    result.use_custom_data=source.use_custom_data
    result.mesh=mesh
    result.instance_count=indices.size()
    for i in range(indices.size()):
        var at := indices[i]
        result.set_instance_transform(i,source.get_instance_transform(at))
        if source.use_colors: result.set_instance_color(i,source.get_instance_color(at))
        if source.use_custom_data: result.set_instance_custom_data(i,source.get_instance_custom_data(at))
    return result

# Bake left/right changes once per private mesh. Native source bank, imported
# resources and all station frames retain their original handedness and data.
func mirror_children(parent: Node3D) -> void:
    var mirror := Basis.from_scale(Vector3(-1,1,1))
    for child in parent.get_children():
        if not child is Node3D or child.is_queued_for_deletion(): continue
        var pose: Transform3D = child.transform
        pose.origin = mirror*pose.origin
        pose.basis = mirror*pose.basis*mirror
        child.transform = pose
        if child is MeshInstance3D and child.mesh!=null:
            child.mesh = _mirrored_mesh(child.mesh)
        elif child is MultiMeshInstance3D and child.multimesh!=null:
            var mm := (child.multimesh as MultiMesh).duplicate() as MultiMesh
            mm.mesh = _mirrored_mesh(mm.mesh)
            for i in range(mm.instance_count):
                var instance_pose := mm.get_instance_transform(i)
                instance_pose.origin = mirror*instance_pose.origin
                instance_pose.basis = mirror*instance_pose.basis*mirror
                mm.set_instance_transform(i,instance_pose)
            child.multimesh = mm
        elif child is CollisionShape3D and child.shape is ConcavePolygonShape3D:
            var shape := child.shape.duplicate() as ConcavePolygonShape3D
            var faces := shape.get_faces()
            for i in range(0,faces.size(),3):
                var a: Vector3=mirror*faces[i]
                faces[i]=mirror*faces[i+1]
                faces[i+1]=a
                faces[i+2]=mirror*faces[i+2]
            shape.set_faces(faces)
            child.shape=shape
        mirror_children(child)

func _mirrored_mesh(mesh: Mesh) -> ArrayMesh:
    var key := mesh.get_instance_id()
    if _mirrors.has(key): return _mirrors[key]
    var result := ArrayMesh.new()
    for surface in range(mesh.get_surface_count()):
        var arrays := mesh.surface_get_arrays(surface).duplicate(true)
        var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
        for i in range(vertices.size()): vertices[i] = Vector3(-vertices[i].x,vertices[i].y,vertices[i].z)
        arrays[Mesh.ARRAY_VERTEX] = vertices
        if arrays[Mesh.ARRAY_NORMAL]!=null:
            var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
            for i in range(normals.size()): normals[i] = Vector3(-normals[i].x,normals[i].y,normals[i].z)
            arrays[Mesh.ARRAY_NORMAL] = normals
        if arrays[Mesh.ARRAY_TANGENT]!=null:
            var tangents: PackedFloat32Array = arrays[Mesh.ARRAY_TANGENT]
            for i in range(0,tangents.size(),4):
                tangents[i] = -tangents[i]
                tangents[i+3] = -tangents[i+3]
            arrays[Mesh.ARRAY_TANGENT] = tangents
        var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] if arrays[Mesh.ARRAY_INDEX]!=null else PackedInt32Array()
        if indices.is_empty():
            for i in range(vertices.size()): indices.append(i)
        for i in range(0,indices.size(),3):
            var index: int=indices[i]
            indices[i]=indices[i+1]
            indices[i+1]=index
        arrays[Mesh.ARRAY_INDEX] = indices
        result.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays)
        result.surface_set_material(surface,mesh.surface_get_material(surface))
    _mirrors[key] = result
    return result
