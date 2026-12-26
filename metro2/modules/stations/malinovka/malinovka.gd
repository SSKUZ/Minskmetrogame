extends "res://modules/stations/malinovka/station_builder.gd"
## Малінаўка: all 47 owner photos, independent Station Base-compatible package.
const ART := "res://modules/stations/malinovka/art/"
const CarvedColumn = preload("res://modules/stations/malinovka/carved_column.gd")
const Bird = preload("res://modules/stations/malinovka/bird_sculpture.gd")
var layout: Dictionary
var floor_light: ShaderMaterial
var floor_dark: StandardMaterial3D
var wall_dark: ShaderMaterial
var hood_green: StandardMaterial3D
var rib_green: StandardMaterial3D
var wall_stone: StandardMaterial3D
var stair_stone: ShaderMaterial
var stair_tile: ShaderMaterial
var stair_green_tile: ShaderMaterial
var seat_wood: ShaderMaterial
var bench_stone: ShaderMaterial
var cream: StandardMaterial3D
var column_enamel: StandardMaterial3D
var green: StandardMaterial3D
var pale_green: StandardMaterial3D
var burgundy: StandardMaterial3D
var yellow: StandardMaterial3D
var seam: StandardMaterial3D
var truss_paint: StandardMaterial3D
var amber: StandardMaterial3D
var name_mesh: ArrayMesh
var rounds: Dictionary={}
var wall_panel: StandardMaterial3D
var slat_recess: StandardMaterial3D
var wall_band: StandardMaterial3D
var parapet_glass: StandardMaterial3D

func _ready() -> void:
    super._ready()
    begin_station()
    layout=JSON.parse_string(FileAccess.get_file_as_string(ART+"station_layout.json"))
    for child in get_children():
        if child is OmniLight3D:child.queue_free()
    floor_light=ShaderMaterial.new();floor_light.shader=preload("res://modules/stations/malinovka/owner_floor.gdshader")
    floor_light.set_shader_parameter("stone",load(ART+"floor_clean.png"))
    floor_dark=_photo("dark_clean.png",Vector2(0.6,0.6),0.22)
    wall_dark=ShaderMaterial.new();wall_dark.shader=preload("res://modules/stations/malinovka/owner_plinth.gdshader")
    wall_dark.set_shader_parameter("stone",load(ART+"plinth_owner_11689.jpg"))
    hood_green=_material(Color("#91a48a"),.06,.53)
    rib_green=_material(Color("#9bab92"),.08,.40);rib_green.cull_mode=BaseMaterial3D.CULL_DISABLED
    wall_stone=_photo("wall_clean.png",Vector2(0.9,0.9),0.28)
    stair_stone=floor_light.duplicate() as ShaderMaterial
    stair_stone.set_shader_parameter("grid_strength",0.0)
    stair_stone.set_shader_parameter("vertical_stone",true)
    stair_stone.set_shader_parameter("tone",.82)
    stair_tile=ShaderMaterial.new();stair_tile.shader=preload("res://modules/stations/malinovka/stair_tile.gdshader")
    stair_green_tile=stair_tile.duplicate() as ShaderMaterial
    stair_green_tile.set_shader_parameter("glaze",Color("#50673c"))
    seat_wood=ShaderMaterial.new();seat_wood.shader=preload("res://modules/stations/malinovka/warm_bench.gdshader")
    seat_wood.set_shader_parameter("wood",true);seat_wood.set_shader_parameter("grain_map",load(ART+"oak_clean.png"))
    bench_stone=ShaderMaterial.new();bench_stone.shader=preload("res://modules/stations/malinovka/warm_bench.gdshader")
    bench_stone.set_shader_parameter("grain_map",load(ART+"wall_clean.png"))
    cream=_material(Color("#f0e2c9"),.04,.19)
    cream.emission_enabled=true;cream.emission=Color("#f0e2c9");cream.emission_energy_multiplier=.13
    parapet_glass=_material(Color(0.36,0.42,0.41,0.27),0.05,0.11)
    parapet_glass.transparency=BaseMaterial3D.TRANSPARENCY_ALPHA
    parapet_glass.cull_mode=BaseMaterial3D.CULL_DISABLED
    # All requested cream faces use the exact column material, including colour space.
    column_enamel=cream
    slat_recess=_material(Color("#52473b"),.0,.72)
    green=_material(Color("#50673c"),0.12,0.24)
    wall_band=_material(Color("#50673c"),0.0,0.46)
    wall_panel=column_enamel
    pale_green=_material(Color("#a1b5a3"),0.08,0.48)
    burgundy=_material(Color("#57313a"),0.15,0.40)
    yellow=_material(Color("#dfb62d"),0.0,0.58)
    seam=_material(Color("#b0b3aa"),0.6,0.38)
    truss_paint=cream
    amber=_material(Color("#ffae2b"),0.15,0.26);amber.emission_enabled=true
    amber.emission=Color(1,0.40,0.025);amber.emission_energy_multiplier=2.4
    glow.shading_mode=BaseMaterial3D.SHADING_MODE_UNSHADED
    glow.emission_energy_multiplier=2.4
    _platform();_walls();_roof()
    for value in layout.column_z_m:
        var z=float(value);var carved=false
        for decorated in layout.carved_column_z_m:
            if absf(float(decorated)-z)<0.01:carved=true
        for offset in layout.column_rows_relative_x_m:_column(CX+float(offset),z,carved)
    for value in layout.bench_z_m:_bench(float(value))
    for data in layout.stairs:_stairs(data)
    _railway();_north_lift_corridor();_driver_mirrors();_portal_closure(-1.0);_portal_closure(1.0);_equipment();_anchors();_screens()
    _column_birdsong()
    _tz_integrity();_tz_clocks_and_stops();_exit_vestibules()
    flush()

func _photo(file: String,metres: Vector2,roughness: float) -> StandardMaterial3D:
    var m=StandardMaterial3D.new();m.albedo_texture=load(ART+file);m.roughness=roughness
    m.uv1_triplanar=true;m.uv1_world_triplanar=true;m.uv1_triplanar_sharpness=8.0
    m.uv1_scale=Vector3(1.0/metres.x,1.0/metres.y,1.0/metres.x)
    m.texture_filter=BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
    return m

func _solid(size: Vector3,p: Vector3,mat: Material) -> void:
    box(size,p,mat)
    var body=StaticBody3D.new();body.name="ArchitectureCollision";body.position=p
    var shape=BoxShape3D.new();shape.size=size
    var collision=CollisionShape3D.new();collision.shape=shape;body.add_child(collision);add_child(body)

func _platform() -> void:
    _solid(Vector3(10,0.20,105),Vector3(CX,FY-0.10,MID),floor_light)
    # Continuous native stone surface: filtered shader joints replace 2800 open
    # tile gaps, which otherwise stay black and alias even beyond their pixel size.
    box(Vector3(9.6,.024,105),Vector3(CX,FY,MID),floor_light)
    # Broad polished granite bands under the column rows.
    for offset in layout.column_rows_relative_x_m:
        box(Vector3(1.18,0.012,105),Vector3(CX+float(offset),FY+0.025,MID),floor_dark)
    for side in [-1.0,1.0]:
        box(Vector3(0.27,0.014,105),Vector3(CX+side*4.865,FY+0.018,MID),floor_light)
        box(Vector3(0.13,0.012,105),Vector3(CX+side*4.66,FY+0.025,MID),yellow)
        box(Vector3(0.25,0.012,105),Vector3(CX+side*4.43,FY+0.025,MID),floor_dark)
        for dx in [-0.095,-0.057,-0.019,0.019,0.057,0.095]:
            box(Vector3(0.005,0.004,105),Vector3(CX+side*4.43+float(dx),FY+0.034,MID),black)
        for z in layout.bench_z_m:
            cylinder(0.16,0.014,Vector3(CX+side*1.45,FY+0.020,float(z)-1.05),metal)

