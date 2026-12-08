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
    burgundy=_material(Color("#302231"),0.28,0.25)
    yellow=_material(Color("#dfba39"),0.0,0.65)
    joint=_material(Color("#87877e"),0.15,0.65)
    lamp_case=_material(Color("#deddd1"),0.18,0.40)
    glass=_material(Color(0.17,0.23,0.25,0.48),0.14,0.09)
    glass.transparency=BaseMaterial3D.TRANSPARENCY_ALPHA
    glass.cull_mode=BaseMaterial3D.CULL_DISABLED
    glass.metallic_specular=0.85
    _north_materials()
    _platform();_track_walls();_roof()
    # Explicit supports, rather than columns continuing through the terminal side passages.
    for data in layout.columns:
        if str(data.kind)=="round":
            _column(float(data.offset_x_m),float(data.z_m))
        else:
            _oval_column(data)
    for z in layout.benches_z_m:_bench(float(z))
    for stair in layout.stairs:_stair_node(stair)
    _lift();_service_core();_mezzanine();_railway();_equipment();_driver_mirrors();_anchors()
    _tz_integrity();_tz_clocks_and_stops()
    flush()
    _start_floor_reflections()

# Owner 9078.mp4 (455 decoded frames) and 11874: only the north terminal/stair bay.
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

func _is_north(z: float) -> bool:
    return z<float(north_finish.end_z_m)

# Split long visible finishes at the authored boundary; no second-half material mutation.
func _finish_box(size: Vector3,p: Vector3,original: Material,replacement: Material) -> void:
    var boundary = float(north_finish.end_z_m)
    var lo = p.z-size.z*0.5;var hi = p.z+size.z*0.5
    if lo<boundary:
        var end = minf(hi,boundary)
        box(Vector3(size.x,size.y,end-lo),Vector3(p.x,p.y,(lo+end)*0.5),replacement)
    if hi>boundary:
        var start = maxf(lo,boundary)
        box(Vector3(size.x,size.y,hi-start),Vector3(p.x,p.y,(start+hi)*0.5),original)

func _polished_granite(file: String,roughness: float) -> ShaderMaterial:
    var material := ShaderMaterial.new()
    material.shader=preload("res://modules/stations/mihalovo/art/polished_floor.gdshader")
    material.set_shader_parameter("grain_map",load(ART+file))
    material.set_shader_parameter("stone_roughness",roughness)
    material.set_shader_parameter("floor_y",FY)
    material.set_shader_parameter("module_inverse",global_transform.affine_inverse())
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
    reflection.set("north_end_z",float(north_finish.end_z_m))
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
    _finish_box(Vector3(10,0.2,105),Vector3(CX,FY-0.1,MID),floor_light,north_floor)
    _collision_box(Vector3(10,0.2,105),Vector3(CX,FY-0.1,MID))
    for row in range(175):
        for col in range(16):
            _finish_box(Vector3(0.5993,0.009,0.5993),Vector3(CX-4.8+(float(col)+0.5)*0.6,FY+0.008,ZA+(float(row)+0.5)*0.6),floor_light,north_floor)
    # Broad triangular grey-granite fields are geometry; the material contains only stone grain.
    for z in layout.benches_z_m:
        if _is_north(float(z)):continue
        var y = FY+0.023
        triangle(Vector3(CX-2.85,y,float(z)-2.6),Vector3(CX+2.85,y,float(z)-2.6),Vector3(CX+2.85,y,float(z)+2.6),floor_dark,Vector3.UP)
        triangle(Vector3(CX-2.0,y+0.003,float(z)-1.9),Vector3(CX+0.4,y+0.003,float(z)-1.9),Vector3(CX+0.4,y+0.003,float(z)+0.15),floor_light,Vector3.UP)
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

