# TZ81.1: module-specific source revision for automatic PCK repack; runtime unchanged.
extends "res://modules/stations/ploshchad_lenina/station_builder.gd"

# TZ75.5: portable head-stop envelope; original Station Base frames remain intact.
const TZ_CONSIST_LENGTH := 80.72875107237697
const TZ_NOSE_LOCAL_Z := -10.055000305175781
const TZ_CLOCK_Y := 5.12
const TZ_HEADER_FRONT := 0.125
const TZ_MIRROR_LEAD := 1.10
const TZ_TAIL_HALF := 3.86
## Owner archive V67. Independent Station Base block, with a true hole for the lower interchange.
const ART := "res://modules/stations/ploshchad_lenina/art/"
const NORTH := -4.976
const SOUTH := 84.20
const WELL_BACK := 41.0
const WELL_TOP := 53.0
const WELL_HALF := 2.0
const WELL_WALL_THICKNESS := .16
const LOWER := FY-5.40
const VAULT_RADIUS := 8.96
const VAULT_SPRING := 3.94
const VAULT_RISE := 3.88
var wall_stone: StandardMaterial3D
var pale: StandardMaterial3D
var stair_stone: StandardMaterial3D
var bench_oak: StandardMaterial3D
var portal_grey: StandardMaterial3D
var end_marble: ShaderMaterial
var end_plaster: ShaderMaterial
var grey: StandardMaterial3D
var dark: StandardMaterial3D
var gold: StandardMaterial3D
var yellow: StandardMaterial3D
var glass: StandardMaterial3D
var vault_plaster: ShaderMaterial
var advert_material: ShaderMaterial
var advert_index: int=0

func _ready() -> void:
    var line_work: RefCounted=_line_work()
    if line_work!=null: line_work.begin(self)
    if not await _line_checkpoint(): return
    super._ready();begin_station()
    for child in get_children():
        if not await _line_checkpoint(): return
        if child is OmniLight3D:child.queue_free()
    if not await _line_checkpoint(): return
    white=_photo("ceiling_paint.jpg",Vector2(1.4,1.4),0.87)
    if not await _line_checkpoint(): return
    white.normal_enabled=true;white.normal_texture=load(ART+"ceiling_paint_normal.png");white.normal_scale=0.18
    if not await _line_checkpoint(): return
    vault_plaster=ShaderMaterial.new();vault_plaster.shader=preload("res://modules/stations/ploshchad_lenina/cement_plaster.gdshader");vault_plaster.set_shader_parameter("paint",load(ART+"ceiling_paint.jpg"))
    if not await _line_checkpoint(): return
    wall_stone=_photo("wall_breccia.jpg",Vector2(1.15,0.58),0.41)
    if not await _line_checkpoint(): return
    pale=_photo("white_marble.jpg",Vector2(1.10,0.58),0.44)
    if not await _line_checkpoint(): return
    stair_stone=_photo("floor_veined.jpg",Vector2(.90,.35),.48)
    stair_stone.albedo_color=Color(.45,.46,.44)
    bench_oak=_photo("bench_oak.jpg",Vector2(.65,.30),.46)
    bench_oak.metallic_specular=.36
    portal_grey=_photo("ceiling_paint.jpg",Vector2(1.2,1.2),.86)
    portal_grey.albedo_color=Color(.69,.70,.69)
    end_marble=_end_material("white_marble.jpg",Color(.94,.93,.88),.12,true)
    end_plaster=_end_material("ceiling_paint.jpg",Color(.94,.93,.89),.14,false)
    if not await _line_checkpoint(): return
    grey=_photo("floor_grey.jpg",Vector2(0.60,0.60),0.29)
    if not await _line_checkpoint(): return
    grey.normal_enabled=true;grey.normal_texture=load(ART+"floor_grey_normal.png");grey.normal_scale=0.07;grey.metallic_specular=0.48
    if not await _line_checkpoint(): return
    dark=_photo("floor_dark.jpg",Vector2(0.65,0.65),0.33)
    if not await _line_checkpoint(): return
    granite=dark;yellow=_material(Color("#d6b341"),0,0.68)
    if not await _line_checkpoint(): return
    gold=_material(Color("#ac8c4e"),0.72,0.33)
    if not await _line_checkpoint(): return
    glass=_material(Color(0.78,0.87,0.84,0.25),0.12,0.12);glass.transparency=BaseMaterial3D.TRANSPARENCY_ALPHA;glass.cull_mode=BaseMaterial3D.CULL_DISABLED
    if not await _line_checkpoint(): return
    await _setup_advertising()
    if not await _line_checkpoint(): return
    await _platform();await _walls();await _vault();await _lower_interchange();await _order_pylon()
    if not await _line_checkpoint(): return
    await _exit(-1.0,NORTH,false);await _exit(1.0,SOUTH,true)
    if not await _line_checkpoint(): return
    await _track_details();await _portal_equipment();await _fittings()
    if not await _line_checkpoint(): return
    _tz_integrity()
    if not await _line_checkpoint(): return
    await flush()
    if line_work!=null: line_work.finish(self)
func _photo(file: String,slab: Vector2,roughness: float) -> StandardMaterial3D:
    var m := StandardMaterial3D.new();m.albedo_texture=load(ART+file);m.roughness=roughness
    m.uv1_triplanar=true;m.uv1_world_triplanar=true;m.uv1_triplanar_sharpness=8.0;m.uv1_scale=Vector3(1.0/slab.x,1.0/slab.y,1.0/slab.x)
    m.texture_filter=BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
    return m

func _solid_box(size: Vector3,p: Vector3,mat: Material,basis: Basis=Basis.IDENTITY) -> void:
    box(size,p,mat,basis)
    var body := StaticBody3D.new();body.name="StationStructure";body.position=p;body.basis=basis
    var shape := BoxShape3D.new();shape.size=size;var c := CollisionShape3D.new();c.shape=shape;body.add_child(c);add_child(body)

func _floor_rectangle(x0: float,x1: float,z0: float,z1: float,mat: Material,y: float=FY+0.014) -> void:
    if not await _line_checkpoint(): return
    if x1-x0<0.001 or z1-z0<0.001:return
    # Clip every paving/inlay rectangle around the actual stairwell, including narrow crossing strips.
    var xs: Array[float]=[x0,x1];var zs: Array[float]=[z0,z1]
    for x in [CX-WELL_HALF,CX+WELL_HALF,CX-TZ_TAIL_HALF,CX+TZ_TAIL_HALF]:
        if not await _line_checkpoint(): return
        if x>x0 and x<x1:xs.append(x)
    for z in [WELL_BACK,WELL_TOP,NORTH,NORTH+.79,SOUTH-.79,SOUTH]:
        if not await _line_checkpoint(): return
        if z>z0 and z<z1:zs.append(z)
    # A long paving box would still share only eight lights across the entire hall.
    for i in range(1,18):
        var cut: float=ZA+float(i)*6.0
        if cut>z0 and cut<z1:zs.append(cut)
    xs.sort();zs.sort()
    for i in range(xs.size()-1):
        if not await _line_checkpoint(): return
        for j in range(zs.size()-1):
            if not await _line_checkpoint(): return
            var x: float=(xs[i]+xs[i+1])*0.5;var z: float=(zs[j]+zs[j+1])*0.5
            if (z<NORTH or z>SOUTH) and absf(x-CX)>TZ_TAIL_HALF: continue
            if absf(x-CX)<WELL_HALF and z>WELL_BACK and z<WELL_TOP:continue
            var half: float=minf(_platform_half_width(zs[j]),_platform_half_width(zs[j+1]))
            var left: float=maxf(xs[i],CX-half)
            var right: float=minf(xs[i+1],CX+half)
            if right>left:box(Vector3(right-left,0.012,zs[j+1]-zs[j]),Vector3((left+right)*.5,y,z),mat)

func _platform() -> void:
    if not await _line_checkpoint(): return
    # Station Base is deliberately split; no original full platform or hidden collider covers the opening.
    for side in [-1.0,1.0]:
        if not await _line_checkpoint(): return
        _plan_body("IslandBypassSlab",_bypass_outline(side,NORTH,SOUTH,0.0),FY-.20,FY,grey)
    for interval in [Vector2(NORTH,WELL_BACK),Vector2(WELL_TOP,SOUTH)]:
        if not await _line_checkpoint(): return
        _solid_box(Vector3(4.0,0.20,interval.y-interval.x),Vector3(CX,FY-0.10,(interval.x+interval.y)*0.5),grey)
    await _floor_rectangle(CX-5,CX+5,ZA,ZB,grey)
    var veined := _photo("floor_veined.jpg",Vector2(0.60,0.60),0.32)
    for row in range(175):
        if not await _line_checkpoint(): return
        for col in range(15):
            if not await _line_checkpoint(): return
            if (row*7+col*11)%17!=0:continue
            var x: float=CX-4.30+(float(col)+0.5)*0.5733;var z: float=ZA+float(row)*0.60
            await _floor_rectangle(x-0.285,x+0.285,z,z+0.595,veined,FY+0.022)
    # Long interlocking double rectangular frames, matching the photographed grey/black pattern.
    for i in range(15):
        if not await _line_checkpoint(): return
        var z0: float=ZA+float(i)*7.0;var z1: float=minf(z0+7.0,ZB)
        for inset in [0.0,0.58]:
            if not await _line_checkpoint(): return
            var left: float=CX-3.90+float(inset);var right: float=CX+3.90-float(inset)
            var front: float=z0+0.26+float(inset);var back: float=z1-0.26-float(inset)
            var w: float=0.25 if inset==0.0 else 0.17
            await _floor_rectangle(left,left+w,front,back,dark,FY+0.030);await _floor_rectangle(right-w,right,front,back,dark,FY+0.030)
            await _floor_rectangle(left+w,right-w,front,front+w,dark,FY+0.030);await _floor_rectangle(left+w,right-w,back-w,back,dark,FY+0.030)
    for side in [-1.0,1.0]:
        if not await _line_checkpoint(): return
        await _floor_rectangle(CX+side*4.75-0.25,CX+side*4.75+0.25,ZA,ZB,grey,FY+0.032)
        box(Vector3(0.17,0.014,SOUTH-NORTH-1.58),Vector3(CX+side*4.40,FY+0.037,(NORTH+SOUTH)*.5),yellow)
        for end in [NORTH,SOUTH]:
            for j in range(24):
                var z0: float=float(end)+(.04+.75*float(j)/24.0)*(1.0 if end==NORTH else -1.0)
                var z1: float=float(end)+(.04+.75*float(j+1)/24.0)*(1.0 if end==NORTH else -1.0)
                _edge_ribbon(CX+side*_platform_half_width(z0),z0,CX+side*_platform_half_width(z1),z1,side,.50,FY+.032,grey)
                _edge_ribbon(CX+side*(_platform_half_width(z0)-.515),z0,CX+side*(_platform_half_width(z1)-.515),z1,side,.17,FY+.037,yellow)
        for i in range(875):
            if not await _line_checkpoint(): return
            if ZA+float(i)*.12-.010<NORTH+.79 or ZA+float(i)*.12+.010>SOUTH-.79: continue
            for dx in [-0.05,0.0,0.05]:
                if not await _line_checkpoint(): return
                cylinder(0.010,0.004,Vector3(CX+side*4.40+float(dx),FY+0.047,ZA+float(i)*0.12),yellow)

