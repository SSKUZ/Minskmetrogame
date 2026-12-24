extends "res://modules/stations/mihalovo/station_builder.gd"
## Міхалова: owner archive 22 November. Native meshes; Station Base rail datum retained.
const ART := "res://modules/stations/mihalovo/art/"
const SOFFIT := 5.65
const CENTRAL_ROOF := 6.4325
const UPPER := FY+5.472
const UPPER_ROOF := 9.65
var north_finish: Dictionary
var north_cream: StandardMaterial3D
var north_ceiling: StandardMaterial3D
var north_joint: StandardMaterial3D
var north_marble: ShaderMaterial
var north_stair: StandardMaterial3D
var north_glass: StandardMaterial3D
var north_floor: ShaderMaterial
var north_dark: ShaderMaterial
var layout: Dictionary
var navigation: Dictionary
var floor_light: ShaderMaterial
var floor_dark: ShaderMaterial
var wall_dark: StandardMaterial3D
var wall_marble: StandardMaterial3D
var stair_stone: StandardMaterial3D
var seat_wood: StandardMaterial3D
var cream: StandardMaterial3D
var navy: StandardMaterial3D
var burgundy: StandardMaterial3D
var glass: StandardMaterial3D
var yellow: StandardMaterial3D
var joint: StandardMaterial3D
var lamp_case: StandardMaterial3D
var relief_meshes: Dictionary={}
var _floor_emitters: Array[Dictionary]=[]
var track_panel: StandardMaterial3D
var track_foundation: StandardMaterial3D
var track_header: StandardMaterial3D
var roof_black: StandardMaterial3D
var lift_beige: StandardMaterial3D
var _roof_collision_faces := PackedVector3Array()
var platform_column_finish: ShaderMaterial
var platform_base_finish: ShaderMaterial
var platform_wall_finish: ShaderMaterial
var platform_wall_stone: ShaderMaterial
var platform_door_finish: ShaderMaterial
var platform_end_door_finish: ShaderMaterial

func _ready() -> void:
    super._ready()
    begin_station()
    layout=JSON.parse_string(FileAccess.get_file_as_string(ART+"station_layout.json"))
    navigation=JSON.parse_string(FileAccess.get_file_as_string(ART+"wayfinding_source.json"))
    for child in get_children():
        if child is OmniLight3D:child.queue_free()
    floor_light=_polished_granite("granite_light.png",0.13)
    floor_dark=_polished_granite("granite_dark.png",0.15)
    wall_dark=_photo("wall_granite_clean.png",Vector2(0.8,0.8),0.24)
    wall_marble=_photo("wall_marble_clean.png",Vector2(0.9,0.9),0.25)
    stair_stone=_photo("stair_granite_clean.png",Vector2(0.6,0.6),0.28)
    seat_wood=_photo("seat_wood.jpg",Vector2(0.52,0.85),0.36)
    cream=_material(Color("#e2ddc5"),0.12,0.24)
    track_panel=_material(Color("#e8d8ba"),0.0,0.26)
    track_panel.metallic_specular=0.75
    track_foundation=_material(Color("#59564d"),0.0,0.72)
    track_header=_material(Color("#23242a"),0.0,0.42)
    navy=_material(Color("#1e2537"),0.12,0.64)
    burgundy=_material(Color(str(layout.photo_details.lift_color)),0.22,0.23)
    roof_black=_material(Color(str(layout.photo_details.black_ceiling_color)),0.0,0.82)
    yellow=_material(Color("#dfba39"),0.0,0.65)
    joint=_material(Color("#87877e"),0.15,0.65)
    lamp_case=_material(Color("#deddd1"),0.18,0.40)
    glass=_material(Color(0.17,0.23,0.25,0.48),0.14,0.09)
    glass.transparency=BaseMaterial3D.TRANSPARENCY_ALPHA
    glass.cull_mode=BaseMaterial3D.CULL_DISABLED
    glass.metallic_specular=0.85
    _north_materials()
    lift_beige=north_cream.duplicate()
    lift_beige.emission_enabled=false
    _platform_finishes()
    _platform();_track_walls();_roof()
    # Explicit supports, rather than columns continuing through the terminal side passages.
    for data in layout.columns:
        if str(data.kind)=="round":
            _column(float(data.offset_x_m),float(data.z_m))
        else:
            _oval_column(data)
    for z in layout.benches_z_m:_bench(float(z))
    for stair in layout.stairs:_stair_node(stair)
    _lift();_service_core();_mezzanine();_lift_bay_service_walls();_railway();_equipment();_driver_mirrors();_anchors()
    _tz_integrity();_tz_clocks_and_stops()
    _finish_roof_collision()
    flush()
    _start_floor_reflections()

# Owner north reference finish is now reused on both halves; signs retain their physical directions.
# Coordinates are proportional estimates in the retained Station Base frame.
func _north_materials() -> void:
    north_finish=layout.owner_video_north
    north_cream=_material(Color(str(north_finish.column_color)),0.04,0.19)
    # Same enamel colour and low fill emission as the published Malinovka columns.
    north_cream.emission_enabled=true
    north_cream.emission=Color(str(north_finish.column_color))
    north_cream.emission_energy_multiplier=0.13
    north_ceiling=_material(Color(str(north_finish.ceiling_color)),0.04,0.48)
    north_joint=_material(Color("#888478"),0.10,0.55)
    north_marble=_polished_granite("wall_marble_clean.png",0.31)
    north_marble.set_shader_parameter("stone_tint",Color(0.89,0.92,0.99))
    north_marble.set_shader_parameter("slab_variation",0.035)
    north_marble.set_shader_parameter("cloud_strength",0.10)
    north_marble.set_shader_parameter("north_reflections",true)
    north_stair=_photo("stair_granite_clean.png",Vector2(0.65,0.65),0.24)
    north_stair.albedo_color=Color(1.09,1.07,1.02)
    north_glass=_material(Color(0.14,0.18,0.17,0.68),0.12,0.08)
    north_glass.transparency=BaseMaterial3D.TRANSPARENCY_ALPHA
    north_glass.cull_mode=BaseMaterial3D.CULL_DISABLED
    north_glass.metallic_specular=0.85
    north_floor=_polished_granite("granite_light.png",0.19)
    north_dark=_polished_granite("granite_dark.png",0.13)
    north_floor.set_shader_parameter("stone_tint",Color(0.97,1.00,1.08))
    north_floor.set_shader_parameter("slab_variation",0.038)
    north_floor.set_shader_parameter("cloud_strength",0.055)
    north_dark.set_shader_parameter("stone_tint",Color(1.04,1.04,1.02))
    north_dark.set_shader_parameter("slab_variation",0.018)
    north_dark.set_shader_parameter("cloud_strength",0.03)
    for material in [north_floor,north_dark]:
        material.set_shader_parameter("north_reflections",true)
        material.set_shader_parameter("specular_level",0.52)
        material.set_shader_parameter("reflection_strength",0.85)

# Separate material instances protect the shared ceiling/stair/track finishes.
func _platform_finishes() -> void:
    platform_column_finish=_cladding_finish(north_cream,0.38,0.0,0.00030)
    platform_wall_finish=_cladding_finish(north_cream,0.44,0.0,0.00045)
    platform_wall_finish.set_shader_parameter("mineral_cladding",true)
    platform_wall_finish.set_shader_parameter("stone_map",load(ART+"wall_marble.jpg"))
    platform_wall_stone=north_marble.duplicate() as ShaderMaterial
    platform_wall_stone.set_shader_parameter("stone_roughness",0.40)
    platform_wall_stone.set_shader_parameter("grain_map",load(ART+"wall_marble.jpg"))
    platform_wall_stone.set_shader_parameter("mineral_contrast",0.18)
    platform_wall_stone.set_shader_parameter("micro_strength",0.00065)
    platform_wall_stone.set_shader_parameter("joint_width_m",0.001)
    platform_base_finish=_cladding_finish(metal,0.34,0.86,0.00016)
    platform_door_finish=_cladding_finish(lift_beige,0.42,0.04,0.00024)
    platform_end_door_finish=platform_door_finish.duplicate() as ShaderMaterial
    platform_end_door_finish.set_shader_parameter("base_colour",Color(0.89,0.92,0.99))

func _cladding_finish(original: StandardMaterial3D,roughness: float,metallic_value: float,relief: float) -> ShaderMaterial:
    var material := ShaderMaterial.new()
    material.shader=preload("res://modules/stations/mihalovo/art/cladding_finish.gdshader")
    material.set_shader_parameter("base_colour",original.albedo_color)
    material.set_shader_parameter("roughness_level",roughness)
    material.set_shader_parameter("metalness",metallic_value)
    material.set_shader_parameter("relief_metres",relief)
    # The existing station lights shade these finishes. Constant fill emission
    # previously flattened the relief and made the cream surfaces read as paint.
    return material

func _is_north(_z: float) -> bool:
    # Historical finish helper: the owner-approved finish now applies to both halves.
    return true

func _finish_box(size: Vector3,p: Vector3,_original: Material,replacement: Material) -> void:
    box(size,p,replacement)

func _polished_granite(file: String,roughness: float) -> ShaderMaterial:
    var material := ShaderMaterial.new()
    material.shader=preload("res://modules/stations/mihalovo/art/polished_floor.gdshader")
    material.set_shader_parameter("grain_map",load(ART+file))
    material.set_shader_parameter("stone_roughness",roughness)
    material.set_shader_parameter("floor_y",FY)
    material.set_shader_parameter("module_inverse",global_transform.affine_inverse())
    material.set_shader_parameter("north_reflections",true)
    return material

func _start_floor_reflections() -> void:
    # flush() duplicates surface materials; update those copies as well as MultiMesh materials.
    var materials: Array[ShaderMaterial]=[]
    for child in get_children():
        var mesh: Mesh=null
        if child is MeshInstance3D:mesh=child.mesh
        elif child is MultiMeshInstance3D and child.multimesh!=null:mesh=child.multimesh.mesh
        if mesh==null:continue
        for index in range(mesh.get_surface_count()):
            var material := mesh.surface_get_material(index) as ShaderMaterial
            if material==null or material.shader!=floor_light.shader:continue
            if not materials.has(material):materials.append(material)
    var reflection := Node3D.new()
    reflection.set_script(preload("res://modules/stations/mihalovo/floor_reflections.gd"))
    reflection.name="PolishedGraniteLightReflections"
    reflection.set("materials",materials)
    reflection.set("emitters",_floor_emitters)
    reflection.set("north_end_z",ZB+1.0)
    add_child(reflection)

func _photo(file: String,metres: Vector2,roughness: float) -> StandardMaterial3D:
    var m = StandardMaterial3D.new()
    m.albedo_texture=load(ART+file);m.roughness=roughness
    m.uv1_triplanar=true;m.uv1_world_triplanar=true;m.uv1_triplanar_sharpness=8.0
    m.uv1_scale=Vector3(1.0/metres.x,1.0/metres.y,1.0/metres.x)
    m.texture_filter=BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
    return m

func _solid(size: Vector3,p: Vector3,mat: Material) -> void:
    box(size,p,mat)
    var body = StaticBody3D.new();body.name="ArchitectureCollision";body.position=p
    var shape = BoxShape3D.new();shape.size=size
    var collision = CollisionShape3D.new();collision.shape=shape;body.add_child(collision);add_child(body)

func _platform() -> void:
    # Only platform tiles use the revised polish; upper landings keep their finish.
    var original_floors: Array[ShaderMaterial]=[floor_light,floor_dark,north_floor,north_dark]
    floor_light=_platform_floor(floor_light)
    floor_dark=_platform_floor(floor_dark)
    north_floor=_platform_floor(north_floor)
    north_dark=_platform_floor(north_dark)
    _finish_box(Vector3(10,0.2,105),Vector3(CX,FY-0.1,MID),floor_light,north_floor)
    _collision_box(Vector3(10,0.2,105),Vector3(CX,FY-0.1,MID))
    for row in range(175):
        for col in range(16):
            _finish_box(Vector3(0.5993,0.009,0.5993),Vector3(CX-4.8+(float(col)+0.5)*0.6,FY+0.008,ZA+(float(row)+0.5)*0.6),floor_light,north_floor)
    _north_floor_pattern()
    for data in [layout.lift]:
        var w = float(data.width_m)+0.75
        var length = float(data.length_m)+0.75
        box(Vector3(w,0.012,length),Vector3(CX,FY+0.022,float(data.centre_z_m)),floor_dark)
        box(Vector3(w-0.22,0.014,length-0.22),Vector3(CX,FY+0.024,float(data.centre_z_m)),floor_light)
    for side in [-1.0,1.0]:
        _finish_box(Vector3(0.26,0.015,105),Vector3(CX+side*4.84,FY+0.016,MID),floor_light,north_floor)
        box(Vector3(0.12,0.012,105),Vector3(CX+side*4.59,FY+0.024,MID),yellow)
        _finish_box(Vector3(0.18,0.012,105),Vector3(CX+side*4.40,FY+0.023,MID),floor_dark,north_dark)
        # Longitudinal guidance grooves alongside the yellow warning line (170437).
        for dx in [-0.065,-0.025,0.025,0.065]:
            box(Vector3(0.006,0.004,105),Vector3(CX+side*4.40+float(dx),FY+0.031,MID),black)
        for i in range(875):
            for dx in [-0.035,0.0,0.035]:
                cylinder(0.007,0.003,Vector3(CX+side*4.59+float(dx),FY+0.032,ZA+float(i)*0.12),yellow)
    for z in [float(layout.lift.centre_z_m)]:
        for side in [-1.0,1.0]:box(Vector3(0.18,0.012,3.5),Vector3(CX+side*1.8,FY+0.032,float(z)),floor_dark)
    floor_light=original_floors[0]
    floor_dark=original_floors[1]
    north_floor=original_floors[2]
    north_dark=original_floors[3]