func _north_floor_pattern() -> void:
    var y = FY+0.023
    var front = float(north_finish.plant_front_z_m)
    var field_end = float(north_finish.square_field_end_z_m)
    box(Vector3(6.90,0.012,field_end-front),Vector3(CX,y,(front+field_end)*0.5),north_dark)
    for x in [-2.10,-0.72,0.72,2.10]:
        box(Vector3(0.56,0.014,0.56),Vector3(CX+float(x),y+0.004,front+1.12),north_floor)
    for i in range(5):
        box(Vector3(0.065,0.016,0.22),Vector3(CX,y+0.006,front+0.18+float(i)*0.47),north_floor)
    # Exactly two separate dark triangles. Coordinates are explicit, not bench-derived.
    for field in north_finish.floor_triangles:
        var points: Array=field.dark_xz_m
        var inset: Array=field.light_xz_m
        triangle(Vector3(CX+float(points[0][0]),y,float(points[0][1])),Vector3(CX+float(points[1][0]),y,float(points[1][1])),Vector3(CX+float(points[2][0]),y,float(points[2][1])),north_dark,Vector3.UP)
        triangle(Vector3(CX+float(inset[0][0]),y+0.003,float(inset[0][1])),Vector3(CX+float(inset[1][0]),y+0.003,float(inset[1][1])),Vector3(CX+float(inset[2][0]),y+0.003,float(inset[2][1])),north_floor,Vector3.UP)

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
                for span in [[z-0.416,minf(z+0.416,float(north_finish.end_z_m)),north_cream],[maxf(z-0.416,float(north_finish.end_z_m)),z+0.416,track_panel]]:
                    if float(span[1])<=float(span[0]):continue
                    quad(Vector3(x0,y0,float(span[0])),Vector3(x1,y1,float(span[0])),Vector3(x1,y1,float(span[1])),Vector3(x0,y0,float(span[1])),span[2],Vector3(-side,0,0))
            box(Vector3(0.025,2.31,0.008),Vector3(x-side*0.09,2.655,z-0.417),joint)
        box(Vector3(0.26,0.60,105),Vector3(x-side*0.08,4.11,MID),track_header)
        for z in [-3.0,16.0,35.0,54.0,73.0,88.0]:
            _relief("name",Vector2(3.35,0.53),Vector3(x-side*0.15,2.78,float(z)),-side*PI/2.0)
        for z in [6.5,25.5,44.5,63.5,82.5]:
            picture(str(navigation.wall_routes.positive_x.file if side>0.0 else navigation.wall_routes.negative_x.file),Vector2(3.85,0.79),Vector3(x-side*0.17,2.86,float(z)),-side*PI/2.0,true)
        # Bright uninterrupted wall light; short opaque end caps separate tubes.
        _light_strip(Vector3(x-side*0.22,4.46,ZA),Vector3(x-side*0.22,4.46,ZB),0.14)
        for z in range(66):box(Vector3(0.23,0.10,0.08),Vector3(x-side*0.22,4.46,ZA+float(z)*1.60),metal)
        for j in range(24):
            var a = float(j)*PI/48.0;var b = float(j+1)*PI/48.0
            var xa = CX+side*(7.35+1.20*sin(a));var xb = CX+side*(7.35+1.20*sin(b))
            var ya = 4.45+1.20*cos(a);var yb = 4.45+1.20*cos(b)
            for span in [[ZA,float(north_finish.end_z_m),north_cream],[float(north_finish.end_z_m),ZB,cream]]:
                _tz_roof_strip(Vector3(xa,ya,float(span[0])),Vector3(xb,yb,float(span[0])),Vector3(xb,yb,float(span[1])),Vector3(xa,ya,float(span[1])),span[2],Vector3(side*.12,.04,0),Vector3(-side,-1,0))
        for i in range(1051):
            var z = ZA+float(i)*0.10
            for j in range(12):
                var a = float(j)*PI/24.0;var b = float(j+1)*PI/24.0
                rod(Vector3(CX+side*(7.35+1.196*sin(a)),4.45+1.196*cos(a),z),Vector3(CX+side*(7.35+1.196*sin(b)),4.45+1.196*cos(b),z),0.0035,black)

func _roof() -> void:
    for side in [-1.0,1.0]:
        _finish_box(Vector3(4.35,0.18,105),Vector3(CX+side*5.175,SOFFIT+0.09,MID),cream,north_cream)
        for i in range(1051):box(Vector3(4.34,0.008,0.006),Vector3(CX+side*5.175,SOFFIT-0.006,ZA+float(i)*0.1),north_joint if _is_north(ZA+float(i)*0.1) else black)
        _light_strip(Vector3(CX+side*2.98,SOFFIT-0.11,ZA),Vector3(CX+side*2.98,SOFFIT-0.11,ZB),0.12,_first_stair_start())
    # End ceilings stay closed; only the two INWARD central stair holes interrupt the slab.
    var first: Dictionary=layout.stairs[0]
    var second: Dictionary=layout.stairs[1]
    var tread = float(layout.stair_geometry.run_m)
    for interval in [[ZA,float(first.start_z_m)-tread*0.5],[_stair_top(first),_stair_top(second)],[float(second.start_z_m)+tread*0.5,ZB]]:
        var z0 = float(interval[0]);var z1 = float(interval[1])
        if z0==ZA:
            _north_ceiling(z0,z1)
        else:
            box(Vector3(5.96,0.018,z1-z0),Vector3(CX,CENTRAL_ROOF-0.009,(z0+z1)*0.5),navy)
    for data in layout.ceiling_frames:
        if float(data.start_z_m)<_first_stair_start():continue
        _ceiling_frame(float(data.start_z_m),float(data.end_z_m))
    # Small flush discs in the cream side soffits, without adding separate lights.
    for z in layout.column_z_m:
        for side in [-1.0,1.0]:
            cylinder(0.075,0.012,Vector3(CX+side*4.7,SOFFIT-0.012,float(z)+2.0),metal)
            cylinder(0.051,0.014,Vector3(CX+side*4.7,SOFFIT-0.021,float(z)+2.0),lamp_case)
    for i in range(15):
        for side in [-1.0,1.0]:
            var z = ZA+4.0+float(i)*6.85
            _lamp(Vector3(CX+side*2.7,5.18,z),1.10 if _is_north(z) else 0.95,8.3)

func _first_stair_start() -> float:
    return float(layout.stairs[0].start_z_m)-float(layout.stair_geometry.run_m)*0.5