func _walls() -> void:
    if not await _line_checkpoint(): return
    var alt := _photo("wall_breccia_alt.jpg",Vector2(1.2,0.6),0.42)
    var joint := _material(Color("#5f5548"),0,0.80)
    for side in [-1.0,1.0]:
        if not await _line_checkpoint(): return
        var x: float=CX+side*8.90
        box(Vector3(0.28,0.56,105),Vector3(x,0.28,MID),dark)
        box(Vector3(0.27,3.00,105),Vector3(x,2.06,MID),joint)
        for row in range(6):
            if not await _line_checkpoint(): return
            for col in range(105):
                if not await _line_checkpoint(): return
                var z: float=ZA+(float(col)+0.5);var y: float=0.56+(float(row)+0.5)*0.50
                box(Vector3(0.020,0.496,0.996),Vector3(x-side*0.145,y,z),alt if (row*3+col*7)%5<2 else wall_stone)
        box(Vector3(0.28,0.34,105),Vector3(x,3.73,MID),pale)
        for y in [3.61,3.68]:
            if not await _line_checkpoint(): return
            rod(Vector3(x-side*0.18,float(y),ZA),Vector3(x-side*0.18,float(y),ZB),0.009,black)
        # Exactly three names, two interleaved route maps, centred on the station.
        for offset in [-25.0,0.0,25.0]:
            if not await _line_checkpoint(): return
            var z: float=MID+float(offset)
            box(Vector3(0.023,2.10,4.2),Vector3(x-side*0.165,2.38,z),pale)
            if side<0.0:picture("name_ru.jpg",Vector2(4.2,2.10),Vector3(x-side*0.190,2.38,z),-side*PI/2.0)
            else:_name_be(Vector3(x-side*0.19,2.38,z),-side*PI/2.0)
        for offset in [-12.5,12.5]:
            if not await _line_checkpoint(): return
            picture("route_track1.svg" if side>0 else "route_track2.svg",Vector2(4.70,0.745),Vector3(x-side*0.18,2.72,MID+float(offset)),-side*PI/2.0,true)
        # Four evenly spaced raised information bays on each track wall.
        for offset in [-31.0,-10.333333,10.333333,31.0]:
            await _raised_sign_bay(side,MID+float(offset),"platform_north_owner.svg" if offset<0.0 else "platform_south_owner.svg")

func _raised_sign_bay(side: float,z: float,file: String) -> void:
    if not await _line_checkpoint(): return
    # 131444 / 131507 / 131535: the board sits on a raised white cornice bay, with splayed end cheeks.
    var front: float=CX+side*7.80
    var back: float=CX+side*8.42
    var outward := Vector3(-side,0,0)
    var a := Vector3(front,3.87,z-2.46)
    var b := Vector3(front,3.87,z+2.46)
    var c := Vector3(front,4.80,z+2.46)
    var d := Vector3(front,4.80,z-2.46)
    var e := Vector3(back,3.96,z-2.91)
    var f := Vector3(back,3.96,z+2.91)
    var g := Vector3(back,4.58,z+2.91)
    var h := Vector3(back,4.58,z-2.91)
    quad(a,b,c,d,white,outward)
    quad(a,d,h,e,white,Vector3(0,0,-1))
    quad(b,f,g,c,white,Vector3(0,0,1))
    quad(d,c,g,h,white,Vector3.UP)
    quad(a,e,f,b,white,Vector3.DOWN)
    quad(e,h,g,f,white,-outward)
    # The frame and printed face are entirely in front of the projecting bay, clear of the cove lip.
    box(Vector3(0.056,0.786,4.49),Vector3(front-side*0.032,4.335,z),metal)
    picture(file,Vector2(4.40,0.712),Vector3(front-side*0.065,4.335,z),-side*PI/2.0)

func _name_be(p: Vector3,yaw: float) -> void:
    var root := preload("res://modules/stations/ploshchad_lenina/contour_letters.gd").new()
    root.name="BronzeBelarusianStationLetters";root.position=p;root.rotation.y=yaw;add_child(root)

func _vault() -> void:
    if not await _line_checkpoint(): return
    # Continuous low ellipse, with shallow construction joints; cove light bays form the visible scalloped wash.
    var length: float=SOUTH-NORTH
    for bay in range(26):
        if not await _line_checkpoint(): return
        var z0: float=NORTH+float(bay)*length/26.0;var z1: float=NORTH+float(bay+1)*length/26.0
        var mat: Material=vault_plaster
        for j in range(72):
            if not await _line_checkpoint(): return
            var a0: float=float(j)*PI/72.0;var a1: float=float(j+1)*PI/72.0
            var a := Vector3(CX+VAULT_RADIUS*cos(a0),VAULT_SPRING+VAULT_RISE*sin(a0),z0)
            var b := Vector3(CX+VAULT_RADIUS*cos(a1),VAULT_SPRING+VAULT_RISE*sin(a1),z0)
            quad(a,b,Vector3(b.x,b.y,z1),Vector3(a.x,a.y,z1),mat,Vector3(CX-(a.x+b.x)*0.5,-1,0))
            # Closed outer plaster shell; the end walls below use this same inner arch profile.
            var outer_a: Vector3=a+Vector3(cos(a0),sin(a0),0)*0.16
            var outer_b: Vector3=b+Vector3(cos(a1),sin(a1),0)*0.16
            quad(outer_a,Vector3(outer_a.x,outer_a.y,z1),Vector3(outer_b.x,outer_b.y,z1),outer_b,white,Vector3((a.x+b.x)*0.5-CX,1,0))
        if bay%2==0:
            for side in [-1.0,1.0]:
                if not await _line_checkpoint(): return
                var p:=Vector3(CX+side*7.92,4.48,(z0+z1)*.5)
                var wash:=SpotLight3D.new();wash.name="VaultCoveWash"
                wash.position=p;wash.basis=Basis.looking_at(Vector3(-side*3.0,2.65,0),Vector3.UP)
                wash.light_color=Color(.95,.98,1.0);wash.light_energy=1.65
                wash.spot_range=8.5;wash.spot_angle=48.0;wash.spot_attenuation=1.15
                wash.shadow_enabled=false;add_child(wash)
                var light:=OmniLight3D.new();light.position=p;light.light_color=Color(.96,.98,1.0)
                light.light_energy=.34;light.omni_range=5.8;light.omni_attenuation=1.5;light.shadow_enabled=false;add_child(light)
    for side in [-1.0,1.0]:
        if not await _line_checkpoint(): return
        # One closed stepped section replaces the disconnected triangular strips of the first version.
        var section := PackedVector2Array()
        for p in [Vector2(8.92,3.82),Vector2(8.04,3.82),Vector2(8.04,3.98),Vector2(8.21,4.12),Vector2(8.21,4.42),Vector2(8.80,4.42),Vector2(8.80,4.57),Vector2(8.92,4.57)]:
            if not await _line_checkpoint(): return
            section.append(Vector2(CX+side*p.x,p.y))
        await extrusion(section,NORTH-0.05,SOUTH+0.05,white)
        box(Vector3(0.15,0.04,length),Vector3(CX+side*8.48,4.29,MID),glow)
    for z in [8.0,27.0,63.0,77.0]:
        if not await _line_checkpoint(): return
        var light := OmniLight3D.new();light.position=Vector3(CX,5.5,float(z));light.omni_range=17;light.light_energy=0.40;light.light_color=Color(0.96,0.96,0.87);add_child(light)

func _vault_height_at(x: float) -> float:
    # Use the same 72 straight mesh segments as the barrel roof, including at inserted portal edges.
    var angle: float=acos(clampf(x/VAULT_RADIUS,-1.0,1.0))
    var j: int=mini(71,int(floor(angle*72.0/PI)))
    var a0: float=float(j)*PI/72.0;var a1: float=float(j+1)*PI/72.0
    var x0: float=VAULT_RADIUS*cos(a0);var x1: float=VAULT_RADIUS*cos(a1)
    return lerpf(VAULT_SPRING+VAULT_RISE*sin(a0),VAULT_SPRING+VAULT_RISE*sin(a1),clampf((x0-x)/(x0-x1),0.0,1.0))