func _platform_floor(original: ShaderMaterial) -> ShaderMaterial:
    var material := original.duplicate() as ShaderMaterial
    material.set_shader_parameter("stone_roughness",0.34)
    material.set_shader_parameter("specular_level",0.38)
    material.set_shader_parameter("reflection_strength",0.07)
    material.set_shader_parameter("micro_strength",0.00075)
    material.set_shader_parameter("mineral_contrast",0.24)
    material.set_shader_parameter("joint_width_m",0.001)
    return material

func _north_floor_pattern() -> void:
    var y = FY+0.023
    var axis = float(layout.central_bay_revision.centre_z_m)
    for direction in [1.0,-1.0]:
        var front = float(north_finish.plant_front_z_m) if direction>0.0 else float(layout.service_rooms[1].z_min_m)
        var field_length = float(north_finish.square_field_end_z_m)-float(north_finish.plant_front_z_m)
        var field_end = front+direction*field_length
        box(Vector3(6.90,0.012,absf(field_end-front)),Vector3(CX,y,(front+field_end)*0.5),north_dark)
        for x in [-2.10,-0.72,0.72,2.10]:
            box(Vector3(0.56,0.014,0.56),Vector3(CX+float(x),y+0.004,front+direction*1.12),north_floor)
        for i in range(5):
            box(Vector3(0.065,0.016,0.22),Vector3(CX,y+0.006,front+direction*(0.18+float(i)*0.47)),north_floor)
        for field in north_finish.floor_triangles:
            var dark: Array[Vector3]=[];var light: Array[Vector3]=[]
            for q in field.dark_xz_m:
                dark.append(Vector3(CX+float(q[0]),y,float(q[1]) if direction>0.0 else 2.0*axis-float(q[1])))
            for q in field.light_xz_m:
                light.append(Vector3(CX+float(q[0]),y+0.003,float(q[1]) if direction>0.0 else 2.0*axis-float(q[1])))
            triangle(dark[0],dark[1],dark[2],north_dark,Vector3.UP)
            triangle(light[0],light[1],light[2],north_floor,Vector3.UP)

func _track_walls() -> void:
    for side in [-1.0,1.0]:
        var x = CX+side*8.56
        # Lower service foundation is separate from the 0.60 m decorative granite belt.
        _solid(Vector3(0.24,0.90,105),Vector3(x,0.45,MID),track_foundation)
        _solid(Vector3(0.24,0.60,105),Vector3(x,1.20,MID),wall_dark)
        # Warm cream panels curve gently towards the inward rolled ceiling return.
        for i in range(126):
            var z = ZA+(float(i)+0.5)*105.0/126.0
            for j in range(8):
                var y0 = 1.50+float(j)*0.28875;var y1 = y0+0.28875
                var x0 = x-side*0.075*pow(float(j)/8.0,2.0)
                var x1 = x-side*0.075*pow(float(j+1)/8.0,2.0)
                for span in [[z-0.416,z+0.416,north_cream]]:
                    if float(span[1])<=float(span[0]):continue
                    quad(Vector3(x0,y0,float(span[0])),Vector3(x1,y1,float(span[0])),Vector3(x1,y1,float(span[1])),Vector3(x0,y0,float(span[1])),span[2],Vector3(-side,0,0))
            box(Vector3(0.025,2.31,0.008),Vector3(x-side*0.09,2.655,z-0.417),joint)
        box(Vector3(0.26,0.12,105),Vector3(x-side*0.08,3.80,MID),track_header)
        for z in [-3.0,16.0,35.0,54.0,73.0,88.0]:
            _relief("name",Vector2(3.35,0.53),Vector3(x-side*0.15,2.78,float(z)),-side*PI/2.0)
        for z in [6.5,25.5,44.5,63.5,82.5]:
            picture(str(navigation.wall_routes.positive_x.file if side>0.0 else navigation.wall_routes.negative_x.file),Vector2(3.85,0.79),Vector3(x-side*0.17,2.86,float(z)),-side*PI/2.0,true)
        _track_vault(side)


func _roof() -> void:
    # Continuous white slatted side soffits with REAL clearance around each shaft.
    var vault: Dictionary=layout.track_vault
    var outer = float(vault.inner_x_m)+(float(vault.edge_x_m)-float(vault.inner_x_m))*cos(float(vault.pale_end_rad))
    var outer_y = float(vault.edge_y_m)+(float(vault.return_y_m)-float(vault.edge_y_m))*sin(float(vault.pale_end_rad))
    var end_slope = -(float(vault.return_y_m)-float(vault.edge_y_m))*cos(float(vault.pale_end_rad))/((float(vault.edge_x_m)-float(vault.inner_x_m))*sin(float(vault.pale_end_rad)))
    for side in [-1.0,1.0]:
        for j in range(12):
            var t0 = float(j)/12.0;var t1 = float(j+1)/12.0
            var x0 = lerpf(2.98,outer,t0);var x1 = lerpf(2.98,outer,t1)
            var y0 = lerpf(SOFFIT,outer_y,t0*t0*(3.0-2.0*t0))+(t0*t0*t0-t0*t0)*end_slope*(outer-2.98)
            var y1 = lerpf(SOFFIT,outer_y,t1*t1*(3.0-2.0*t1))+(t1*t1*t1-t1*t1)*end_slope*(outer-2.98)
            _slatted_span(CX+side*x0,y0,CX+side*x1,y1,ZA,ZB)
    var first: Dictionary=layout.stairs[0]
    var second: Dictionary=layout.stairs[1]
    # Short mouths cover only the first low treads, through the recessed pier heads.
    for interval in [[ZA,float(first.start_z_m)+1.25],[_stair_top(first),_stair_top(second)],[float(second.start_z_m)-1.25,ZB]]:
        _north_ceiling(float(interval[0]),float(interval[1]))
    for z in layout.column_z_m:
        for side in [-1.0,1.0]:
            cylinder(0.075,0.012,Vector3(CX+side*3.85,SOFFIT-0.09,float(z)+2.0),metal)
            cylinder(0.051,0.014,Vector3(CX+side*3.85,SOFFIT-0.10,float(z)+2.0),lamp_case)
    for i in range(15):
        for side in [-1.0,1.0]:
            _lamp(Vector3(CX+side*2.7,5.18,ZA+4.0+float(i)*6.85),1.10,8.3)

func _first_stair_start() -> float:
    return float(layout.stairs[0].start_z_m)-float(layout.stair_geometry.run_m)*0.5

func _north_ceiling(z0: float,z1: float) -> void:
    var radius = CENTRAL_ROOF-SOFFIT
    var half_flat = 2.98-radius
    var black_bay = z0>_first_stair_start() and z1<float(layout.stairs[1].start_z_m)
    # The common upper slab owns the single black underside; do not overlay it.
    if not black_bay:
        box(Vector3(half_flat*2.0,0.12,z1-z0),Vector3(CX,CENTRAL_ROOF+0.06,(z0+z1)*0.5),north_ceiling)
    if black_bay:
        for rectangle in layout.photo_details.lower_rectangles_z_m:
            _panel_light_rectangle(float(rectangle[0]),float(rectangle[1]),CENTRAL_ROOF-0.095)
    else:
        box(Vector3(0.36,0.07,z1-z0),Vector3(CX,CENTRAL_ROOF-0.035,(z0+z1)*0.5),north_cream)
        for offset in [-0.11,0.0,0.11]:
            box(Vector3(0.005,0.007,z1-z0),Vector3(CX+float(offset),CENTRAL_ROOF-0.074,(z0+z1)*0.5),north_joint)
    var lo = maxf(z0,float(layout.service_rooms[0].z_max_m)+0.10)
    var hi = minf(z1,float(layout.service_rooms[1].z_min_m)-0.10)
    for side in [-1.0,1.0]:
        if hi>lo and not black_bay:
            _light_strip(Vector3(CX+side*0.25,CENTRAL_ROOF-0.105,lo),Vector3(CX+side*0.25,CENTRAL_ROOF-0.105,hi),0.12)
            _light_strip(Vector3(CX+side*(half_flat-0.08),CENTRAL_ROOF-0.095,lo),Vector3(CX+side*(half_flat-0.08),CENTRAL_ROOF-0.095,hi),0.12)
        for j in range(24):
            var a = float(j)*PI/48.0;var b = float(j+1)*PI/48.0
            _slatted_span(CX+side*(half_flat+radius*(1.0-cos(a))),SOFFIT+radius*(1.0-sin(a)),CX+side*(half_flat+radius*(1.0-cos(b))),SOFFIT+radius*(1.0-sin(b)),z0,z1)
    for room in layout.service_rooms:
        var direction = float(room.passenger_face)
        var front = float(room.z_max_m) if direction>0.0 else float(room.z_min_m)
        if front<z0 or front>z1:continue
        for i in range(6):
            box(Vector3(half_flat*2.0,0.078,0.09),Vector3(CX,CENTRAL_ROOF-0.12-float(i)*0.085,front-direction*0.04),north_cream)

func _slatted_span(xa: float,ya: float,xb: float,yb: float,z0: float,z1: float) -> void:
    if xb<xa:
        _slatted_span(xb,yb,xa,ya,z0,z1)
        return
    if xb-xa<0.00001:return
    # Subdivide only near holes. Long unaffected panels stay one native strip.
    var cuts: Array[float]=[z0,z1]
    var holes: Array[Vector2]=[]
    var gap = float(layout.central_bay_revision.column_ceiling_clearance_m)
    for support in layout.columns:
        var sx = CX+float(support.offset_x_m)
        var rx = float(support.width_m)*0.5+gap
        if sx+rx<=xa or sx-rx>=xb:continue
        var rz = float(support.length_m)*0.5+gap
        var lo = maxf(z0,float(support.z_m)-rz)
        var hi = minf(z1,float(support.z_m)+rz)
        if hi<=lo:continue
        holes.append(Vector2(lo,hi));cuts.append(lo);cuts.append(hi)
    cuts.sort()
    var rows: Array[Vector2]=[]
    for i in range(cuts.size()-1):
        var lo = cuts[i];var hi = cuts[i+1]
        if hi-lo<0.00001:continue
        var near_hole = false
        for hole in holes:
            if (lo+hi)*0.5>hole.x and (lo+hi)*0.5<hole.y:near_hole=true
        var count = maxi(1,int(ceilf((hi-lo)/0.04))) if near_hole else 1
        for j in range(count):rows.append(Vector2(lerpf(lo,hi,float(j)/float(count)),lerpf(lo,hi,float(j+1)/float(count))))
    for row in rows:
        var za = row.x;var zb = row.y
        var spans = _roof_clear_spans(xa,xb,(za+zb)*0.5,(zb-za)*0.5)
        for span in spans:
            if span.y-span.x<0.00001:continue
            var yaa = lerpf(ya,yb,(span.x-xa)/(xb-xa))
            var ybb = lerpf(ya,yb,(span.y-xa)/(xb-xa))
            var a = Vector3(span.x,yaa,za);var b = Vector3(span.y,ybb,za)
            var c = Vector3(span.y,ybb,zb);var d = Vector3(span.x,yaa,zb)
            var hint = Vector3(ybb-yaa,span.x-span.y,0).normalized()
            _tz_roof_strip(a,b,c,d,north_cream,Vector3(0,0.08,0),hint)
    # Joint cadence stays regular across architectural bays and stops at each cutout.
    for i in range(int(ceilf((z1-z0)/0.10))):
        var z = z0+float(i)*0.10
        for span in _roof_clear_spans(xa,xb,z,0.02):
            var y0 = lerpf(ya,yb,(span.x-xa)/(xb-xa))
            var y1 = lerpf(ya,yb,(span.y-xa)/(xb-xa))
            rod(Vector3(span.x,y0-0.004,z),Vector3(span.y,y1-0.004,z),0.003,north_joint)

func _roof_clear_spans(xa: float,xb: float,z: float,padding: float) -> Array[Vector2]:
    var spans: Array[Vector2]=[Vector2(xa,xb)]
    for support in layout.columns:
        var gap = float(layout.central_bay_revision.column_ceiling_clearance_m)
        var radius = float(support.width_m)*0.5+gap
        var straight = maxf(0.0,(float(support.length_m)-float(support.width_m))*0.5)
        var dz = maxf(0.0,absf(z-float(support.z_m))-straight-padding)
        if dz>=radius:continue
        var reach = sqrt(maxf(0.0,radius*radius-dz*dz))
        var hole = Vector2(CX+float(support.offset_x_m)-reach,CX+float(support.offset_x_m)+reach)
        var remaining: Array[Vector2]=[]
        for span in spans:
            if hole.y<=span.x or hole.x>=span.y:remaining.append(span)
            else:
                if hole.x>span.x:remaining.append(Vector2(span.x,hole.x))
                if hole.y<span.y:remaining.append(Vector2(hole.y,span.y))
        spans=remaining
    return spans

