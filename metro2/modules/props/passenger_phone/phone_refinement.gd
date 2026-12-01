extends RefCounted
## Preserve the original glTF and screen anchors; refine its initialized native meshes.
var profile: Dictionary
var root: Node3D
var corrected_hand: ArrayMesh
var materials: Dictionary={}

func apply(asset: Node3D,data: Dictionary) -> void:
    profile=data;root=asset
    _refine_source(asset)
    var handset=Node3D.new();handset.name="RefinedGraphiteHandset";asset.add_child(handset)
    _case_layer(handset,Rect2(568,60,474,955),70,0.0007,-0.0085,"case",Color("#23262b"),104)
    _case_layer(handset,Rect2(572,64,466,947),66,0.0010,-0.0012,"bevel",Color("#60656b"),106)
    _plate(handset,Rect2(580,72,450,931),61,0.0011,"bezel",Color("#111519"),108)
    _plate(handset,Rect2(593,87,424,902),52,0.0013,"glass",Color("#080d13"),109)
    # Glass and front details stop outside the existing interactive screen bounds.
    _plate(handset,Rect2(609,187,399,756),11,0.0014,"display",Color("#101f2b"),110)
    _plate(handset,Rect2(755,117,100,24),12,0.0016,"speaker_recess",Color("#05080b"),110)
    for i in range(10):
        _plate(handset,Rect2(764+float(i)*8,124,3,9),1.5,0.00165,"speaker_grille",Color("#4b5057"),111)
    _plate(handset,Rect2(715,120,14,14),7,0.0016,"front_camera_rim",Color("#454b54"),110)
    _plate(handset,Rect2(718,123,8,8),4,0.0017,"front_camera_lens",Color("#152e3d"),111)
    _plate(handset,Rect2(735,963,130,6),3,0.00155,"gesture_bar",Color("#70777d"),111)
    _case_layer(handset,Rect2(1039,288,6,170),3,-0.0018,-0.0065,"power_key",Color("#61666b"),106)
    _case_layer(handset,Rect2(563,245,6,94),3,-0.0018,-0.0065,"volume_key",Color("#61666b"),106)
    _case_layer(handset,Rect2(563,350,6,94),3,-0.0018,-0.0065,"volume_key",Color("#61666b"),106)

func _key(p: Vector3) -> String:
    return str(roundi(p.x*1000000.0))+":"+str(roundi(p.y*1000000.0))

func _refine_source(node: Node) -> void:
    if node is MeshInstance3D:
        var mesh=node as MeshInstance3D
        if "SmartphoneBody" in str(node.name):mesh.hide()
        if "DetailedLeftHand" in str(node.name):
            mesh.mesh=_smooth_outline(mesh.mesh)
            var source=mesh.get_active_material(0) as BaseMaterial3D
            if source!=null:
                var material=ShaderMaterial.new()
                material.shader=preload("res://modules/props/passenger_phone/art/skin_edge.gdshader")
                material.set_shader_parameter("skin_photo",source.albedo_texture)
                material.render_priority=112
                mesh.set_surface_override_material(0,material)
    for child in node.get_children():_refine_source(child)

func _smooth_outline(source: Mesh) -> ArrayMesh:
    # Correct corresponding front/back/side vertices together, keeping the closed shell.
    var arrays=source.surface_get_arrays(0)
    var positions: PackedVector3Array=arrays[Mesh.ARRAY_VERTEX]
    var indices: PackedInt32Array=arrays[Mesh.ARRAY_INDEX]
    var counts: Dictionary={}
    var ends: Dictionary={}
    for i in range(0,indices.size(),3):
        for j in range(3):
            var a=int(indices[i+j]);var b=int(indices[i+(j+1)%3])
            var key=Vector2i(mini(a,b),maxi(a,b))
            counts[key]=int(counts.get(key,0))+1
            ends[key]=Vector2i(a,b)
    var neighbours: Dictionary={}
    for key in counts:
        if int(counts[key])!=1:continue
        var pair: Vector2i=ends[key]
        for j in range(2):
            var id=pair.x if j==0 else pair.y
            var other=pair.y if j==0 else pair.x
            if not neighbours.has(id):neighbours[id]=[]
            neighbours[id].append(other)
    var refined=positions.duplicate()
    for iteration in range(2):
        var next=refined.duplicate()
        for id in neighbours:
            var around: Array=neighbours[id]
            if around.size()!=2:continue
            var mean=(refined[int(around[0])]+refined[int(around[1])])*0.5
            var shift=(mean-refined[int(id)])*0.42
            shift.z=0.0
            if shift.length()>0.00018:shift=shift.normalized()*0.00018
            next[int(id)]+=shift
        refined=next
    var corrections: Dictionary={}
    for id in neighbours:
        corrections[_key(positions[int(id)])]=refined[int(id)]-positions[int(id)]
    var result=ArrayMesh.new()
    var mpp=float(profile.metres_per_pixel)
    for surface in range(source.get_surface_count()):
        var data=source.surface_get_arrays(surface)
        var verts: PackedVector3Array=data[Mesh.ARRAY_VERTEX]
        var uv: PackedVector2Array=data[Mesh.ARRAY_TEX_UV]
        for i in range(verts.size()):
            var key=_key(verts[i])
            if not corrections.has(key):continue
            var shift: Vector3=corrections[key]
            verts[i]+=shift
            if uv.size()==verts.size():
                uv[i]+=Vector2(shift.x/(mpp*1535.0),-shift.y/(mpp*1096.0))
        data[Mesh.ARRAY_VERTEX]=verts;data[Mesh.ARRAY_TEX_UV]=uv
        result.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,data)
        result.surface_set_material(surface,source.surface_get_material(surface))
    return result