func _vault_end(direction: float,start: float) -> void:
    if not await _line_checkpoint(): return
    # Close the full elliptical tympanum, not only the narrow stair lintel. Keep exactly three openings.
    var xs: Array[float]=[-VAULT_RADIUS,-8.252,-4.472,-3.60,3.60,4.472,8.252,VAULT_RADIUS]
    for i in range(1,72):
        if not await _line_checkpoint(): return
        xs.append(VAULT_RADIUS*cos(float(i)*PI/72.0))
    xs.sort()
    var front: float=start-direction*0.125
    var back: float=start+direction*0.27
    for i in range(xs.size()-1):
        if not await _line_checkpoint(): return
        var x0: float=xs[i];var x1: float=xs[i+1]
        if x1-x0<0.0001:continue
        var centre_x: float=(x0+x1)*0.5
        var stair: bool=absf(centre_x)<3.60
        var track: bool=absf(centre_x)>4.472 and absf(centre_x)<8.252
        var bottom: float=4.96 if stair else 4.80 if track else -0.35
        var y0: float=_vault_height_at(x0)
        var y1: float=_vault_height_at(x1)
        var low: float=minf(4.10,minf(y0,y1)) if bottom<4.10 else bottom
        for z in [front,back]:
            if not await _line_checkpoint(): return
            var hint:=Vector3(0,0,-direction if z==front else direction)
            if track:
                # This grey band is part of the end-wall mesh, not a second covering box.
                quad(Vector3(CX+x0,4.80,z),Vector3(CX+x1,4.80,z),Vector3(CX+x1,5.36,z),Vector3(CX+x0,5.36,z),portal_grey,hint)
                quad(Vector3(CX+x0,5.36,z),Vector3(CX+x1,5.36,z),Vector3(CX+x1,y1,z),Vector3(CX+x0,y0,z),end_plaster,hint)
            else:
                quad(Vector3(CX+x0,low,z),Vector3(CX+x1,low,z),Vector3(CX+x1,y1,z),Vector3(CX+x0,y0,z),end_plaster,hint)
            if bottom<low:
                quad(Vector3(CX+x0,bottom,z),Vector3(CX+x1,bottom,z),Vector3(CX+x1,low,z),Vector3(CX+x0,low,z),end_marble,Vector3(0,0,-direction if z==front else direction))
        quad(Vector3(CX+x0,y0,front),Vector3(CX+x1,y1,front),Vector3(CX+x1,y1,back),Vector3(CX+x0,y0,back),end_plaster,Vector3.UP)
        quad(Vector3(CX+x0,bottom,front),Vector3(CX+x0,bottom,back),Vector3(CX+x1,bottom,back),Vector3(CX+x1,bottom,front),portal_grey if track else end_plaster,Vector3.DOWN)
        # Close the thickness of the roof on the exposed arch perimeter as well.
        var outer0 := Vector3(CX+x0+x0/VAULT_RADIUS*0.16,y0+(y0-VAULT_SPRING)/VAULT_RISE*0.16,front)
        var outer1 := Vector3(CX+x1+x1/VAULT_RADIUS*0.16,y1+(y1-VAULT_SPRING)/VAULT_RISE*0.16,front)
        quad(Vector3(CX+x0,y0,front),Vector3(CX+x1,y1,front),outer1,outer0,end_plaster,Vector3(0,0,-direction))
    for side in [-1.0,1.0]:
        if not await _line_checkpoint(): return
        # Solid jambs meet the stair cheek walls and the two tunnel mouths without a diagonal opening.
        # Jamb volume is already formed by the closed end-wall surfaces.
        for dx in [4.472,8.252]:
            if not await _line_checkpoint(): return
            var x: float=CX+side*float(dx)
            quad(Vector3(x,-0.35,front),Vector3(x,-0.35,back),Vector3(x,4.80,back),Vector3(x,4.80,front),end_marble,Vector3(side,0,0))

func _lower_interchange() -> void:
    if not await _line_checkpoint(): return
    var length: float=WELL_TOP-WELL_BACK
    for side in [-1.0,1.0]:
        if not await _line_checkpoint(): return
        var x: float=CX+side*(WELL_HALF+WELL_WALL_THICKNESS*.5)
        _solid_box(Vector3(WELL_WALL_THICKNESS,5.65,length),Vector3(x,FY-2.70,(WELL_TOP+WELL_BACK)*0.5),pale)
        box(Vector3(0.21,0.24,length),Vector3(x,FY+0.12,(WELL_TOP+WELL_BACK)*0.5),grey)
        for i in range(10):
            if not await _line_checkpoint(): return
            var z: float=WELL_BACK+(float(i)+0.5)*length/10.0
            box(Vector3(0.018,0.93,length/10.0-0.025),Vector3(x,FY+0.77,z),glass)
            rod(Vector3(x,FY+0.23,z-length/20.0),Vector3(x,FY+1.25,z-length/20.0),0.023,metal)
            for y in [0.54,1.24]:
                if not await _line_checkpoint(): return
                rod(Vector3(x,FY+float(y),z-length/20.0),Vector3(x,FY+float(y),z+length/20.0),0.025,metal)
        for i in range(9):
            if not await _line_checkpoint(): return
            var z: float=WELL_TOP-0.60-float(i)*1.20
            for j in range(7):
                if not await _line_checkpoint(): return
                box(Vector3(0.013,0.005,1.195),Vector3(x-side*0.090,FY-0.25-float(j)*0.50,z),_material(Color("#c1c1b6"),0,0.8))
    _solid_box(Vector3(4.32,0.24,0.20),Vector3(CX,FY+0.12,WELL_BACK),grey)
    box(Vector3(4.12,0.93,0.018),Vector3(CX,FY+0.77,WELL_BACK),glass)
    for y in [0.54,1.24]:
        if not await _line_checkpoint(): return
        rod(Vector3(CX-2.1,FY+float(y),WELL_BACK),Vector3(CX+2.1,FY+float(y),WELL_BACK),0.026,metal)
    for x in [-1.95,0.0,1.95]:
        if not await _line_checkpoint(): return
        rod(Vector3(CX+float(x),FY+0.24,WELL_BACK),Vector3(CX+float(x),FY+1.25,WELL_BACK),0.023,metal)
    await _lower_escalators()
    _solid_box(Vector3(4.0,0.20,6.5),Vector3(CX,LOWER-0.10,WELL_BACK-3.25),grey)
    # The far upper return wall hangs above the lower corridor rather than sealing its mouth.
    box(Vector3(4.0,1.85,0.18),Vector3(CX,FY-0.925,WELL_BACK),white)
    for i in range(39):
        if not await _line_checkpoint(): return
        box(Vector3(0.018,1.70,0.025),Vector3(CX-1.95+float(i)*0.10,FY-0.92,WELL_BACK+0.10),pale)
    for side in [-1.0,1.0]:
        if not await _line_checkpoint(): return
        box(Vector3(0.18,3.10,6.5),Vector3(CX+side*2.04,LOWER+1.55,WELL_BACK-3.25),pale)
        for z in [WELL_TOP-2.0,WELL_BACK-1.0]:
            if not await _line_checkpoint(): return
            var light := OmniLight3D.new();light.position=Vector3(CX+side*1.6,FY-1.0 if z>WELL_BACK else LOWER+2.2,float(z));light.light_energy=0.60;light.omni_range=5.6;light.light_color=Color(0.94,0.98,1.0);add_child(light)
        box(Vector3(0.045,0.025,length-0.9),Vector3(CX+side*1.93,FY-0.21,(WELL_TOP+WELL_BACK)*0.5),glow)
    box(Vector3(4.2,0.15,6.5),Vector3(CX,LOWER+3.20,WELL_BACK-3.25),white)
    picture("transfer.svg",Vector2(2.80,0.616),Vector3(CX,LOWER+1.95,WELL_BACK-6.42),0)
    box(Vector3(4.0,3.1,0.08),Vector3(CX,LOWER+1.55,WELL_BACK-6.5),dark)
    for name in ["LowerTransferEntrance","LowerTransferLanding","TransferToVakzalnaya","BypassLeft","BypassRight"]:
        if not await _line_checkpoint(): return
        var p := Vector3(CX,FY,WELL_TOP+0.8)
        if name=="LowerTransferLanding":p=Vector3(CX,LOWER,WELL_BACK-0.6)
        elif name=="TransferToVakzalnaya":p=Vector3(CX,LOWER,WELL_BACK-6.2)
        elif name=="BypassLeft":p=Vector3(CX-3.1,FY,(WELL_TOP+WELL_BACK)*0.5)
        elif name=="BypassRight":p=Vector3(CX+3.1,FY,(WELL_TOP+WELL_BACK)*0.5)
        var marker := Marker3D.new();marker.name=name;marker.position=p;get_node("PassengerAnchors").add_child(marker)
    await _stair_pole(WELL_TOP+0.38)
    for x in [-1.03,1.03]:
        if not await _line_checkpoint(): return
        _floor_sign("no_entrance_floor.svg",Vector3(CX+float(x),FY+0.05,WELL_TOP+0.61),Vector2(0.65,0.215))

func _floor_sign(file: String,p: Vector3,size: Vector2) -> void:
    var m := StandardMaterial3D.new();m.albedo_texture=load(ART+file);m.roughness=0.65
    var q := QuadMesh.new();q.size=size;q.material=m;var n := MeshInstance3D.new();n.mesh=q;n.rotation.x=-PI/2.0;n.position=p;add_child(n)

