extends Node3D
## Module-local view-dependent fluorescent highlights for polished platform granite.
## Uses the real fixture endpoints; no additional viewport or renderer-wide feature.
const CAPACITY := 12
var materials: Array[ShaderMaterial]=[]
var emitters: Array[Dictionary]=[]
var _elapsed := 1.0

func _process(delta: float) -> void:
    _elapsed+=delta
    if _elapsed<0.20:return
    _elapsed=0.0
    var viewer := get_viewport().get_camera_3d()
    if viewer==null:return
    var module := get_parent() as Node3D
    var inverse := module.global_transform.affine_inverse()
    var eye := inverse*viewer.global_position
    var ranked: Array[Dictionary]=[]
    for emitter in emitters:
        var a: Vector3=emitter.a
        var b: Vector3=emitter.b
        var segment := b-a
        var t := clampf((eye-a).dot(segment)/maxf(segment.length_squared(),0.001),0.0,1.0)
        ranked.append({"distance":eye.distance_squared_to(a+segment*t),"emitter":emitter})
    ranked.sort_custom(func(a: Dictionary,b: Dictionary) -> bool:return float(a.distance)<float(b.distance))
    var starts := PackedVector4Array()
    var ends := PackedVector4Array()
    starts.resize(CAPACITY);ends.resize(CAPACITY)
    var count := mini(CAPACITY,ranked.size())
    for index in range(count):
        var emitter: Dictionary=ranked[index].emitter
        var a: Vector3=emitter.a
        var b: Vector3=emitter.b
        starts[index]=Vector4(a.x,a.y,a.z,float(emitter.width))
        ends[index]=Vector4(b.x,b.y,b.z,float(emitter.pitch))
    for material in materials:
        material.set_shader_parameter("module_inverse",inverse)
        material.set_shader_parameter("lamp_a",starts)
        material.set_shader_parameter("lamp_b",ends)
        material.set_shader_parameter("lamp_count",count)