func _north_ceiling(z0: float,z1: float) -> void:
    var radius = CENTRAL_ROOF-SOFFIT
    var half_flat = 2.98-radius
    var light_start = maxf(z0,float(north_finish.plant_front_z_m)+0.10)
    box(Vector3(half_flat*2.0,0.12,z1-z0),Vector3(CX,CENTRAL_ROOF+0.06,(z0+z1)*0.5),north_ceiling)
    # Narrow longitudinal centre spine, with two tube rows, not rectangular light frames.
    box(Vector3(0.36,0.07,z1-z0),Vector3(CX,CENTRAL_ROOF-0.035,(z0+z1)*0.5),north_cream)
    for offset in [-0.11,0.0,0.11]:
        box(Vector3(0.005,0.007,z1-z0),Vector3(CX+float(offset),CENTRAL_ROOF-0.074,(z0+z1)*0.5),north_joint)
    for side in [-1.0,1.0]:
        _light_strip(Vector3(CX+side*0.25,CENTRAL_ROOF-0.105,light_start),Vector3(CX+side*0.25,CENTRAL_ROOF-0.105,z1),0.12)
        _light_strip(Vector3(CX+side*(half_flat-0.08),CENTRAL_ROOF-0.095,light_start),Vector3(CX+side*(half_flat-0.08),CENTRAL_ROOF-0.095,z1),0.12)
        for j in range(24):
            var a = float(j)*PI/48.0;var b = float(j+1)*PI/48.0
            var xa = CX+side*(half_flat+radius*(1.0-cos(a)));var xb = CX+side*(half_flat+radius*(1.0-cos(b)))
            var ya = SOFFIT+radius*(1.0-sin(a));var yb = SOFFIT+radius*(1.0-sin(b))
            _tz_roof_strip(Vector3(xa,ya,z0),Vector3(xb,yb,z0),Vector3(xb,yb,z1),Vector3(xa,ya,z1),north_cream,Vector3(0,0.08,0),Vector3(-side,-1,0))
        for i in range(int(ceilf((z1-z0)/0.10))):
            var z = z0+float(i)*0.10
            for j in range(16):
                var a = float(j)*PI/32.0;var b = float(j+1)*PI/32.0
                rod(Vector3(CX+side*(half_flat+radius*(1.0-cos(a))),SOFFIT+radius*(1.0-sin(a))-0.006,z),Vector3(CX+side*(half_flat+radius*(1.0-cos(b))),SOFFIT+radius*(1.0-sin(b))-0.006,z),0.003,north_joint)
    # A ribbed cross-return closes the niche at the technical front, as on 11874.
    var front = float(north_finish.plant_front_z_m)
    for i in range(6):
        var y = CENTRAL_ROOF-0.12-float(i)*0.085
        box(Vector3(half_flat*2.0,0.078,0.09),Vector3(CX,y,front-0.04),north_cream)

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

func _north_roof_height(x: float,z: float) -> float:
    if z>=_first_stair_start():return SOFFIT
    var radius = CENTRAL_ROOF-SOFFIT
    var rolled_x = absf(x-CX)-(2.98-radius)
    if rolled_x<=0.0:return CENTRAL_ROOF
    if rolled_x>=radius:return SOFFIT
    return CENTRAL_ROOF-sqrt(maxf(0.0,radius*radius-pow(radius-rolled_x,2.0)))

func _north_support_shell(outline: PackedVector2Array,x: float,z: float,y0: float) -> void:
    # Fit the shaft and thin collar to the curved soffit; no floating flat black cap.
    for i in range(outline.size()):
        var a: Vector2=outline[i];var b: Vector2=outline[(i+1)%outline.size()]
        var ya = _north_roof_height(x+a.x,z+a.y)-0.012
        var yb = _north_roof_height(x+b.x,z+b.y)-0.012
        var hint = Vector3(a.x+b.x,0,a.y+b.y)
        quad(Vector3(x+a.x,y0,z+a.y),Vector3(x+b.x,y0,z+b.y),Vector3(x+b.x,yb-0.035,z+b.y),Vector3(x+a.x,ya-0.035,z+a.y),north_cream,hint)
        quad(Vector3(x+a.x,ya-0.035,z+a.y),Vector3(x+b.x,yb-0.035,z+b.y),Vector3(x+b.x,yb,z+b.y),Vector3(x+a.x,ya,z+a.y),metal,hint)
        triangle(Vector3(x,_north_roof_height(x,z)-0.01,z),Vector3(x+a.x,ya,z+a.y),Vector3(x+b.x,yb,z+b.y),north_cream,Vector3.UP)

func _column(offset: float,z: float) -> void:
    var x = CX+offset
    _round(0.53,0.27,Vector3(x,FY+0.135,z),metal)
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
    _capsule_shell(width+0.08,length+0.08,x,z,FY+0.02,FY+0.26,metal)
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
    var local_north = str(stair.id)=="north"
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
            box(Vector3(edge_width,0.017,0.90),Vector3(CX+side*edge_offset,UPPER+0.012,end+0.45),north_dark)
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
    box(Vector3(5.96,UPPER_ROOF-UPPER,0.15),Vector3(CX,(UPPER_ROOF+UPPER)*0.5,art_z),north_ceiling if local_north else navy)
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


func _stair_glass_apron(stair: Dictionary,art_z: float) -> void:
    if str(stair.id)=="north":
        _north_glass_apron(art_z)
        return
    # Four junctions: two glass ends at each of the two stairs, sized from the actual piers.
    var data: Dictionary=layout.stair_glass_junctions
    var body_inner = 2.62
    var head_inner = body_inner-float(data.pier_head_extra_width_m)*0.5
    for support in layout.columns:
        if str(support.kind)=="stair_pier" and absf(float(support.z_m)-float(stair.start_z_m))<0.01:
            body_inner=minf(body_inner,absf(float(support.offset_x_m))-float(support.width_m)*0.5)
            head_inner=minf(head_inner,absf(float(support.offset_x_m))-(float(support.width_m)+float(data.pier_head_extra_width_m))*0.5)
    var clearance = float(data.glass_clearance_m)
    var half_span = head_inner-clearance
    var bottom = UPPER-0.74-1.37*0.5
    var top = bottom+1.37
    var count = int(data.pane_count)
    var joint_gap = float(data.pane_joint_gap_m)
    var pane_width = (half_span*2.0-float(count-1)*joint_gap)/float(count)
    for i in range(count):
        var x = CX-half_span+pane_width*0.5+float(i)*(pane_width+joint_gap)
        _glass_panel(Vector3(x,(bottom+top)*0.5,art_z),Vector2(pane_width,top-bottom),0.0)
    for side in [-1.0,1.0]:
        # Narrow metal termination keeps the glass away from both cream body and black head cap.
        box(Vector3(clearance,top-bottom,0.045),Vector3(CX+side*(half_span+clearance*0.5),(bottom+top)*0.5,art_z),metal)
        # Small return below the head closes the slot between its wider outline and the pier body.
        var shoulder_width = body_inner-head_inner
        _solid(Vector3(shoulder_width,SOFFIT-0.06-bottom,0.20),Vector3(CX+side*(head_inner+shoulder_width*0.5),(bottom+SOFFIT-0.06)*0.5,art_z),cream)
        # Close the opening above each column and its adjoining gallery/soffit, not the stair void.
        var outer = float(data.outer_return_x_m)
        var infill_bottom = SOFFIT+0.09
        var infill_top = UPPER+0.02
        _solid(Vector3(outer-head_inner,infill_top-infill_bottom,0.20),Vector3(CX+side*(outer+head_inner)*0.5,(infill_top+infill_bottom)*0.5,art_z),cream)
        # This lip starts inside the column cap and meets the side ceiling slab.
        var lip_outer = 3.0
        var lip_inner = head_inner-float(data.infill_cover_m)
        _solid(Vector3(lip_outer-lip_inner,0.11,0.20),Vector3(CX+side*(lip_outer+lip_inner)*0.5,SOFFIT+0.035,art_z),cream)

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
        box(Vector3(outer-half_span,UPPER-SOFFIT,0.20),Vector3(CX+side*(outer+half_span)*0.5,(UPPER+SOFFIT)*0.5,z),north_cream)