func _lower_escalators() -> void:
    if not await _line_checkpoint(): return
    var data: Dictionary=JSON.parse_string(FileAccess.get_file_as_string(ART+"lower_escalators.json"))
    var run: float=data.run_m
    var flat: float=data.flat_m
    var incline: float=run-flat*2.0
    var angle: float=atan2(float(data.rise_m),incline)
    var steel := _material(Color("#9fa8a7"),0.76,0.38)
    var skirt := _material(Color("#697170"),0.68,0.48)
    var rubber := _material(Color("#171b1b"),0.08,0.72)
    var comb := _material(Color("#bbb49a"),0.68,0.48)
    for lane in range(2):
        if not await _line_checkpoint(): return
        var x: float=CX+float(data.lane_centres_x_m[lane])
        var moving := preload("res://modules/stations/ploshchad_lenina/escalator_steps.gd").new()
        moving.name="LowerEscalator"+str(lane+1);moving.position=Vector3(x,FY,WELL_TOP)
        moving.parameters=data;moving.direction=float(data.lane_directions[lane]);add_child(moving)
        # Walkable inclined support and flat comb landings replace every old stone stair collider.
        _solid_box(Vector3(float(data.tread_width_m),0.12,sqrt(incline*incline+float(data.rise_m)*float(data.rise_m))),
            Vector3(x,(FY+LOWER)*0.5-0.09,(WELL_TOP+WELL_BACK)*0.5),skirt,Basis(Vector3.RIGHT,-angle))
        for distance in [flat*0.5,run-flat*0.5]:
            if not await _line_checkpoint(): return
            var y: float=FY-_escalator_drop(float(distance),data)
            _solid_box(Vector3(float(data.tread_width_m),0.12,flat),Vector3(x,y-0.06,WELL_TOP-float(distance)),skirt)
        for distance in [0.04,run-0.04]:
            if not await _line_checkpoint(): return
            var y: float=FY-_escalator_drop(float(distance),data)
            box(Vector3(float(data.tread_width_m)+0.04,0.022,0.26),Vector3(x,y+0.012,WELL_TOP-float(distance)),comb)
            for tooth in range(40):
                if not await _line_checkpoint(): return
                var xx: float=x-float(data.tread_width_m)*0.48+float(tooth)*float(data.tread_width_m)*0.96/39.0
                box(Vector3(0.010,0.013,0.085),Vector3(xx,y+0.026,WELL_TOP-float(distance)+(0.15 if distance>run*0.5 else -0.15)),metal)
        for side in [-1.0,1.0]:
            if not await _line_checkpoint(): return
            var inner: float=x+side*float(data.skirt_inner_x_m)
            var outer: float=x+side*float(data.skirt_outer_x_m)
            var stations: Array[float]=[0.05,0.20,0.40,flat,run-flat,run-0.40,run-0.20,run-0.05]
            var tops: Array[float]=[0.40,0.66,0.78,0.80,0.80,0.78,0.66,0.40]
            for j in range(stations.size()-1):
                if not await _line_checkpoint(): return
                var a: float=stations[j];var b: float=stations[j+1]
                var ya: float=FY-_escalator_drop(a,data)
                var yb: float=FY-_escalator_drop(b,data)
                var za: float=WELL_TOP-a;var zb: float=WELL_TOP-b
                quad(Vector3(inner,ya-0.27,za),Vector3(inner,yb-0.27,zb),Vector3(inner,yb+tops[j+1],zb),Vector3(inner,ya+tops[j],za),steel,Vector3(-side,0,0))
                quad(Vector3(outer,ya-0.27,za),Vector3(outer,ya+tops[j],za),Vector3(outer,yb+tops[j+1],zb),Vector3(outer,yb-0.27,zb),steel,Vector3(side,0,0))
                quad(Vector3(inner,ya+tops[j],za),Vector3(inner,yb+tops[j+1],zb),Vector3(outer,yb+tops[j+1],zb),Vector3(outer,ya+tops[j],za),steel,Vector3.UP)
                rod(Vector3(inner,ya+0.07,za),Vector3(inner,yb+0.07,zb),0.018,metal)
            for distance in [stations[0],stations[-1]]:
                if not await _line_checkpoint(): return
                var y: float=FY-_escalator_drop(float(distance),data);var z: float=WELL_TOP-float(distance)
                quad(Vector3(inner,y-0.27,z),Vector3(outer,y-0.27,z),Vector3(outer,y+0.40,z),Vector3(inner,y+0.40,z),steel,Vector3(0,0,1 if distance<run*0.5 else -1))
            var rail_x: float=x+side*float(data.handrail_x_m)
            var path: Array[float]=[0.40,flat,run-flat,run-0.40]
            for j in range(path.size()-1):
                if not await _line_checkpoint(): return
                var a: float=path[j];var b: float=path[j+1]
                for h in [float(data.handrail_height_m),0.10]:
                    if not await _line_checkpoint(): return
                    rod(Vector3(rail_x,FY-_escalator_drop(a,data)+float(h),WELL_TOP-a),Vector3(rail_x,FY-_escalator_drop(b,data)+float(h),WELL_TOP-b),0.046,rubber)
            for end in range(2):
                if not await _line_checkpoint(): return
                var centre_s: float=0.40 if end==0 else run-0.40
                var y: float=FY if end==0 else LOWER
                for j in range(16):
                    if not await _line_checkpoint(): return
                    var a: float=float(j)*PI/16.0;var b: float=float(j+1)*PI/16.0
                    var sign: float=-1.0 if end==0 else 1.0
                    rod(Vector3(rail_x,y+0.50+0.40*cos(a),WELL_TOP-centre_s-sign*0.40*sin(a)),
                        Vector3(rail_x,y+0.50+0.40*cos(b),WELL_TOP-centre_s-sign*0.40*sin(b)),0.046,rubber)
        for lower in [false,true]:
            if not await _line_checkpoint(): return
            var marker := Marker3D.new();marker.name="Escalator"+str(lane+1)+("Lower" if lower else "Upper")
            marker.position=Vector3(x,LOWER if lower else FY,WELL_BACK-0.35 if lower else WELL_TOP+0.35)
            get_node("PassengerAnchors").add_child(marker)

func _escalator_drop(distance: float,data: Dictionary) -> float:
    return clampf((distance-float(data.flat_m))/(float(data.run_m)-2.0*float(data.flat_m)),0.0,1.0)*float(data.rise_m)


func _stair_pole(z: float) -> void:
    if not await _line_checkpoint(): return
    cylinder(0.105,0.045,Vector3(CX,FY+0.022,z),metal)
    cylinder(0.065,4.65,Vector3(CX,FY+2.325,z),metal)
    for y in [0.15,2.8,3.2,4.5]:
        if not await _line_checkpoint(): return
        cylinder(0.080,0.05,Vector3(CX,FY+float(y),z),metal)
    sphere(Vector3(0.35,0.40,0.35),Vector3(CX,FY+4.88,z),glow)
    for h in [0.67,0.96]:
        if not await _line_checkpoint(): return
        var pts: Array[Vector3]=[]
        for i in range(25):
            if not await _line_checkpoint(): return
            var a: float=float(i)*PI/24.0;pts.append(Vector3(CX+0.17*cos(a),FY+float(h),z+0.29*sin(a)))
        for i in range(pts.size()-1):
            if not await _line_checkpoint(): return
            rod(pts[i],pts[i+1],0.026,metal)
    # Front (+Z) faces the approach shown by the owner. The reverse is a plain metal back.
    var sign := Vector3(CX,FY+3.48,z+0.16)
    box(Vector3(1.07,0.407,0.09),sign,metal)
    picture("no_entrance.svg",Vector2(0.98,0.327),sign+Vector3(0,0,0.052),0)
    for dx in [-0.43,0.43]:
        if not await _line_checkpoint(): return
        rod(sign+Vector3(float(dx),0.205,0),Vector3(CX+float(dx),FY+3.64,z),0.016,metal)
    for side in [-1.0,1.0]:
        if not await _line_checkpoint(): return
        rod(Vector3(CX,FY+3.64,z),Vector3(CX+side*1.6,FY+3.64,z),0.011,metal)

func _order_pylon() -> void:
    if not await _line_checkpoint(): return
    var z := 24.2
    _solid_box(Vector3(0.50,0.12,0.55),Vector3(CX,FY+0.06,z),dark)
    box(Vector3(0.34,3.65,0.25),Vector3(CX,FY+1.94,z),pale)
    for x in [-0.18,0.18]:
        if not await _line_checkpoint(): return
        box(Vector3(0.035,3.75,0.29),Vector3(CX+float(x),FY+1.95,z),gold)
    var centre := Vector3(CX,FY+4.35,z)
    var copper := _material(Color("#80513a"),0.64,0.42)
    # Every vertex of this closed shell is relative to the same monument centre.
    # The initial side faces incorrectly used world z=+/-0.12 and stretched all the way toward the station origin.
    var front_ring: Array[Vector3]=[]
    var back_ring: Array[Vector3]=[]
    for j in range(12):
        if not await _line_checkpoint(): return
        var a: float=float(j)*TAU/12.0
        var radial := Vector3(sin(a)*0.87,cos(a)*0.87,0)
        front_ring.append(centre+radial+Vector3(0,0,0.12))
        back_ring.append(centre+radial-Vector3(0,0,0.12))
    for j in range(12):
        if not await _line_checkpoint(): return
        var next: int=(j+1)%12
        triangle(centre+Vector3(0,0,0.12),front_ring[j],front_ring[next],copper,Vector3.BACK)
        triangle(centre-Vector3(0,0,0.12),back_ring[next],back_ring[j],copper,Vector3.FORWARD)
        quad(front_ring[j],back_ring[j],back_ring[next],front_ring[next],copper,Vector3(front_ring[j].x-CX,front_ring[j].y-centre.y,0))
        rod(front_ring[j],front_ring[next],0.025,gold)
        rod(back_ring[j],back_ring[next],0.025,gold)
    for face in [-1.0,1.0]:
        if not await _line_checkpoint(): return
        await _photo_relief("order_face",centre+Vector3(0,0,face*0.16),Vector2(1.66,1.66),0.0 if face>0 else PI,0.07)
    for side in [-1.0,1.0]:
        if not await _line_checkpoint(): return
        var branch: Array[Vector3]=[]
        for i in range(9):
            if not await _line_checkpoint(): return
            var t: float=float(i)/8.0
            var p := centre+Vector3(side*(0.25+1.10*t-0.27*t*t),-0.87+0.90*t,0)
            branch.append(p)
            for k in [-1.0,1.0]:
                if not await _line_checkpoint(): return
                var tip: Vector3=p+Vector3(side*(0.23 if k>0 else -0.10),0.26,0)
                await _leaf(p,tip,0.105,gold)
        for i in range(branch.size()-1):
            if not await _line_checkpoint(): return
            rod(branch[i],branch[i+1],0.018,gold)
    for side in [-1.0,1.0]:
        if not await _line_checkpoint(): return
        var p := Vector3(CX+side*1.65,FY+4.27,z)
        box(Vector3(1.38,0.86,0.10),p,black)
        for face in [-1.0,1.0]:
            if not await _line_checkpoint(): return
            _advert_screen(Vector2(1.29,0.77),p+Vector3(0,0,face*0.058),0.0 if face>0.0 else PI)
        rod(p+Vector3(0,0.44,0),Vector3(p.x,7.42,z),0.014,metal)
    for side in [-1.0,1.0]:
        if not await _line_checkpoint(): return
        var p := Vector3(CX+side*0.62,FY,z)
        box(Vector3(0.52,0.36,3.7),p+Vector3(0,0.18,0),dark)
        for dx in [-.18,.18]:
            box(Vector3(.035,.078,3.50),p+Vector3(float(dx),.3985,0),black)
        for i in range(9):
            if not await _line_checkpoint(): return
            var x: float=p.x-.22+float(i)*.055
            # Closed bevelled slats, with the original Pobedy oak texture and visible 6 mm joints.
            var profile:=PackedVector2Array([Vector2(x-.0205,p.y+.4375),Vector2(x+.0205,p.y+.4375),Vector2(x+.0245,p.y+.4415),Vector2(x+.0245,p.y+.4985),Vector2(x+.0205,p.y+.5025),Vector2(x-.0205,p.y+.5025),Vector2(x-.0245,p.y+.4985),Vector2(x-.0245,p.y+.4415)])
            await extrusion(profile,z-1.825,z+1.825,bench_oak)
            for dz in [-1.65,1.65]:
                cylinder(.0035,.002,Vector3(x,p.y+.5035,z+float(dz)),metal)
    for zz in [z-0.20,z+0.20]:
        if not await _line_checkpoint(): return
        rod(Vector3(CX-1.95,7.47,zz),Vector3(CX+1.95,7.47,zz),0.020,metal)