func _point(p: Vector2,z: float) -> Vector3:
    return Vector3((p.x-float(profile.origin_pixels[0]))*float(profile.metres_per_pixel),(float(profile.origin_pixels[1])-p.y)*float(profile.metres_per_pixel),z)

func _contour(rect: Rect2,r: float) -> Array[Vector2]:
    var points: Array[Vector2]=[]
    var corners=[Vector2(rect.end.x-r,rect.position.y+r),Vector2(rect.end.x-r,rect.end.y-r),Vector2(rect.position.x+r,rect.end.y-r),Vector2(rect.position.x+r,rect.position.y+r)]
    for corner in range(4):
        for i in range(17):
            var a=-PI*0.5+float(corner)*PI*0.5+float(i)*PI/32.0
            points.append(corners[corner]+Vector2(cos(a),sin(a))*r)
    return points

func _material(id: String,colour: Color,priority: int) -> StandardMaterial3D:
    if materials.has(id):return materials[id]
    var material=StandardMaterial3D.new();material.albedo_color=colour
    material.shading_mode=BaseMaterial3D.SHADING_MODE_UNSHADED
    material.no_depth_test=true;material.render_priority=priority
    material.cull_mode=BaseMaterial3D.CULL_DISABLED
    materials[id]=material
    return material

func _finish(parent: Node3D,st: SurfaceTool,id: String,colour: Color,priority: int) -> void:
    var mesh=st.commit();mesh.surface_set_material(0,_material(id,colour,priority))
    var node=MeshInstance3D.new();node.name=id;node.mesh=mesh
    node.set_meta("refined_phone_surface",true)
    node.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
    parent.add_child(node)

func _triangle(st: SurfaceTool,a: Vector3,b: Vector3,c: Vector3) -> void:
    var normal=(b-a).cross(c-a).normalized()
    for p in [a,b,c]:st.set_normal(normal);st.set_uv(Vector2.ZERO);st.add_vertex(p)

func _plate(parent: Node3D,rect: Rect2,r: float,z: float,id: String,colour: Color,priority: int) -> void:
    var points=_contour(rect,r)
    var st=SurfaceTool.new();st.begin(Mesh.PRIMITIVE_TRIANGLES)
    var centre=_point(rect.get_center(),z)
    for i in range(points.size()):_triangle(st,centre,_point(points[i],z),_point(points[(i+1)%points.size()],z))
    _finish(parent,st,id,colour,priority)

func _case_layer(parent: Node3D,rect: Rect2,r: float,front: float,back: float,id: String,colour: Color,priority: int) -> void:
    var points=_contour(rect,r)
    var st=SurfaceTool.new();st.begin(Mesh.PRIMITIVE_TRIANGLES)
    var rings=[front,front-0.0006,back+0.0007,back]
    var inset=[1.0,1.005,1.003,0.985]
    var centre=rect.get_center()
    for layer in range(3):
        for i in range(points.size()):
            var j=(i+1)%points.size()
            var a=_point(centre+(points[i]-centre)*float(inset[layer]),float(rings[layer]))
            var b=_point(centre+(points[j]-centre)*float(inset[layer]),float(rings[layer]))
            var c=_point(centre+(points[j]-centre)*float(inset[layer+1]),float(rings[layer+1]))
            var d=_point(centre+(points[i]-centre)*float(inset[layer+1]),float(rings[layer+1]))
            _triangle(st,a,b,c);_triangle(st,a,c,d)
    for i in range(points.size()):
        _triangle(st,_point(centre,front),_point(points[i],front),_point(points[(i+1)%points.size()],front))
        _triangle(st,_point(centre,back),_point(points[(i+1)%points.size()],back),_point(points[i],back))
    _finish(parent,st,id,colour,priority)