func _stair_cheek(side: float,direction: float,start: float,width: float) -> void:
    var finish = north_marble if direction>0.0 else wall_marble
    var glazing = north_glass if direction>0.0 else glass
    var x = CX+side*(width*0.5+0.105)
    var opening: Dictionary=layout.stair_side_openings
    var total = float(opening.cheek_length_m)
    var straight = float(opening.flat_run_m)
    var return_run = float(opening.rounded_return_run_m)
    var opening_start = float(opening.start_offset_m)
    var radius = opening_start+straight+return_run
    var cy = FY+float(opening.centre_height_above_platform_m)
    var ry = float(opening.vertical_radius_m)
    var segments = 130
    var wall_top = UPPER_ROOF-0.12
    # Straight platform-facing glazing blends into the rounded stair-side return, not a full oval.
    for i in range(segments):
        var t0 = float(i)*total/float(segments)
        var t1 = float(i+1)*total/float(segments)
        var inside = (t0+t1)*0.5>=opening_start and (t0+t1)*0.5<radius
        var q0 = clampf((t0-opening_start-straight)/return_run,0.0,1.0)
        var q1 = clampf((t1-opening_start-straight)/return_run,0.0,1.0)
        var root0 = sqrt(maxf(0.0,1.0-q0*q0))
        var root1 = sqrt(maxf(0.0,1.0-q1*q1))
        var lo0 = cy-ry*root0;var lo1 = cy-ry*root1
        var hi0 = cy+ry*root0;var hi1 = cy+ry*root1
        var z0 = start+direction*t0;var z1 = start+direction*t1
        for skin in [-1.0,1.0]:
            var xx = x+skin*0.085
            if inside:
                quad(Vector3(xx,FY,z0),Vector3(xx,lo0,z0),Vector3(xx,lo1,z1),Vector3(xx,FY,z1),finish,Vector3(side,0,0))
                quad(Vector3(xx,hi0,z0),Vector3(xx,wall_top,z0),Vector3(xx,wall_top,z1),Vector3(xx,hi1,z1),finish,Vector3(side,0,0))
            else:
                quad(Vector3(xx,FY,z0),Vector3(xx,wall_top,z0),Vector3(xx,wall_top,z1),Vector3(xx,FY,z1),finish,Vector3(side,0,0))
        if inside:
            for upper in [false,true]:
                var ya = hi0 if upper else lo0;var yb = hi1 if upper else lo1
                quad(Vector3(x-0.085,ya,z0),Vector3(x+0.085,ya,z0),Vector3(x+0.085,yb,z1),Vector3(x-0.085,yb,z1),metal)
                rod(Vector3(x+side*0.095,ya,z0),Vector3(x+side*0.095,yb,z1),0.018,metal)
            # Upper part of the curved aperture is smoked glass; below it the stair is visible.
            var glass_bottom = FY+float(opening.smoked_glass_bottom_above_platform_m)
            if minf(hi0,hi1)>maxf(glass_bottom,maxf(lo0,lo1))+0.06:
                var bottom0 = maxf(glass_bottom,lo0+0.03)
                var bottom1 = maxf(glass_bottom,lo1+0.03)
                quad(Vector3(x,bottom0,z0),Vector3(x,hi0-0.03,z0),Vector3(x,hi1-0.03,z1),Vector3(x,bottom1,z1),glazing,Vector3(side,0,0))
                rod(Vector3(x,bottom0,z0),Vector3(x,bottom1,z1),0.018,metal)
                if i%12==0:
                    rod(Vector3(x,bottom0,z0),Vector3(x,hi0-0.04,z0),0.004,joint)
                    for y in [bottom0+0.12,hi0-0.16]:
                        rod(Vector3(x-0.035,float(y),z0),Vector3(x+0.035,float(y),z0),0.025,metal)
        if i%6==0:
            var spans: Array = [[FY,lo0],[hi0,wall_top]] if inside else [[FY,wall_top]]
            for limits in spans:
                var height = maxf(0.002,float(limits[1])-float(limits[0]))
                box(Vector3(0.004,height,0.004),Vector3(x+side*0.088,(float(limits[0])+float(limits[1]))*0.5,z0),joint)
        for row in range(1,15):
            var y = FY+float(row)*0.60
            if inside and y>minf(lo0,lo1) and y<maxf(hi0,hi1):continue
            box(Vector3(0.004,0.003,t1-t0),Vector3(x+side*0.088,y,(z0+z1)*0.5),joint)
        # Collisions follow the solid parts, rather than sealing the photographic opening.
        if i%5==0:
            var bottom = maxf(0.01,lo0-FY) if inside else wall_top-FY
            _collision_box(Vector3(0.18,bottom,0.50),Vector3(x,FY+bottom*0.5,z0+direction*0.20))
            if inside:
                _collision_box(Vector3(0.18,wall_top-hi0,0.50),Vector3(x,(wall_top+hi0)*0.5,z0+direction*0.20))
    # Steel return closes the platform-facing edge of the smaller cutout.
    var front_z = start+direction*opening_start
    quad(Vector3(x-0.085,cy-ry,front_z),Vector3(x+0.085,cy-ry,front_z),Vector3(x+0.085,cy+ry,front_z),Vector3(x-0.085,cy+ry,front_z),metal)
    rod(Vector3(x+side*0.095,cy-ry,front_z),Vector3(x+side*0.095,cy+ry,front_z),0.018,metal)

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
    box(Vector3(w+0.04,0.12,length+0.04),Vector3(CX,FY+0.06,z),metal)
    # Lift faces back towards the adjacent stair; other three sides remain closed.
    var front = z-length*0.5-0.016
    for side in [-1.0,1.0]:
        box(Vector3(0.14,2.40,0.12),Vector3(CX+side*0.76,FY+1.20,front-0.03),metal)
        box(Vector3(0.69,2.24,0.025),Vector3(CX+side*0.35,FY+1.13,front-0.102),metal)
    box(Vector3(0.014,2.22,0.014),Vector3(CX,FY+1.13,front-0.12),black)
    box(Vector3(1.48,0.012,0.22),Vector3(CX,FY+0.016,front-0.13),metal)
    box(Vector3(1.40,0.014,0.025),Vector3(CX,FY+0.025,front-0.235),yellow)
    box(Vector3(1.67,0.24,0.12),Vector3(CX,FY+2.42,front-0.035),metal)
    picture("lift.svg",Vector2(0.95,0.15),Vector3(CX,FY+2.43,front-0.102),PI)
    box(Vector3(0.10,0.28,0.035),Vector3(CX-0.99,FY+1.18,front-0.03),metal)
    for h in [1.1,1.25]:sphere(Vector3(0.025,0.025,0.01),Vector3(CX-0.99,FY+float(h),front-0.053),black)
    box(Vector3(0.17,0.095,0.02),Vector3(CX,FY+2.49,front-0.13),black)
    for i in range(3):box(Vector3(0.008,0.06,0.005),Vector3(CX-0.02+float(i)*0.018,FY+2.49,front-0.144),_material(Color("#d8404b")))
    for side in [-1.0,1.0]:
        for t in [-0.5,0.0,0.5]:
            box(Vector3(0.014,UPPER_ROOF-FY,0.018),Vector3(CX+side*(w*0.5+0.01),(UPPER_ROOF+FY)*0.5,z+float(t)*length),metal)
            box(Vector3(0.018,UPPER_ROOF-FY,0.014),Vector3(CX+float(t)*w,(UPPER_ROOF+FY)*0.5,z+side*(length*0.5+0.01)),metal)
        for h in [0.67,0.89]:
            rod(Vector3(CX+side*(w*0.5+0.13),FY+float(h),z-length*0.5),Vector3(CX+side*(w*0.5+0.13),FY+float(h),z+length*0.5),0.027,metal)
            for dz in [-length*0.5,length*0.5]:rod(Vector3(CX+side*0.86,FY+float(h),z+float(dz)),Vector3(CX+side*(w*0.5+0.13),FY+float(h),z+float(dz)),0.027,metal)
    _lamp(Vector3(CX-2.1,5.9,z-1.1),0.55,5.0,true)
    for side in [-1.0,1.0]:
        for h in [2.62,4.12]:
            box(Vector3(w,0.012,0.012),Vector3(CX,FY+float(h),z+side*(length*0.5+0.014)),metal)
            box(Vector3(0.012,0.012,length),Vector3(CX+side*(w*0.5+0.014),FY+float(h),z),metal)