func _track_hood(side: float,angle: float) -> Vector2:
    var data: Dictionary=layout.track_vault
    var wall = float(data.wall_x_m);var edge = float(data.edge_x_m)
    return Vector2(CX+side*(wall-(wall-edge)*(1.0-cos(angle))),float(data.wall_top_y_m)+(float(data.edge_y_m)-float(data.wall_top_y_m))*sin(angle))

func _wall_return(side: float,angle: float) -> Vector2:
    var data: Dictionary=layout.track_vault
    var inner = float(data.inner_x_m);var edge = float(data.edge_x_m)
    return Vector2(CX+side*(inner+(edge-inner)*cos(angle)),float(data.edge_y_m)+(float(data.return_y_m)-float(data.edge_y_m))*sin(angle))

func _track_vault(side: float) -> void:
    # Local adaptation of published Grushevka profiles; no cross-module resource loads.
    var data: Dictionary=layout.track_vault
    var dark = _material(Color("#232323"),0.08,0.57)
    var pale_end = float(data.pale_end_rad)
    var segments = int(data.profile_segments)
    for j in range(segments):
        var a = float(j)*PI*0.5/float(segments);var b = float(j+1)*PI*0.5/float(segments)
        var p0 = _track_hood(side,a);var p1 = _track_hood(side,b)
        _tz_roof_strip(Vector3(p0.x,p0.y,ZA),Vector3(p1.x,p1.y,ZA),Vector3(p1.x,p1.y,ZB),Vector3(p0.x,p0.y,ZB),dark,Vector3(0,float(data.shell_thickness_m),0),Vector3(-side,-1,0))
        if a<pale_end:
            p0=_wall_return(side,a);p1=_wall_return(side,minf(b,pale_end))
            _tz_roof_strip(Vector3(p0.x,p0.y,ZA),Vector3(p1.x,p1.y,ZA),Vector3(p1.x,p1.y,ZB),Vector3(p0.x,p0.y,ZB),north_cream,Vector3(0,0.045,0),Vector3(-side,-1,0))
    for i in range(int(ceilf((ZB-ZA)/float(data.rib_pitch_m)))+1):
        var z = minf(ZB,ZA+float(i)*float(data.rib_pitch_m))
        for j in range(16):
            var a = _wall_return(side,float(j)*pale_end/16.0)
            var b = _wall_return(side,float(j+1)*pale_end/16.0)
            rod(Vector3(a.x,a.y-0.008,z),Vector3(b.x,b.y-0.008,z),0.004,north_joint)
    var x = CX+side*float(data.edge_x_m);var y = float(data.edge_y_m)
    box(Vector3(0.24,0.09,ZB-ZA),Vector3(x,y-0.035,MID),black)
    var pitch = float(data.fixture_pitch_m);var gap = float(data.fixture_gap_m)
    for i in range(int(ceilf((ZB-ZA)/pitch))):
        var lo = ZA+float(i)*pitch+gap*0.5
        var hi = minf(ZB,ZA+float(i+1)*pitch-gap*0.5)
        if hi>lo:box(Vector3(float(data.fixture_width_m),0.024,hi-lo),Vector3(x,y-0.092,(lo+hi)*0.5),glow)
    _floor_emitters.append({"a":Vector3(x,y-0.092,ZA),"b":Vector3(x,y-0.092,ZB),"origin":Vector3(x,y-0.092,ZA),"width":float(data.fixture_width_m),"pitch":pitch,"half_gap":gap*0.5})
    for i in range(int(ceilf((ZB-ZA)/11.4))):
        _lamp(Vector3(x-side*0.08,y-0.19,ZA+(float(i)+0.5)*(ZB-ZA)/float(ceilf((ZB-ZA)/11.4))),1.20,7.0)

func _light_strip(a: Vector3,b: Vector3,width: float,minimum_z: float=-INF) -> void:
    var length = a.distance_to(b)
    if maxf(a.y,b.y)<UPPER:
        var visible_a = a
        if minimum_z>-INF:visible_a.z=maxf(a.z,minimum_z)
        _floor_emitters.append({"a":visible_a,"b":b,"origin":a,"width":width,"pitch":length/float(maxi(1,int(ceilf(length/1.60))))})
    var basis = Basis(Vector3.UP,atan2((b-a).x,(b-a).z))
    # Physical fluorescent housings and short opaque couplers, visible in 170455.
    var count = maxi(1,int(ceilf(length/1.60)))
    var pitch = length/float(count)
    var direction = (b-a).normalized()
    for i in range(count):
        var centre = a+direction*((float(i)+0.5)*pitch)
        if minimum_z==-INF:
            box(Vector3(width+0.045,0.07,pitch-0.012),centre+Vector3(0,0.025,0),lamp_case,basis)
            box(Vector3(width,0.025,maxf(0.02,pitch-0.19)),centre,glow,basis)
        else:
            # Keep the original housing/coupler grid on the untouched remainder.
            var lo = maxf(centre.z-(pitch-0.012)*0.5,minimum_z)
            var hi = centre.z+(pitch-0.012)*0.5
            if hi>lo:box(Vector3(width+0.045,0.07,hi-lo),Vector3(centre.x,centre.y+0.025,(lo+hi)*0.5),lamp_case,basis)
            lo=maxf(centre.z-(pitch-0.19)*0.5,minimum_z)
            hi=centre.z+(pitch-0.19)*0.5
            if hi>lo:box(Vector3(width,0.025,hi-lo),Vector3(centre.x,centre.y,(lo+hi)*0.5),glow,basis)

func _ceiling_frame(z0: float,z1: float) -> void:
    var y = CENTRAL_ROOF-0.08
    for side in [-1.0,1.0]:
        _light_strip(Vector3(CX+side*2.15,y,z0),Vector3(CX+side*2.15,y,z1),0.10)
    for z in [z0,z1]:
        _light_strip(Vector3(CX-2.15,y,float(z)),Vector3(CX+2.15,y,float(z)),0.10)

func _lamp(p: Vector3,energy: float,radius: float,shadows: bool=false) -> void:
    var light = OmniLight3D.new();light.name="FluorescentFill";light.position=p
    if _is_north(p.z):light.light_specular=0.0
    light.light_color=Color(1.0,0.975,0.91);light.light_energy=energy;light.omni_range=radius
    light.omni_attenuation=1.15;light.shadow_enabled=shadows;light.shadow_bias=0.035;add_child(light)

func _round(radius: float,height: float,p: Vector3,mat: Material) -> void:
    var mesh = CylinderMesh.new();mesh.top_radius=radius;mesh.bottom_radius=radius
    mesh.height=height;mesh.radial_segments=64;mesh.material=mat
    var node = MeshInstance3D.new();node.mesh=mesh;node.position=p;add_child(node)

func _north_roof_height(x: float,_z: float) -> float:
    var radius = CENTRAL_ROOF-SOFFIT
    var rolled_x = absf(x-CX)-(2.98-radius)
    if rolled_x<=0.0:return CENTRAL_ROOF
    if rolled_x>=radius:
        var data: Dictionary=layout.track_vault
        var outer = float(data.inner_x_m)+(float(data.edge_x_m)-float(data.inner_x_m))*cos(float(data.pale_end_rad))
        var end_y = float(data.edge_y_m)+(float(data.return_y_m)-float(data.edge_y_m))*sin(float(data.pale_end_rad))
        var slope = -(float(data.return_y_m)-float(data.edge_y_m))*cos(float(data.pale_end_rad))/((float(data.edge_x_m)-float(data.inner_x_m))*sin(float(data.pale_end_rad)))
        var t = clampf((absf(x-CX)-2.98)/(outer-2.98),0.0,1.0)
        return lerpf(SOFFIT,end_y,t*t*(3.0-2.0*t))+(t*t*t-t*t)*slope*(outer-2.98)
    return CENTRAL_ROOF-sqrt(maxf(0.0,radius*radius-pow(radius-rolled_x,2.0)))

func _north_support_shell(outline: PackedVector2Array,x: float,z: float,y0: float) -> void:
    _column_ceiling_recess(outline,x,z)
    # Shaft extends into a physically open soffit recess.
    for i in range(outline.size()):
        var a: Vector2=outline[i];var b: Vector2=outline[(i+1)%outline.size()]
        var ya = _north_roof_height(x+a.x,z+a.y)+0.18
        var yb = _north_roof_height(x+b.x,z+b.y)+0.18
        var hint = Vector3(a.x+b.x,0,a.y+b.y)
        quad(Vector3(x+a.x,y0,z+a.y),Vector3(x+b.x,y0,z+b.y),Vector3(x+b.x,yb-0.035,z+b.y),Vector3(x+a.x,ya-0.035,z+a.y),platform_column_finish,hint)
        quad(Vector3(x+a.x,ya-0.035,z+a.y),Vector3(x+b.x,yb-0.035,z+b.y),Vector3(x+b.x,yb,z+b.y),Vector3(x+a.x,ya,z+a.y),metal,hint)
        triangle(Vector3(x,_north_roof_height(x,z)+0.18,z),Vector3(x+a.x,ya,z+a.y),Vector3(x+b.x,yb,z+b.y),north_cream,Vector3.UP)

func _column_ceiling_recess(outline: PackedVector2Array,x: float,z: float) -> void:
    var gap = float(layout.central_bay_revision.column_ceiling_clearance_m)
    var depth = float(layout.central_bay_revision.column_ceiling_recess_depth_m)
    var width = 0.0;var length = 0.0
    for q in outline:
        width=maxf(width,absf(q.x)*2.0);length=maxf(length,absf(q.y)*2.0)
    var outer = _capsule_outline(width+2.0*gap,length+2.0*gap)
    var inner = _capsule_outline(width,length)
    for i in range(outer.size()):
        var a: Vector2=outer[i];var b: Vector2=outer[(i+1)%outer.size()]
        var ia: Vector2=inner[i];var ib: Vector2=inner[(i+1)%inner.size()]
        var ya = _north_roof_height(x+a.x,z+a.y);var yb = _north_roof_height(x+b.x,z+b.y)
        var a0 = Vector3(x+a.x,ya,z+a.y);var b0 = Vector3(x+b.x,yb,z+b.y)
        quad(a0,b0,b0+Vector3(0,depth,0),a0+Vector3(0,depth,0),black,Vector3(-a.x-b.x,0,-a.y-b.y))
        quad(a0+Vector3(0,depth,0),b0+Vector3(0,depth,0),Vector3(x+ib.x,_north_roof_height(x+ib.x,z+ib.y)+depth,z+ib.y),Vector3(x+ia.x,_north_roof_height(x+ia.x,z+ia.y)+depth,z+ia.y),black,Vector3.DOWN)
        rod(a0-Vector3(0,0.008,0),b0-Vector3(0,0.008,0),0.012,metal)

func _column(offset: float,z: float) -> void:
    var x = CX+offset
    _round(0.53,0.27,Vector3(x,FY+0.135,z),platform_base_finish)
    if _is_north(z):
        var outline = PackedVector2Array()
        for i in range(64):
            var a = float(i)*TAU/64.0
            outline.append(Vector2(0.50*cos(a),0.50*sin(a)))
        _north_support_shell(outline,x,z,FY+0.30)
    else:
        _round(0.50,SOFFIT-FY-0.30,Vector3(x,(SOFFIT+FY+0.30)*0.5,z),cream)
        _round(0.57,0.07,Vector3(x,SOFFIT-0.025,z),black)
    for a in [0.0,PI/2.0,PI,PI*1.5]:
        rod(Vector3(x+0.502*cos(float(a)),FY+0.30,z+0.502*sin(float(a))),Vector3(x+0.502*cos(float(a)),SOFFIT-0.07,z+0.502*sin(float(a))),0.0025,joint)
    # Horizontal cladding joint at the upper panel seam, not an ornamental ring.
    var seam = TorusMesh.new();seam.inner_radius=0.499;seam.outer_radius=0.502
    seam.rings=64;seam.ring_segments=6;seam.material=joint
    var seam_node = MeshInstance3D.new();seam_node.mesh=seam;seam_node.position=Vector3(x,FY+2.75,z);add_child(seam_node)
    for h in [0.09,0.25]:
        var mesh = TorusMesh.new();mesh.inner_radius=0.52;mesh.outer_radius=0.55;mesh.rings=64;mesh.ring_segments=12;mesh.material=metal
        var node = MeshInstance3D.new();node.mesh=mesh;node.position=Vector3(x,FY+float(h),z);add_child(node)
    for i in range(6):
        var a = float(i)*TAU/6.0
        rod(Vector3(x+0.54*cos(a),FY+0.04,z+0.54*sin(a)),Vector3(x+0.53*cos(a),FY+0.29,z+0.53*sin(a)),0.018,metal)
    var body = StaticBody3D.new();body.position=Vector3(x,(FY+SOFFIT)*0.5,z)
    var shape = CylinderShape3D.new();shape.radius=0.55;shape.height=SOFFIT-FY
    var collision = CollisionShape3D.new();collision.shape=shape;body.add_child(collision);add_child(body)