func _walls() -> void:
    var info: Dictionary=layout.photo_finish
    var panel_bottom: float=float(info.plinth_height_m)+float(info.green_band_height_m)
    var panel_top: float=float(info.cream_panel_top_y_m)
    var panel_centre: float=(panel_bottom+panel_top)*.5
    var pitch: float=float(info.wall_panel_pitch_m)
    var centre: float=float(layout.ornamental_wall_centre_z_m)
    var half_art: float=ceilf(float(layout.ornamental_wall_length_m)*.5/pitch)*pitch
    for side in [-1.0,1.0]:
        var x: float=CX+side*8.56
        _solid(Vector3(.20,5.70,105),Vector3(x+side*.04,2.85,MID),pale_green)
        # Same two 0.5m rows and same owner-photo material as Grushevka.
        for row in range(2):
            for i in range(105):
                box(Vector3(.014,.496,.996),Vector3(x-side*.133,.25+float(row)*.50,ZA+float(i)+.5),wall_dark)
        box(Vector3(.12,panel_top-panel_bottom,105),Vector3(x-side*.17,panel_centre,MID),wall_panel)
        box(Vector3(.13,float(info.green_band_height_m),105),Vector3(x-side*.18,float(info.plinth_height_m)+float(info.green_band_height_m)*.5,MID),wall_band)
        # The 1.32m panel grid matches each botanical image, including the green band.
        var phase: float=centre-half_art
        for i in range(floori((ZA-phase)/pitch),ceili((ZB-phase)/pitch)+1):
            var z: float=phase+float(i)*pitch
            if z<ZA or z>ZB:continue
            box(Vector3(.016,panel_top-float(info.plinth_height_m),.012),Vector3(x-side*.267,(panel_top+float(info.plinth_height_m))*.5,z),seam)
        for direction in [-1.0,1.0]:
            for index in range(6):
                var z: float=centre+direction*(half_art+(float(index)+.5)*pitch)
                _botanical_panel(Vector3(x-side*.292,panel_centre,z),-side*PI*.5,index,direction)
        for h in [panel_top+.035,panel_top+.105]:
            rod(Vector3(x-side*.24,float(h),ZA),Vector3(x-side*.24,float(h),ZB),.012,black)
        for z in [-1.0,13.0,66.0,80.0]:
            picture("wall_arrival.svg" if side>0.0 else "wall_departure.svg",Vector2(4.3,1.05),Vector3(x-side*.30,2.75,float(z)),-side*PI*.5,true)
        _wall_name(Vector3(x-side*.29,panel_centre,centre),-side*PI*.5)

func _photo_hood(side: float,t: float) -> Vector2:
    var p: Dictionary=layout.photo_finish
    return Vector2(CX+side*(float(p.edge_light_x_m)+(8.33-float(p.edge_light_x_m))*cos(t)),float(p.hood_wall_y_m)+(float(p.edge_light_y_m)-float(p.hood_wall_y_m))*sin(t))

func _photo_return(side: float,t: float) -> Vector2:
    var p: Dictionary=layout.photo_finish
    var inner: float=float(p.flat_wing_outer_x_m)
    return Vector2(CX+side*(inner+(float(p.edge_light_x_m)-inner)*cos(t)),float(p.edge_light_y_m)+(float(layout.soffit_y_m)-float(p.edge_light_y_m))*sin(t))

func _roof() -> void:
    var p: Dictionary=layout.photo_finish
    var soffit: float=float(layout.soffit_y_m);var central: float=float(layout.central_ceiling_y_m)
    var half: float=float(layout.central_ceiling_half_width_m)
    var outer: float=float(p.flat_wing_outer_x_m)
    var ceiling:=ShaderMaterial.new();ceiling.shader=preload("res://modules/stations/malinovka/art/cove_light.gdshader")
    ceiling.set_shader_parameter("centre_x",CX);ceiling.set_shader_parameter("half_width",half)
    # Smooth central suspended slab; the open cove stays below its perimeter.
    var slab_start: float=float(layout.stairs[0].start_z_m)+1.55
    var slab_end: float=float(layout.stairs[1].start_z_m)-1.55
    _solid(Vector3(half*2,.16,slab_end-slab_start),Vector3(CX,central+.08,(slab_end+slab_start)*.5),ceiling)
    # Continuous transverse slatted soffit around the end of the floating centre.
    for ends in [Vector2(ZA,slab_start),Vector2(slab_end,ZB)]:
        _flat_cream_slats(CX-half,CX+half,ends.x,ends.y)
    for end_z in [slab_start,slab_end]:
        box(Vector3(half*2,central-soffit,.07),Vector3(CX,(central+soffit)*.5,float(end_z)),cream)

    for side in [-1.0,1.0]:
        for j in range(32):
            var t0: float=float(j)*PI/64.0;var t1: float=float(j+1)*PI/64.0
            var a: Vector2=_photo_hood(side,t0);var b: Vector2=_photo_hood(side,t1)
            _tz_roof_strip(Vector3(a.x,a.y,ZA),Vector3(b.x,b.y,ZA),Vector3(b.x,b.y,ZB),Vector3(a.x,a.y,ZB),hood_green,Vector3(0,.06,0),Vector3(-side,-1,0))
            a=_photo_return(side,t0);b=_photo_return(side,t1)
            _tz_roof_strip(Vector3(a.x,a.y,ZA),Vector3(b.x,b.y,ZA),Vector3(b.x,b.y,ZB),Vector3(a.x,a.y,ZB),column_enamel,Vector3(0,.045,0),Vector3(-side,-1,0))
        _green_rib_bank(side)
        _cream_return_slats(side)
        _flat_cream_slats(CX+half if side>0.0 else CX-outer,CX+outer if side>0.0 else CX-half,ZA,ZB)
        # A closed milk cove shell overlaps the slab and the wing. The only
        # opening faces the hall; no oblique sightline reaches world background.
        # Cream return overlaps the slat edge; no continuous dark slit under the lip.
        box(Vector3(.10,.26,105),Vector3(CX+side*(half+.05),soffit+.11,MID),cream)
        var pocket_top: float=central+.16
        var pocket_bottom: float=soffit+.20
        box(Vector3(.06,pocket_top-pocket_bottom,105),Vector3(CX+side*(half+.38),(pocket_top+pocket_bottom)*.5,MID),cream)
        box(Vector3(.48,.08,105),Vector3(CX+side*(half+.19),central+.12,MID),cream)
        for end_z in [ZA,ZB]:
            box(Vector3(.44,pocket_top-soffit,.06),Vector3(CX+side*(half+.19),(pocket_top+soffit)*.5,float(end_z)),cream)
        # Narrow LED is behind the opaque raised lip, never its exposed fascia.
        box(Vector3(.065,.025,104.8),Vector3(CX+side*(half+.25),soffit+.20,MID),glow)
        for z in [2.0,23.0,44.0,65.0,85.0]:
            box(Vector3(.045,.49,4.16),Vector3(CX+side*4.51,5.10,float(z)),cream)
            picture("side_exit.jpg",Vector2(4.1,.45),Vector3(CX+side*4.48,5.10,float(z)),-side*PI*.5)
        for z in [12.0,40.0,73.0]:
            box(Vector3(.045,.58,3.66),Vector3(CX+side*4.51,5.10,float(z)),cream)
            picture("no_boarding_clear.svg" if side>0.0 else "departure_clear.svg",Vector2(3.6,.54),Vector3(CX+side*4.48,5.10,float(z)),-side*PI*.5)
        var edge: float=CX+side*float(p.edge_light_x_m)
        box(Vector3(.40,.065,105),Vector3(edge,float(p.edge_light_y_m)+.025,MID),burgundy)
        _edge_strip(Vector3(edge,float(p.edge_light_y_m)-.055,ZA+.04),Vector3(edge,float(p.edge_light_y_m)-.055,ZB-.04),.29)
        for i in range(18):_edge_downlight(side,ZA+3.0+float(i)*5.8)
        for i in range(12):
            var z: float=ZA+4.5+float(i)*8.75
            _lamp(Vector3(CX+side*3.0,5.13,z),2.65,11.0)
            _lamp(Vector3(CX+side*(half-.22),central-.12,z),1.10,4.7)
        for z in layout.column_z_m:
            cylinder(.065,.008,Vector3(CX+side*3.92,soffit-.012,float(z)+1.8),black)
            annulus(Vector3(CX+side*3.92,0,float(z)+1.8),.065,.079,soffit-.02,soffit-.02,metal,32)

