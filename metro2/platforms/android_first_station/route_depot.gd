extends "res://modules/depots/depot_malinovka/depot_malinovka.gd"
## Preserve the authored depot's parked consists on neighbouring tracks.
## The playable V106 remains the separately instantiated route train.
func _parked_train(data: Dictionary) -> void:
    super._parked_train(data)

func _solid(size: Vector3,p: Vector3,material: String) -> void:
    if is_equal_approx(size.z,32.0) and is_equal_approx(p.z,-16.0) and material in ["concrete","pit"]:
        # Passage and connector meet at z=-32; omit coincident box end caps,
        # retaining the full authored longitudinal surfaces and collision.
        _open_throat_solid(size,p,material)
        return
    if is_equal_approx(size.z,0.30) and is_equal_approx(p.z,-0.15) and material in ["concrete","beam"]:
        super._solid(size,p,"portal_backing")
        _facade_panels(size,p)
        return
    if material!="column":
        super._solid(size,p,material)
        return
    # The authored chamfered shell owns the visible finish. Retain the original
    # solid collision core without drawing a second intersecting column skin.
    var body := StaticBody3D.new()
    body.position = p
    var shape := BoxShape3D.new()
    shape.size = size
    var hit := CollisionShape3D.new()
    hit.shape = shape
    body.add_child(hit)
    add_child(body)

func _box(size: Vector3,p: Vector3,material: String) -> void:
    # Recessed joint geometry must stay clear of the main wall's x=22 face.
    if material=="pit" and size.x<0.02 and p.x>21.98 and p.x<22.0:
        p.x = 21.98
    super._box(size,p,material)

func _materials() -> void:
    super._materials()
    _mat("portal_backing",Color("#252a2d"),0.0,0.91)
    _mat("portal_border",Color("#20262a"),0.0,0.86)
    var panel_shader := preload("res://platforms/android_first_station/depot_portal_concrete.gdshader")
    for i in range(5):
        var finish := ShaderMaterial.new()
        finish.shader = panel_shader
        var shade: float = 0.26+float(i)*0.012
        finish.set_shader_parameter("base_color",Color(shade,shade+0.012,shade+0.018,1))
        finish.set_shader_parameter("finish",0)
        finish.set_shader_parameter("base_roughness",0.86)
        mats["portal_panel%d" % i] = finish

func _open_throat_solid(dimensions: Vector3,origin: Vector3,material: String) -> void:
    var box := BoxMesh.new()
    # The facade occupies z=-0.30..0. Its inner jamb/soffit faces must
    # not overlap the same longitudinal throat faces in that interval.
    var overlap: float = 0.30 if material=="concrete" else 0.0
    box.size = dimensions-Vector3(0,0,overlap)
    var arrays: Array = box.surface_get_arrays(0)
    var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
    var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
    var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
    var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
    var tool := SurfaceTool.new()
    tool.begin(Mesh.PRIMITIVE_TRIANGLES)
    for triangle in range(0,indices.size(),3):
        if absf(normals[indices[triangle]].z)>0.9: continue
        for corner in range(3):
            var index: int = indices[triangle+corner]
            tool.set_normal(normals[index])
            tool.set_uv(uvs[index])
            tool.add_vertex(vertices[index])
    tool.generate_tangents()
    var face := MeshInstance3D.new()
    face.name = "OpenEndedNativeDepotThroat"
    face.mesh = tool.commit()
    face.material_override = mats[material]
    face.position = origin-Vector3(0,0,overlap*0.5)
    add_child(face)
    var body := StaticBody3D.new()
    body.position = origin
    var shape := BoxShape3D.new()
    shape.size = dimensions
    var hit := CollisionShape3D.new()
    hit.shape = shape
    body.add_child(hit)
    add_child(body)