func _capsule_outline(width: float,length: float) -> PackedVector2Array:
    # Stadium section, long axis along the platform. Straight flanks and semicircular ends.
    var points = PackedVector2Array()
    var radius = width*0.5
    var straight = maxf(0.0,(length-width)*0.5)
    for i in range(33):
        var a = float(i)*PI/32.0
        points.append(Vector2(cos(a)*radius,straight+sin(a)*radius))
    for i in range(33):
        var a = PI+float(i)*PI/32.0
        points.append(Vector2(cos(a)*radius,-straight+sin(a)*radius))
    return points

func _capsule_shell(width: float,length: float,x: float,z: float,y0: float,y1: float,mat: Material) -> void:
    var outline = _capsule_outline(width,length)
    for i in range(outline.size()):
        var a: Vector2=outline[i]
        var b: Vector2=outline[(i+1)%outline.size()]
        var hint = Vector3((a.x+b.x)*0.5,0,(a.y+b.y)*0.5)
        quad(Vector3(x+a.x,y0,z+a.y),Vector3(x+b.x,y0,z+b.y),Vector3(x+b.x,y1,z+b.y),Vector3(x+a.x,y1,z+a.y),mat,hint)
        triangle(Vector3(x,y1,z),Vector3(x+a.x,y1,z+a.y),Vector3(x+b.x,y1,z+b.y),mat,Vector3.UP)
        triangle(Vector3(x,y0,z),Vector3(x+b.x,y0,z+b.y),Vector3(x+a.x,y0,z+a.y),mat,Vector3.DOWN)

func _oval_column(data: Dictionary) -> void:
    var x = CX+float(data.offset_x_m);var z = float(data.z_m)
    var width = float(data.width_m);var length = float(data.length_m)
    _capsule_shell(width+0.08,length+0.08,x,z,FY+0.02,FY+0.26,platform_base_finish)
    if _is_north(z):
        _north_support_shell(_capsule_outline(width,length),x,z,FY+0.26)
    else:
        _capsule_shell(width,length,x,z,FY+0.26,SOFFIT-0.06,cream)
        _capsule_shell(width+0.055,length+0.055,x,z,SOFFIT-0.06,SOFFIT,black)
    # Real cladding seams and slim steel foot bands follow the rounded-rectangle perimeter.
    _capsule_shell(width+0.004,length+0.004,x,z,FY+2.748,FY+2.752,joint)
    var outline = _capsule_outline(width+0.005,length+0.005)
    for index in [0,32,33,65]:
        var q: Vector2=outline[index]
        rod(Vector3(x+q.x,FY+0.28,z+q.y),Vector3(x+q.x,SOFFIT-0.065,z+q.y),0.0025,joint)
    var base = _capsule_outline(width+0.09,length+0.09)
    for h in [0.07,0.22]:
        for i in range(base.size()):
            var a: Vector2=base[i];var b: Vector2=base[(i+1)%base.size()]
            rod(Vector3(x+a.x,FY+float(h),z+a.y),Vector3(x+b.x,FY+float(h),z+b.y),0.012,metal)
    # Native convex collision follows the same elongated section, not a circular obstacle.
    var shape = ConvexPolygonShape3D.new()
    var points = PackedVector3Array()
    var height = SOFFIT-FY
    for q in _capsule_outline(width+0.09,length+0.09):
        points.append(Vector3(q.x,-height*0.5,q.y))
        points.append(Vector3(q.x,height*0.5,q.y))
    shape.points=points
    var body = StaticBody3D.new()
    body.name="StairRoundedPier" if str(data.kind)=="stair_pier" else "OvalColumn"
    body.position=Vector3(x,(FY+SOFFIT)*0.5,z)
    var collision = CollisionShape3D.new();collision.shape=shape
    body.add_child(collision);add_child(body)

func _bench(z: float) -> void:
    # Rotate the complete existing bench about its own centre; its long axis now follows Z.
    var previous_transform = construction_transform
    var bench_basis = Basis(Vector3.UP,float(layout.bench_geometry.yaw_radians))
    var pivot = Vector3(CX,FY,z)
    construction_transform=previous_transform*Transform3D(bench_basis,pivot-bench_basis*pivot)
    var profile = PackedVector2Array([Vector2(CX-1.40,FY+0.06),Vector2(CX+1.40,FY+0.06),Vector2(CX+1.40,FY+0.14),Vector2(CX+1.31,FY+0.21),Vector2(CX+1.31,FY+0.44),Vector2(CX-1.31,FY+0.44),Vector2(CX-1.31,FY+0.21),Vector2(CX-1.40,FY+0.14)])
    extrusion(profile,z-0.31,z+0.31,metal)
    for i in range(5):
        var x = CX-1.08+float(i)*0.54
        for j in range(16):
            var a = -PI/2.0+float(j)*PI/16.0;var b = -PI/2.0+float(j+1)*PI/16.0
            var z0 = z+0.43*sin(a);var z1 = z+0.43*sin(b)
            var y0 = FY+0.44+0.065*cos(a);var y1 = FY+0.44+0.065*cos(b)
            quad(Vector3(x-0.262,y0,z0),Vector3(x+0.262,y0,z0),Vector3(x+0.262,y1,z1),Vector3(x-0.262,y1,z1),seat_wood,Vector3.UP)
            # Solid timber edge and underside; the retained curved seat is not a sheet.
            for side in [-1.0,1.0]:
                var xx = x+side*0.262
                quad(Vector3(xx,y0,z0),Vector3(xx,y1,z1),Vector3(xx,y1-0.055,z1),Vector3(xx,y0-0.055,z0),seat_wood,Vector3(side,0,0))
        box(Vector3(0.524,0.045,0.84),Vector3(x,FY+0.417,z),seat_wood)
        box(Vector3(0.018,0.05,0.82),Vector3(x+0.27,FY+0.46,z),metal)

    construction_transform=previous_transform

func _stair_top(stair: Dictionary) -> float:
    var length = (float(layout.stair_geometry.steps)-0.5)*float(layout.stair_geometry.run_m)+float(layout.stair_geometry.landing_m)
    return float(stair.start_z_m)+float(stair.direction)*length

func _stair_node(stair: Dictionary) -> void:
    var local_north = true
    var tread_material = north_stair if local_north else stair_stone
    var stripe_material = north_dark if local_north else floor_dark
    var direction = float(stair.direction)
    var start = float(stair.start_z_m)
    var width = float(layout.stair_geometry.width_m)
    var edge_width = float(north_finish.stair_edge_width_m) if local_north else 0.42
    var edge_offset = width*0.5-edge_width*0.5 if local_north else width*0.5-0.62
    var steps = int(layout.stair_geometry.steps)
    var half = int(steps/2)
    var run = float(layout.stair_geometry.run_m)
    var rise = float(layout.stair_geometry.rise_m)
    var landing = float(layout.stair_geometry.landing_m)
    for i in range(steps):
        var h = float(i+1)*rise
        var z = start+direction*(float(i)*run+(landing if i>=half else 0.0))
        _solid(Vector3(width,h,run+0.006),Vector3(CX,FY+h*0.5,z),tread_material)
        box(Vector3(width,0.014,0.042),Vector3(CX,FY+h+0.01,z-direction*0.128),yellow if i in [0,half-1,half,steps-1] else metal)
        for side in [-1.0,1.0]:
            box(Vector3(edge_width,0.017,run+0.008),Vector3(CX+side*edge_offset,FY+h+0.012,z),stripe_material)
            box(Vector3(edge_width,rise,0.012),Vector3(CX+side*edge_offset,FY+h-rise*0.5,z-direction*(run*0.5+0.004)),stripe_material)
        for dz in [-0.09,-0.065,-0.04]:
            box(Vector3(width-0.88,0.003,0.004),Vector3(CX,FY+h+0.004,z+direction*float(dz)),joint)
    _solid(Vector3(width,0.20,landing),Vector3(CX,FY+float(half)*rise-0.10,start+direction*((float(half)-0.5)*run+landing*0.5)),tread_material)
    for side in [-1.0,1.0]:
        box(Vector3(edge_width,0.017,landing),Vector3(CX+side*edge_offset,FY+float(half)*rise+0.012,start+direction*((float(half)-0.5)*run+landing*0.5)),stripe_material)
    var end = start+direction*((float(steps)-0.5)*run+landing)
    if local_north:
        for side in [-1.0,1.0]:
            box(Vector3(edge_width,0.017,0.90),Vector3(CX+side*edge_offset,UPPER+0.012,end+direction*0.45),north_dark)
    for side in [-1.0,1.0]:
        _stair_cheek(side,direction,start,width)
        for h in [0.72,1.02]:
            var x = CX+side*(width*0.5-0.14)
            var a = Vector3(x,FY+float(h),start-direction*0.25)
            var b = Vector3(x,FY+float(half)*rise+float(h),start+direction*(float(half)-0.5)*run)
            var c = b+Vector3(0,0,direction*landing)
            var d = Vector3(x,UPPER+float(h),end)
            rod(a,b,0.024,metal);rod(b,c,0.024,metal);rod(c,d,0.024,metal)
            # Brackets follow each flight and its horizontal landing separately.
            for span in [[a,b],[b,c],[c,d]]:
                var count = maxi(1,int(ceilf(span[0].distance_to(span[1])/1.25)))
                for i in range(count):
                    var p: Vector3=span[0].lerp(span[1],(float(i)+0.5)/float(count))
                    rod(p-Vector3(0,0.13,0),p+Vector3(side*0.11,0,0),0.012,metal)
    _lamp(Vector3(CX,UPPER+1.6,start+direction*6.0),1.0,8.0)
    # Panels hang OVER the lower stair mouth, facing the upper landing; they do not block the landing.
    var art_z = start-direction*0.25
    box(Vector3(5.96,UPPER_ROOF-UPPER,0.15),Vector3(CX,(UPPER_ROOF+UPPER)*0.5,art_z),navy)
    box(Vector3(5.96,0.12,0.17),Vector3(CX,UPPER-0.02,art_z),metal)
    if str(stair.id)=="north":
        _relief("birds",Vector2(5.25,2.12),Vector3(CX,UPPER+1.48,art_z+direction*0.086),0.0 if direction>0.0 else PI)
    else:
        _city_composition(Vector3(CX,UPPER+1.48,art_z+direction*0.086),0.0 if direction>0.0 else PI)
    _stair_glass_apron(stair,art_z)
    _exit_sign(stair)
    box(Vector3(width,0.02,0.34),Vector3(CX,FY+0.025,start-direction*0.40),black)
    for i in range(100):
        box(Vector3(0.018,0.025,0.32),Vector3(CX-width*0.5+float(i)*width/100.0,FY+0.04,start-direction*0.40),metal)


func _stair_glass_apron(_stair: Dictionary,art_z: float) -> void:
    _north_glass_apron(art_z)

func _north_glass_apron(z: float) -> void:
    var half_span = 2.5625
    var bottom = float(north_finish.apron_bottom_y_m)
    var pitch = half_span*2.0/5.0
    for i in range(5):
        var x0 = -half_span+float(i)*pitch+0.009
        var x1 = x0+pitch-0.018
        # Pane heads follow the corrected convex ceiling, including its tight end radius.
        for j in range(8):
            var xa = lerpf(x0,x1,float(j)/8.0)
            var xb = lerpf(x0,x1,float(j+1)/8.0)
            var ya = _north_roof_height(CX+xa,z)-0.06
            var yb = _north_roof_height(CX+xb,z)-0.06
            quad(Vector3(CX+xa,bottom,z),Vector3(CX+xb,bottom,z),Vector3(CX+xb,yb,z),Vector3(CX+xa,ya,z),north_glass,Vector3(0,0,-1))
            quad(Vector3(CX+xa,ya+0.035,z+0.025),Vector3(CX+xb,yb+0.035,z+0.025),Vector3(CX+xb,UPPER,z+0.025),Vector3(CX+xa,UPPER,z+0.025),north_ceiling,Vector3(0,0,-1))
            rod(Vector3(CX+xa,ya+0.025,z),Vector3(CX+xb,yb+0.025,z),0.025,metal)
        for x in [x0+0.09,x1-0.09]:
            var top = _north_roof_height(CX+float(x),z)-0.06
            for y in [bottom+0.13,top-0.13]:
                rod(Vector3(CX+float(x),float(y),z-0.025),Vector3(CX+float(x),float(y),z+0.025),0.022,metal)
    for side in [-1.0,1.0]:
        # Opaque gallery returns start OUTSIDE the clear glazing span.
        var outer = float(layout.stair_glass_junctions.outer_return_x_m)
        _solid(Vector3(outer-half_span,UPPER-SOFFIT,0.20),Vector3(CX+side*(outer+half_span)*0.5,(UPPER+SOFFIT)*0.5,z),north_marble)