func _leaf(base: Vector3,tip: Vector3,w: float,mat: Material) -> void:
    if not await _line_checkpoint(): return
    var tangent := Vector3(-(tip-base).y,(tip-base).x,0).normalized()*w
    var mid: Vector3=base.lerp(tip,0.48)
    var peak: Vector3=mid+Vector3(0,0,0.07)
    for edge in [mid+tangent,mid-tangent]:
        if not await _line_checkpoint(): return
        triangle(base,edge,peak,mat);triangle(edge,tip,peak,mat)
        triangle(base,edge,mid-Vector3(0,0,0.03),mat);triangle(edge,tip,mid-Vector3(0,0,0.03),mat)

func _photo_relief(file: String,p: Vector3,size: Vector2,yaw: float,depth: float) -> void:
    if not await _line_checkpoint(): return
    var data: Dictionary=JSON.parse_string(FileAccess.get_file_as_string(ART+file+".json"));var nx: int=int(data["width"]);var ny: int=int(data["height"]);var heights: Array=data["values"]
    var m := StandardMaterial3D.new();m.albedo_texture=load(ART+file+".png");m.roughness=0.46;m.metallic=0.50;m.transparency=BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR;m.alpha_scissor_threshold=0.4;m.cull_mode=BaseMaterial3D.CULL_DISABLED
    m.texture_repeat=false
    var st := SurfaceTool.new();st.begin(Mesh.PRIMITIVE_TRIANGLES)
    for y in range(ny-1):
        if not await _line_checkpoint(): return
        for x in range(nx-1):
            if not await _line_checkpoint(): return
            for off in [Vector2i(0,0),Vector2i(1,0),Vector2i(1,1),Vector2i(0,0),Vector2i(1,1),Vector2i(0,1)]:
                if not await _line_checkpoint(): return
                var ix: int=x+off.x;var iy: int=y+off.y;var u: float=float(ix)/float(nx-1);var v: float=float(iy)/float(ny-1)
                var dx: float=(float(heights[iy*nx+mini(ix+1,nx-1)])-float(heights[iy*nx+maxi(ix-1,0)]))/255.0*depth*float(nx)/size.x
                var dy: float=(float(heights[mini(iy+1,ny-1)*nx+ix])-float(heights[maxi(iy-1,0)*nx+ix]))/255.0*depth*float(ny)/size.y
                st.set_normal(Vector3(-dx,dy,1).normalized());st.set_uv(Vector2(u,v));st.add_vertex(Vector3((u-0.5)*size.x,(0.5-v)*size.y,float(heights[iy*nx+ix])/255.0*depth))
    st.generate_tangents();var mesh := st.commit();mesh.surface_set_material(0,m)
    var n := MeshInstance3D.new();n.name="OwnerReferencedMetalRelief";n.mesh=mesh;n.position=p;n.rotation.y=yaw;add_child(n)

func _exit(direction: float,start: float,portrait: bool) -> void:
    if not await _line_checkpoint(): return
    var width := 7.20
    for flight in range(2):
        if not await _line_checkpoint(): return
        for i in range(14):
            if not await _line_checkpoint(): return
            var y: float=FY+float(flight)*2.10+float(i+1)*0.15
            var s: float=float(flight)*5.40+(float(i)+0.5)*0.30
            _solid_box(Vector3(width,0.16,0.30),Vector3(CX,y-0.08,start+direction*s),stair_stone)
            if i==0:
                box(Vector3(width-0.03,.012,.14),Vector3(CX,y+.008,start+direction*(s-.075)),yellow)
            else:
                box(Vector3(width-.03,.008,.025),Vector3(CX,y+.006,start+direction*(s-.125)),dark)
        if flight==0:_solid_box(Vector3(width,0.20,1.20),Vector3(CX,FY+2.0,start+direction*4.8),stair_stone)
        for side in [-1.0,1.0]:
            if not await _line_checkpoint(): return
            for h in [0.72,1.02]:
                if not await _line_checkpoint(): return
                var a := Vector3(CX+side*3.36,FY+float(flight)*2.10+float(h),start+direction*(float(flight)*5.4-0.12))
                var b := Vector3(a.x,FY+float(flight+1)*2.10+float(h),start+direction*(float(flight)*5.4+4.2))
                rod(a,b,0.026,metal)
                if flight==0:rod(b,b+Vector3(0,0,direction*1.2),0.026,metal)
    _solid_box(Vector3(width,0.20,4.5),Vector3(CX,FY+4.10,start+direction*11.85),stair_stone)
    for side in [-1.0,1.0]:
        if not await _line_checkpoint(): return
        box(Vector3(0.28,8.70-FY,12.8),Vector3(CX+side*3.74,(FY+8.70)*0.5,start+direction*6.1),end_marble)
        for i in range(8):
            if not await _line_checkpoint(): return
            box(Vector3(0.02,0.003,12.8),Vector3(CX+side*3.585,FY+float(i)*0.6,start+direction*6.1),dark)
    box(Vector3(width+0.64,0.22,14.6),Vector3(CX,8.65,start+direction*7.0),white)
    for i in range(9):
        if not await _line_checkpoint(): return
        var z: float=start+direction*float(i)*1.55
        box(Vector3(width+0.4,0.18,0.22),Vector3(CX,8.45,z),white)
        box(Vector3(5.6,0.035,0.055),Vector3(CX,8.34,z),glow)
    await _vault_end(direction,start)
    # The wayfinding board hangs inside the stair mouth; TVs remain on the front fascia.
    var sign_p:=Vector3(CX,4.39,start+direction*1.35)
    _recessed_exit_board("exit_south_owner.svg" if portrait else "platform_south_owner.svg",sign_p,direction,Vector2(5.8,.918))
    var landing_top: float=FY+4.20
    await _side_exit_corridors(direction,start,landing_top)
    _landing_finish(direction,start,landing_top)
    if portrait:
        var z: float=start+direction*13.9
        box(Vector3(3.1,1.8,0.12),Vector3(CX,FY+5.15,z),wall_stone)
        await _photo_relief("lenin_relief",Vector3(CX,FY+5.25,z-direction*0.10),Vector2(2.60,1.43),PI,0.25)
    for side in [-1.0,1.0]:
        if not await _line_checkpoint(): return
        # 55 percent larger; the bottom edge is 2 cm above the fascia reveal.
        var p := Vector3(CX+side*2.24,5.6155,start-direction*.30)
        box(Vector3(2.2475,1.271,.09),p,black)
        box(Vector3(1.95,.075,.13),Vector3(p.x,5.035,start-direction*.19),metal)
        _advert_screen(Vector2(2.0925,1.1315),p+Vector3(0,0,-direction*.051),0.0 if direction<0.0 else PI)

func _fittings() -> void:
    if not await _line_checkpoint(): return
    for z in [11.0,31.0,59.0,74.0]:
        if not await _line_checkpoint(): return
        cylinder(0.21,0.014,Vector3(CX+0.20,FY+0.045,float(z)),dark)
        for row in range(7):
            if not await _line_checkpoint(): return
            for col in range(7):
                if not await _line_checkpoint(): return
                var x: float=-0.13+float(col)*0.043;var dz: float=-0.13+float(row)*0.043
                if x*x+dz*dz<0.034:cylinder(0.009,0.016,Vector3(CX+0.20+x,FY+0.051,float(z)+dz),metal)
        box(Vector3(0.31,0.018,0.43),Vector3(CX+0.12,FY+0.050,float(z)+1.2),dark)
        for i in range(9):
            if not await _line_checkpoint(): return
            box(Vector3(0.25,0.021,0.017),Vector3(CX+0.12,FY+0.057,float(z)+1.03+float(i)*0.04),metal)

func _side_exit_corridors(direction: float,start: float,floor_y: float) -> void:
    if not await _line_checkpoint(): return
    var wall: Material=pale
    var floor_mat: Material=grey
    var roof: Material=white
    var height: float=8.54-floor_y
    # A central pier, including the retained Lenin portrait at the south end, separates two real openings.
    _solid_box(Vector3(3.10,height,0.30),Vector3(CX,floor_y+height*0.5,start+direction*14.12),pale)
    # The original landing reaches d=14.10; only the additional area receives new floor and roof.
    _solid_box(Vector3(24.0,0.20,3.20),Vector3(CX,floor_y-0.10,start+direction*15.70),floor_mat)
    box(Vector3(24.0,0.22,3.0),Vector3(CX,8.65,start+direction*15.80),roof)
    _solid_box(Vector3(24.0,height,0.24),Vector3(CX,floor_y+height*0.5,start+direction*17.42),wall)
    for side in [-1.0,1.0]:
        if not await _line_checkpoint(): return
        var x: float=CX+side*7.8
        _solid_box(Vector3(8.4,0.20,1.60),Vector3(x,floor_y-0.10,start+direction*13.30),floor_mat)
        box(Vector3(8.08,0.22,1.80),Vector3(CX+side*7.96,8.65,start+direction*13.40),roof)
        _solid_box(Vector3(8.4,height,0.24),Vector3(x,floor_y+height*0.5,start+direction*12.38),wall)
        # At full darkness the corridor continues beyond the represented, unmeasured vestibule.
        _receding_corridor(Vector3(CX+side*12.0,floor_y,start+direction*14.9),Vector3(side,0,0),4.80,height,14.0)
        rod(Vector3(CX+side*3.9,floor_y+0.95,start+direction*12.52),Vector3(CX+side*9.5,floor_y+0.95,start+direction*12.52),0.025,metal)
        for j in range(2):
            if not await _line_checkpoint(): return
            var lamp_x: float=CX+side*(4.1+float(j)*2.8)
            box(Vector3(1.25,0.035,0.09),Vector3(lamp_x,8.48,start+direction*14.9),glow)
            var light := OmniLight3D.new();light.position=Vector3(lamp_x,7.8,start+direction*14.9);light.omni_range=3.8;light.light_energy=0.50 if j==0 else 0.12;light.light_color=Color(1.0,0.96,0.85);add_child(light)
        var anchor := Marker3D.new();anchor.name=("South" if direction>0 else "North")+("Right" if side>0 else "Left")+"VestibuleContinuation";anchor.position=Vector3(CX+side*9.5,floor_y,start+direction*14.9)
        get_node("PassengerAnchors").add_child(anchor)


