extends RefCounted
## Exterior print on the existing lead cab door; follows its authored hinge.
const SHIELD = preload("res://modules/trains/v106/art/minsktrans-shield.png")
const WIDTH_M := 0.26
const CENTER_IN_CAB := Vector3(-1.349,1.30,-8.76)

static func apply(train: Node3D) -> void:
    var lead = train.get_node_or_null("OriginalV106Car01") as Node3D
    if lead==null:return
    var door = lead.find_child("DriverEntranceDoor",true,false) as Node3D
    if door==null or door.has_node("MinsktransDoorShield"):return
    var print_material = StandardMaterial3D.new()
    print_material.resource_name="MinsktransShieldTransparentPrint"
    print_material.albedo_texture=SHIELD
    print_material.albedo_color=Color.WHITE
    print_material.transparency=BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
    print_material.alpha_scissor_threshold=0.025
    print_material.roughness=0.58
    print_material.texture_repeat=false
    print_material.texture_filter=BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
    # Print faces outward only; no mirrored copy visible inside the cab.
    print_material.cull_mode=BaseMaterial3D.CULL_BACK
    var quad = QuadMesh.new()
    quad.size=Vector2(WIDTH_M,WIDTH_M*float(SHIELD.get_height())/float(SHIELD.get_width()))
    var badge = MeshInstance3D.new()
    badge.name="MinsktransDoorShield"
    badge.mesh=quad
    badge.material_override=print_material
    badge.layers=1
    badge.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
    door.add_child(badge)
    # Both the position and plane are expressed relative to the real moving
    # door, rather than a fixed train-root overlay.
    var cab_pose = Transform3D(Basis(Vector3.UP,-PI*0.5),CENTER_IN_CAB)
    badge.transform=door.global_transform.affine_inverse()*lead.global_transform*cab_pose
    badge.set_meta("portable_source_texture","res://modules/trains/v106/art/minsktrans-shield.png")
    badge.set_meta("print_width_metres",WIDTH_M)
    badge.set_meta("source_reference","Owner supplied 12031.jpg; external white background removed")
