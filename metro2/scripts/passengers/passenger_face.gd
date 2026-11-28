extends Node
## Small native mesh expressions. Original imported meshes and textures stay intact.
## Parameters are in skeleton metres; the resulting ArrayMesh/blend shapes are portable.
static var _cache: Dictionary = {}
var _meshes: Array[MeshInstance3D] = []
var _indices: Array[Vector3i] = []
var _age := 0.0
var _phase := 0.0
var _interval := 4.5
var _talking := false
var _smiling := false
var _weights := Vector3.ZERO
var _elapsed := 0.0

func setup(model: Node3D, skeleton: Skeleton3D, number: int) -> void:
    process_priority=40
    if skeleton==null:
        set_process(false)
        return
    if _cache.size()>64:
        for key in _cache.keys():
            if (_cache[key] as WeakRef).get_ref()==null:_cache.erase(key)
    _phase=float(number)*1.731
    _age=fmod(float(number)*0.613,4.0)
    _interval=3.6+float(posmod(number,7))*0.37
    var head := -1
    var top := -1
    for i in range(skeleton.get_bone_count()):
        var key := str(skeleton.get_bone_name(i)).get_slice(":",str(skeleton.get_bone_name(i)).get_slice_count(":")-1).to_lower()
        if key=="head":head=i
        elif key=="headtop_end":top=i
    if head<0:return
    var origin := skeleton.get_bone_global_rest(head).origin
    var height := 0.155
    if top>=0:height=clampf(origin.distance_to(skeleton.get_bone_global_rest(top).origin),0.10,0.25)
    for item in model.find_children("*","MeshInstance3D",true,false):
        var node := item as MeshInstance3D
        if node.name=="ThinFabricSafetyVest":continue
        var original := node.mesh as ArrayMesh
        if original==null or original.get_blend_shape_count()>0:continue
        var key := original.get_instance_id()
        var mesh: ArrayMesh
        if _cache.has(key):mesh=(_cache[key] as WeakRef).get_ref() as ArrayMesh
        if mesh==null:
            var frame: Transform3D=skeleton.global_transform.affine_inverse()*node.global_transform
            mesh=_expressions(original,frame,origin,height)
            if mesh==null:continue
            _cache[key]=weakref(mesh)
        node.mesh=mesh
        _meshes.append(node)
        _indices.append(Vector3i(0,1,2))
    if _meshes.is_empty():set_process(false)

func _expressions(source: ArrayMesh, frame: Transform3D, head: Vector3, height: float) -> ArrayMesh:
    var result := ArrayMesh.new()
    result.resource_name=source.resource_name+"_MetroExpressions"
    result.blend_shape_mode=Mesh.BLEND_SHAPE_MODE_NORMALIZED
    for label in ["MetroSpeech","MetroSmile","MetroBlink"]:result.add_blend_shape(label)
    var inverse := frame.basis.inverse()
    for surface in range(source.get_surface_count()):
        var arrays := source.surface_get_arrays(surface)
        var base: PackedVector3Array=arrays[Mesh.ARRAY_VERTEX]
        var speech := base.duplicate()
        var smile := base.duplicate()
        var blink := base.duplicate()
        for i in range(base.size()):
            var p: Vector3=(frame*base[i]-head)/height
            # Local facial area only; the back of the skull and body are untouched.
            var front := smoothstep(0.10,0.30,p.z)
            if front<=0.0 or absf(p.x)>0.55 or p.y< -0.22 or p.y>0.90:continue
            var mouth := exp(-pow(p.x/0.25,2.0)-pow((p.y-0.10)/0.115,2.0))*front
            var lip := clampf((p.y-0.10)/0.075,-1.0,1.0)
            speech[i]+=inverse*Vector3(0.0,lip*0.023*height*mouth,0.010*height*mouth)
            var corner := exp(-pow((absf(p.x)-0.18)/0.115,2.0)-pow((p.y-0.10)/0.13,2.0))*front
            smile[i]+=inverse*Vector3(signf(p.x)*0.007*height*corner,0.015*height*corner,0.0)
            var eye := exp(-pow((absf(p.x)-0.22)/0.115,2.0)-pow((p.y-0.55)/0.10,2.0))*front
            blink[i]+=inverse*Vector3(0.0,(0.55-p.y)*height*eye*0.87,0.0)
        var shapes: Array[Array]=[]
        for vertices in [speech,smile,blink]:
            var shape: Array=[]
            shape.resize(Mesh.ARRAY_MAX)
            shape[Mesh.ARRAY_VERTEX]=vertices
            shape[Mesh.ARRAY_NORMAL]=arrays[Mesh.ARRAY_NORMAL]
            shape[Mesh.ARRAY_TANGENT]=arrays[Mesh.ARRAY_TANGENT]
            shapes.append(shape)
        var flags: int=source.surface_get_format(surface)&Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS
        result.add_surface_from_arrays(source.surface_get_primitive_type(surface),arrays,shapes,{},flags)
        result.surface_set_material(surface,source.surface_get_material(surface))
    return result

func set_expression(talking: bool, smiling: bool) -> void:
    _talking=talking
    _smiling=smiling

func _process(delta: float) -> void:
    _elapsed+=delta
    if _elapsed<0.065:return
    var dt := minf(_elapsed,0.15)
    _elapsed=0.0
    _age+=dt
    var blink_phase := fmod(_age,_interval)
    var eyelid := sin(PI*blink_phase/0.19) if blink_phase<0.19 else 0.0
    # Alternating pauses between quiet conversational mouth movements.
    var voice := maxf(0.0,sin(_age*11.0+_phase))*0.8 if _talking and sin(_age*1.1+_phase)>-0.25 else 0.0
    var target := Vector3(voice,0.7 if _smiling else 0.0,eyelid)
    _weights=_weights.lerp(target,1.0-exp(-dt*15.0))
    for i in range(_meshes.size()):
        if not is_instance_valid(_meshes[i]):continue
        _meshes[i].set_blend_shape_value(_indices[i].x,_weights.x)
        _meshes[i].set_blend_shape_value(_indices[i].y,_weights.y)
        _meshes[i].set_blend_shape_value(_indices[i].z,_weights.z)