func _track_details() -> void:
    if not await _line_checkpoint(): return
    # Local copy of Uruchye track construction; no dependency on another station module.
    var detail := preload("res://modules/stations/ploshchad_lenina/track_detail.gd").new()
    detail.name="DetailedStationTracks";detail.start_z=track_min_z;detail.finish_z=track_max_z;add_child(detail)
    for x in [0.992,-11.732]:
        if not await _line_checkpoint(): return
        for direction in [-1.0,1.0]:
            if not await _line_checkpoint(): return
            var end: float=NORTH if direction<0.0 else SOUTH
            box(Vector3(3.78,0.20,7.63),Vector3(float(x),4.90,end+direction*4.085),portal_grey)
            for side in [-1.0,1.0]:
                if not await _line_checkpoint(): return
                box(Vector3(0.14,5.35,8.0),Vector3(float(x)+side*1.94,2.125,end+direction*3.9),wall_stone)
                for h in [0.70,1.1,1.5,1.9,2.35,2.65]:
                    if not await _line_checkpoint(): return
                    rod(Vector3(float(x)+side*1.84,float(h),end),Vector3(float(x)+side*1.84,float(h),end+direction*7.8),0.015,black)
            # Open rail passage: no full-width end cap or hidden blocker.

func _portal_equipment() -> void:
    if not await _line_checkpoint(): return
    var infra := get_node("StationInfrastructure")
    infra.set("_amber",Color(1.0,0.13,0.055))
    var displays: Array=infra.get("_displays")
    for display in displays:
        if not await _line_checkpoint(): return
        for i in range(70,76):
            if not await _line_checkpoint(): return
            display.set_instance_color(i,Color(1.0,0.13,0.055))
    for node in infra.get_children():
        if not await _line_checkpoint(): return
        if node is Node3D and "Portal" in str(node.name):
            var north_end: bool=node.position.z<MID
            var direction: float=-1.0 if north_end else 1.0
            node.position.y=TZ_CLOCK_Y
            node.position.z=_tz_portal_z(direction)-direction*(TZ_HEADER_FRONT+.09)
            node.set_meta("mount","PortalWallStandoffs")
            # Track 1 heads north (-Z), Track 2 south (+Z). Keep array indices for the live clock system.
            node.visible=str(node.name) in ["Track1Portal1Clock","Track2Portal2Clock"]
    for direction in [-1.0,1.0]:
        if not await _line_checkpoint(): return
        var end: float=NORTH if direction<0.0 else SOUTH
        for side in [-1.0,1.0]:
            if not await _line_checkpoint(): return
            var tx: float=CX+side*6.362
            var yaw: float=0.0 if direction<0.0 else PI
            # Grey header is integrated into _vault_end; no overlapping fascia box.
            _camera_box(Vector3(CX+side*3.95,4.56,end-direction*0.35),yaw)
            if direction!=-side:continue
            _tz_head_markers(side)
            _tz_clock_brackets(side)
            var p := Vector3(tx-side*1.60,TZ_CLOCK_Y,end-direction*(TZ_HEADER_FRONT+.055))
            box(Vector3(0.72,0.46,0.08),p,black)
            picture("platform_cctv.jpg",Vector2(0.66,0.371),p+Vector3(0,0,-direction*0.048),yaw)
            var root := Node3D.new();root.name="Track%dHeadMirror" % (1 if side>0.0 else 2);root.position=Vector3(CX+side*4.58,FY+1.42,_tz_stop_z(side)+direction*TZ_MIRROR_LEAD);add_child(root);_tz_aim_mirror(root,side)
            var case_material:=_material(Color("#808586"),0.0,.84)
            case_material.transparency=BaseMaterial3D.TRANSPARENCY_DISABLED
            case_material.cull_mode=BaseMaterial3D.CULL_DISABLED
            var case_mesh:=BoxMesh.new();case_mesh.size=Vector3(.64,1.60,.05);case_mesh.material=case_material
            var back:=MeshInstance3D.new();back.name="OpaqueMatteMirrorBack";back.mesh=case_mesh;back.position.z=-.020;root.add_child(back)
            var mirror := MeshInstance3D.new();mirror.set_script(preload("res://modules/stations/ploshchad_lenina/driver_mirrors.gd"));mirror.name="ReflectingSurface";mirror.position.z=0.016
            var q := QuadMesh.new();q.size=Vector2(0.60,1.56);mirror.mesh=q;mirror.set_meta("mirror_size",q.size);root.add_child(mirror)
            var pts: Array[Vector3]=[]
            for corner in range(4):
                if not await _line_checkpoint(): return
                var c := Vector2(0.235*(1.0 if corner in [0,3] else -1.0),0.70*(1.0 if corner in [0,1] else -1.0))
                for j in range(9):
                    if not await _line_checkpoint(): return
                    var a: float=float(corner)*PI/2.0+float(j)*PI/16.0;pts.append(Vector3(c.x+0.11*cos(a),c.y+0.11*sin(a),0))
            for i in range(pts.size()):
                if not await _line_checkpoint(): return
                _local_rod(root,pts[i],pts[(i+1)%pts.size()],0.032,white)
            _local_rod(root,Vector3(0,-1.42,0),Vector3(0,-0.80,0),0.075,_material(Color("#285476"),0.3,0.42))
            for dx in [-0.42,0.42]:
                if not await _line_checkpoint(): return
                _local_rod(root,Vector3(float(dx),-1.42,0),Vector3(float(dx),-0.52,0.10),0.023,metal)
            _local_rod(root,Vector3(-0.42,-0.52,0.10),Vector3(0.42,-0.52,0.10),0.023,metal)

func _local_rod(parent: Node3D,a: Vector3,b: Vector3,r: float,mat: Material) -> void:
    var mesh := CylinderMesh.new();mesh.top_radius=r;mesh.bottom_radius=r;mesh.height=a.distance_to(b);mesh.radial_segments=10;mesh.material=mat
    var n := MeshInstance3D.new();n.mesh=mesh;n.position=(a+b)*0.5
    var d := (b-a).normalized();var axis := Vector3.UP.cross(d)
    if axis.length_squared()>0.00001:n.basis=Basis(axis.normalized(),Vector3.UP.angle_to(d))
    parent.add_child(n)

func _camera_box(p: Vector3,yaw: float) -> void:
    var b := Basis(Vector3.UP,yaw)
    box(Vector3(0.17,0.13,0.30),p,white,b)
    box(Vector3(0.19,0.02,0.34),p+Vector3(0,0.09,0),white,b)
    sphere(Vector3(0.075,0.075,0.015),p+b*Vector3(0,0,0.16),black)
    rod(p+Vector3(0,0.1,0),p+Vector3(0,0.3,0),0.014,metal)


func _setup_advertising() -> void:
    if not await _line_checkpoint(): return
    var playlist: Dictionary=JSON.parse_string(FileAccess.get_file_as_string(ART+"police_playlist.json"))
    advert_material=ShaderMaterial.new()
    advert_material.shader=preload("res://modules/stations/ploshchad_lenina/advertising_screen.gdshader")
    for i in range(3):
        if not await _line_checkpoint(): return
        advert_material.set_shader_parameter(["poster_a","poster_b","poster_c"][i],load(ART+str(playlist.slides[i].file)))
    advert_material.set_shader_parameter("slide_seconds",float(playlist.slide_seconds))
    advert_material.set_shader_parameter("crossfade_seconds",float(playlist.crossfade_seconds))
    advert_material.set_shader_parameter("poster_aspect",float(playlist.poster_aspect))

func _advert_screen(size: Vector2,p: Vector3,yaw: float) -> void:
    var material := advert_material.duplicate() as ShaderMaterial
    material.set_shader_parameter("screen_aspect",size.x/size.y)
    material.set_shader_parameter("phase_offset",float(advert_index)*2.4)
    advert_index+=1
    var mesh := QuadMesh.new();mesh.size=size;mesh.material=material
    var screen := MeshInstance3D.new();screen.name="PoliceAdvertisingScreen"+str(advert_index)
    screen.mesh=mesh;screen.position=p;screen.rotation.y=yaw
    screen.transform=construction_transform*screen.transform
    screen.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
    screen.set_meta("playlist","res://modules/stations/ploshchad_lenina/art/police_playlist.json")
    add_child(screen)

# Integration supplies this opt-in budget; standalone station builds stay direct.
func _line_work() -> RefCounted:
    var node: Node=self
    while node!=null:
        if node.has_meta("metro_line_work"):
            var work: RefCounted=node.get_meta("metro_line_work")
            if node!=self: set_meta("metro_line_work",work)
            return work
        node=node.get_parent()
    return null

func _line_checkpoint() -> bool:
    var work: RefCounted=_line_work()
    if work==null: return true
    return await work.checkpoint()


func _tz_portal_z(direction: float) -> float:
    return NORTH if direction<0.0 else SOUTH

func _tz_stop_z(side: float) -> float:
    var north_stop: float=STOP_Z+TZ_NOSE_LOCAL_Z
    return north_stop if side>0.0 else 2.0*MID-north_stop