func _facade_panels(dimensions: Vector3,origin: Vector3) -> void:
    # Separate physical panels, real recessed joints, no coplanar overlays.
    var columns: int = maxi(1,ceili(dimensions.x/2.5))
    var rows: int = maxi(1,ceili(dimensions.y/1.2))
    var width: float = dimensions.x/columns
    var height: float = dimensions.y/rows
    for column in range(columns):
        for row in range(rows):
            var centre := Vector3(origin.x-dimensions.x*0.5+(column+0.5)*width,
                origin.y-dimensions.y*0.5+(row+0.5)*height,
                origin.z+dimensions.z*0.5+0.05)
            _box(Vector3(width-0.018,height-0.018,0.028),centre,
                "portal_panel%d" % posmod(column*3+row*7,5))

func _entrance() -> void:
    super._entrance()
    var x: float = float(layout.tracks[0])
    var width: float = float(layout.tunnel.clear_width)
    var top: float = float(layout.tunnel.clear_height)
    var bottom := -0.24
    # Raised frame sits entirely outside the unchanged clear opening.
    for side in [-1.0,1.0]:
        _box(Vector3(0.14,top-bottom,0.16),
            Vector3(x+side*(width*0.5+0.07),(top+bottom)*0.5,0.12),"portal_border")
    _box(Vector3(width+0.28,0.14,0.16),Vector3(x,top+0.07,0.12),"portal_border")

func _surface(id: String,colour: Color,finish: int,roughness: float) -> void:
    super._surface(id,colour,finish,roughness)
    if id not in ["wall","column"]: return
    # The far wall/columns still used 95..220 cycles/metre procedural detail
    # without derivative filtering. Reuse the already filtered Android concrete
    # shader while retaining the authored colour, finish and roughness.
    var material := mats[id] as ShaderMaterial
    material.shader = preload("res://platforms/android_first_station/depot_portal_concrete.gdshader")
    material.set_shader_parameter("base_color",colour)
    material.set_shader_parameter("finish",finish)
    material.set_shader_parameter("base_roughness",roughness)

func _flush() -> void:
    # Preserve the existing local-light cells. Share primitive resources by
    # shape and paint, and use an ordinary mesh for fully opaque singletons.
    var meshes: Dictionary = {}
    for key in batches:
        var data: Dictionary = batches[key]
        var signature := str([data.kind,data.material])
        if not meshes.has(signature):
            var mesh: PrimitiveMesh
            match str(data.kind):
                "cylinder":
                    var cylinder := CylinderMesh.new()
                    cylinder.top_radius=0.5
                    cylinder.bottom_radius=0.5
                    cylinder.height=1.0
                    cylinder.radial_segments=12
                    mesh=cylinder
                "sphere":
                    var ball := SphereMesh.new()
                    ball.radius=0.5
                    ball.height=1.0
                    ball.radial_segments=12
                    ball.rings=6
                    mesh=ball
                _:
                    var box := BoxMesh.new()
                    box.size=Vector3.ONE
                    mesh=box
            mesh.material=mats[data.material]
            meshes[signature]=mesh
        var prototype: PrimitiveMesh=meshes[signature]
        var node: GeometryInstance3D
        var material := prototype.material as BaseMaterial3D
        if data.poses.size()==1 and material!=null and material.transparency==BaseMaterial3D.TRANSPARENCY_DISABLED:
            var single := MeshInstance3D.new()
            single.mesh=prototype
            single.transform=data.poses[0]
            node=single
        else:
            var bank := MultiMesh.new()
            bank.transform_format=MultiMesh.TRANSFORM_3D
            bank.mesh=prototype
            bank.instance_count=data.poses.size()
            for i in bank.instance_count: bank.set_instance_transform(i,data.poses[i])
            var multi := MultiMeshInstance3D.new()
            multi.multimesh=bank
            node=multi
        node.name="Depot_"+key.replace(":","_")
        if data.material in ["white_light","warm_light","red_light"]:
            node.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
        add_child(node)
    batches.clear()