func _stair_cheek(side: float,direction: float,start: float,width: float) -> void:
    var x: float = CX+side*(width*0.5+0.105)
    var opening: Dictionary = layout.stair_side_openings
    var length: float = float(opening.cheek_length_m)
    var top: float = UPPER_ROOF-0.12
    var opening_start: float = float(opening.start_offset_m)
    var flat_end: float = opening_start+float(opening.flat_run_m)
    var opening_end: float = flat_end+float(opening.rounded_return_run_m)
    var cy: float = FY+float(opening.centre_height_above_platform_m)
    var ry: float = float(opening.vertical_radius_m)
    var glass_bottom: float = FY+float(opening.smoked_glass_bottom_above_platform_m)
    # Use a dedicated double-sided wall shader: thin tessellated marble faces
    # must remain opaque from BOTH the stairwell and the platform. Keep the
    # shared polished-granite shader and all other station surfaces unchanged.
    var cheek_marble: ShaderMaterial = north_marble.duplicate() as ShaderMaterial
    var cheek_shader := Shader.new()
    cheek_shader.code = north_marble.shader.code.replace(
        "render_mode diffuse_burley, specular_schlick_ggx;",
        "render_mode diffuse_burley, specular_schlick_ggx, cull_disabled;"
    )
    cheek_marble.shader = cheek_shader
    # Retain the adjacent wall's real stone grain without tile seams or a grid.
    # The original subtle finish read as a flat grey slab on the stair side.
    cheek_marble.set_shader_parameter("slab_variation", 0.0)
    cheek_marble.set_shader_parameter("cloud_strength", 0.27)
    cheek_marble.set_shader_parameter("stone_roughness", 0.47)
    cheek_marble.set_shader_parameter("stone_tint", Color(0.94, 0.96, 0.99))
    # TZ106: the previous solid _solid() box concealed the authored D arches.
    # Construct only marble ABOVE and BELOW each opening, on both wall skins.
    var segments := 104
    for i in range(segments):
        var t0: float = length*float(i)/float(segments)
        var t1: float = length*float(i+1)/float(segments)
        var middle: float = (t0+t1)*0.5
        var z0: float = start+direction*t0
        var z1: float = start+direction*t1
        var inside: bool = middle>=opening_start and middle<=opening_end
        var lo0: float = FY
        var lo1: float = FY
        var hi0: float = top
        var hi1: float = top
        if inside:
            lo0 = cy-ry
            lo1 = cy-ry
            if middle>flat_end:
                var q0: float = clampf((t0-flat_end)/float(opening.rounded_return_run_m),0.0,1.0)
                var q1: float = clampf((t1-flat_end)/float(opening.rounded_return_run_m),0.0,1.0)
                hi0 = cy+ry*sqrt(maxf(0.0,1.0-q0*q0))
                hi1 = cy+ry*sqrt(maxf(0.0,1.0-q1*q1))
            else:
                hi0 = cy+ry
                hi1 = cy+ry
        # Both faces must point outward: platform and stair skins face opposite ways.
        # Using the same normal on both made the stair-facing marble invisible.
        for skin in [-1.0,1.0]:
            var xx: float = x+skin*0.087
            if inside:
                quad(Vector3(xx,FY,z0),Vector3(xx,lo0,z0),Vector3(xx,lo1,z1),Vector3(xx,FY,z1),cheek_marble,Vector3(skin,0,0))
                quad(Vector3(xx,hi0,z0),Vector3(xx,top,z0),Vector3(xx,top,z1),Vector3(xx,hi1,z1),cheek_marble,Vector3(skin,0,0))
            else:
                quad(Vector3(xx,FY,z0),Vector3(xx,top,z0),Vector3(xx,top,z1),Vector3(xx,FY,z1),cheek_marble,Vector3(skin,0,0))
        if inside:
            # Smoked glazing occupies the upper part of the actual cutout.
            var glass_lo0: float = maxf(lo0,glass_bottom)
            var glass_lo1: float = maxf(lo1,glass_bottom)
            if hi0>glass_lo0 and hi1>glass_lo1:
                var gx: float = x+side*0.11
                quad(Vector3(gx,glass_lo0,z0),Vector3(gx,hi0,z0),Vector3(gx,hi1,z1),Vector3(gx,glass_lo1,z1),glass,Vector3(side,0,0))
            for upper in [false,true]:
                var ya: float = hi0 if upper else lo0
                var yb: float = hi1 if upper else lo1
                quad(Vector3(x-0.087,ya,z0),Vector3(x+0.087,ya,z0),Vector3(x+0.087,yb,z1),Vector3(x-0.087,yb,z1),metal)
        if i%5==0:
            var y_mid: float = (FY+top)*0.5
            if not inside:
                box(Vector3(0.004,top-FY,0.004),Vector3(x+side*0.089,y_mid,z0),joint)
    box(Vector3(0.19,0.08,length),Vector3(x,top+0.04,start+direction*length*0.5),metal)

func _collision_box(size: Vector3,p: Vector3) -> void:
    var body = StaticBody3D.new();body.position=p
    var shape = BoxShape3D.new();shape.size=size
    var node = CollisionShape3D.new();node.shape=shape;body.add_child(node);add_child(body)

func _glass_panel(p: Vector3,size: Vector2,yaw: float) -> void:
    var mesh = BoxMesh.new();mesh.size=Vector3(size.x,size.y,0.012);mesh.material=glass
    var node = MeshInstance3D.new();node.name="SmokeTintedPointFixedGlass";node.mesh=mesh;node.position=p;node.rotation.y=yaw
    node.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF;add_child(node)
    var basis = Basis(Vector3.UP,yaw)
    for side in [-1.0,1.0]:
        var edge = p+basis*Vector3(side*size.x*0.5,0,0)
        rod(edge-Vector3(0,size.y*0.5,0),edge+Vector3(0,size.y*0.5,0),0.003,joint)
        for h in [-0.37,0.37]:
            var clamp_point = p+basis*Vector3(side*(size.x*0.5-0.09),h*size.y,0)
            var normal = basis*Vector3(0,0,0.045)
            rod(clamp_point-normal,clamp_point+normal,0.022,metal)
    box(Vector3(size.x,0.025,0.018),p+Vector3(0,-size.y*0.5,0),metal,basis)

func _lift() -> void:
    var data: Dictionary=layout.lift
    var z = float(data.centre_z_m);var w = float(data.width_m);var length = float(data.length_m)
    _solid(Vector3(w,UPPER_ROOF-FY,length),Vector3(CX,(UPPER_ROOF+FY)*0.5,z),burgundy)
    # Aubergine cladding wraps both levels; narrow steel joints follow real panel edges.
    var pitch = float(layout.photo_details.lift_panel_pitch_y_m)
    for i in range(1,int(ceilf((UPPER_ROOF-FY)/pitch))):
        var y = FY+float(i)*pitch
        for side in [-1.0,1.0]:
            box(Vector3(w+0.014,0.009,0.012),Vector3(CX,y,z+side*(length*0.5+0.008)),metal)
            box(Vector3(0.012,0.009,length+0.014),Vector3(CX+side*(w*0.5+0.008),y,z),metal)
    for side in [-1.0,1.0]:
        for offset in [-0.5,0.0,0.5]:
            box(Vector3(0.012,UPPER_ROOF-FY,0.012),Vector3(CX+side*(w*0.5+0.009),(UPPER_ROOF+FY)*0.5,z+float(offset)*length),metal)
            box(Vector3(0.012,UPPER_ROOF-FY,0.012),Vector3(CX+float(offset)*w,(UPPER_ROOF+FY)*0.5,z+side*(length*0.5+0.009)),metal)
    for level in [FY,UPPER]:
        box(Vector3(w+0.04,0.10,length+0.04),Vector3(CX,float(level)+0.05,z),metal)
        if level==FY:_lift_landing_door(float(level))
    # The upper door is emitted by _mezzanine at the same authored level.
    _lamp(Vector3(CX-1.9,5.9,z-1.1),0.55,5.0,true)

func _service_core() -> void:
    for room in layout.service_rooms:
        var z0 = float(room.z_min_m);var z1 = float(room.z_max_m)
        var w = float(room.width_m);var length = z1-z0
        var direction = float(room.passenger_face)
        var front = z1 if direction>0.0 else z0
        var secret = str(room.id)==str(layout.photo_details.secret_room.parent_room)
        if secret:
            _hollow_technical_room(room)
        else:
            _two_tone_box(Vector3(w,CENTRAL_ROOF-FY,length),Vector3(CX,(CENTRAL_ROOF+FY)*0.5,(z0+z1)*0.5))
        var grey_height = float(layout.photo_details.plant_lower_height_m)
        for side in [-1.0,1.0]:
            var x = CX+side*(w*0.5+0.016)
            for i in range(int(length/0.6)+1):
                # Do not draw leftover wall seams across the accessible door leaf.
                var zz = z0+float(i)*0.6
                if absf(zz-(front-direction*2.0))<0.61:continue
                box(Vector3(0.005,grey_height,0.005),Vector3(x,FY+grey_height*0.5,zz),joint)
            for row in range(1,int(grey_height/0.6)+1):
                # Cut horizontal joints at BOTH visible side doors as well.
                var dz = front-direction*2.0
                for span in [[z0,dz-0.61],[dz+0.61,z1]]:
                    if float(span[1])>float(span[0]):box(Vector3(0.005,0.003,float(span[1])-float(span[0])),Vector3(x,FY+float(row)*0.6,(float(span[0])+float(span[1]))*0.5),joint)
            var door_z = front-direction*2.0
            _service_door(Vector3(x+side*0.045,FY,door_z),side*PI/2.0,lift_beige,secret and side>0.0)
            picture("no_smoking.svg",Vector2(0.16,0.16),Vector3(x+side*0.035,FY+2.44,door_z),side*PI/2.0,true)
        var face_z = front+direction*0.016
        _north_plant_front(w,face_z,direction)
        # Cream upper band continues without a change of height around both side walls.
        for side in [-1.0,1.0]:
            box(Vector3(0.014,0.014,length),Vector3(CX+side*(w*0.5+0.014),FY+grey_height,(z0+z1)*0.5),joint)

func _north_plant_front(w: float,z: float,direction: float) -> void:
    var height = float(north_finish.plant_stone_height_m)
    for i in range(1,int(w/0.6)+1):
        box(Vector3(0.003,height,0.009),Vector3(CX-w*0.5+float(i)*0.6,FY+height*0.5,z),north_joint)
    for row in range(1,int(height/0.42)+1):
        box(Vector3(w,0.002,0.009),Vector3(CX,FY+float(row)*0.42,z),north_joint)
    for offset in [-0.80,0.55,1.90]:
        var p = Vector3(CX+direction*float(offset),FY+3.90,z+direction*0.018)
        box(Vector3(1.12,0.82,0.035),p,black)
        for j in range(17):
            box(Vector3(1.10,0.014,0.04),p+Vector3(0,-0.38+float(j)*0.047,direction*0.024),metal)
    var p = Vector3(CX,FY+3.27,z+direction*0.04)
    box(Vector3(3.14,0.34,0.06),p,metal)
    picture(str(navigation.platform_routes.north.file if direction>0.0 else navigation.platform_routes.south.file),Vector2(3.08,0.28),p+Vector3(0,0,direction*0.036),0.0 if direction>0.0 else PI)
    var tv = Vector3(CX-direction*1.99,FY+3.92,z+direction*0.08)
    box(Vector3(1.06,0.84,0.10),tv,black)
    var screen = _material(Color("#080b0c"),0.18,0.13)
    box(Vector3(0.99,0.77,0.012),tv+Vector3(0,0,direction*0.058),screen)
    picture("no_smoking.svg",Vector2(0.15,0.15),Vector3(CX,FY+2.47,z+direction*0.012),0.0 if direction>0.0 else PI,true)

func _mezzanine() -> void:
    # Both upper landings open INTO this one central floor, rather than out towards the portals.
    var first: Dictionary=layout.stairs[0]
    var second: Dictionary=layout.stairs[1]
    var north_top = _stair_top(first)
    var south_top = _stair_top(second)
    _upper_landing_slab(north_top,south_top)
    var hall: Dictionary=layout.upper_hall
    var z0 = float(hall.z_min_m);var z1 = float(hall.z_max_m)
    var length = z1-z0;var centre_z = (z0+z1)*0.5
    for side in [-1.0,1.0]:
        # Galleries connect the two landings around the LOCAL stair apertures.
        _solid(Vector3(1.54,0.22,length),Vector3(CX+side*3.75,UPPER-0.11,centre_z),floor_light)
        _solid(Vector3(0.18,UPPER_ROOF-UPPER,length),Vector3(CX+side*4.61,(UPPER_ROOF+UPPER)*0.5,centre_z),north_marble)
        for i in range(int(length/0.6)+1):
            box(Vector3(0.006,UPPER_ROOF-UPPER,0.006),Vector3(CX+side*4.511,(UPPER_ROOF+UPPER)*0.5,z0+float(i)*0.6),joint)
        for row in range(1,5):
            box(Vector3(0.006,0.004,length),Vector3(CX+side*4.511,UPPER+float(row)*0.6,centre_z),joint)
        # Lighting is now the owner-photo segmented rectangular frames.
        # Full-height opaque walls close the upper sides of both stair apertures.
        for stair in layout.stairs:
            var low = minf(float(stair.start_z_m),_stair_top(stair))
            var high = maxf(float(stair.start_z_m),_stair_top(stair))
            _solid(Vector3(0.20,UPPER_ROOF-UPPER,high-low),Vector3(CX+side*2.99,(UPPER_ROOF+UPPER)*0.5,(low+high)*0.5),north_marble)
    _solid(Vector3(9.4,0.20,length),Vector3(CX,UPPER_ROOF+0.1,centre_z),roof_black)
    _upper_photo_lighting()
    for end_z in [z0,z1]:
        # The central artwork already closes the middle; seal only the gallery returns here.
        for side in [-1.0,1.0]:
            _solid(Vector3(1.56,UPPER_ROOF-UPPER,0.16),Vector3(CX+side*3.75,(UPPER_ROOF+UPPER)*0.5,float(end_z)),north_marble)
    for stair in layout.stairs:
        var start = float(stair.start_z_m);var end = _stair_top(stair)
        var direction = float(stair.direction)
        var point = Marker3D.new();point.name="UpperLandingNorth" if str(stair.id)=="north" else "UpperLandingSouth"
        point.position=Vector3(CX,UPPER,end+direction*0.9);get_node("PassengerAnchors").add_child(point)
    for light_z in [float(first.start_z_m)+3.0,centre_z,float(second.start_z_m)-3.0]:
        _lamp(Vector3(CX,UPPER_ROOF-0.45,float(light_z)),0.7,9.5)
    _lift_landing_door(UPPER)
    var lift_marker = Marker3D.new();lift_marker.name="LiftUpperApproach"
    lift_marker.position=Vector3(CX+float(layout.lift.width_m)*0.5+0.8,UPPER,float(layout.lift.centre_z_m))
    lift_marker.set_meta("passenger_accessible",true)
    get_node("PassengerAnchors").add_child(lift_marker)
    _terminal_walls()

