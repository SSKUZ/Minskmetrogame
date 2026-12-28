extends Node3D
## Module-local view-dependent fluorescent highlights for polished platform granite.
## Uses the real fixture endpoints; no additional viewport or renderer-wide feature.
const CAPACITY := 12
var materials: Array[ShaderMaterial]=[]
var emitters: Array[Dictionary]=[]
var _elapsed := 1.0
var _eye := Vector3.INF
var _frame := Transform3D.IDENTITY
var _emitters_hash := 0
var _material_count := -1
var _end_z := INF

func _process(delta: float) -> void:
    _elapsed+=delta
    if _elapsed<0.20:return
    _elapsed=0.0
    var viewer := get_viewport().get_camera_3d()
    if viewer==null:return
    var module := get_parent() as Node3D
    var inverse := module.global_transform.affine_inverse()
    var eye := inverse*viewer.global_position
    var emitters_hash := hash(emitters)
    if (eye==_eye and inverse==_frame and emitters_hash==_emitters_hash
            and materials.size()==_material_count and north_end_z==_end_z): return
    _eye=eye
    _frame=inverse
    _emitters_hash=emitters_hash
    _material_count=materials.size()
    _end_z=north_end_z
    # Both halves reflect the same current authored light list; no legacy ceiling-frame highlights.
    var original = _lamp_uniforms(eye,false)
    var north = _lamp_uniforms(eye,true)
    for material in materials:
        var data: Dictionary=north if material.get_shader_parameter("north_reflections")==true else original
        material.set_shader_parameter("module_inverse",inverse)
        material.set_shader_parameter("lamp_a",data.starts)
        material.set_shader_parameter("lamp_b",data.ends)
        material.set_shader_parameter("lamp_pattern",data.patterns)
        material.set_shader_parameter("lamp_count",data.count)

var north_end_z := 35.7

func _lamp_uniforms(eye: Vector3,north_only: bool) -> Dictionary:
    var ranked: Array[Dictionary]=[]
    for source in emitters:
        var emitter: Dictionary=source.duplicate()
        var a: Vector3=emitter.a
        var b: Vector3=emitter.b
        if north_only:
            if minf(a.z,b.z)>=north_end_z:continue
            # Only actual portions of longitudinal fittings within the corrected half.
            if b.z>north_end_z:b=a.lerp(b,(north_end_z-a.z)/(b.z-a.z))
            if a.z>north_end_z:a=b.lerp(a,(north_end_z-b.z)/(a.z-b.z))
            emitter.a=a;emitter.b=b
        var segment := b-a
        var t := clampf((eye-a).dot(segment)/maxf(segment.length_squared(),0.001),0.0,1.0)
        ranked.append({"distance":eye.distance_squared_to(a+segment*t),"emitter":emitter})
    ranked.sort_custom(func(a: Dictionary,b: Dictionary) -> bool:return float(a.distance)<float(b.distance))
    var starts := PackedVector4Array()
    var ends := PackedVector4Array()
    var patterns := PackedVector4Array()
    starts.resize(CAPACITY);ends.resize(CAPACITY);patterns.resize(CAPACITY)
    var count := mini(CAPACITY,ranked.size())
    for index in range(count):
        var emitter: Dictionary=ranked[index].emitter
        var a: Vector3=emitter.a
        var b: Vector3=emitter.b
        var origin: Vector3=emitter.get("origin",a)
        starts[index]=Vector4(a.x,a.y,a.z,float(emitter.width))
        ends[index]=Vector4(b.x,b.y,b.z,float(emitter.pitch))
        patterns[index]=Vector4(a.distance_to(origin),float(emitter.get("half_gap",0.095)),0,0)
    return {"starts":starts,"ends":ends,"patterns":patterns,"count":count}