func _flat_cream_slats(x0: float,x1: float,z0: float,z1: float) -> void:
    var soffit: float=float(layout.soffit_y_m)
    var width: float=x1-x0
    var count: int=ceili(width/float(layout.photo_finish.flat_plank_pitch_m))
    var pitch: float=width/float(count)
    # Cream structural backing, flush painted perimeter, dark joints only BETWEEN slats.
    box(Vector3(width,.065,z1-z0),Vector3((x0+x1)*.5,soffit+.0575,(z0+z1)*.5),cream)
    for i in range(count):
        var lo: float=x0+float(i)*pitch+(.006 if i>0 else 0.0)
        var hi: float=x0+float(i+1)*pitch-(.006 if i<count-1 else 0.0)
        box(Vector3(hi-lo,.025,z1-z0),Vector3((lo+hi)*.5,soffit+.0125,(z0+z1)*.5),column_enamel)
        if i>0:
            box(Vector3(.012,.006,z1-z0),Vector3(x0+float(i)*pitch,soffit+.011,(z0+z1)*.5),slat_recess)

func _cream_return_slats(side: float) -> void:
    # One native closed slat prototype, shared along Z. No shader/angle-based fading.
    var count: int=ceili((ZB-ZA)/float(layout.photo_finish.return_plank_pitch_m))
    var pitch: float=(ZB-ZA)/float(count)
    var half_face: float=(pitch-.014)*.5
    var st:=SurfaceTool.new();st.begin(Mesh.PRIMITIVE_TRIANGLES)
    var grooves:=SurfaceTool.new();grooves.begin(Mesh.PRIMITIVE_TRIANGLES)
    for j in range(32):
        var p0: Vector2=_photo_return(side,float(j)*PI/64.0)
        var p1: Vector2=_photo_return(side,float(j+1)*PI/64.0)
        var a:=Vector3(p0.x-CX,p0.y-.012,-half_face)
        var b:=Vector3(p1.x-CX,p1.y-.012,-half_face)
        var c:=Vector3(p1.x-CX,p1.y-.012,half_face)
        var d:=Vector3(p0.x-CX,p0.y-.012,half_face)
        var n:=Vector3(-side*absf(p1.y-p0.y),-absf(p1.x-p0.x),0).normalized()
        var up:=Vector3(0,.022,0)
        _rib_quad(st,a,b,c,d,n)
        _rib_quad(st,a+up,d+up,c+up,b+up,-n)
        _rib_quad(st,a,a+up,b+up,b,Vector3.FORWARD)
        _rib_quad(st,d,c,c+up,d+up,Vector3.BACK)
        if j==0:_rib_quad(st,a,d,d+up,a+up,Vector3(side,0,0))
        if j==31:_rib_quad(st,b,b+up,c+up,c,Vector3(-side,0,0))
        for span in [Vector2(-pitch*.5,-half_face),Vector2(half_face,pitch*.5)]:
            _rib_quad(grooves,Vector3(p0.x-CX,p0.y-.002,span.x),Vector3(p1.x-CX,p1.y-.002,span.x),Vector3(p1.x-CX,p1.y-.002,span.y),Vector3(p0.x-CX,p0.y-.002,span.y),n)
    var mesh: ArrayMesh=st.commit();mesh.surface_set_material(0,column_enamel)
    grooves.commit(mesh);mesh.surface_set_material(1,slat_recess)
    var mm:=MultiMesh.new();mm.transform_format=MultiMesh.TRANSFORM_3D;mm.mesh=mesh;mm.instance_count=count
    for i in range(count):mm.set_instance_transform(i,Transform3D(Basis.IDENTITY,Vector3(CX,0,ZA+(float(i)+.5)*pitch)))
    var node:=MultiMeshInstance3D.new();node.name="CreamCurvedSlats";node.multimesh=mm;add_child(node)

func _rib_quad(st: SurfaceTool,a: Vector3,b: Vector3,c: Vector3,d: Vector3,n: Vector3) -> void:
    st.set_normal(n)
    for v in [a,b,c,a,c,d]:st.add_vertex(v)

func _green_rib_bank(side: float) -> void:
    # One shared native 3D rib prototype per side; repeated with MultiMesh.
    var st:=SurfaceTool.new();st.begin(Mesh.PRIMITIVE_TRIANGLES)
    var drop:=Vector3(0,-.10,0)
    # Stop 75 mm beyond the outer diffuser edge, on both mirrored banks.
    var hood_width: float=8.33-float(layout.photo_finish.edge_light_x_m)
    var rib_end: float=acos(.22/hood_width)
    for j in range(24):
        var p0: Vector2=_photo_hood(side,float(j)*rib_end/24.0)
        var p1: Vector2=_photo_hood(side,float(j+1)*rib_end/24.0)
        var a:=Vector3(p0.x-CX,p0.y,-.018);var b:=Vector3(p1.x-CX,p1.y,-.018)
        var c:=Vector3(p1.x-CX,p1.y,.018);var d:=Vector3(p0.x-CX,p0.y,.018)
        var n:=Vector3(-side*absf(p1.y-p0.y),-absf(p1.x-p0.x),0).normalized()
        _rib_quad(st,a+drop,b+drop,c+drop,d+drop,n)
        _rib_quad(st,a,d,c,b,-n)
        _rib_quad(st,a,b,b+drop,a+drop,Vector3.FORWARD)
        _rib_quad(st,d,d+drop,c+drop,c,Vector3.BACK)
        if j==0:_rib_quad(st,a,a+drop,d+drop,d,Vector3(side,0,0))
        if j==23:_rib_quad(st,b,c,c+drop,b+drop,Vector3(-side,0,0))
    var mesh: ArrayMesh=st.commit();mesh.surface_set_material(0,rib_green)
    var count: int=floori(105.0/float(layout.photo_finish.green_rib_pitch_m))
    var pitch: float=105.0/float(count)
    var mm:=MultiMesh.new();mm.transform_format=MultiMesh.TRANSFORM_3D;mm.mesh=mesh;mm.instance_count=count
    for i in range(count):
        var z: float=ZA+.30 if i==0 else ZB-.30 if i==count-1 else ZA+(float(i)+.5)*pitch
        mm.set_instance_transform(i,Transform3D(Basis.IDENTITY,Vector3(CX,0,z)))
    var node:=MultiMeshInstance3D.new();node.name="GreenTrackRibs";node.multimesh=mm;add_child(node)


func _round(radius: float,height: float,p: Vector3,mat: Material,label: String) -> void:
    var key=str(mat.get_instance_id())
    if not rounds.has(key):
        var mesh=CylinderMesh.new();mesh.top_radius=0.5;mesh.bottom_radius=0.5;mesh.height=1;mesh.radial_segments=80;mesh.material=mat;rounds[key]=mesh
    var node=MeshInstance3D.new();node.name=label;node.mesh=rounds[key]
    node.position=p;node.scale=Vector3(radius*2,height,radius*2);add_child(node)

func _torus(p: Vector3,inner: float,outer: float,mat: Material) -> void:
    var mesh=TorusMesh.new();mesh.inner_radius=inner;mesh.outer_radius=outer;mesh.rings=80;mesh.ring_segments=12;mesh.material=mat
    var node=MeshInstance3D.new();node.name="StainlessColumnRing";node.mesh=mesh;node.position=p;add_child(node)

