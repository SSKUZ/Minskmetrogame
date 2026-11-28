extends RefCounted
## A 3 mm garment following the ORIGINAL shirt surface and skin weights.
## Open front / V neck / reflective fabric, without rigid torso or leg boxes.
static var _cache: Dictionary = {}
const OFFSET_M := 0.003
const STRIPE_M := 0.028

static func fit(model: Node3D, skeleton: Skeleton3D, bones: Dictionary) -> void:
    if not bones.has("spine2") or not bones.has("rightarm"):return
    var torso: Vector3=skeleton.get_bone_global_rest(int(bones.spine2)).origin
    var shoulder: Vector3=skeleton.get_bone_global_rest(int(bones.rightarm)).origin
    var half_width := absf(shoulder.x-torso.x)*0.98
    var bottom := torso.y-0.15
    var top := shoulder.y+0.008
    var orange := StandardMaterial3D.new()
    orange.albedo_color=Color("#f37420")
    orange.roughness=0.94
    orange.cull_mode=BaseMaterial3D.CULL_DISABLED
    var reflective := StandardMaterial3D.new()
    reflective.albedo_color=Color("#d7dfcc")
    reflective.roughness=0.55
    reflective.metallic=0.12
    reflective.cull_mode=BaseMaterial3D.CULL_DISABLED
    for child in model.find_children("*","MeshInstance3D",true,false):
        var source := child as MeshInstance3D
        var original := source.mesh as ArrayMesh
        if original==null or source.skin==null:continue
        var key := original.get_instance_id()
        var fitted: ArrayMesh
        if _cache.has(key):fitted=(_cache[key] as WeakRef).get_ref() as ArrayMesh
        if fitted==null:
            var frame: Transform3D=skeleton.global_transform.affine_inverse()*source.global_transform
            var cloth := _buffer()
            var tape := _buffer()
            for surface in range(original.get_surface_count()):
                if original.surface_get_primitive_type(surface)!=Mesh.PRIMITIVE_TRIANGLES:continue
                var arrays := original.surface_get_arrays(surface)
                var vertices: PackedVector3Array=arrays[Mesh.ARRAY_VERTEX]
                var normals: PackedVector3Array=arrays[Mesh.ARRAY_NORMAL]
                var indices: PackedInt32Array=arrays[Mesh.ARRAY_INDEX] if arrays[Mesh.ARRAY_INDEX]!=null else PackedInt32Array()
                var joints: PackedInt32Array=arrays[Mesh.ARRAY_BONES] if arrays[Mesh.ARRAY_BONES]!=null else PackedInt32Array()
                var weights: PackedFloat32Array=arrays[Mesh.ARRAY_WEIGHTS] if arrays[Mesh.ARRAY_WEIGHTS]!=null else PackedFloat32Array()
                if vertices.is_empty() or normals.size()!=vertices.size() or weights.is_empty():continue
                var stride: int=int(weights.size()/vertices.size())
                var count := indices.size() if not indices.is_empty() else vertices.size()
                for index in range(0,count-2,3):
                    var triangle: Array=[]
                    for corner in range(3):
                        var v: int=indices[index+corner] if not indices.is_empty() else index+corner
                        var skin: Dictionary={}
                        for j in range(stride):
                            var weight: float=weights[v*stride+j]
                            if weight>0.0:skin[joints[v*stride+j]]=weight
                        triangle.append({"p":vertices[v],"q":frame*vertices[v],"n":normals[v],"skin":skin})
                    var center: Vector3=(triangle[0].q+triangle[1].q+triangle[2].q)/3.0
                    if center.y<bottom-0.15 or center.y>top+0.15:continue
                    var front := center.z>torso.z
                    var regions: Array=[-1.0,1.0] if front else [0.0]
                    for side in regions:
                        var polygon: Array=triangle
                        polygon=_clip(polygon,Vector3.DOWN,-bottom)
                        polygon=_clip(polygon,Vector3.UP,top)
                        polygon=_clip(polygon,Vector3.RIGHT,torso.x+half_width)
                        polygon=_clip(polygon,Vector3.LEFT,-torso.x+half_width)
                        if side!=0.0:
                            # Two independent front panels; neckline opens toward the throat.
                            polygon=_clip(polygon,Vector3(-float(side),0,0),-float(side)*torso.x-0.013)
                            polygon=_clip(polygon,Vector3(-float(side)*0.72,1,0),top-0.15-float(side)*0.72*torso.x)
                        if polygon.size()<3:continue
                        _append(cloth,polygon,frame,OFFSET_M)
                        for y in [bottom+0.10,bottom+0.21]:
                            var strip := _clip(_clip(polygon,Vector3.UP,y+STRIPE_M*0.5),Vector3.DOWN,-y+STRIPE_M*0.5)
                            _append(tape,strip,frame,OFFSET_M+0.0008)
                        for x in [-0.12,0.12]:
                            var strip := _clip(_clip(polygon,Vector3.RIGHT,torso.x+x+STRIPE_M*0.5),Vector3.LEFT,-torso.x-x+STRIPE_M*0.5)
                            _append(tape,strip,frame,OFFSET_M+0.0008)
            if cloth.vertices.is_empty():continue
            fitted=ArrayMesh.new()
            fitted.resource_name="ThinSkinnedSafetyVest"
            _surface(fitted,cloth,orange)
            _surface(fitted,tape,reflective)
            _cache[key]=weakref(fitted)
        var overlay := MeshInstance3D.new()
        overlay.name="ThinFabricSafetyVest"
        overlay.mesh=fitted
        overlay.skin=source.skin
        overlay.skeleton=source.skeleton
        overlay.transform=source.transform
        source.get_parent().add_child(overlay)