func _terminal_walls() -> void:
    var concrete = _material(Color("#858783"),0.0,0.86)
    for z in [ZA,ZB]:
        for tx in [0.992,-11.732]:
            box(Vector3(4.20,CENTRAL_ROOF-TZ_PORTAL_TOP,0.32),Vector3(float(tx),(CENTRAL_ROOF+TZ_PORTAL_TOP)*0.5,float(z)),concrete)
            for side in [-1.0,1.0]:
                box(Vector3(0.25,TZ_PORTAL_TOP+.55,0.32),Vector3(float(tx)+side*(TZ_PORTAL_HALF+.125),(TZ_PORTAL_TOP-.55)*0.5,float(z)),concrete)
        _two_tone_box(Vector3(8.374,CENTRAL_ROOF-FY,0.30),Vector3(CX,(CENTRAL_ROOF+FY)*0.5,float(z)))
        for side in [-1.0,1.0]:
            var x = CX+side*3.45
            _service_door(Vector3(x,FY,float(z)+(0.18 if float(z)==ZA else -0.18)),0.0 if float(z)==ZA else PI,north_marble,false)

func _city_composition(p: Vector3,yaw: float) -> void:
    var data: Dictionary=JSON.parse_string(FileAccess.get_file_as_string(ART+"city_panel_relief.json"))
    var nx = int(data.width);var ny = int(data.height)
    var corners: Array=data.uv_corners_px
    var image_size = Vector2(float(data.source_image_size[0]),float(data.source_image_size[1]))
    var st = SurfaceTool.new();st.begin(Mesh.PRIMITIVE_TRIANGLES)
    for row in range(ny-1):
        for col in range(nx-1):
            for sample in [Vector2i(0,0),Vector2i(1,1),Vector2i(1,0),Vector2i(0,0),Vector2i(0,1),Vector2i(1,1)]:
                var ix = col+sample.x;var iy = row+sample.y
                var u = float(ix)/float(nx-1);var v = float(iy)/float(ny-1)
                var tl = Vector2(float(corners[0][0]),float(corners[0][1]))
                var tr = Vector2(float(corners[1][0]),float(corners[1][1]))
                var br = Vector2(float(corners[2][0]),float(corners[2][1]))
                var bl = Vector2(float(corners[3][0]),float(corners[3][1]))
                st.set_uv(tl.lerp(tr,u).lerp(bl.lerp(br,u),v)/image_size)
                st.add_vertex(Vector3((u-0.5)*float(data.width_m),(0.5-v)*float(data.height_m),float(data.values[iy*nx+ix])+0.015))
    st.generate_normals()
    var mesh = st.commit()
    var material = StandardMaterial3D.new()
    material.albedo_texture=load(ART+"city_birds_owner_11987.jpg")
    material.roughness=0.52;material.metallic=0.10
    material.cull_mode=BaseMaterial3D.CULL_DISABLED
    mesh.surface_set_material(0,material)
    var node = MeshInstance3D.new();node.name="ActualCityAndSmallBirdPanel"
    node.mesh=mesh;node.position=p;node.rotation.y=yaw;add_child(node)

func _relief(kind: String,size: Vector2,p: Vector3,yaw: float) -> void:
    if not relief_meshes.has(kind):
        var data: Dictionary=JSON.parse_string(FileAccess.get_file_as_string(ART+("name_relief.json" if kind=="name" else "birds_relief.json")))
        var nx = int(data.width);var ny = int(data.height);var values: Array=data["values"]
        var depth = float(data.depth_m)
        var st = SurfaceTool.new();st.begin(Mesh.PRIMITIVE_TRIANGLES)
        for y in range(ny-1):
            for x in range(nx-1):
                for d in [Vector2i(0,0),Vector2i(1,0),Vector2i(1,1),Vector2i(0,0),Vector2i(1,1),Vector2i(0,1)]:
                    var ix = x+d.x;var iy = y+d.y
                    var u = float(ix)/float(nx-1);var v = float(iy)/float(ny-1)
                    var dx = (float(values[iy*nx+mini(ix+1,nx-1)])-float(values[iy*nx+maxi(ix-1,0)]))*depth*float(nx)/size.x
                    var dy = (float(values[mini(iy+1,ny-1)*nx+ix])-float(values[maxi(iy-1,0)*nx+ix]))*depth*float(ny)/size.y
                    st.set_normal(Vector3(-dx,dy,1).normalized());st.set_uv(Vector2(u,v))
                    st.add_vertex(Vector3((u-0.5)*size.x,(0.5-v)*size.y,float(values[iy*nx+ix])*depth))
        st.generate_tangents()
        var mesh = st.commit()
        var mat = StandardMaterial3D.new();mat.albedo_texture=load(ART+("nameplate.jpg" if kind=="name" else "birds_panorama.jpg"))
        mat.metallic=0.58;mat.roughness=0.35;mat.cull_mode=BaseMaterial3D.CULL_DISABLED
        mesh.surface_set_material(0,mat);relief_meshes[kind]=mesh
    var node = MeshInstance3D.new();node.name="OwnerPhotoRaised"+kind.capitalize();node.mesh=relief_meshes[kind];node.position=p;node.rotation.y=yaw;add_child(node)

func _railway() -> void:
    var detail = preload("res://modules/stations/mihalovo/track_detail.gd").new()
    detail.name="StationBaseDetailedTracks";detail.start_z=track_min_z;detail.finish_z=track_max_z;add_child(detail)
    for direction in [-1.0,1.0]:
        var end = ZA if direction<0.0 else ZB
        for tx in [0.992,-11.732]:
            var length = 10.0
            _solid(Vector3(3.85,0.20,length),Vector3(float(tx),4.65,end+direction*length*0.5),navy)
            for side in [-1.0,1.0]:
                _solid(Vector3(.22,5.10,length),Vector3(float(tx)+side*1.96,2.0,end+direction*length*.5),wall_dark)
                for h in [0.7,1.1,1.65,2.1]:rod(Vector3(float(tx)+side*1.82,float(h),end),Vector3(float(tx)+side*1.82,float(h),end+direction*length),0.017,black)
                for i in range(12):box(Vector3(0.025,0.55,0.06),Vector3(float(tx)+side*1.84,1.65,end+direction*(float(i)+0.5)*0.8),metal)

func _exit_sign(stair: Dictionary) -> void:
    var data: Dictionary=navigation.exit_signs
    var direction = float(stair.direction)
    var width = float(data.width_m);var height = float(data.height_m)
    var mount_y = float(data.mount_y_m)
    var stem = float(data.suspension_m)
    var p = Vector3(CX,mount_y-stem-(height+0.08)*0.5,float(stair.start_z_m)-direction*(float(data.lower_tread_offset_m)+float(north_finish.sign_setback_extra_m)))
    box(Vector3(0.12,height+0.08,width+0.08),p,metal)
    var lower = p.y+(height+0.08)*0.5
    for offset in [-0.35,0.35]:
        var z = p.z+float(offset)*width
        rod(Vector3(p.x,lower,z),Vector3(p.x,mount_y,z),0.018,metal)
        box(Vector3(0.12,0.04,0.12),Vector3(p.x,mount_y+0.02,z),metal)
    for face in [-1.0,1.0]:
        var file = str(navigation.exit_files.right if direction*face<0.0 else navigation.exit_files.left)
        picture(file,Vector2(width,height),p+Vector3(face*0.067,0,0),face*PI/2.0)

func _equipment() -> void:
    for side in [-1.0,1.0]:
        for direction in [-1.0,1.0]:
            var z = (ZA+1.3) if direction<0.0 else (ZB-1.3)
            var p = Vector3(CX+side*4.12,4.65,z)
            box(Vector3(0.17,0.12,0.28),p,cream)
            sphere(Vector3(0.06,0.06,0.025),p+Vector3(0,0,-direction*0.15),black)
    for z in [6.0,24.0,43.0,62.0,81.0]:
        var p = Vector3(CX+3.95,FY+0.012,float(z))
        _round(0.18,0.018,p,metal)
        rod(p+Vector3(-0.05,0.015,0),p+Vector3(0.05,0.015,0),0.008,black)
    var infrastructure = get_node("StationInfrastructure")
    for child in infrastructure.get_children():
        if child is Node3D and "Portal" in str(child.name):child.position.y=5.05


func _driver_mirrors() -> void:
    # Only the two cab/head stopping ends, never the trailing end of either track.
    var data: Dictionary=layout.driver_equipment
    var previous = construction_transform
    var frame = _material(Color("#d8dcd5"),0.25,0.31)
    for pose in data.mirrors:
        var root = Node3D.new()
        root.name="HeadDriverMirrorTrack%d" % int(pose.engine_track)
        root.position=Vector3(CX+float(pose.side)*float(data.platform_offset_x_m),FY+float(data.height_above_platform_m),float(pose.z_m))
        var side: float=float(pose.side)
        root.position.z=(ZA+1.0 if side>0.0 else ZB-1.0)
        _tz_aim_mirror(root,side)
        root.set_meta("passenger_path",int(pose.passenger_path))
        root.set_meta("head_only",true)
        add_child(root)
        var surface = MeshInstance3D.new()
        surface.name="ReflectingSurface"
        surface.set_script(preload("res://modules/stations/mihalovo/driver_mirrors.gd"))
        var mesh = QuadMesh.new();mesh.size=Vector2(0.57,1.50)
        surface.mesh=mesh;surface.position.z=0.031
        surface.set_meta("mirror_size",mesh.size);root.add_child(surface)
        # Frame, case and post remain native transferable meshes, independent of the reflection adapter.
        construction_transform=previous*root.transform
        box(Vector3(0.60,1.56,0.045),Vector3.ZERO,frame)
        var outline: Array[Vector3]=[]
        for corner in range(4):
            var c = Vector2(0.22*(1.0 if corner in [0,3] else -1.0),0.70*(1.0 if corner in [0,1] else -1.0))
            for i in range(9):
                var a = float(corner)*PI/2.0+float(i)*PI/16.0
                outline.append(Vector3(c.x+0.08*cos(a),c.y+0.08*sin(a),0.033))
        for i in range(outline.size()):
            rod(outline[i],outline[(i+1)%outline.size()],0.025,frame)
        rod(Vector3(0,-1.34,-0.04),Vector3(0,-0.65,-0.04),0.032,metal)
        box(Vector3(0.18,0.06,0.22),Vector3(0,-1.39,-0.04),metal)
        construction_transform=previous

func _anchors() -> void:
    var anchors = get_node("PassengerAnchors")
    for stair in layout.stairs:
        var marker = Marker3D.new();marker.name="StairNorth" if str(stair.id)=="north" else "StairSouth"
        marker.position=Vector3(CX,FY,float(stair.start_z_m)-float(stair.direction));anchors.add_child(marker)
        for side in [-1.0,1.0]:
            var bypass = Marker3D.new();bypass.name=marker.name+("LeftBypass" if side<0.0 else "RightBypass")
            bypass.position=Vector3(CX+side*4.05,FY,float(stair.start_z_m)+float(stair.direction)*4.0);anchors.add_child(bypass)
    var lift_point = Marker3D.new();lift_point.name="LiftApproach";lift_point.position=Vector3(CX+float(layout.lift.width_m)*0.5+0.8,FY,float(layout.lift.centre_z_m));anchors.add_child(lift_point)
    for data in [{"id":"LowerCrossPassageNorth","z":float(layout.lift.centre_z_m)-3.0},{"id":"LowerCrossPassageSouth","z":float(layout.lift.centre_z_m)+3.0}]:
        var point = Marker3D.new();point.name=str(data.id)
        point.position=Vector3(CX,FY,float(data.z));anchors.add_child(point)