func _column(x: float,z: float,carved: bool) -> void:
    var h=float(layout.column_base_height_m);var soffit=float(layout.soffit_y_m)
    _round(0.515,h,Vector3(x,FY+h*0.5,z),green,"GreenColumnPlinth")
    _torus(Vector3(x,FY+0.15,z),0.59,0.625,metal)
    for i in range(4):
        var a=float(i)*PI/2.0
        rod(Vector3(x+0.505*sin(a),FY+0.06,z+0.505*cos(a)),Vector3(x+0.59*sin(a),FY+0.15,z+0.59*cos(a)),0.014,metal)
        rod(Vector3(x+0.518*sin(a),FY+0.02,z+0.518*cos(a)),Vector3(x+0.518*sin(a),FY+h,z+0.518*cos(a)),0.005,black)
    if carved:
        var column=CarvedColumn.new();column.name="CarvedTreeColumnWithBirds";column.position=Vector3(x,FY+h,z);add_child(column)
        annulus(Vector3(x,0,z),0.49,0.74,soffit-0.04,soffit-0.04,metal,96)
        _torus(Vector3(x,soffit-0.032,z),0.727,0.751,metal)
        for i in range(18):
            var angle=float(i)*TAU/18.0
            sphere(Vector3(0.044,0.020,0.044),Vector3(x+sin(angle)*0.65,soffit-0.05,z+cos(angle)*0.65),amber)
        _torus(Vector3(x,soffit-0.058,z),0.552,0.576,amber)
        for lamp_index in range(3):
            var angle=float(lamp_index)*TAU/3.0
            var radial=Vector3(sin(angle),0,cos(angle))
            var light=SpotLight3D.new();light.name="WarmCrownReliefWash"
            light.position=Vector3(x,soffit-0.10,z)+radial*0.69
            var target=Vector3(x,soffit-1.55,z)+radial*0.42
            light.basis=Basis.looking_at(target-light.position)
            light.light_color=Color(1.0,0.68,0.32);light.light_energy=0.72
            light.spot_range=3.6;light.spot_angle=38.0;light.spot_attenuation=1.25
            light.shadow_enabled=false
            add_child(light)
    else:
        _round(0.50,soffit-FY-h,Vector3(x,(soffit+FY+h)*0.5,z),column_enamel,"SmoothCreamColumn")
        _torus(Vector3(x,FY+1.80,z),0.502,0.504,seam)
        for a in [0.0,PI]:rod(Vector3(x+sin(float(a))*0.504,FY+h,z+cos(float(a))*0.504),Vector3(x+sin(float(a))*0.504,soffit,z+cos(float(a))*0.504),0.0015,seam)
        annulus(Vector3(x,0,z),0.501,0.57,soffit-0.015,soffit-0.015,metal,80)
    var body=StaticBody3D.new();body.name="ColumnCollision";body.position=Vector3(x,(soffit+FY)*0.5,z)
    var shape=CylinderShape3D.new();shape.radius=0.59 if carved else 0.51;shape.height=soffit-FY
    var collision=CollisionShape3D.new();collision.shape=shape;body.add_child(collision);add_child(body)

func _edge_strip(a: Vector3,b: Vector3,width: float) -> void:
    # Shared carrier already sits above these lenses: no caps or transverse bars.
    # box() batches every repeated lens into the existing MultiMesh bank.
    var length: float=a.distance_to(b)
    var count: int=maxi(1,int(ceilf(length/1.50)))
    var pitch: float=length/float(count)
    for i in range(count):
        box(Vector3(width,.033,pitch-.045),a+(b-a)*((float(i)+.5)/float(count)),glow)

func _strip(a: Vector3,b: Vector3,width: float) -> void:
    var length=a.distance_to(b);var direction=(b-a).normalized();var basis=Basis(Vector3.UP,atan2(direction.x,direction.z))
    var count=maxi(1,int(ceilf(length/1.50)));var pitch=length/float(count)
    for i in range(count):
        var p=a+direction*(float(i)+0.5)*pitch
        # Housing must end ABOVE the diffuser: the former box enclosed it entirely.
        box(Vector3(width+0.05,0.085,pitch-0.018),p+Vector3(0,0.060,0),cream,basis)
        box(Vector3(width,0.033,maxf(0.02,pitch-0.15)),p,glow,basis)
        for d in [-0.5,0.5]:box(Vector3(width+0.06,0.08,0.035),p+direction*(float(d)*(pitch-0.15)),cream,basis)

func _lamp(p: Vector3,energy: float,radius: float) -> void:
    var light=OmniLight3D.new();light.name="PlatformFluorescentFill";light.position=p
    light.light_color=Color(1.0,0.985,0.955);light.light_energy=energy;light.omni_range=radius;light.omni_attenuation=1.18;light.shadow_enabled=false;add_child(light)

func _wall_name(p: Vector3,yaw: float) -> void:
    if name_mesh==null:
        var image=(load(ART+"name_height.png") as Texture2D).get_image()
        if image.is_compressed():image.decompress()
        var nx=image.get_width();var ny=image.get_height();var size=Vector2(float(layout.ornamental_wall_length_m),1.80)
        var st=SurfaceTool.new();st.begin(Mesh.PRIMITIVE_TRIANGLES)
        for y in range(ny-1):
            for x in range(nx-1):
                for d in [Vector2i(0,0),Vector2i(1,0),Vector2i(1,1),Vector2i(0,0),Vector2i(1,1),Vector2i(0,1)]:
                    var ix=x+d.x;var iy=y+d.y;var u=float(ix)/float(nx-1);var v=float(iy)/float(ny-1)
                    var dx=(image.get_pixel(mini(ix+1,nx-1),iy).r-image.get_pixel(maxi(ix-1,0),iy).r)*0.055*float(nx)/size.x
                    var dy=(image.get_pixel(ix,mini(iy+1,ny-1)).r-image.get_pixel(ix,maxi(iy-1,0)).r)*0.055*float(ny)/size.y
                    st.set_normal(Vector3(-dx,dy,1).normalized());st.set_uv(Vector2(u,v));st.add_vertex(Vector3((u-0.5)*size.x,(0.5-v)*size.y,image.get_pixel(ix,iy).r*0.055))
        st.index();name_mesh=st.commit()
        var mat=_panel_art_material(Vector2(0,1),true,false,float(layout.ornamental_wall_length_m))
        name_mesh.surface_set_material(0,mat)
    var root=Node3D.new();root.name="RaspberryAndRaisedМАЛІНАЎКА";root.position=p;root.rotation.y=yaw;add_child(root)
    var face=MeshInstance3D.new();face.mesh=name_mesh
    face.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
    root.add_child(face)
    for x in [-0.65,1.45]:
        var bird=Bird.new();bird.name="BronzeBirdOnStationName";bird.variant=0 if float(x)<0 else 1
        bird.scale=Vector3.ONE*0.65;bird.position=Vector3(float(x),0.25,0.075);bird.rotation=Vector3(-0.15,0.8 if float(x)<0 else -0.7,0);root.add_child(bird)

func _screens() -> void:
    for z in [14.0,67.0]:
        var p=Vector3(CX,4.92,float(z))
        box(Vector3(2.01,1.20,0.09),p,black)
        board("movie-ad-2027.jpg",p,Vector2(1.86,1.05))
        rod(p+Vector3(0,0.675,0),Vector3(CX,float(layout.central_ceiling_y_m),float(z)),0.025,metal)
    for z in [22.0,57.0]:
        var p=Vector3(CX,6.19,float(z));box(Vector3(0.42,0.15,0.32),p,cream)
        sphere(Vector3(0.075,0.075,0.035),p+Vector3(0,-0.02,0.18),black)
func _bench(z: float) -> void:
    # Long axis is station Z; keep the existing section count and positions.
    var length=float(layout.bench_seats)*0.54
    var stainless=_material(Color("#b9bfbe"),0.88,0.18)
    var profile=PackedVector2Array([Vector2(CX-0.53,FY+0.035),Vector2(CX+0.53,FY+0.035),Vector2(CX+0.53,FY+0.085),Vector2(CX+0.46,FY+0.13),Vector2(CX+0.43,FY+0.20),Vector2(CX+0.47,FY+0.41),Vector2(CX-0.47,FY+0.41),Vector2(CX-0.43,FY+0.20),Vector2(CX-0.46,FY+0.13),Vector2(CX-0.53,FY+0.085)])
    extrusion(profile,z-length*0.5+0.025,z+length*0.5-0.025,bench_stone)
    for i in range(int(layout.bench_seats)):
        var zz=z-length*0.5+(float(i)+0.5)*0.54
        for j in range(24):
            var a=-PI/2.0+float(j)*PI/24.0;var b=-PI/2.0+float(j+1)*PI/24.0
            var x0=CX+0.54*sin(a);var x1=CX+0.54*sin(b)
            var y0=FY+0.47+0.035*cos(a);var y1=FY+0.47+0.035*cos(b)
            quad(Vector3(x0,y0,zz-0.263),Vector3(x0,y0,zz+0.263),Vector3(x1,y1,zz+0.263),Vector3(x1,y1,zz-0.263),seat_wood,Vector3.UP)
            for end in [-1.0,1.0]:
                var edge=zz+end*0.263
                quad(Vector3(x0,y0,edge),Vector3(x1,y1,edge),Vector3(x1,y1-0.055,edge),Vector3(x0,y0-0.055,edge),seat_wood,Vector3(0,0,end))
        for side in [-1.0,1.0]:
            box(Vector3(0.045,0.055,0.526),Vector3(CX+side*0.517,FY+0.446,zz),seat_wood)
            _point("Seat_%d_%d_%d" % [int(z*10),i,int(side)],Vector3(CX+side*0.22,FY+0.51,zz),"seat",side*PI/2.0)
    for i in range(1,int(layout.bench_seats)):
        var zz=z-length*0.5+float(i)*0.54
        for j in range(24):
            var a=-PI/2.0+float(j)*PI/24.0;var b=-PI/2.0+float(j+1)*PI/24.0
            quad(Vector3(CX+0.543*sin(a),FY+0.474+0.035*cos(a),zz-0.010),Vector3(CX+0.543*sin(a),FY+0.474+0.035*cos(a),zz+0.010),Vector3(CX+0.543*sin(b),FY+0.474+0.035*cos(b),zz+0.010),Vector3(CX+0.543*sin(b),FY+0.474+0.035*cos(b),zz-0.010),stainless,Vector3.UP)
        for side in [-1.0,1.0]:box(Vector3(0.020,0.065,0.020),Vector3(CX+side*0.54,FY+0.445,zz),stainless)
    var body=StaticBody3D.new();body.name="LongitudinalBenchCollision";body.position=Vector3(CX,FY+0.25,z)
    var shape=BoxShape3D.new();shape.size=Vector3(1.08,0.50,length)
    var collision=CollisionShape3D.new();collision.shape=shape;body.add_child(collision);add_child(body)


