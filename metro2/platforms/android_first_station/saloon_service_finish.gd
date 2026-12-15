extends RefCounted
## Existing V49 wear material on the final ceiling finish, applied once.
## Original mesh, texture, colour, geometry, lights and advertisements are retained.
const Wear = preload("res://assets/saloon_v49/interior_wear.gdshader")
const Finish = preload("res://modules/trains/v106/saloon_finish.gd")
const Mounts = "res://assets/saloon_v49/mounts.json"

static func apply(train: Node3D) -> void:
    var catalog: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(Mounts))
    var helper = Finish.new()
    var index := 0
    for car in train.get_children():
        if not catalog.has(str(car.name)): continue
        index += 1
        if car.has_meta("android_ceiling_variation"): continue
        var data: Dictionary = catalog[str(car.name)]
        for node in car.find_children("*","MeshInstance3D",true,false):
            if node.mesh==null: continue
            var bounds: AABB = car.global_transform.affine_inverse()*node.global_transform*node.get_aabb()
            if bounds.position.y<3.10 or bounds.end.y>3.40: continue
            for surface in range(node.mesh.get_surface_count()):
                var paint = node.get_active_material(surface) as StandardMaterial3D
                if paint==null or paint.albedo_texture!=null: continue
                if paint.resource_name!="MatchedSaloonCeiling" and not helper._same_color(paint.albedo_color,[0.783538,0.730461,0.584078]): continue
                var material := ShaderMaterial.new()
                material.shader = Wear
                material.set_shader_parameter("base_color",paint.albedo_color)
                material.set_shader_parameter("original_roughness",paint.roughness)
                material.set_shader_parameter("original_metallic",paint.metallic)
                material.set_shader_parameter("surface_kind",4)
                material.set_shader_parameter("mesh_to_car",car.global_transform.affine_inverse()*node.global_transform)
                material.set_shader_parameter("passenger_z",Vector2(float(data.passenger_z[0]),float(data.passenger_z[1])))
                material.set_shader_parameter("doorway_z",Vector4(float(data.door_z[0]),float(data.door_z[1]),float(data.door_z[2]),float(data.door_z[3])))
                material.set_shader_parameter("car_seed",float(index))
                node.set_surface_override_material(surface,material)
        car.set_meta("android_ceiling_variation",true)