# TZ75.6: station-local geometry/equipment; no runtime source construction adapter.
const TZ_CONSIST_LENGTH := 80.72875107237697
const TZ_NOSE_LOCAL_Z := -10.055000305175781
const TZ_CLOCK_Y := 4.15
const TZ_HEADER_FRONT := 0.16
const TZ_PORTAL_HALF := 1.85
const TZ_PORTAL_TOP := 4.55
var _tz_boxes: Array[Dictionary]=[]

func _tz_stop_z(side: float) -> float:
    return ZA+2.10 if side>0.0 else ZB-2.10

func _tz_aim_mirror(root: Node3D,side: float) -> void:
    var direction: float=-side
    var stop: float=_tz_stop_z(side)
    var train_root: float=stop+direction*TZ_NOSE_LOCAL_Z
    var eye:=Vector3((0.992 if side>0.0 else -11.732)-side*.35,2.65,train_root+direction*8.6)
    var target:=Vector3(CX+side*4.45,FY+1.10,ZB-.40 if side>0.0 else ZA+.40)
    var normal: Vector3=((eye-root.position).normalized()+(target-root.position).normalized()).normalized()
    root.basis=Basis.looking_at(-normal,Vector3.UP)
    root.set_meta("active_cab_eye_m",eye)
    root.set_meta("platform_far_target_m",target)

func _tz_collision(label: String,size: Vector3,p: Vector3) -> void:
    var body:=StaticBody3D.new();body.name=label;body.position=p
    var shape:=BoxShape3D.new();shape.size=size
    var collider:=CollisionShape3D.new();collider.shape=shape;body.add_child(collider);add_child(body)
    body.set_meta("portable_collision",{"type":"box","size_m":size,"position_m":p})
    _tz_boxes.append({"id":label,"size_m":[size.x,size.y,size.z],"position_m":[p.x,p.y,p.z]})

func _tz_solid(label: String,size: Vector3,p: Vector3,mat: Material) -> void:
    box(size,p,mat)
    _tz_collision(label,size,p)

func _tz_clocks_and_stops() -> void:
    var infrastructure:=get_node("StationInfrastructure")
    for side in [1.0,-1.0]:
        var track: int=1 if side>0.0 else 2
        var direction: float=-side
        var x: float=.992 if side>0.0 else -11.732
        var portal: float=ZA if side>0.0 else ZB
        var clock:=infrastructure.get_node("Track1Portal1Clock" if side>0.0 else "Track2Portal2Clock") as Node3D
        clock.position=Vector3(x,TZ_CLOCK_Y,portal-direction*(TZ_HEADER_FRONT+.09))
        clock.rotation.y=0.0 if side>0.0 else PI
        clock.set_meta("mount","track_vault_hangers");clock.set_meta("head_only",true)
        for dx in [-.82,.82]:
            box(Vector3(.055,.085,.020),Vector3(x+float(dx),TZ_CLOCK_Y,portal-direction*(TZ_HEADER_FRONT+.0075)),metal)
            var data: Dictionary=layout.track_vault
            var roof_x = absf(x+float(dx)-CX)
            var angle = acos(clampf((roof_x-float(data.edge_x_m))/(float(data.wall_x_m)-float(data.edge_x_m)),0.0,1.0))
            var head_y = _track_hood(side,angle).y
            rod(Vector3(x+float(dx),TZ_CLOCK_Y+0.23,clock.position.z),Vector3(x+float(dx),head_y,clock.position.z),0.018,metal)
        var stop: float=_tz_stop_z(side)
        var chalk:=_material(Color("#e9ebe5"),0.0,.76)
        var ink:=_material(Color("#202321"),0.0,.78)
        # Keep rail crowns unobstructed; paint bed spans clear of both rail feet.
        for span in [Vector2(-1.36,-.950),Vector2(-.670,.670),Vector2(.950,1.36)]:
            for i in range(10):
                var a: float=lerpf(span.x,span.y,float(i)/10.0)
                var b: float=lerpf(span.x,span.y,float(i+1)/10.0)
                box(Vector3(b-a,.025,.18),Vector3(x+(a+b)*.5,-.158,stop),chalk if i%2==0 else ink)
        for i in range(16):
            box(Vector3(.045,.12,.20),Vector3(CX+side*TZ_STOP_WALL_X,.45+(float(i)+.5)*.12,stop),chalk if i%2==0 else ink)
        var marker:=Marker3D.new();marker.name="Track%dNoseStop" % track
        marker.position=Vector3(x,0,stop);marker.rotation.y=PI if direction<0.0 else 0.0
        marker.set_meta("travel_direction_z",direction);marker.set_meta("train_length_m",TZ_CONSIST_LENGTH)
        marker.set_meta("train_root_stop_z",stop+direction*TZ_NOSE_LOCAL_Z)
        marker.set_meta("tail_z",stop-direction*TZ_CONSIST_LENGTH)
        get_node("Connections").add_child(marker)
        var old:=get_node("PassengerAnchors").get_node_or_null("V106StopTrack"+str(track)) as Node3D
        if old!=null:
            old.position=Vector3(x,0,stop+direction*TZ_NOSE_LOCAL_Z)
            old.rotation.y=marker.rotation.y
            old.set_meta("nose_stop_z",stop);old.set_meta("train_root_stop_z",old.position.z)

func _tz_foundation(finish: Material) -> void:
    var height: float=FY-.20+.55
    _tz_solid("PlatformFoundation",Vector3(10,height,ZB-ZA),Vector3(CX,(FY-.20-.55)*.5,MID),finish)
    var source:=load(TZ_TRACK_SCRIPT).new() as Node3D
    var ballast: Material=source.call("_grain",Color("#383b38"),false)
    source.free()
    for x in [.992,-11.732]:
        _tz_collision("TrackBedFoundation",Vector3(3.18,.22,ZB-ZA),Vector3(float(x),-.44,MID))
    for side in [-1.0,1.0]:
        _tz_solid("TrackOuterShoulder",Vector3(.483,.22,ZB-ZA),Vector3(CX+side*8.1935,-.44,MID),ballast)
        _tz_solid("TrackWallFoot",Vector3(.25,.55,ZB-ZA),Vector3(CX+side*8.56,-.275,MID),finish)

func _tz_roof_strip(a: Vector3,b: Vector3,c: Vector3,d: Vector3,mat: Material,offset: Vector3=Vector3(0,.16,0),hint: Vector3=Vector3.DOWN) -> void:
    # Same original interior profile, with a 160 mm back and closed perimeter.
    var up: Vector3=offset
    var faces: Array=[ [a,b,c,d], [a+up,d+up,c+up,b+up],
        [a,b,b+up,a+up], [b,c,c+up,b+up],
        [c,d,d+up,c+up], [d,a,a+up,d+up] ]
    var triangles:=PackedVector3Array()
    for face_index in range(faces.size()):
        var face: Array=faces[face_index]
        quad(face[0],face[1],face[2],face[3],mat,hint if face_index==0 else -hint if face_index==1 else Vector3.ZERO)
        for index in [0,2,1,0,3,2]: triangles.append(face[index])
    _roof_collision_faces.append_array(triangles)

func _finish_roof_collision() -> void:
    # One native static shape preserves the panel cutouts, without thousands of bodies.
    if _roof_collision_faces.is_empty():return
    var shape:=ConcavePolygonShape3D.new()
    shape.set_faces(_roof_collision_faces);shape.backface_collision=true
    var body:=StaticBody3D.new();body.name="RoofProfileCollision"
    var collider:=CollisionShape3D.new();collider.shape=shape;body.add_child(collider);add_child(body)
    body.set_meta("portable_collision",{"type":"static_trimesh","faces_m":_roof_collision_faces})
    _roof_collision_faces=PackedVector3Array()

const TZ_TRACK_SCRIPT := "res://modules/stations/mihalovo/track_detail.gd"
const TZ_STOP_WALL_X := 8.20

func _tz_integrity() -> void:
    _tz_foundation(wall_dark)
    for side in [-1.0,1.0]:
        # Backing is behind the original cream panels and rounded wall return.
        _tz_solid("TrackWallBacking",Vector3(.12,6.38,105),Vector3(CX+side*8.68,2.64,MID),north_marble)
        # Convex slatted returns now join the soffit without the former vertical closure.
    for stair in layout.stairs:
        var start: float=float(stair.start_z_m)
        var direction: float=float(stair.direction)
        var width: float=float(layout.stair_geometry.width_m)
        var run: float=float(layout.stair_geometry.run_m)
        var half: int=int(layout.stair_geometry.steps/2)
        var landing: float=float(layout.stair_geometry.landing_m)
        var y: float=FY+float(half)*float(layout.stair_geometry.rise_m)-.20
        var z: float=start+direction*((float(half)-.5)*run+landing*.5)
        _tz_solid("MidLandingFoundation",Vector3(width,y-FY,landing),Vector3(CX,(y+FY)*.5,z),stair_stone)
        # Retain both real cross-passages beneath the COMMON upper landing.
        # Only the existing thick stair-cheek skins get their missing edge caps.
        var length: float=float(layout.stair_side_openings.cheek_length_m)
        var wall_top: float=UPPER_ROOF-.12
        for side in [-1.0,1.0]:
            var x: float=CX+side*(width*.5+.105)
            _tz_solid("StairCheekHead",Vector3(.17,.12,length),Vector3(x,UPPER_ROOF-.06,start+direction*length*.5),north_marble)
            var face_z = start
            quad(Vector3(x-.085,FY,face_z),Vector3(x+.085,FY,face_z),Vector3(x+.085,wall_top,face_z),Vector3(x-.085,wall_top,face_z),north_marble)

    for end in [ZA,ZB]:
        for side in [-1.0,1.0]:
            _tz_solid("PortalOuterReturn",Vector3(.158,CENTRAL_ROOF+.55,.32),Vector3(CX+side*8.541,(CENTRAL_ROOF-.55)*.5,float(end)),north_marble)
            _two_tone_box(Vector3(.075,CENTRAL_ROOF-FY,.32),Vector3(CX+side*4.2245,(CENTRAL_ROOF+FY)*.5,float(end)))


func _panel_light_rectangle(z0: float,z1: float,y: float) -> void:
    var half = float(layout.photo_details.light_frame_width_m)*0.5
    for side in [-1.0,1.0]:
        _framed_light_edge(Vector3(CX+side*half,y,z0),Vector3(CX+side*half,y,z1),int(layout.photo_details.long_edge_lamps))
    for z in [z0,z1]:
        _framed_light_edge(Vector3(CX-half,y,float(z)),Vector3(CX+half,y,float(z)),int(layout.photo_details.short_edge_lamps))

func _framed_light_edge(a: Vector3,b: Vector3,count: int) -> void:
    var delta = b-a
    var length = delta.length()
    var pitch = length/float(count)
    var gap = float(layout.photo_details.unlit_white_panel_gap_m)
    var basis = Basis(Vector3.UP,atan2(delta.x,delta.z))
    # Continuous white casing includes genuinely non-emitting white couplers/corners.
    box(Vector3(0.18,0.07,length),a.lerp(b,0.5)+Vector3(0,0.025,0),lamp_case,basis)
    for i in range(count):
        var centre = a+delta.normalized()*((float(i)+0.5)*pitch)
        box(Vector3(0.12,0.025,pitch-gap),centre,glow,basis)
    if maxf(a.y,b.y)<UPPER:
        _floor_emitters.append({"a":a,"b":b,"origin":a,"width":0.12,"pitch":pitch,"half_gap":gap*0.5})

func _lift_landing_door(level: float) -> void:
    var pivot = Vector3(CX,0,float(layout.lift.centre_z_m))
    var previous = construction_transform
    var rotation = Basis(Vector3.UP,-PI*0.5)
    construction_transform=previous*Transform3D(rotation,pivot-rotation*pivot)
    var front = float(layout.lift.centre_z_m)-float(layout.lift.width_m)*0.5-0.016
    # Local -Z becomes +X: both cream landing doors face the track-side platform.
    for side in [-1.0,1.0]:
        box(Vector3(0.15,2.45,0.16),Vector3(CX+side*0.78,level+1.225,front-0.045),lift_beige)
        box(Vector3(0.691,2.23,0.032),Vector3(CX+side*0.351,level+1.13,front-0.132),lift_beige)
        box(Vector3(0.012,2.23,0.007),Vector3(CX+side*0.702,level+1.13,front-0.153),metal)
    box(Vector3(1.70,0.28,0.17),Vector3(CX,level+2.45,front-0.05),lift_beige)
    box(Vector3(0.010,2.22,0.008),Vector3(CX,level+1.13,front-0.155),black)
    box(Vector3(1.55,0.025,0.24),Vector3(CX,level+0.013,front-0.13),metal)
    for dx in [-0.06,0.0,0.06]:
        box(Vector3(1.42,0.006,0.007),Vector3(CX,level+0.029,front-0.13+float(dx)),joint)
    box(Vector3(1.44,0.012,0.025),Vector3(CX,level+0.032,front-0.25),yellow)
    picture("lift_accessibility.svg",Vector2(0.89,0.16),Vector3(CX,level+2.46,front-0.143),PI)
    box(Vector3(0.15,0.37,0.040),Vector3(CX+1.01,level+1.12,front-0.035),metal)
    for h in [1.03,1.18]:
        sphere(Vector3(0.030,0.030,0.012),Vector3(CX+1.01,level+float(h),front-0.062),black)
        sphere(Vector3(0.015,0.015,0.006),Vector3(CX+1.01,level+float(h),front-0.071),glow)
    picture("lift_accessibility.svg",Vector2(0.22,0.065),Vector3(CX+1.01,level+1.46,front-0.06),PI)
    box(Vector3(0.23,0.11,0.016),Vector3(CX,level+2.78,front-0.032),black)
    var indicator = _material(Color("#e05248"),0.0,0.4)
    indicator.emission_enabled=true;indicator.emission=Color("#e05248");indicator.emission_energy_multiplier=0.25
    for i in range(3):box(Vector3(0.012,0.055,0.008),Vector3(CX-0.035+float(i)*0.035,level+2.78,front-0.045),indicator)
    construction_transform=previous
    _lift_railings(level)