func _service_core() -> void:
    # Two distinct terminal service volumes, not a detached obstacle in the stair forecourt.
    for room in layout.service_rooms:
        var local_north = str(room.id)=="north_plant"
        var stone_finish = north_marble if local_north else wall_marble
        var upper_finish = north_marble if local_north else navy
        var z0 = float(room.z_min_m);var z1 = float(room.z_max_m)
        var w = float(room.width_m);var length = z1-z0
        var direction = float(room.passenger_face)
        var front = z1 if direction>0.0 else z0
        # Marble and dark frieze occupy separate vertical ranges; never overlay coplanar faces.
        var wall_height = float(north_finish.plant_stone_height_m) if local_north else float(layout.material_partitions.technical_wall_height_m)
        _solid(Vector3(w,wall_height,length),Vector3(CX,FY+wall_height*0.5,(z0+z1)*0.5),stone_finish)
        _solid(Vector3(w+0.02,CENTRAL_ROOF-FY-wall_height,length),Vector3(CX,(CENTRAL_ROOF+FY+wall_height)*0.5,(z0+z1)*0.5),upper_finish)
        for side in [-1.0,1.0]:
            var x = CX+side*(w*0.5+0.012)
            box(Vector3(0.025,0.28,length),Vector3(x,FY+0.14,(z0+z1)*0.5),stair_stone)
            for i in range(int(length/0.6)+1):
                box(Vector3(0.005,wall_height,0.005),Vector3(x,FY+wall_height*0.5,z0+float(i)*0.6),joint)
            for row in range(1,int(wall_height/0.6)+1):
                box(Vector3(0.005,0.003,length),Vector3(x,FY+float(row)*0.6,(z0+z1)*0.5),joint)
            # Doors face the side passages; no column or furniture is placed in their approach.
            var door_z = front-direction*2.0
            box(Vector3(0.04,2.12,0.96),Vector3(x+side*0.018,FY+1.06,door_z),metal)
            rod(Vector3(x+side*0.05,FY+0.95,door_z+0.31),Vector3(x+side*0.05,FY+1.10,door_z+0.31),0.013,black)
            picture("no_smoking.svg",Vector2(0.16,0.16),Vector3(x+side*0.035,FY+2.44,door_z),side*PI/2.0,true)
        var face_z = front+direction*0.016
        box(Vector3(w,0.30,0.025),Vector3(CX,FY+0.15,face_z),stair_stone)
        if local_north:
            _north_plant_front(w,face_z,direction)
            continue
        for i in range(1,int(w/0.6)+1):
            box(Vector3(0.004,4.28,0.009),Vector3(CX-w*0.5+float(i)*0.6,FY+2.14,face_z),joint)
        for row in range(1,8):
            box(Vector3(w,0.003,0.009),Vector3(CX,FY+float(row)*0.6,face_z),joint)
        # Photo 170321: three vent banks above the route panel on the terminal front.
        for offset in [-1.45,0.0,1.45]:
            var centre = Vector3(CX+float(offset),FY+3.95,face_z+direction*0.012)
            box(Vector3(1.28,0.44,0.025),centre,black)
            for j in range(8):
                box(Vector3(1.26,0.014,0.03),centre+Vector3(0,-0.18+float(j)*0.05,direction*0.017),metal)
        # A populated, framed route board, mirrored by physical view from each staircase.
        var file = str(navigation.platform_routes.north.file if direction>0.0 else navigation.platform_routes.south.file)
        box(Vector3(w-0.12,0.70,0.06),Vector3(CX,FY+3.33,face_z+direction*0.035),metal)
        picture(file,Vector2(w-0.18,0.62),Vector3(CX,FY+3.33,face_z+direction*0.072),0.0 if direction>0.0 else PI)