func _stairs(data: Dictionary) -> void:
    var centre=CX+float(data.get("centre_offset_x_m",0.0))
    var direction=float(data.direction);var start=float(data.start_z_m);var width=float(layout.stair_width_m)
    var run=float(layout.stair_run_m);var rise=float(layout.stair_rise_m);var landing=float(layout.stair_landing_m)
    var upper=FY+float(layout.stairs_per_end)*rise
    for i in range(int(layout.stairs_per_end)):
        var h=float(i+1)*rise;var z=start+direction*(float(i)*run+(landing if i>=15 else 0.0))
        _solid(Vector3(width,h,run+0.006),Vector3(centre,FY+h*0.5,z),stair_stone)
        box(Vector3(width,0.014,0.045),Vector3(centre,FY+h+0.012,z-direction*0.13),yellow if i in [0,14,15,29] else stair_stone)
        for dz in [-0.10,-0.065,-0.03]:box(Vector3(width-0.25,0.003,0.006),Vector3(centre,FY+h+0.004,z+direction*float(dz)),floor_dark)
    var mid=start+direction*(14.5*run+landing*0.5)
    _solid(Vector3(width,0.20,landing),Vector3(centre,FY+15.0*rise-0.1,mid),stair_stone)
    var finish=start+direction*(29.5*run+landing)
    _solid(Vector3(width,0.20,4.0),Vector3(centre,upper-0.1,finish+direction*2.0),floor_light)
    for side in [-1.0,1.0]:
        var x=centre+side*(width*0.5+0.16)
        _solid(Vector3(0.32,7.3,14.5),Vector3(x,FY+3.65,start+direction*6.3),stair_tile)
        # Green square ceramic cladding rises above the upper handrail, following both flights.
        var points=[Vector2(start-direction*0.25,FY),Vector2(start-direction*0.25,FY+1.18),Vector2(start+direction*14.5*run,FY+15.0*rise+1.18),Vector2(start+direction*(14.5*run+landing),FY+15.0*rise+1.18),Vector2(finish,upper+1.18),Vector2(finish+direction*4.0,upper+1.18),Vector2(finish+direction*4.0,FY)]
        for i in range(1,points.size()-1):triangle(Vector3(x-side*0.18,points[0].y,points[0].x),Vector3(x-side*0.18,points[i].y,points[i].x),Vector3(x-side*0.18,points[i+1].y,points[i+1].x),stair_green_tile,Vector3(-side,0,0))
        for h in [0.70,1.0]:
            var xx=x-side*0.27
            var a=Vector3(xx,FY+float(h),start-direction*0.25)
            var b=Vector3(xx,FY+15.0*rise+float(h),start+direction*14.5*run)
            var c=Vector3(xx,b.y,start+direction*(14.5*run+landing))
            var d=Vector3(xx,upper+float(h),finish)
            rod(a,b,0.025,metal);rod(b,c,0.025,metal);rod(c,d,0.025,metal)
            rod(d,d+Vector3(0,0,direction*3.4),0.025,metal)
            for p in [a,b,c,d]:rod(p,p+Vector3(side*0.10,-0.08,0),0.012,metal)
        var sign_z=start-direction*0.2
        picture("no_smoking.svg",Vector2(0.22,0.22),Vector3(x-side*0.18,FY+2.45,sign_z),-side*PI/2.0)
        picture("free_wifi.svg",Vector2(0.29,0.16),Vector3(x-side*0.18,FY+1.7,sign_z),-side*PI/2.0)
        box(Vector3(.325,1.18,.025),Vector3(x,FY+.59,start-direction*.9625),stair_green_tile)
    # White tiled fascia between the two tiled cheek walls; sign sits on its face.
    var face_z: float=start-direction*.63
    _solid(Vector3(width,1.38,.30),Vector3(centre,4.96,face_z),stair_tile)
    var sign_yaw: float=0.0 if direction<0.0 else PI
    var sign_face: float=face_z-direction*.174
    box(Vector3(5.32,.68,.035),Vector3(centre,4.67,sign_face+direction*.019),metal)
    picture(str(data.exit_art),Vector2(5.2,.60),Vector3(centre,4.67,sign_face),sign_yaw)
    picture("exit.svg",Vector2(.76,.19),Vector3(centre,5.13,sign_face),sign_yaw)
    # Vestibule ceiling rises above the stairs; no slab crosses the upper flight.
    var roof_low: float=start-direction*.78
    var roof_high: float=finish+direction*2.9
    box(Vector3(width,.18,absf(roof_high-roof_low)),Vector3(centre,upper+2.65,(roof_low+roof_high)*.5),cream)
    # Close the upper part of the stair entrance above its existing fascia.
    var fascia_top: float=5.65
    var ceiling_bottom: float=upper+2.56
    box(Vector3(width,ceiling_bottom-fascia_top+.002,.30),
        Vector3(centre,(fascia_top+ceiling_bottom)*.5,face_z),stair_tile)
    for i in range(4):
        var z=start+direction*(3.0+float(i)*2.5)
        _strip(Vector3(centre-3.05,upper+2.51,z),Vector3(centre+3.05,upper+2.51,z),0.08)
        _lamp(Vector3(centre,upper+2.25,z),1.1,7.0)
    # Small recessed ventilation insert inside the cream transverse soffit.
    var vent_z: float=start-direction*1.10
    box(Vector3(width*.70,.016,.32),Vector3(centre,5.637,vent_z),black)
    for j in range(35):
        box(Vector3(.015,.018,.32),Vector3(centre-width*.34+float(j)*width*.68/34.0,5.625,vent_z),cream)
    _point("StairApproach"+str(int(direction)),Vector3(centre,FY,start-direction*0.8),"waypoint")
    _point("UpperLanding"+str(int(direction)),Vector3(centre,upper,finish+direction),"waypoint")


func _railway() -> void:
    var detail=preload("res://modules/stations/malinovka/track_detail.gd").new()
    detail.name="StationBaseDetailedTracks";detail.start_z=track_min_z;detail.finish_z=track_max_z;add_child(detail)
    for direction in [-1.0,1.0]:
        var end=ZA if direction<0.0 else ZB
        for tx in [0.992,-11.732]:
            var centre=float(tx)
            # Low rectangular concrete throat; no circular intrados at either end.
            _solid(Vector3(3.88,.20,10.0),Vector3(centre,TZ_PORTAL_TOP+.10,end+direction*5.0),wall_stone)
            for side in [-1.0,1.0]:
                for h in [0.8,1.1,1.45,1.85]:rod(Vector3(centre+side*1.80,float(h),end),Vector3(centre+side*1.80,float(h),end+direction*10.0),0.022,black)
                for j in range(13):box(Vector3(0.02,1.2,0.05),Vector3(centre+side*1.82,1.4,end+direction*(float(j)+0.5)*0.75),metal)
            for j in range(14):
                var z=end+direction*(float(j)+0.5)*0.7
                rod(Vector3(centre-1.91,2.64,z),Vector3(centre-1.91,0.25,z),0.025,black)
                rod(Vector3(centre+1.91,2.64,z),Vector3(centre+1.91,0.25,z),0.025,black)