func _lift_railings(level: float) -> void:
    var z = float(layout.lift.centre_z_m)
    var width = float(layout.lift.width_m);var length = float(layout.lift.length_m)
    var left = CX-width*0.5-0.14;var right = CX+width*0.5+0.14
    var near = z-length*0.5-0.08;var far = z+length*0.5+0.08
    for h in [0.72,0.91]:
        var y = level+float(h)
        rod(Vector3(left,y,near),Vector3(left,y,far),0.030,metal)
        for zz in [near,far]:rod(Vector3(left,y,float(zz)),Vector3(right,y,float(zz)),0.030,metal)
        # Leave the actual +X doorway clear; do not retain the old longitudinal opening.
        rod(Vector3(right,y,near),Vector3(right,y,z-0.90),0.030,metal)
        rod(Vector3(right,y,z+0.90),Vector3(right,y,far),0.030,metal)
    for side in [-1.0,1.0]:
        for dz in [-1.10,1.10]:
            rod(Vector3(CX+side*(width*0.5+0.02),level+0.72,z+float(dz)),Vector3(CX+side*(width*0.5+0.14),level+0.72,z+float(dz)),0.016,metal)

func _two_tone_box(size: Vector3,p: Vector3) -> void:
    var lo = p.y-size.y*0.5;var hi = p.y+size.y*0.5
    var boundary = FY+float(layout.photo_details.plant_lower_height_m)
    var lower_top = minf(hi,boundary)
    if lower_top>lo:_solid(Vector3(size.x,lower_top-lo,size.z),Vector3(p.x,(lo+lower_top)*0.5,p.z),platform_wall_stone)
    var upper_bottom = maxf(lo,boundary)
    if hi>upper_bottom:_solid(Vector3(size.x,hi-upper_bottom,size.z),Vector3(p.x,(upper_bottom+hi)*0.5,p.z),platform_wall_finish)

func _service_door(foot: Vector3,yaw: float,finish: Material,passable: bool) -> void:
    finish=platform_door_finish if finish==lift_beige else platform_end_door_finish
    var basis = Basis(Vector3.UP,yaw)
    # A recessed leaf, full jambs, visible hinges, lever, lock and threshold.
    box(Vector3(1.15,2.22,0.035),foot+basis*Vector3(0,1.11,0),black,basis)
    box(Vector3(1.035,2.12,0.045),foot+basis*Vector3(0,1.075,0.028),finish,basis)
    box(Vector3(0.93,1.95,0.012),foot+basis*Vector3(0,1.075,0.058),finish,basis)
    for side in [-1.0,1.0]:
        box(Vector3(0.065,2.24,0.10),foot+basis*Vector3(side*0.57,1.12,0.02),finish,basis)
    box(Vector3(1.205,0.065,0.10),foot+basis*Vector3(0,2.24,0.02),finish,basis)
    box(Vector3(1.17,0.018,0.16),foot+basis*Vector3(0,0.014,0.02),metal,basis)
    for h in [0.39,1.75]:
        cylinder(0.017,0.11,foot+basis*Vector3(-0.49,float(h),0.070),metal)
    var lever = foot+basis*Vector3(0.38,1.03,0.10)
    box(Vector3(0.05,0.15,0.018),foot+basis*Vector3(0.40,1.00,0.065),metal,basis)
    rod(lever,lever+basis*Vector3(-0.13,0,0),0.017,metal)
    sphere(Vector3(0.018,0.018,0.009),foot+basis*Vector3(0.40,0.94,0.080),black)
    if passable:
        var marker = Marker3D.new();marker.name="SecretTechnicalRoomDoor"
        marker.transform=Transform3D(basis,foot)
        marker.set_meta("pass_through_leaf",true)
        marker.set_meta("clear_width_m",float(layout.photo_details.secret_room.clear_door_width_m))
        marker.set_meta("room","NorthTechnicalRoom")
        get_node("PassengerAnchors").add_child(marker)

func _hollow_technical_room(room: Dictionary) -> void:
    var data: Dictionary=layout.photo_details.secret_room
    var w = float(room.width_m);var back = float(data.back_z_m);var front = float(room.z_max_m)
    var z0 = float(room.z_min_m);var door_z = float(data.entry_z_m)
    var half_gap = float(data.clear_door_width_m)*0.5
    var door_height = float(data.clear_door_height_m)
    # Original rear volume retained; only one real front chamber is made hollow.
    _two_tone_box(Vector3(w,CENTRAL_ROOF-FY,back-z0),Vector3(CX,(CENTRAL_ROOF+FY)*0.5,(back+z0)*0.5))
    _two_tone_box(Vector3(w,CENTRAL_ROOF-FY,0.22),Vector3(CX,(CENTRAL_ROOF+FY)*0.5,front-0.11))
    _two_tone_box(Vector3(0.22,CENTRAL_ROOF-FY,front-back),Vector3(CX-w*0.5+0.11,(CENTRAL_ROOF+FY)*0.5,(front+back)*0.5))
    var x = CX+w*0.5-0.11
    for span in [[back,door_z-half_gap],[door_z+half_gap,front]]:
        _two_tone_box(Vector3(0.22,CENTRAL_ROOF-FY,float(span[1])-float(span[0])),Vector3(x,(CENTRAL_ROOF+FY)*0.5,(float(span[0])+float(span[1]))*0.5))
    _two_tone_box(Vector3(0.22,CENTRAL_ROOF-FY-door_height,half_gap*2.0),Vector3(x,(CENTRAL_ROOF+FY+door_height)*0.5,door_z))
    var ceiling_y = FY+float(data.interior_ceiling_above_platform_m)
    _solid(Vector3(w-0.42,0.14,front-back-0.2),Vector3(CX,ceiling_y+0.07,(front+back)*0.5),north_ceiling)
    box(Vector3(w-0.44,0.012,front-back-0.23),Vector3(CX,FY+0.012,(front+back)*0.5),north_floor)
    # Independent static switchgear, meters, service pipes and a cable tray.
    var paint = _material(Color("#6b7478"),0.28,0.48)
    var meter = _material(Color("#20332b"),0.12,0.3)
    for i in range(3):
        var zz = back+1.4+float(i)*1.1
        var xx = CX-w*0.5+0.53
        _solid(Vector3(0.53,2.13,0.84),Vector3(xx,FY+1.065,zz),paint)
        box(Vector3(0.025,1.94,0.73),Vector3(xx+0.28,FY+1.09,zz),metal)
        box(Vector3(0.018,0.24,0.44),Vector3(xx+0.30,FY+1.60,zz),meter)
        for k in range(4):
            sphere(Vector3(0.016,0.025,0.025),Vector3(xx+0.32,FY+1.24,zz-0.24+float(k)*0.16),yellow if k==0 else black)
        rod(Vector3(xx+0.32,FY+0.83,zz+0.22),Vector3(xx+0.32,FY+1.03,zz+0.22),0.012,metal)
        for k in range(6):box(Vector3(0.012,0.009,0.42),Vector3(xx+0.31,FY+0.27+float(k)*0.05,zz),black)
    for dx in [-0.60,0.0]:
        var xpipe = CX+float(dx)
        rod(Vector3(xpipe,ceiling_y-0.23,back+0.35),Vector3(xpipe,ceiling_y-0.23,front-0.35),0.055,paint)
        for zz in [back+1.0,back+3.0,back+5.0,front-0.5]:
            rod(Vector3(xpipe,ceiling_y-0.23,float(zz)),Vector3(xpipe,ceiling_y,float(zz)),0.014,metal)
    var console = Vector3(CX+1.15,FY+0.76,back+1.45)
    _solid(Vector3(0.90,1.30,0.66),console-Vector3(0,0.11,0),paint)
    var console_basis = Basis(Vector3.RIGHT,-0.22)
    box(Vector3(0.98,0.10,0.76),console+Vector3(0,0.62,0),metal,console_basis)
    box(Vector3(0.45,0.012,0.27),console+Vector3(-0.15,0.69,0),meter,console_basis)
    for i in range(3):sphere(Vector3(0.038,0.018,0.038),console+Vector3(0.30,0.68,-0.18+float(i)*0.16),yellow if i==0 else black)
    box(Vector3(1.05,0.32,0.022),Vector3(CX,FY+2.82,front-0.122),black)
    for i in range(6):box(Vector3(1.02,0.015,0.028),Vector3(CX,FY+2.69+float(i)*0.05,front-0.141),metal)
    box(Vector3(0.40,0.055,front-back-0.6),Vector3(CX+1.22,ceiling_y-0.16,(front+back)*0.5),metal)
    for zz in [back+2.1,back+5.6]:
        box(Vector3(1.5,0.08,0.22),Vector3(CX+0.35,ceiling_y-0.09,float(zz)),lamp_case)
        box(Vector3(1.38,0.025,0.15),Vector3(CX+0.35,ceiling_y-0.145,float(zz)),glow)
        _lamp(Vector3(CX+0.45,ceiling_y-0.30,float(zz)),0.95,4.8)
    # Large retained project graffiti, copied locally so this PCK stays independent.
    picture(str(data.graffiti),Vector2(3.2,2.13),Vector3(CX,FY+1.65,back+0.016),0.0)
    var room_marker = Marker3D.new();room_marker.name="NorthTechnicalRoomInterior"
    room_marker.position=Vector3(CX+0.7,FY,door_z);get_node("PassengerAnchors").add_child(room_marker)

func _lift_bay_service_walls() -> void:
    var width = float(layout.stair_geometry.width_m)+0.38
    for data in layout.photo_details.lower_bay_walls:
        var z = float(data.z_m);var direction = float(data.direction)
        # Full-thickness stone closes the old end skin and removes dangling tile strips.
        _solid(Vector3(width,CENTRAL_ROOF-FY,0.22),Vector3(CX,(CENTRAL_ROOF+FY)*0.5,z),platform_wall_stone)
        var yaw = 0.0 if direction>0.0 else PI
        for x in data.doors_x_m:
            _service_door(Vector3(CX+float(x),FY,z+direction*0.13),yaw,lift_beige,false)
        for x in [-1.45,1.45]:
            var centre = Vector3(CX+float(x),FY+4.04,z+direction*0.132)
            box(Vector3(1.28,0.34,0.025),centre,black)
            for i in range(7):box(Vector3(1.25,0.014,0.035),centre+Vector3(0,-0.14+float(i)*0.045,direction*0.018),metal)
        for i in range(1,int(width/0.6)+1):
            var x = CX-width*0.5+float(i)*0.6
            # Above door heads only; no joint line is drawn over a door leaf.
            box(Vector3(0.004,CENTRAL_ROOF-FY-2.32,0.005),Vector3(x,(CENTRAL_ROOF+FY+2.32)*0.5,z+direction*0.115),joint)




func _upper_landing_slab(z0: float,z1: float) -> void:
    var left = CX-2.98;var right = CX+2.98
    var bottom = UPPER-0.22
    var a = Vector3(left,bottom,z0);var b = Vector3(right,bottom,z0)
    var c = Vector3(right,bottom,z1);var d = Vector3(left,bottom,z1)
    var rise = Vector3(0,0.22,0)
    quad(a,b,c,d,roof_black,Vector3.DOWN)
    quad(a+rise,d+rise,c+rise,b+rise,floor_light,Vector3.UP)
    for edge in [[a,b],[b,c],[c,d],[d,a]]:
        quad(edge[0],edge[1],edge[1]+rise,edge[0]+rise,north_marble)
    _collision_box(Vector3(5.96,0.22,z1-z0),Vector3(CX,UPPER-0.11,(z0+z1)*0.5))

func _upper_photo_lighting() -> void:
    var data: Dictionary=layout.photo_details.upper_lighting
    var y = UPPER_ROOF-0.16
    for span in data.longitudinal_spans_z_m:
        var z0 = float(span[0]);var z1 = float(span[1])
        var count = maxi(1,int(ceilf((z1-z0)/float(data.nominal_panel_pitch_m))))
        # Three rows form two adjoining narrow rectangles, as seen looking up the stairs.
        for x in data.row_offsets_x_m:
            _framed_light_edge(Vector3(CX+float(x),y,z0),Vector3(CX+float(x),y,z1),count)
        for z in [z0,z1]:
            for i in range(2):
                _framed_light_edge(Vector3(CX+float(data.row_offsets_x_m[i]),y,float(z)),Vector3(CX+float(data.row_offsets_x_m[i+1]),y,float(z)),1)