func _north_plant_front(w: float,z: float,direction: float) -> void:
    var height = float(north_finish.plant_stone_height_m)
    for i in range(1,int(w/0.6)+1):
        box(Vector3(0.003,height,0.009),Vector3(CX-w*0.5+float(i)*0.6,FY+height*0.5,z),north_joint)
    for row in range(1,int(height/0.42)+1):
        box(Vector3(w,0.002,0.009),Vector3(CX,FY+float(row)*0.42,z),north_joint)
    for offset in [-0.80,0.55,1.90]:
        var p = Vector3(CX+float(offset),FY+3.90,z+direction*0.018)
        box(Vector3(1.12,0.82,0.035),p,black)
        for j in range(17):
            box(Vector3(1.10,0.014,0.04),p+Vector3(0,-0.38+float(j)*0.047,direction*0.024),metal)
    var p = Vector3(CX,FY+3.27,z+direction*0.04)
    box(Vector3(3.14,0.34,0.06),p,metal)
    picture(str(navigation.platform_routes.north.file),Vector2(3.08,0.28),p+Vector3(0,0,direction*0.036),0.0)
    var tv = Vector3(CX-1.99,FY+3.92,z+direction*0.08)
    box(Vector3(1.06,0.84,0.10),tv,black)
    var screen = _material(Color("#080b0c"),0.18,0.13)
    box(Vector3(0.99,0.77,0.012),tv+Vector3(0,0,direction*0.058),screen)
    picture("no_smoking.svg",Vector2(0.15,0.15),Vector3(CX,FY+2.47,z+direction*0.012),0.0,true)