static func _buffer() -> Dictionary:
    return {"vertices":[],"normals":[],"bones":[],"weights":[]}

static func _clip(polygon: Array, normal: Vector3, limit: float) -> Array:
    var result: Array=[]
    if polygon.is_empty():return result
    var previous: Dictionary=polygon.back()
    var before: float=normal.dot(previous.q)-limit
    for item in polygon:
        var current: Dictionary=item
        var after: float=normal.dot(current.q)-limit
        if (before<=0.0)!=(after<=0.0):
            var t := before/(before-after)
            var skin: Dictionary={}
            for joint in previous.skin:skin[joint]=float(previous.skin[joint])*(1.0-t)
            for joint in current.skin:skin[joint]=float(skin.get(joint,0.0))+float(current.skin[joint])*t
            result.append({"p":(previous.p as Vector3).lerp(current.p,t),"q":(previous.q as Vector3).lerp(current.q,t),"n":(previous.n as Vector3).lerp(current.n,t).normalized(),"skin":skin})
        if after<=0.0:result.append(current)
        previous=current
        before=after
    return result

static func _append(buffer: Dictionary, polygon: Array, frame: Transform3D, offset: float) -> void:
    for i in range(1,polygon.size()-1):
        for item in [polygon[0],polygon[i],polygon[i+1]]:
            var vertex: Dictionary=item
            var normal: Vector3=vertex.n
            var outward: Vector3=(frame.basis*normal).normalized()
            buffer.vertices.append(vertex.p+frame.basis.inverse()*outward*offset)
            buffer.normals.append(normal)
            var keys: Array=vertex.skin.keys()
            keys.sort_custom(func(a,b):return float(vertex.skin[a])>float(vertex.skin[b]))
            var total := 0.0
            for j in range(mini(4,keys.size())):total+=float(vertex.skin[keys[j]])
            for j in range(4):
                buffer.bones.append(int(keys[j]) if j<keys.size() else 0)
                buffer.weights.append(float(vertex.skin[keys[j]])/maxf(total,0.00001) if j<keys.size() else 0.0)

static func _surface(mesh: ArrayMesh, buffer: Dictionary, material: Material) -> void:
    if buffer.vertices.is_empty():return
    var arrays: Array=[]
    arrays.resize(Mesh.ARRAY_MAX)
    arrays[Mesh.ARRAY_VERTEX]=PackedVector3Array(buffer.vertices)
    arrays[Mesh.ARRAY_NORMAL]=PackedVector3Array(buffer.normals)
    arrays[Mesh.ARRAY_BONES]=PackedInt32Array(buffer.bones)
    arrays[Mesh.ARRAY_WEIGHTS]=PackedFloat32Array(buffer.weights)
    mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays)
    mesh.surface_set_material(mesh.get_surface_count()-1,material)