func _equipment() -> void:
    for direction in [-1.0,1.0]:
        var z=(ZA+1.0) if direction<0.0 else (ZB-1.0)
        for side in [-1.0,1.0]:
            var p=Vector3(CX+side*3.05,5.15,z)
            box(Vector3(0.20,0.15,0.33),p,cream)
            sphere(Vector3(0.09,0.07,0.03),p+Vector3(0,-0.015,-direction*0.18),black)
            box(Vector3(0.27,0.33,0.20),p+Vector3(side*0.18,-0.32,0),metal)
        var cabinet=Vector3(CX-3.79,FY+0.65,z)
        box(Vector3(0.68,1.3,0.22),cabinet,_material(Color("#a61f24"),0.25,0.36))
        rod(cabinet+Vector3(0.22,-0.08,-direction*0.13),cabinet+Vector3(0.22,0.10,-direction*0.13),0.012,metal)
    var infrastructure=get_node("StationInfrastructure")
    for child in infrastructure.get_children():
        if child is Node3D and "Portal" in str(child.name):child.position.y=5.05


func _point(label: String,p: Vector3,role: String,yaw: float=0.0) -> void:
    var node=Marker3D.new();node.name=label;node.position=p;node.rotation.y=yaw
    node.set_meta("portable_role",role);get_node("PassengerAnchors").add_child(node)


func _anchors() -> void:
    for side in [-1.0,1.0]:
        var tx=0.992 if side>0 else -11.732
        _point("V106StopTrack"+str(1 if side>0 else 2),Vector3(tx,0,STOP_Z),"stop")
        for z in [0.0,12.0,24.0,36.0,48.0,60.0,72.0,84.0]:
            _point("Waiting_%s_%s" % [str(side),str(z)],Vector3(CX+side*3.9,FY,float(z)),"waiting")

func _north_lift_corridor() -> void:
    var data: Dictionary=layout.malinovka_head
    var front=float(data.corridor_front_z_m);var back=float(data.corridor_back_z_m)
    var length=front-back;var middle=(front+back)*0.5
    var x=CX+float(data.corridor_centre_offset_x_m)
    var height=float(data.corridor_clear_height_m)
    var ribbed=_material(Color("#b9b8ac"),0.38,0.34)
    # The existing shifted stair wall is the full-height separating wall on the left.
    # New surfaces sit beyond it, rather than sharing its face and causing flicker.
    _solid(Vector3(1.30,0.20,length+0.12),Vector3(x+0.01,FY-0.10,middle),floor_light)
    _solid(Vector3(0.10,height,length),Vector3(CX+4.37,FY+height*0.5,middle),ribbed)
    _solid(Vector3(1.30,0.16,length+0.12),Vector3(x+0.01,FY+height+0.08,middle),cream)
    # Door opening remains clear in both native and prepared pedestrian collisions.
    for side in [-1.0,1.0]:
        _solid(Vector3(.155,height,.18),Vector3(x+.01+side*.5725,FY+height*.5,back-.09),cream)
    _solid(Vector3(1.0,height-2.38,.18),Vector3(x+.01,FY+(height+2.38)*.5,back-.09),cream)
    box(Vector3(0.012,height,length),Vector3(CX+3.128,FY+height*0.5,middle),ribbed)
    for i in range(int(ceilf(length/0.055))+1):
        var z=back+float(i)*0.055
        if z>front:break
        for offset in [3.14,4.315]:
            box(Vector3(0.008,height-0.04,0.009),Vector3(CX+float(offset),FY+height*0.5,z),seam)
    var header_bottom=FY+height+0.15
    _solid(Vector3(1.30,5.35-header_bottom,0.16),Vector3(x+0.01,(5.35+header_bottom)*0.5,front-0.08),cream)
    # Two continuous stainless rails on both sides, with returned ends and wall brackets.
    for side in [-1.0,1.0]:
        var rail_x=x+side*0.51
        for h in [0.70,0.95]:
            var a=Vector3(rail_x,FY+float(h),front-0.15)
            var b=Vector3(rail_x,FY+float(h),back+0.55)
            rod(a,b,0.022,metal)
            for end in [a,b]:rod(end,end+Vector3(side*0.075,0,0),0.022,metal)
            for i in range(5):
                var z=lerpf(front-0.3,back+0.65,float(i)/4.0)
                rod(Vector3(rail_x,FY+float(h),z),Vector3(rail_x+side*0.07,FY+float(h)-0.07,z),0.010,metal)
    # A recessed static lift door is at the far end of an actually walkable passage.
    for side in [-1.0,1.0]:
        box(Vector3(.055,2.38,.06),Vector3(x+side*.54,FY+1.19,back+.07),metal)
    box(Vector3(1.12,.055,.06),Vector3(x,FY+2.38,back+.07),metal)
    # Sprite3D retains the opaque door appearance without generating a mesh wall collider.
    var door:=Sprite3D.new();door.name="WalkThroughLiftDoor"
    door.texture=load(ART+"lift_door_face.svg");door.pixel_size=.0085
    door.position=Vector3(x,FY+1.13,back+.13);add_child(door)
    _lift_cabin(x,back)
    box(Vector3(0.08,0.20,0.025),Vector3(x+0.57,FY+1.12,back+0.115),black)
    sphere(Vector3(0.025,0.025,0.013),Vector3(x+0.57,FY+1.12,back+0.136),_material(Color("#4988b8"),0.0,0.25))
    box(Vector3(1.25,0.045,0.10),Vector3(x,FY+0.018,back+0.18),metal)
    # Single front-facing corridor sign; no duplicate lift entrance at the far station end.
    box(Vector3(1.19,0.50,0.06),Vector3(x,FY+2.73,front-0.05),metal)
    picture("lift_clear.svg",Vector2(1.13,0.44),Vector3(x,FY+2.73,front-0.014),0.0)
    for dx in [-0.40,0.40]:rod(Vector3(x+float(dx),FY+2.98,front-0.05),Vector3(x+float(dx),FY+height,front-0.05),0.013,metal)
    _strip(Vector3(x,FY+height-0.08,back+0.35),Vector3(x,FY+height-0.08,front-0.25),0.07)
    _lamp(Vector3(x,FY+height-0.25,middle),0.65,4.8)
    _point("MalinovkaHeadLiftEntry",Vector3(x,FY,front+0.4),"waypoint")
    _point("MalinovkaHeadLiftDoor",Vector3(x,FY,back+0.65),"waypoint")


func _lift_cabin(door_x: float,front: float) -> void:
    var x: float=door_x-.09;var width: float=1.20;var depth: float=2.15;var h: float=2.45
    var back: float=front-depth;var mid: float=(front+back)*.5
    _solid(Vector3(width,.16,depth),Vector3(x,FY-.08,mid),floor_light)
    _solid(Vector3(width,.10,depth),Vector3(x,FY+h+.05,mid),cream)
    for side in [-1.0,1.0]:
        _solid(Vector3(.08,h,depth),Vector3(x+side*(width*.5-.04),FY+h*.5,mid),cream)
        rod(Vector3(x+side*.49,FY+.95,front-.25),Vector3(x+side*.49,FY+.95,back+.20),.025,metal)
    _solid(Vector3(width,h,.10),Vector3(x,FY+h*.5,back-.05),cream)
    picture("lift_graffiti.jpg",Vector2(.99,.66),Vector3(x,FY+1.53,back+.012),0)
    box(Vector3(.018,.54,.16),Vector3(x+.548,FY+1.12,front-.55),metal)
    for i in range(4):sphere(Vector3(.018,.018,.018),Vector3(x+.533,FY+.96+float(i)*.10,front-.55),amber if i==0 else metal)
    box(Vector3(.68,.025,1.2),Vector3(x,FY+h-.035,mid),glow)
    _lamp(Vector3(x,FY+h-.20,mid),.80,2.5)
    _point("SecretLiftCabin",Vector3(x,FY,mid),"waypoint")