func _mezzanine() -> void:
    # Both upper landings open INTO this one central floor, rather than out towards the portals.
    var first: Dictionary=layout.stairs[0]
    var second: Dictionary=layout.stairs[1]
    var north_top = _stair_top(first)
    var south_top = _stair_top(second)
    _solid(Vector3(5.96,0.22,south_top-north_top),Vector3(CX,UPPER-0.11,(north_top+south_top)*0.5),floor_light)
    var hall: Dictionary=layout.upper_hall
    var z0 = float(hall.z_min_m);var z1 = float(hall.z_max_m)
    var length = z1-z0;var centre_z = (z0+z1)*0.5
    for side in [-1.0,1.0]:
        # Galleries connect the two landings around the LOCAL stair apertures.
        _solid(Vector3(1.54,0.22,length),Vector3(CX+side*3.75,UPPER-0.11,centre_z),floor_light)
        _solid(Vector3(0.18,UPPER_ROOF-UPPER,length),Vector3(CX+side*4.61,(UPPER_ROOF+UPPER)*0.5,centre_z),wall_marble)
        for i in range(int(length/0.6)+1):
            box(Vector3(0.006,UPPER_ROOF-UPPER,0.006),Vector3(CX+side*4.511,(UPPER_ROOF+UPPER)*0.5,z0+float(i)*0.6),joint)
        for row in range(1,5):
            box(Vector3(0.006,0.004,length),Vector3(CX+side*4.511,UPPER+float(row)*0.6,centre_z),joint)
        _light_strip(Vector3(CX+side*3.75,UPPER_ROOF-0.16,z0),Vector3(CX+side*3.75,UPPER_ROOF-0.16,z1),0.12)
        # Guard the inner gallery edges where they overlook a stair void.
        for stair in layout.stairs:
            var low = minf(float(stair.start_z_m),_stair_top(stair))
            var high = maxf(float(stair.start_z_m),_stair_top(stair))
            var count = maxi(1,int(ceilf((high-low)/1.4)))
            var pitch = (high-low)/float(count)
            for i in range(count):
                _glass_panel(Vector3(CX+side*2.99,UPPER+0.65,low+(float(i)+0.5)*pitch),Vector2(pitch-0.02,1.25),PI/2.0)
            rod(Vector3(CX+side*2.99,UPPER+1.30,low),Vector3(CX+side*2.99,UPPER+1.30,high),0.025,metal)
    _finish_box(Vector3(9.4,0.20,length),Vector3(CX,UPPER_ROOF+0.1,centre_z),navy,north_ceiling)
    for end_z in [z0,z1]:
        # The central artwork already closes the middle; seal only the gallery returns here.
        for side in [-1.0,1.0]:
            _solid(Vector3(1.56,UPPER_ROOF-UPPER,0.16),Vector3(CX+side*3.75,(UPPER_ROOF+UPPER)*0.5,float(end_z)),wall_marble)
    for stair in layout.stairs:
        var start = float(stair.start_z_m);var end = _stair_top(stair)
        for side in [-1.0,1.0]:
            _light_strip(Vector3(CX+side*2.32,UPPER_ROOF-0.16,start),Vector3(CX+side*2.32,UPPER_ROOF-0.16,end),0.11)
        var direction = float(stair.direction)
        var point = Marker3D.new();point.name="UpperLandingNorth" if str(stair.id)=="north" else "UpperLandingSouth"
        point.position=Vector3(CX,UPPER,end+direction*0.9);get_node("PassengerAnchors").add_child(point)
    for light_z in [float(first.start_z_m)+3.0,centre_z,float(second.start_z_m)-3.0]:
        _lamp(Vector3(CX,UPPER_ROOF-0.45,float(light_z)),0.7,9.5)
    # The single lift opens on the common upper landing, outside both staircase holes.
    var lift_z = float(layout.lift.centre_z_m)-float(layout.lift.length_m)*0.5-0.12
    for side in [-1.0,1.0]:
        box(Vector3(0.69,2.24,0.025),Vector3(CX+side*0.35,UPPER+1.13,lift_z),metal)
        box(Vector3(0.14,2.40,0.12),Vector3(CX+side*0.76,UPPER+1.20,lift_z+0.07),metal)
    box(Vector3(0.014,2.22,0.014),Vector3(CX,UPPER+1.13,lift_z-0.02),black)
    picture("lift.svg",Vector2(0.95,0.15),Vector3(CX,UPPER+2.43,lift_z-0.02),PI)
    var lift_marker = Marker3D.new();lift_marker.name="LiftUpperApproach"
    lift_marker.position=Vector3(CX,UPPER,lift_z-0.8);get_node("PassengerAnchors").add_child(lift_marker)
    _terminal_walls()

func _terminal_walls() -> void:
    # Continuous concrete portal wall, with four actual track apertures; no daylight between slabs.
    var concrete = _material(Color("#858783"),0.0,0.86)
    for z in [ZA,ZB]:
        for tx in [0.992,-11.732]:
            box(Vector3(4.20,CENTRAL_ROOF-TZ_PORTAL_TOP,0.32),Vector3(float(tx),(CENTRAL_ROOF+TZ_PORTAL_TOP)*0.5,float(z)),concrete)
            for side in [-1.0,1.0]:
                box(Vector3(0.25,TZ_PORTAL_TOP+.55,0.32),Vector3(float(tx)+side*(TZ_PORTAL_HALF+.125),(TZ_PORTAL_TOP-.55)*.5,float(z)),concrete)
        _solid(Vector3(8.374,CENTRAL_ROOF-FY,0.30),Vector3(CX,(CENTRAL_ROOF+FY)*0.5,float(z)),wall_marble)
        for side in [-1.0,1.0]:
            var x = CX+side*3.45
            box(Vector3(0.86,2.12,0.035),Vector3(x,FY+1.06,float(z)+(0.17 if float(z)==ZA else -0.17)),metal)