func _tz_aim_mirror(root: Node3D,side: float) -> void:
    var direction: float=-side
    var stop: float=_tz_stop_z(side)
    var train_root: float=stop+direction*TZ_NOSE_LOCAL_Z
    var eye:=Vector3((0.992 if side>0.0 else -11.732)-side*.35,2.65,train_root+direction*8.6)
    var target:=Vector3(CX+side*4.45,FY+1.10,stop-direction*TZ_CONSIST_LENGTH)
    var normal: Vector3=((eye-root.position).normalized()+(target-root.position).normalized()).normalized()
    root.basis=Basis.looking_at(-normal,Vector3.UP)
    root.set_meta("active_cab_eye_m",eye)
    root.set_meta("platform_far_target_m",target)

func _tz_clock_brackets(side: float) -> void:
    var direction: float=-side
    var x: float=0.992 if side>0.0 else -11.732
    var z: float=_tz_portal_z(direction)-direction*(TZ_HEADER_FRONT+.0075)
    for dx in [-.82,.82]:
        box(Vector3(.055,.085,.020),Vector3(x+float(dx),TZ_CLOCK_Y,z),metal)
    box(Vector3(.045,.080,.020),Vector3(x-side*1.60,TZ_CLOCK_Y,z),metal)

func _tz_head_markers(side: float) -> void:
    var direction: float=-side
    var z: float=_tz_stop_z(side)
    var x: float=0.992 if side>0.0 else -11.732
    var chalk:=_material(Color("#e9ebe5"),0.0,.76)
    var ink:=_material(Color("#202321"),0.0,.78)
    for span in [Vector2(-1.36,-.950),Vector2(-.670,.670),Vector2(.950,1.36)]:
        for i in range(10):
            var a: float=lerpf(span.x,span.y,float(i)/10.0)
            var b: float=lerpf(span.x,span.y,float(i+1)/10.0)
            box(Vector3(b-a,.025,.18),Vector3(x+(a+b)*.5,-.158,z),chalk if i%2==0 else ink)
    for i in range(16):
        box(Vector3(0.035,0.12,.26),Vector3(CX+side*8.7275,0.45+(float(i)+.5)*0.12,z),chalk if i%2==0 else ink)
    var marker:=Marker3D.new();marker.name="Track%dNoseStop" % (1 if side>0.0 else 2)
    marker.position=Vector3(x,0,z);marker.rotation.y=0.0 if direction>0.0 else PI
    marker.set_meta("travel_direction_z",direction);marker.set_meta("train_length_m",TZ_CONSIST_LENGTH)
    marker.set_meta("train_root_stop_z",z+direction*TZ_NOSE_LOCAL_Z)
    marker.set_meta("tail_z",z-direction*TZ_CONSIST_LENGTH)
    get_node("Connections").add_child(marker)

func _tz_solid(label: String,size: Vector3,p: Vector3,mat: Material) -> void:
    box(size,p,mat)
    _tz_collision(label,size,p)

func _tz_collision(label: String,size: Vector3,p: Vector3) -> void:
    var body:=StaticBody3D.new();body.name=label+"_%d_%d" % [roundi(p.x*1000.0),roundi(p.z*1000.0)];body.position=p
    var shape:=BoxShape3D.new();shape.size=size
    var collider:=CollisionShape3D.new();collider.shape=shape;body.add_child(collider);add_child(body)
    body.set_meta("portable_collision",{"type":"box","size_m":size,"position_m":p})

func _tz_paving(size: Vector3,p: Vector3,mat: Material) -> void:
    var low: float=p.z-size.z*.5
    var high: float=p.z+size.z*.5
    var cuts: Array[float]=[low,high]
    for z in [NORTH,SOUTH]:
        if z>low and z<high: cuts.append(z)
    cuts.sort()
    for i in range(cuts.size()-1):
        var mid: float=(cuts[i]+cuts[i+1])*.5
        var half: float=5.0 if mid>=NORTH and mid<=SOUTH else TZ_TAIL_HALF
        var left: float=maxf(p.x-size.x*.5,CX-half)
        var right: float=minf(p.x+size.x*.5,CX+half)
        if right>left: box(Vector3(right-left,size.y,cuts[i+1]-cuts[i]),Vector3((left+right)*.5,p.y,mid),mat)

func _tz_integrity() -> void:
    var source:=preload("res://modules/stations/ploshchad_lenina/track_detail.gd").new()
    var ballast: Material=source.call("_grain",Color("#383b38"),false)
    source.free()
    var h: float=FY-.20+.55
    var y: float=(FY-.20-.55)*.5
    for interval in [Vector2(NORTH,WELL_BACK),Vector2(WELL_TOP,SOUTH)]:
        _plan_body("PlatformFoundation",_platform_outline(interval.x,interval.y,.24),-.55,FY-.20,dark)
    for side in [-1.0,1.0]:
        _plan_body("InterchangeBypassFoundation",_bypass_outline(side,WELL_BACK,WELL_TOP,.24),-.55,FY-.20,dark)
    for interval in [Vector2(ZA,NORTH),Vector2(SOUTH,ZB)]:
        if interval.y-interval.x>.001:
            _tz_solid("StairSupportSlab",Vector3(TZ_TAIL_HALF*2.0,.20,interval.y-interval.x),Vector3(CX,FY-.10,(interval.x+interval.y)*.5),grey)
            _tz_solid("StairFoundation",Vector3(TZ_TAIL_HALF*2.0,h,interval.y-interval.x),Vector3(CX,y,(interval.x+interval.y)*.5),dark)
    for x in [.992,-11.732]:
        _tz_collision("StationTrackFoundation",Vector3(3.18,.22,SOUTH-NORTH),Vector3(float(x),-.44,(NORTH+SOUTH)*.5))
    for side in [-1.0,1.0]:
        _tz_solid("TrackShoulder",Vector3(0.808,.22,SOUTH-NORTH),Vector3(CX+side*8.356,-.44,(NORTH+SOUTH)*.5),ballast)
        _tz_solid("WallFoot",Vector3(0.28,.55,SOUTH-NORTH),Vector3(CX+side*8.90,-.275,(NORTH+SOUTH)*.5),dark)
    # Close the authored stub floor up to the lining. Optional geometry owns
    # its own final collision envelope; no hidden collider crosses the rails.
    for x in [.992,-11.732]:
        for direction in [-1.0,1.0]:
            var start: float=_tz_portal_z(direction)
            var length: float=8.0
            for side in [-1.0,1.0]:
                box(Vector3(0.42,.22,length),Vector3(float(x)+side*1.8,-.44,start+direction*length*.5),ballast)

    for direction in [-1.0,1.0]:
        var start: float=_tz_portal_z(direction)
        for flight in range(2):
            _tz_stair_body(start+direction*float(flight)*5.4,direction,7.2,14,.30,.15,float(flight)*2.1,.16,pale)
        _tz_under_landing(start+direction*4.8,7.2,1.2,FY+1.9,pale)
        _tz_under_landing(start+direction*11.85,7.2,4.5,FY+4.0,pale)
    # The original wall cap ends at 3.90 m; the vault spring is 3.94 m.
    for side in [-1.0,1.0]:
        _tz_solid("VaultWallJoint",Vector3(.28,.04,105),Vector3(CX+side*8.9,3.92,MID),pale)
    for end in [NORTH,SOUTH]:
        var direction: float=-1.0 if end==NORTH else 1.0
        for side in [-1.0,1.0]:
            _tz_solid("PortalJambFoot",Vector3(.86,.21,.42),Vector3(CX+side*4.03,-.445,float(end)+direction*.10),pale)

func _tz_under_landing(z: float,width: float,length: float,underside: float,mat: Material) -> void:
    _tz_solid("LandingFoundation",Vector3(width,underside+.55,length),Vector3(CX,(underside-.55)*.5,z),mat)

func _tz_stair_body(start: float,direction: float,width: float,count: int,run: float,rise: float,base_height: float,tread: float,mat: Material) -> void:
    # One closed mesh and one static triangle collider per existing flight.
    # Top follows each original tread UNDERSIDE; neither tread shape nor route changes.
    var points:=PackedVector2Array([Vector2(0,-.55),Vector2(float(count)*run,-.55),Vector2(float(count)*run,FY+base_height+float(count)*rise-tread)])
    for i in range(count-1,-1,-1):
        points.append(Vector2(float(i)*run,FY+base_height+float(i+1)*rise-tread))
        if i>0: points.append(Vector2(float(i)*run,FY+base_height+float(i)*rise-tread))
    var caps:=Geometry2D.triangulate_polygon(points)
    var st:=SurfaceTool.new();st.begin(Mesh.PRIMITIVE_TRIANGLES)
    for side in [-1.0,1.0]:
        for i in range(0,caps.size(),3):
            var order: Array=[caps[i],caps[i+1],caps[i+2]] if side<0.0 else [caps[i+2],caps[i+1],caps[i]]
            for index in order:
                var point: Vector2=points[int(index)]
                st.add_vertex(Vector3(side*width*.5,point.y,point.x))
    for i in range(points.size()):
        var a: Vector2=points[i];var b: Vector2=points[(i+1)%points.size()]
        var vertices: Array[Vector3]=[Vector3(-width*.5,a.y,a.x),Vector3(width*.5,a.y,a.x),Vector3(-width*.5,b.y,b.x),Vector3(width*.5,b.y,b.x)]
        for index in [0,1,2,2,1,3]: st.add_vertex(vertices[index])
    st.generate_normals()
    var mesh:=st.commit()
    var root:=StaticBody3D.new();root.name="ClosedStairFoundation_%d" % roundi(start*1000.0)
    root.position=Vector3(CX,0,start);root.rotation.y=PI if direction<0.0 else 0.0
    var visual:=MeshInstance3D.new();visual.mesh=mesh;visual.material_override=mat;root.add_child(visual)
    var collider:=CollisionShape3D.new();collider.shape=mesh.create_trimesh_shape();root.add_child(collider);add_child(root)
    root.set_meta("portable_collision",{"type":"closed_static_trimesh","profile_z_y_m":points,"width_m":width})