func _exit_vestibules() -> void:
    for data in layout.stairs:
        var direction: float=float(data.direction)
        var x: float=CX+float(data.get("centre_offset_x_m",0.0))
        var finish: float=float(data.start_z_m)+direction*(29.5*float(layout.stair_run_m)+float(layout.stair_landing_m))
        var upper: float=FY+float(layout.stairs_per_end)*float(layout.stair_rise_m)
        var end: float=finish+direction*14.5
        # Common light finishes for both ends. Floor and ceiling start exactly
        # at the ends of the adjacent landing/ceiling runs.
        _solid(Vector3(5.8,.20,10.5),Vector3(x,upper-.10,finish+direction*9.25),floor_light)
        _solid(Vector3(6.0,.18,11.6),Vector3(x,upper+2.65,finish+direction*8.7),cream)
        for side in [-1.0,1.0]:
            _solid(Vector3(.20,2.565,10.95),Vector3(x+side*3.0,upper+1.2825,finish+direction*9.025),stair_tile)
        _solid(Vector3(6.0,2.565,.16),Vector3(x,upper+1.2825,end+.08*direction),stair_tile)
        var row_z: float=finish+direction*5.45
        for i in range(4):
            var gx: float=x-2.15+float(i)*1.05
            _solid(Vector3(.25,1.02,.92),Vector3(gx,upper+.51,row_z),metal)
            box(Vector3(.20,.045,.30),Vector3(gx,upper+1.055,row_z),black)
            sphere(Vector3(.025,.025,.025),Vector3(gx,upper+1.09,row_z),amber if i==3 else green)
            # The central lane is open; the remaining tripod arms are static geometry.
            if i!=1:
                rod(Vector3(gx,upper+.77,row_z),Vector3(gx+.62,upper+.77,row_z),.022,metal)
            rod(Vector3(gx,upper+.77,row_z),Vector3(gx,upper+.30,row_z+direction*.30),.022,metal)
        var booth:=Vector3(x+2.02,upper,finish+direction*7.0)
        _solid(Vector3(1.28,.72,1.60),booth+Vector3(0,.36,0),bench_stone)
        box(Vector3(1.34,.10,1.66),booth+Vector3(0,2.20,0),cream)
        for side in [-1.0,1.0]:
            _solid(Vector3(.025,1.44,1.60),booth+Vector3(side*.63,1.44,0),parapet_glass)
            _solid(Vector3(1.28,1.44,.025),booth+Vector3(0,1.44,side*.79),parapet_glass)
            for dz in [-.79,.79]:box(Vector3(.035,1.50,.035),booth+Vector3(side*.63,1.45,float(dz)),metal)
        box(Vector3(1.10,.06,.55),booth+Vector3(0,.88,0),seat_wood)
        box(Vector3(.32,.28,.035),booth+Vector3(0,1.13,0),black)
        for dz in [4.5,7.5]:
            var z: float=finish+direction*float(dz)
            box(Vector3(1.1,.035,.28),Vector3(x,upper+2.53,z),glow)
            _lamp(Vector3(x,upper+2.30,z),.85 if float(dz)<6 else .40,4.0)
        _point("ExitVestibule"+str(int(direction)),Vector3(x,upper,finish+direction*6.5),"waypoint")


func _driver_mirrors() -> void:
    for data in layout.driver_mirrors:
        _driver_mirror(data)
    for direction in [-1.0,1.0]:_end_parapets(direction)


func _driver_mirror(data: Dictionary) -> void:
    var root=Node3D.new();root.name=str(data.name)
    root.position=Vector3(float(data.x_m),FY+1.89,float(data.z_m))
    var side: float=1.0 if int(data.engine_track)==1 else -1.0
    root.position.z=ZA+1.0 if side>0.0 else ZB-1.0
    _tz_aim_mirror(root,side)
    root.set_meta("engine_track",int(data.engine_track));root.set_meta("departure_axis",str(data.departure_axis))
    add_child(root)
    var surface=MeshInstance3D.new();surface.name="ReflectingSurface"
    surface.set_script(preload("res://modules/stations/malinovka/driver_mirrors.gd"))
    var mesh=QuadMesh.new();mesh.size=Vector2(0.70,2.80)
    surface.mesh=mesh;surface.position.z=0.034;surface.set_meta("mirror_size",mesh.size)
    root.add_child(surface)
    var previous=construction_transform;construction_transform=previous*root.transform
    box(Vector3(0.78,2.88,0.05),Vector3.ZERO,metal)
    var outline: Array[Vector3]=[]
    for corner in range(4):
        var centre=Vector2(0.33*(1.0 if corner in [0,3] else -1.0),1.38*(1.0 if corner in [0,1] else -1.0))
        for i in range(9):
            var a=float(corner)*PI/2.0+float(i)*PI/16.0
            outline.append(Vector3(centre.x+0.06*cos(a),centre.y+0.06*sin(a),0.039))
    for i in range(outline.size()):rod(outline[i],outline[(i+1)%outline.size()],0.013,metal)
    cylinder(0.065,0.48,Vector3(0,-1.67,0),metal)
    cylinder(0.16,0.035,Vector3(0,-1.8725,0),metal)
    construction_transform=previous

func _rounded_north_guard(a: Vector3,b: Vector3) -> void:
    # Rounded stainless top corners, one middle rail, open infill as in the owner close-ups.
    var axis=(b-a).normalized();var r=0.11;var h=1.02
    var left=a+Vector3(0,h-r,0);var right=b+Vector3(0,h-r,0)
    rod(a,left,0.025,metal);rod(b,right,0.025,metal)
    for i in range(8):
        var u=float(i)*PI/16.0;var v=float(i+1)*PI/16.0
        rod(left+axis*r*(1.0-cos(u))+Vector3.UP*r*sin(u),left+axis*r*(1.0-cos(v))+Vector3.UP*r*sin(v),0.025,metal)
        rod(right-axis*r*(1.0-cos(u))+Vector3.UP*r*sin(u),right-axis*r*(1.0-cos(v))+Vector3.UP*r*sin(v),0.025,metal)
    rod(a+axis*r+Vector3.UP*h,b-axis*r+Vector3.UP*h,0.025,metal)
    rod(a+Vector3.UP*0.48,b+Vector3.UP*0.48,0.020,metal)
    for end in [a,b]:cylinder(0.07,0.028,end+Vector3(0,0.014,0),metal)


func _glass_guard(a: Vector3,b: Vector3) -> void:
    _rounded_north_guard(a,b)
    var axis=(b-a).normalized()
    var lo=a+axis*0.075+Vector3.UP*0.12
    var hi=b-axis*0.075+Vector3.UP*0.89
    quad(lo,lo+Vector3.UP*0.77,hi,hi-Vector3.UP*0.77,parapet_glass,axis.cross(Vector3.UP))
    for t in [0.12,0.88]:
        var p=a.lerp(b,float(t))
        for h in [0.22,0.78]:sphere(Vector3(0.032,0.032,0.032),p+Vector3.UP*float(h),metal)
    var body=StaticBody3D.new();body.name="GlassParapetCollision"
    body.position=(a+b)*0.5+Vector3.UP*0.50
    body.rotation.y=atan2(-axis.z,axis.x)
    var shape=BoxShape3D.new();shape.size=Vector3(a.distance_to(b),1.0,0.04)
    var collision=CollisionShape3D.new();collision.shape=shape;body.add_child(collision);add_child(body)


func _end_parapets(direction: float) -> void:
    var north=direction<0.0
    var front=float(layout.malinovka_head.corridor_front_z_m) if north else float(layout.stairs[1].start_z_m)
    var side=1.0 if north else -1.0
    var return_z=front-direction*0.15
    # Rails stay behind the mirror plane, with a clear 0.30 m longitudinal gap.
    var mirror_z=front-direction*1.20
    var approach_z=mirror_z+direction*0.30
    var inner=4.42 if north else 3.56
    _glass_guard(Vector3(CX+side*4.90,FY,approach_z),Vector3(CX+side*4.90,FY,return_z))
    _glass_guard(Vector3(CX+side*4.90,FY,return_z),Vector3(CX+side*inner,FY,return_z))
    var opposite_inner=3.96 if north else 3.56
    _glass_guard(Vector3(CX-side*4.91,FY,return_z),Vector3(CX-side*opposite_inner,FY,return_z))


