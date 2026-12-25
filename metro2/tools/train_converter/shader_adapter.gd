extends RefCounted
## Explicit semantic adapter for the EXISTING V49 car-coordinate wear shader.
## Unknown/changed shader code is retained. No edits to the source shader.
const WEAR_CODE_SHA256 := "415eb5de4456a6359011cafc9902be4750f07a6a70ff9456f239f4982565b9d9"
var prepared: Dictionary = {}

func rebase(material: ShaderMaterial, pose: Transform3D) -> ShaderMaterial:
    if material.shader == null or material.shader.code.sha256_text() != WEAR_CODE_SHA256:
        return null
    if material.next_pass != null or pose.basis.determinant() <= 0.0 or not pose.basis.is_conformal():
        return null
    var mesh_to_car: Variant = material.get_shader_parameter("mesh_to_car")
    if not mesh_to_car is Transform3D or not mesh_to_car.is_equal_approx(pose):
        return null
    # The vertex shader uses car-space position and a normalized car-space
    # normal. With a positive conformal transform, baking that exact frame and
    # changing only mesh_to_car to identity preserves both quantities.
    var id := material.get_instance_id()
    if not prepared.has(id):
        var copy := material.duplicate() as ShaderMaterial
        copy.set_shader_parameter("mesh_to_car", Transform3D.IDENTITY)
        prepared[id] = copy
    return prepared[id]