func _city_composition(p: Vector3,yaw: float) -> void:
    var previous = construction_transform
    var rotation = Basis(Vector3.UP,yaw)
    construction_transform=Transform3D(rotation,p-rotation*p)
    # Documented opposite composition: city and pigeons. Outline detail is an explicit reconstruction.
    # Independent native geometry is retained; the village photograph is never duplicated as a city panel.
    for building in [[-2.30,0.62,0.43],[-1.77,0.95,0.36],[-1.30,0.74,0.44],[-0.75,1.18,0.40],[-0.22,0.85,0.38],[0.29,1.04,0.46],[0.88,0.66,0.40],[1.38,1.12,0.38],[1.90,0.79,0.40]]:
        var x = p.x+float(building[0]);var h = float(building[1]);var w = float(building[2])
        var y = p.y-0.93
        var a = Vector3(x,y,p.z+0.03);var b = a+Vector3(0,h,0);var c = b+Vector3(w,0,0);var d = a+Vector3(w,0,0)
        rod(a,b,0.012,metal);rod(b,c,0.012,metal);rod(c,d,0.012,metal)
        for row in range(int(h/0.18)):
            for col in range(2):
                var centre = a+Vector3(0.10+float(col)*0.18,0.13+float(row)*0.18,0.006)
                box(Vector3(0.065,0.075,0.012),centre,metal)
    rod(p+Vector3(-2.45,-0.93,0.03),p+Vector3(2.45,-0.93,0.03),0.014,metal)
    # Two swept-wing pigeon silhouettes, separated from the skyline and with feathered trailing edges.
    for bird in [[-1.05,0.50,1.0],[0.95,0.72,-1.0]]:
        var centre = Vector2(p.x+float(bird[0]),p.y+float(bird[1]))
        var flip = float(bird[2])
        var outline = PackedVector2Array()
        for v in [Vector2(-0.60,0.05),Vector2(-0.87,0.43),Vector2(-0.68,0.37),Vector2(-0.74,0.53),Vector2(-0.51,0.38),Vector2(-0.46,0.47),Vector2(-0.18,0.20),Vector2(0.03,0.13),Vector2(0.25,0.18),Vector2(0.64,0.47),Vector2(0.72,0.40),Vector2(0.43,0.08),Vector2(0.20,-0.02),Vector2(0.13,-0.10),Vector2(0.02,-0.11),Vector2(-0.06,-0.05),Vector2(-0.31,-0.13),Vector2(-0.62,-0.17),Vector2(-0.41,-0.01)]:
            outline.append(centre+Vector2(v.x*flip,v.y))
        extrusion(outline,p.z+0.05,p.z+0.09,metal)

    construction_transform=previous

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
    # Exactly one board before this stair, long edge parallel to tracks, readable from both sides.
    var data: Dictionary=navigation.exit_signs
    var direction = float(stair.direction)
    var p = Vector3(CX,float(data.height_y_m),float(stair.start_z_m)-direction*float(data.lower_tread_offset_m))
    var local_north = str(stair.id)=="north"
    if local_north:p.z-=float(north_finish.sign_setback_extra_m)
    var width = float(data.width_m);var height = float(data.height_m)
    box(Vector3(0.12,height+0.08,width+0.08),p,metal)
    if local_north:
        var lower = p.y+(height+0.08)*0.5
        var upper = CENTRAL_ROOF-0.06
        for offset in [-0.35,0.35]:
            var z = p.z+float(offset)*width
            rod(Vector3(p.x,lower,z),Vector3(p.x,upper,z),0.018,metal)
            box(Vector3(0.12,0.04,0.12),Vector3(p.x,upper,z),metal)
    else:
        var stem = SOFFIT-(p.y+(height+0.08)*0.5)
        box(Vector3(0.10,stem,0.24),Vector3(p.x,SOFFIT-stem*0.5,p.z),black)
    for face in [-1.0,1.0]:
        # At normal +X, image-right points -Z; at normal -X it points +Z.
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
    var lift_point = Marker3D.new();lift_point.name="LiftApproach";lift_point.position=Vector3(CX,FY,float(layout.lift.centre_z_m)-2.4);anchors.add_child(lift_point)
    for data in [{"id":"LowerCrossPassageNorth","z":38.5},{"id":"LowerCrossPassageSouth","z":44.6}]:
        var point = Marker3D.new();point.name=str(data.id)
        point.position=Vector3(CX,FY,float(data.z));anchors.add_child(point)


# TZ75.6: station-local geometry/equipment; no runtime source construction adapter.
const TZ_CONSIST_LENGTH := 80.72875107237697
const TZ_NOSE_LOCAL_Z := -10.055000305175781
const TZ_CLOCK_Y := 5.05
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
        clock.set_meta("mount","portal_lintel");clock.set_meta("head_only",true)
        for dx in [-.82,.82]:
            box(Vector3(.055,.085,.020),Vector3(x+float(dx),TZ_CLOCK_Y,portal-direction*(TZ_HEADER_FRONT+.0075)),metal)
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
    var shape:=ConcavePolygonShape3D.new()
    var triangles:=PackedVector3Array()
    for face_index in range(faces.size()):
        var face: Array=faces[face_index]
        quad(face[0],face[1],face[2],face[3],mat,hint if face_index==0 else -hint if face_index==1 else Vector3.ZERO)
        for index in [0,2,1,0,3,2]: triangles.append(face[index])
    shape.set_faces(triangles);shape.backface_collision=true
    var body:=StaticBody3D.new();body.name="RoofProfileCollision"
    var collider:=CollisionShape3D.new();collider.shape=shape;body.add_child(collider);add_child(body)
    body.set_meta("portable_collision",{"type":"static_trimesh","faces_m":triangles})

const TZ_TRACK_SCRIPT := "res://modules/stations/mihalovo/track_detail.gd"
const TZ_STOP_WALL_X := 8.20

func _tz_integrity() -> void:
    _tz_foundation(wall_dark)
    for side in [-1.0,1.0]:
        # Backing is behind the original cream panels and rounded wall return.
        _tz_solid("TrackWallBacking",Vector3(.12,6.38,105),Vector3(CX+side*8.68,2.64,MID),wall_marble)
        _finish_box(Vector3(.020,CENTRAL_ROOF-SOFFIT,105),Vector3(CX+side*2.99,(CENTRAL_ROOF+SOFFIT)*.5,MID),cream,north_cream)
        _tz_collision("CeilingEdgeClosure",Vector3(.020,CENTRAL_ROOF-SOFFIT,105),Vector3(CX+side*2.99,(CENTRAL_ROOF+SOFFIT)*.5,MID))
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
            _tz_solid("StairCheekHead",Vector3(.17,.12,length),Vector3(x,UPPER_ROOF-.06,start+direction*length*.5),wall_marble)
            for depth in [0.0,length]:
                quad(Vector3(x-.085,FY,start+direction*float(depth)),Vector3(x+.085,FY,start+direction*float(depth)),Vector3(x+.085,wall_top,start+direction*float(depth)),Vector3(x-.085,wall_top,start+direction*float(depth)),wall_marble)

    for end in [ZA,ZB]:
        for side in [-1.0,1.0]:
            _tz_solid("PortalOuterReturn",Vector3(.158,CENTRAL_ROOF+.55,.32),Vector3(CX+side*8.541,(CENTRAL_ROOF-.55)*.5,float(end)),wall_marble)
            _tz_solid("PortalInnerReturn",Vector3(.075,CENTRAL_ROOF-FY,.32),Vector3(CX+side*4.2245,(CENTRAL_ROOF+FY)*.5,float(end)),wall_marble)