func _portal_closure(direction: float) -> void:
    var end=ZA if direction<0.0 else ZB
    var z=end+direction*0.035;var top=5.66
    var concrete=_material(Color("#474b4d"),0.0,0.82)
    for track_x in [0.992,-11.732]:
        var x=float(track_x)
        # Straight lintel across the rectangular opening; clock face stays on this fascia.
        box(Vector3(3.88,top-4.45,0.20),Vector3(x,(top+4.45)*0.5,z+direction*0.05),concrete)
        for side in [-1.0,1.0]:
            var wall_x=x+side*1.94
            _solid(Vector3(.06,TZ_PORTAL_TOP+.55,10.02),Vector3(wall_x+side*.03,(TZ_PORTAL_TOP-.55)*.5,end+direction*4.99),concrete)
        box(Vector3(3.90,0.18,10.05),Vector3(x,-0.50,end+direction*5.0),concrete)
    # Close only solid architectural bays; keep the stair and single lift corridor open.
    _solid(Vector3(0.27,top+0.42,0.20),Vector3(CX+8.435,(top-0.42)*0.5,z+direction*0.05),concrete)
    _solid(Vector3(0.27,top+0.42,0.20),Vector3(CX-8.435,(top-0.42)*0.5,z+direction*0.05),concrete)
    if direction<0.0:
        _solid(Vector3(1.102,top+0.42,0.20),Vector3(CX-3.871,(top-0.42)*0.5,z-0.05),wall_stone)
        var beam_bottom=FY+float(layout.malinovka_head.corridor_clear_height_m)+0.15
        _solid(Vector3(1.32,top-beam_bottom,0.20),Vector3(CX+3.78,(top+beam_bottom)*0.5,z-0.05),cream)
    else:
        for side in [-1.0,1.0]:
            _solid(Vector3(1.202,top+0.42,0.20),Vector3(CX+side*3.821,(top-0.42)*0.5,z+0.05),wall_stone)

    _solid(Vector3(4.32,0.92,0.20),Vector3(CX,6.11,z+direction*0.05),cream)

func _panel_art_material(crop: Vector2,central: bool,flipped: bool,_width: float,plain: bool=false) -> ShaderMaterial:
    var material=ShaderMaterial.new()
    material.shader=preload("res://modules/stations/malinovka/art/unified_wall.gdshader")
    material.set_shader_parameter("artwork",load(ART+"name_wall.jpg"))
    material.set_shader_parameter("letter_relief",load(ART+"name_height.png"))
    material.set_shader_parameter("plain_panel",plain)
    material.set_shader_parameter("crop",crop)
    material.set_shader_parameter("central",central)
    material.set_shader_parameter("flip_pattern",flipped)
    material.set_shader_parameter("enamel",Color("#f0e2c9"))
    return material

func _botanical_panel(p: Vector3,yaw: float,index: int,direction: float) -> void:
    # Photographic raspberry stems and serrated leaves, not unrelated vector drawings.
    var crops=[Vector2(0.065,0.202),Vector2(0.065,0.202),Vector2(0.875,0.982)]
    var mesh=QuadMesh.new();mesh.size=Vector2(1.302,float(layout.photo_finish.cream_panel_top_y_m)-float(layout.photo_finish.plinth_height_m)-float(layout.photo_finish.green_band_height_m)-.014)
    mesh.material=_panel_art_material(crops[index%3],false,direction<0.0 and index%2==1,1.32)
    var node=MeshInstance3D.new();node.name="ContinuousRaspberryPanel"
    node.mesh=mesh;node.position=p;node.rotation.y=yaw
    node.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
    add_child(node)

func _edge_downlight(side: float,z: float) -> void:
    var light=SpotLight3D.new();light.name="PlatformEdgeDiffuserDownlight"
    light.position=Vector3(CX+side*4.65,4.82,z)
    var target=Vector3(CX+side*2.3,FY,z)
    light.basis=Basis.looking_at(target-light.position)
    light.light_color=Color(1.0,0.98,0.92);light.light_energy=2.15
    light.spot_angle=64.0;light.spot_range=7.8;light.spot_attenuation=0.8
    light.shadow_enabled=false
    add_child(light)

func _column_birdsong() -> void:
    var song=preload("res://modules/stations/malinovka/column_birdsong.gd").new()
    song.name="SixCarvedColumnRobinSong"
    for z in layout.carved_column_z_m:
        for x in layout.column_rows_relative_x_m:
            song.columns.append(Vector3(CX+float(x),FY+1.50,float(z)))
    add_child(song)


# TZ75.6: station-local geometry/equipment; no runtime source construction adapter.
const TZ_CONSIST_LENGTH := 80.72875107237697
const TZ_NOSE_LOCAL_Z := -10.055000305175781
const TZ_CLOCK_Y := 4.42
const TZ_HEADER_FRONT := 0.015
const TZ_PORTAL_HALF := 1.94
const TZ_PORTAL_TOP := 4.45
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
        clock.position=Vector3(x,TZ_CLOCK_Y,portal-direction*.43)
        clock.rotation.y=0.0 if side>0.0 else PI
        clock.set_meta("mount","green_portal_rib");clock.set_meta("head_only",true)
        for dx in [-.82,.82]:
            var rib_t: float=acos(clampf((absf(x+float(dx)-CX)-float(layout.photo_finish.edge_light_x_m))/(8.33-float(layout.photo_finish.edge_light_x_m)),0,1))
            var top: float=_photo_hood(side,rib_t).y-.10
            box(Vector3(.035,top-(TZ_CLOCK_Y+.23),.035),Vector3(x+float(dx),(top+TZ_CLOCK_Y+.23)*.5,portal-direction*.30),metal)
            box(Vector3(.045,.035,.15),Vector3(x+float(dx),TZ_CLOCK_Y+.23,portal-direction*.36),metal)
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

const TZ_TRACK_SCRIPT := "res://modules/stations/malinovka/track_detail.gd"
const TZ_STOP_WALL_X := 8.23

func _tz_integrity() -> void:
    _tz_foundation(wall_dark)
    for data in layout.stairs:
        var centre: float=CX+float(data.get("centre_offset_x_m",0.0))
        var start: float=float(data.start_z_m)
        var direction: float=float(data.direction)
        var width: float=float(layout.stair_width_m)
        var run: float=float(layout.stair_run_m)
        var rise: float=float(layout.stair_rise_m)
        var landing: float=float(layout.stair_landing_m)
        var finish: float=start+direction*(29.5*run+landing)
        # Existing treads are already solid riser-to-base boxes with collisions.
        # Fill ONLY below the two thin landings; neither the stair path nor lift
        # corridor is closed, and no panel is placed across a running track.
        var middle: float=start+direction*(14.5*run+landing*.5)
        var underside: float=FY+15.0*rise-.20
        _tz_solid("MidLandingFoundation",Vector3(width,underside-FY,landing),Vector3(centre,(underside+FY)*.5,middle),stair_stone)
        underside=FY+30.0*rise-.20
        _tz_solid("UpperLandingFoundation",Vector3(width,underside-FY,4.0),Vector3(centre,(underside+FY)*.5,finish+direction*2.0),stair_stone)
        var far: float=finish+direction*4.0
        var edge: float=ZA if direction<0.0 else ZB
        _tz_solid("ExternalStairFoundation",Vector3(width+.64,FY+.55,absf(far-edge)),Vector3(centre,(FY-.55)*.5,(edge+far)*.5),stair_stone)
        # Return the two open ends of the upper roof to the existing cheek tops.
        var roof: float=FY+30.0*rise+2.56
        # Existing side walls already extend above the original roof.
        # Complete just its last 1.18 m and the final side-wall returns.
        _tz_solid("StairRoofEnd",Vector3(width,.18,1.18),Vector3(centre,roof+.09,start+direction*13.59),cream)
        for side in [-1.0,1.0]:
            _tz_solid("StairWallEnd",Vector3(.32,roof-FY,.55),Vector3(centre+side*(width*.5+.16),(roof+FY)*.5,start+direction*13.825),stair_tile)
        # This band is above pedestrian clearance, leaving the intended exit open.
        _tz_solid("StairExitHead",Vector3(width,.30,.16),Vector3(centre,roof-.15,far),cream)

    for side in [-1.0,1.0]:
        _tz_solid("TrackWallHead",Vector3(.25,.10,105),Vector3(CX+side*8.56,5.75,MID),pale_green)

    var corridor: Dictionary=layout.malinovka_head
    var back: float=float(corridor.corridor_back_z_m)-.06
    var front: float=minf(ZA,float(corridor.corridor_front_z_m)+.06)
    _tz_solid("LiftCorridorFoundation",Vector3(1.30,FY-.20+.55,front-back),Vector3(CX+float(corridor.corridor_centre_offset_x_m)+.01,(FY-.20-.55)*.5,(front+back)*.5),stair_stone)