func _closed_plan_mesh(plan: PackedVector2Array,bottom: float,top: float) -> ArrayMesh:
    var st:=SurfaceTool.new();st.begin(Mesh.PRIMITIVE_TRIANGLES)
    var indices:=Geometry2D.triangulate_polygon(plan)
    for j in range(0,indices.size(),3):
        var a: Vector2=plan[indices[j]];var b: Vector2=plan[indices[j+1]];var c: Vector2=plan[indices[j+2]]
        _solid_triangle(st,Vector3(a.x,top,a.y),Vector3(b.x,top,b.y),Vector3(c.x,top,c.y),Vector3.UP)
        _solid_triangle(st,Vector3(a.x,bottom,a.y),Vector3(b.x,bottom,b.y),Vector3(c.x,bottom,c.y),Vector3.DOWN)
    var clockwise: bool=Geometry2D.is_polygon_clockwise(plan)
    for j in range(plan.size()):
        var a: Vector2=plan[j];var b: Vector2=plan[(j+1)%plan.size()]
        var along:=Vector3(b.x-a.x,0,b.y-a.y)
        var normal:=Vector3.UP.cross(along).normalized()
        if clockwise:normal=-normal
        var aa:=Vector3(a.x,bottom,a.y);var bb:=Vector3(b.x,bottom,b.y)
        var cc:=Vector3(b.x,top,b.y);var dd:=Vector3(a.x,top,a.y)
        _solid_triangle(st,aa,bb,cc,normal);_solid_triangle(st,aa,cc,dd,normal)
    return st.commit()

func _solid_triangle(st: SurfaceTool,a: Vector3,b: Vector3,c: Vector3,hint: Vector3) -> void:
    var normal: Vector3=(b-a).cross(c-a).normalized()
    var reverse: bool=normal.dot(hint)<0.0
    if reverse:normal=-normal
    for v in [a,b if reverse else c,c if reverse else b]:
        st.set_normal(normal);st.set_uv(Vector2(v.x,v.z));st.add_vertex(v)

func _edge_ribbon(x0: float,z0: float,x1: float,z1: float,side: float,width: float,y: float,mat: Material) -> void:
    var a:=Vector3(x0,y,z0);var b:=Vector3(x1,y,z1)
    var c:=b-Vector3(side*width,0,0);var d:=a-Vector3(side*width,0,0)
    quad(a,b,c,d,mat,Vector3.UP)
    quad(a-Vector3(0,.014,0),d-Vector3(0,.014,0),c-Vector3(0,.014,0),b-Vector3(0,.014,0),mat,Vector3.DOWN)
    quad(a,a-Vector3(0,.014,0),b-Vector3(0,.014,0),b,mat,Vector3(side,0,0))
    quad(d,c,c-Vector3(0,.014,0),d-Vector3(0,.014,0),mat,Vector3(-side,0,0))



func _platform_half_width(z: float) -> float:
    var distance: float=minf(z-NORTH,SOUTH-z)
    return lerpf(TZ_TAIL_HALF,5.0,smoothstep(0.0,1.0,clampf((distance-.04)/.75,0.0,1.0)))

func _outline_zs(low: float,high: float) -> Array[float]:
    var zs: Array[float]=[low,high]
    for end in [NORTH,SOUTH]:
        for i in range(25):
            var z: float=float(end)+(1.0 if end==NORTH else -1.0)*(.04+.75*float(i)/24.0)
            if z>low and z<high:zs.append(z)
    zs.sort()
    return zs

func _platform_outline(low: float,high: float,recess: float) -> PackedVector2Array:
    var zs:=_outline_zs(low,high)
    var plan:=PackedVector2Array()
    for z in zs:plan.append(Vector2(CX+_platform_half_width(z)-recess,z))
    for i in range(zs.size()-1,-1,-1):plan.append(Vector2(CX-_platform_half_width(zs[i])+recess,zs[i]))
    return plan

func _bypass_outline(side: float,low: float,high: float,recess: float) -> PackedVector2Array:
    var zs:=_outline_zs(low,high)
    var plan:=PackedVector2Array()
    for z in zs:plan.append(Vector2(CX+side*(_platform_half_width(z)-recess),z))
    # Slab and foundation meet the BACK of the solid well wall.
    # Their former inner faces at WELL_HALF were coplanar with the visible marble.
    var inner: float=WELL_HALF+WELL_WALL_THICKNESS
    plan.append(Vector2(CX+side*inner,high));plan.append(Vector2(CX+side*inner,low))
    return plan

func _plan_body(label: String,plan: PackedVector2Array,bottom: float,top: float,mat: Material) -> void:
    var mesh:=_closed_plan_mesh(plan,bottom,top);mesh.surface_set_material(0,mat)
    var body:=StaticBody3D.new();body.name=label
    var visual:=MeshInstance3D.new();visual.mesh=mesh;body.add_child(visual)
    var hit:=CollisionShape3D.new();hit.shape=mesh.create_trimesh_shape();body.add_child(hit);add_child(body)
    body.set_meta("portable_profile",{"outline_x_z_m":plan,"bottom_y_m":bottom,"top_y_m":top,"type":"closed_static_trimesh"})

func _recessed_exit_board(file: String,p: Vector3,direction: float,size: Vector2) -> void:
    box(Vector3(size.x+.09,size.y+.08,.09),p,metal)
    picture(file,size,p-Vector3(0,0,direction*.052),0.0 if direction<0.0 else PI)
    for dx in [-2.30,2.30]:
        rod(p+Vector3(float(dx),size.y*.5,0),Vector3(p.x+float(dx),4.98,p.z),.018,metal)
    box(Vector3(size.x+.1,.025,.07),p+Vector3(0,size.y*.5+.09,-direction*.12),glow)

func _landing_finish(direction: float,start: float,floor_y: float) -> void:
    var face: float=start+direction*13.956
    var joint:=_material(Color("#8a8778"),0.0,.8)
    # Finish the central pier below the retained portrait with distinct courses.
    for row in range(5):
        for col in range(4):
            box(Vector3(.769,.548,.016),Vector3(CX-1.155+float(col)*.77,floor_y+.275+float(row)*.55,face),pale)
    box(Vector3(3.1,.10,.06),Vector3(CX,floor_y+.05,face-direction*.015),dark)
    for side in [-1.0,1.0]:
        var a:=Vector3(CX+side*1.55,floor_y,face-direction*.01)
        var b:=Vector3(CX+side*1.80,floor_y,face+direction*.30)
        quad(a,b,b+Vector3.UP*(8.54-floor_y),a+Vector3.UP*(8.54-floor_y),pale,Vector3(side,0,-direction))
        box(Vector3(.14,8.54-floor_y,.16),Vector3(CX+side*3.55,(floor_y+8.54)*.5,start+direction*12.42),pale)
    box(Vector3(7.10,.14,.22),Vector3(CX,8.47,start+direction*13.9),pale)
    for row in range(1,5):
        box(Vector3(3.08,.003,.018),Vector3(CX,floor_y+float(row)*.55,face-direction*.01),joint)

func _fade_material(file: String,origin: Vector3,axis: Vector3,depth: float,tint: Color=Color.WHITE) -> ShaderMaterial:
    var mat:=ShaderMaterial.new();mat.shader=preload("res://modules/stations/ploshchad_lenina/corridor_fade.gdshader")
    mat.set_shader_parameter("surface_texture",load(ART+file))
    mat.set_shader_parameter("entrance_world",to_global(construction_transform*origin))
    mat.set_shader_parameter("axis_world",(global_basis*construction_transform.basis*axis).normalized())
    mat.set_shader_parameter("depth_m",depth);mat.set_shader_parameter("tint",Vector3(tint.r,tint.g,tint.b))
    return mat

func _receding_corridor(origin: Vector3,axis: Vector3,width: float,height: float,depth: float) -> void:
    # Same textured depth-fade approach as the existing Pobedy fare concourse.
    # Real floor, wall returns, ceiling bays and ribs precede the remote dark end.
    var basis:=Basis.looking_at(-axis,Vector3.UP)
    var wall:=_fade_material("white_marble.jpg",origin,axis,depth,Color(.92,.90,.84))
    var floor_mat:=_fade_material("floor_grey.jpg",origin,axis,depth)
    var paint:=_fade_material("ceiling_paint.jpg",origin,axis,depth,Color(.9,.89,.84))
    var lit:=_fade_material("ceiling_paint.jpg",origin,axis,depth,Color(1.0,.95,.77))
    for i in range(7):
        var z: float=(float(i)+.5)*depth/7.0
        var length: float=depth/7.0+.01
        box(Vector3(width+.3,.18,length),origin+basis*Vector3(0,-.09,z),floor_mat,basis)
        box(Vector3(width+.3,.14,length),origin+basis*Vector3(0,height+.07,z),paint,basis)
        for side in [-1.0,1.0]:
            box(Vector3(.18,height,length),origin+basis*Vector3(side*(width*.5+.09),height*.5,z),wall,basis)
            box(Vector3(.10,.10,length),origin+basis*Vector3(side*(width*.5-.05),.10,z),paint,basis)
        box(Vector3(width,.10,.15),origin+basis*Vector3(0,height-.05,z+length*.4),wall,basis)
        box(Vector3(width*.46,.018,.12),origin+basis*Vector3(0,height-.115,z),lit,basis)
    box(Vector3(width,height,.12),origin+basis*Vector3(0,height*.5,depth),black,basis)
    var blocker:=StaticBody3D.new();blocker.name="ModuleBoundaryInvisibleCollision"
    blocker.transform=construction_transform*Transform3D(basis,origin+axis*.10+Vector3.UP*height*.5)
    var shape:=BoxShape3D.new();shape.size=Vector3(width,height,.16)
    var hit:=CollisionShape3D.new();hit.shape=shape;blocker.add_child(hit);add_child(blocker)
    blocker.set_meta("portable_corridor",{"origin_m":construction_transform*origin,"direction":construction_transform.basis*axis,"width_m":width,"height_m":height,"depth_m":depth,"visual":"Textured native closed corridor bays fading to black","boundary":"Invisible collision at entrance; no new passenger movement"})

func _end_material(file: String,tint: Color,dirt: float,joints: bool) -> ShaderMaterial:
    var mat:=ShaderMaterial.new();mat.shader=preload("res://modules/stations/ploshchad_lenina/end_finish.gdshader")
    mat.set_shader_parameter("stone",load(ART+file))
    mat.set_shader_parameter("tint",Vector3(tint.r,tint.g,tint.b))
    mat.set_shader_parameter("dirt_strength",dirt);mat.set_shader_parameter("panel_joints",joints)
    return mat
