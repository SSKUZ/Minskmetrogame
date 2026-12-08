# TZ81.1: module-specific source revision for automatic PCK repack; runtime unchanged.
extends "res://modules/stations/institut_kultury/station_builder.gd"

# TZ75.5: portable head-stop envelope; original Station Base frames remain intact.
const TZ_CONSIST_LENGTH := 80.72875107237697
const TZ_NOSE_LOCAL_Z := -10.055000305175781
const TZ_CLOCK_Y := 4.99
const TZ_HEADER_FRONT := 0
const TZ_MIRROR_LEAD := 1.10
const TZ_TAIL_HALF := 4.312
## Independent photo-built single-vault station. Native meshes, metres, original Station Base connections.
const ART := "res://modules/stations/institut_kultury/art/"
const NORTH := -8.0
const SOUTH := 87.224
const RX := 8.90
const SPRING := 3.15
const RY := 4.25
const ARCH_FIRST := -3.60
const ARCH_PITCH := 7.20
const ARCH_COUNT := 13
const VITRAL_RECESS := -0.16
const VITRAL_HALF_WIDTH := .90
const STOP_PORTAL_CLEARANCE := 1.70
const SHELL_FRONT_INSET := 0.30
const SHELL_BACK_INSET := 0.16
const COFFER_DEPTH := 0.32
const APRON_BOTTOM := 2.10
const APRON_LOWER_INSET := 0.40
const APRON_TILT := 0.095
const SIGN_BAY_CYCLE := 4
const INFORMATION_POSTS := [10.8,39.6,68.4]
var wall_stone: StandardMaterial3D
var floor_russet: StandardMaterial3D
var floor_taupe: StandardMaterial3D
var floor_light: StandardMaterial3D
var stair_stone: StandardMaterial3D
var vestibule_stone: StandardMaterial3D
var yellow: StandardMaterial3D
var plaster: ShaderMaterial
var end_plaster: ShaderMaterial
var oak: StandardMaterial3D
var bench_base: StandardMaterial3D
var glass_palette: Array[StandardMaterial3D]=[]
var picture_surfaces: Dictionary={}

func _ready() -> void:
    super._ready();begin_station()
    for child in get_children():
        if child is OmniLight3D:child.queue_free()
    white=_material(Color("#e4e3dd"),0.0,0.88)
    wall_stone=_photo("wall_granite.jpg",Vector2(0.95,0.55),0.39)
    floor_russet=_photo("floor_russet.jpg",Vector2(0.60,0.60),0.47)
    floor_taupe=_photo("floor_taupe.jpg",Vector2(0.60,0.60),0.48)
    floor_light=_photo("floor_light.jpg",Vector2(0.60,0.60),0.49)
    stair_stone=_photo("stair_granite.jpg",Vector2(1.0,0.30),0.64)
    vestibule_stone=_photo("vestibule_marble.jpg",Vector2(1.1,0.60),0.48)
    oak=_photo("bench_oak.jpg",Vector2(.65,.30),.46)
    bench_base=_photo("bench_base.jpg",Vector2(.60,.42),.63);bench_base.albedo_color=Color(.44,.33,.23)
    granite=wall_stone;yellow=_material(Color("#d6b240"),0.0,0.65)
    metal.albedo_color=Color("#a4a6a0");metal.roughness=0.37
    plaster=ShaderMaterial.new();plaster.shader=preload("res://modules/stations/institut_kultury/plaster.gdshader")
    plaster.set_shader_parameter("paint_color",Color("#c9cac4"))
    plaster.set_shader_parameter("age_amount",.055)
    end_plaster=plaster.duplicate() as ShaderMaterial
    end_plaster.set_shader_parameter("paint_color",Color("#c0c2ba"))
    end_plaster.set_shader_parameter("age_amount",.10)
    for tint in ["#9d7c30","#bda34a","#d0b85b","#8d7135","#b99339","#a19058","#735738","#c2af72"]:
        var mat := _material(Color(tint),0.18,0.28)
        mat.emission_enabled=true;mat.emission=Color(tint);mat.emission_energy_multiplier=0.18
        glass_palette.append(mat)
    _platform_floor();_track_walls();_vault()
    for i in range(ARCH_COUNT):_vitral_arch(ARCH_FIRST+float(i)*ARCH_PITCH,i)
    _end(-1.0,NORTH);_end(1.0,SOUTH)
    for z in INFORMATION_POSTS:_information_furniture(float(z))
    _railway();_driver_equipment();_small_details()
    _tz_integrity();_finish_pictures();flush()

func _photo(file: String,slab: Vector2,roughness: float) -> StandardMaterial3D:
    var mat := StandardMaterial3D.new();mat.albedo_texture=load(ART+file);mat.roughness=roughness
    mat.uv1_triplanar=true;mat.uv1_world_triplanar=true;mat.uv1_triplanar_sharpness=8.0
    mat.uv1_scale=Vector3(1.0/slab.x,1.0/slab.y,1.0/slab.x)
    mat.texture_filter=BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
    return mat

func _solid(size: Vector3,p: Vector3,mat: Material) -> void:
    box(size,p,mat)
    var body := StaticBody3D.new();body.position=p;body.name="StationStructure"
    var shape := BoxShape3D.new();shape.size=size
    var collision := CollisionShape3D.new();collision.shape=shape;body.add_child(collision);add_child(body)

func _platform_floor() -> void:
    _solid(Vector3(10,0.20,SOUTH-NORTH),Vector3(CX,FY-0.10,(NORTH+SOUTH)*.5),floor_taupe)
    for row in range(175):
        for col in range(16):
            var x: float=CX-4.8+(float(col)+0.5)*0.60
            var z: float=ZA+(float(row)+0.5)*0.60
            var mat: Material=floor_taupe if (row+col)%4<2 else floor_russet
            _tz_paving(Vector3(0.597,0.010,0.597),Vector3(x,FY+0.008,z),mat)
    # Broad interlocking diamond/chevron fields, photographed at 172048-172052.
    for i in range(17):
        var z: float=ZA+3.1+float(i)*6.0
        for side in [-1.0,1.0]:
            var x: float=CX+side*2.0
            var a := Vector3(x,FY+0.018,z-2.70)
            var b := Vector3(x+1.75,FY+0.018,z)
            var c := Vector3(x,FY+0.018,z+2.70)
            var d := Vector3(x-1.75,FY+0.018,z)
            quad(a,b,c,d,floor_russet,Vector3.UP)
            var e := Vector3(x,FY+0.021,z-1.76)
            var f := Vector3(x+1.06,FY+0.021,z)
            var g := Vector3(x,FY+0.021,z+1.76)
            var h := Vector3(x-1.06,FY+0.021,z)
            triangle(e,f,g,floor_light,Vector3.UP);triangle(e,g,h,floor_taupe,Vector3.UP)
    for side in [-1.0,1.0]:
        _tz_paving(Vector3(0.38,0.022,105),Vector3(CX+side*4.81,FY+0.018,MID),floor_taupe)
        _tz_paving(Vector3(0.13,0.010,105),Vector3(CX+side*4.53,FY+0.034,MID),yellow)
        for i in range(875):
            if ZA+float(i)*.12-.01<NORTH or ZA+float(i)*.12+.01>SOUTH: continue
            for dx in [-0.038,0.0,0.038]:cylinder(0.008,0.003,Vector3(CX+side*4.53+float(dx),FY+0.041,ZA+float(i)*0.12),yellow)

func _track_walls() -> void:
    for side in [-1.0,1.0]:
        var x: float=CX+side*RX
        box(Vector3(0.28,0.46,SOUTH-NORTH),Vector3(x,0.23,MID),black)
        box(Vector3(0.30,2.72,SOUTH-NORTH),Vector3(x,1.82,MID),wall_stone)
        for row in range(5):
            for col in range(96):
                var z: float=NORTH+(float(col)+0.5)*(SOUTH-NORTH)/96.0
                box(Vector3(0.006,0.004,(SOUTH-NORTH)/96.0-0.005),Vector3(x-side*0.155,0.5+float(row)*0.55,z),black)
                box(Vector3(0.006,0.545,0.004),Vector3(x-side*0.155,0.775+float(row)*0.55,z),black)
        for bay in range(ARCH_COUNT-1):
            var z: float=ARCH_FIRST+(float(bay)+0.5)*ARCH_PITCH
            # Full repeating rhythm: station name / empty apron / route board / empty apron.
            var phase: int=bay%SIGN_BAY_CYCLE
            if phase==0:
                _station_name(Vector3(_apron_face_x(side,2.62),2.62,z),-side*PI/2.0,"ИНСТИТУТ КУЛЬТУРЫ" if side<0 else "ІНСТЫТУТ КУЛЬТУРЫ")
            elif phase==2:
                _wall_route_board(Vector3(_apron_face_x(side,2.66)-side*.015,2.66,z),-side*PI/2.0,1 if side>0.0 else 2)
        for cable in range(32):
            var za: float=lerpf(NORTH,SOUTH,float(cable)/32.0)
            var zb: float=lerpf(NORTH,SOUTH,float(cable+1)/32.0)
            rod(Vector3(x-side*.36,3.20,za),Vector3(x-side*.36,3.20,zb),.014,metal)
        for i in range(53):
            var z: float=NORTH+float(i)*1.8
            box(Vector3(0.035,0.07,0.035),Vector3(x-side*0.34,3.20,z),metal)

func _station_name(p: Vector3,yaw: float,text: String) -> void:
    var mesh := TextMesh.new();mesh.font=load(ART+"station_serif.ttf");mesh.text=text
    mesh.font_size=127;mesh.pixel_size=0.01;mesh.depth=0.050;mesh.vertical_alignment=VERTICAL_ALIGNMENT_CENTER
    var bronze := _material(Color("#827c6e"),.66,.47);mesh.material=bronze
    var bounds: AABB=mesh.get_aabb()
    var node := MeshInstance3D.new();node.name="RaisedStationName";node.mesh=mesh;node.position=p+Basis(Vector3.UP,yaw)*Vector3(0,0,.038);node.basis=Basis(Vector3.UP,yaw)*Basis(Vector3.RIGHT,-APRON_TILT)
    node.scale=Vector3(5.05/maxf(bounds.size.x,.001),.34/maxf(bounds.size.y,.001),1.0);add_child(node)

func _roof(a: float,z: float,inset: float=0.0) -> Vector3:
    return Vector3(CX+(RX-inset)*cos(a),SPRING+(RY-inset)*sin(a),z)

func _vault_normal(a: float) -> Vector3:
    return Vector3(-RY*cos(a),-RX*sin(a),0).normalized()

func _shell_inset(a: float,back: bool=false) -> float:
    var coffer_a: float=acos(2.6/RX)
    var inset: float=SHELL_BACK_INSET if back else SHELL_FRONT_INSET
    if a>coffer_a and a<PI-coffer_a:inset-=COFFER_DEPTH
    return inset

func _apron_face_x(side: float,y: float) -> float:
    var t: float=clampf((SPRING-y)/(SPRING-APRON_BOTTOM),0.0,1.0)
    return CX+side*(RX-lerpf(SHELL_FRONT_INSET,APRON_LOWER_INSET,t)-0.026)

func _wall_route_board(p: Vector3,yaw: float,track: int) -> void:
    var mat := StandardMaterial3D.new()
    mat.albedo_texture=load(ART+("wall_route_track1.svg" if track==1 else "wall_route_track2.svg"));mat.roughness=.70
    mat.transparency=BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR;mat.alpha_scissor_threshold=.4
    mat.texture_filter=BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
    var mesh := QuadMesh.new();mesh.size=Vector2(5.20,.91);mesh.material=mat
    var node := MeshInstance3D.new();node.name="PhotographedRouteBoard"
    node.mesh=mesh;node.position=p
    node.basis=Basis(Vector3.UP,yaw)*Basis(Vector3.RIGHT,-APRON_TILT)
    node.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
    add_child(node)

func _shell_apron(side: float,z0: float,z1: float) -> void:
    # The vault folds down over the granite as a separate solid plaster skin.
    # Its lower edge projects further into the hall; the exposed underside is real geometry.
    var front_top := Vector2(CX+side*(RX-SHELL_FRONT_INSET),SPRING)
    var front_lower := Vector2(CX+side*(RX-APRON_LOWER_INSET),APRON_BOTTOM+0.018)
    var bevel := Vector2(front_lower.x+side*0.018,APRON_BOTTOM)
    var back_lower := Vector2(CX+side*(RX-APRON_LOWER_INSET+SHELL_FRONT_INSET-SHELL_BACK_INSET),APRON_BOTTOM)
    var back_top := Vector2(CX+side*(RX-SHELL_BACK_INSET),SPRING)
    var points: Array[Vector2]=[front_top,front_lower,bevel,back_lower,back_top]
    var normals: Array[Vector3]=[Vector3(-side,APRON_TILT,0).normalized(),Vector3(-side,-1,0).normalized(),Vector3.DOWN,Vector3(side,0,0)]
    for j in range(points.size()-1):
        var a: Vector2=points[j];var b: Vector2=points[j+1]
        quad(Vector3(a.x,a.y,z0),Vector3(b.x,b.y,z0),Vector3(b.x,b.y,z1),Vector3(a.x,a.y,z1),plaster,normals[j])
    # Close both ends of each apron beside the recessed mosaic.
    for edge in range(2):
        var z: float=z0 if edge==0 else z1
        var normal := Vector3(0,0,-1 if edge==0 else 1)
        for j in range(1,points.size()-1):
            triangle(Vector3(front_top.x,front_top.y,z),Vector3(points[j].x,points[j].y,z),Vector3(points[j+1].x,points[j+1].y,z),plaster,normal)

func _vault_bay(z0: float,z1: float) -> void:
    # One continuous curved skin from both granite aprons up to the ceiling.
    # Every bay, including empty signage bays, has the same thickness and plaster finish.
    var coffer_a: float=acos(2.6/RX)
    var angles: Array[float]=[0.0,coffer_a,PI-coffer_a,PI]
    for j in range(1,96):angles.append(float(j)*PI/96.0)
    angles.sort()
    for j in range(angles.size()-1):
        var a: float=angles[j];var b: float=angles[j+1]
        if b-a<0.00001:continue
        var middle: bool=(a+b)*0.5>coffer_a and (a+b)*0.5<PI-coffer_a
        var inset: float=SHELL_FRONT_INSET-(COFFER_DEPTH if middle else 0.0)
        var back: float=SHELL_BACK_INSET-(COFFER_DEPTH if middle else 0.0)
        var normal: Vector3=_vault_normal((a+b)*0.5)
        quad(_roof(a,z0,inset),_roof(b,z0,inset),_roof(b,z1,inset),_roof(a,z1,inset),plaster,normal)
        quad(_roof(a,z0,back),_roof(a,z1,back),_roof(b,z1,back),_roof(b,z0,back),white,-normal)
        for edge in range(2):
            var z: float=z0 if edge==0 else z1
            quad(_roof(a,z,inset),_roof(b,z,inset),_roof(b,z,back),_roof(a,z,back),plaster,Vector3(0,0,-1 if edge==0 else 1))
    for a in [coffer_a,PI-coffer_a]:
        quad(_roof(a,z0,SHELL_FRONT_INSET),_roof(a,z1,SHELL_FRONT_INSET),_roof(a,z1,SHELL_FRONT_INSET-COFFER_DEPTH),_roof(a,z0,SHELL_FRONT_INSET-COFFER_DEPTH),plaster,Vector3.RIGHT if a>PI/2 else Vector3.LEFT)
        var p: Vector3=_roof(a,(z0+z1)*0.5,SHELL_FRONT_INSET-COFFER_DEPTH*0.5)
        box(Vector3(.028,.022,z1-z0-.04),p,glow)
        var side: float=-1.0 if a>PI/2 else 1.0
        var wash:=SpotLight3D.new();wash.name="ConcealedCofferWash"
        wash.position=_roof(a,(z0+z1)*.5,SHELL_FRONT_INSET-COFFER_DEPTH*.70)
        wash.basis=Basis.looking_at(Vector3(-side*.65,.22,0),Vector3.UP)
        wash.spot_range=4.1;wash.spot_angle=64;wash.spot_attenuation=1.1
        wash.light_energy=.78;wash.light_color=Color(.98,.99,.96);wash.shadow_enabled=false;add_child(wash)
    for z in [z0,z1]:
        _arc_strip(coffer_a,PI-coffer_a,z-0.025,z+0.025,SHELL_FRONT_INSET,white)
    _shell_apron(-1.0,z0,z1);_shell_apron(1.0,z0,z1)

func _vault() -> void:
    var cursor: float=NORTH
    for i in range(ARCH_COUNT):
        var z: float=ARCH_FIRST+float(i)*ARCH_PITCH
        _vault_bay(cursor,z-VITRAL_HALF_WIDTH)
        cursor=z+VITRAL_HALF_WIDTH
    _vault_bay(cursor,SOUTH)

func _recess_reveal(z: float) -> void:
    # A real opening in the vault; light and glass sit beyond its plaster lip.
    _arc_strip(0,PI,z-.84,z+.84,VITRAL_RECESS-0.02,black)
    for side in [-1.0,1.0]:
        var coffer_a: float=acos(2.6/RX)
        var angles: Array[float]=[0.0,coffer_a,PI-coffer_a,PI]
        for j in range(1,96):angles.append(float(j)*PI/96.0)
        angles.sort()
        for j in range(angles.size()-1):
            var a: float=angles[j];var b: float=angles[j+1]
            if b-a<0.00001:continue
            var face: float=_shell_inset((a+b)*0.5)
            quad(_roof(a,z+side*VITRAL_HALF_WIDTH,face),_roof(b,z+side*VITRAL_HALF_WIDTH,face),_roof(b,z+side*.84,VITRAL_RECESS),_roof(a,z+side*.84,VITRAL_RECESS),plaster,Vector3(0,0,-side))
        _arc_strip(0,PI,z+side*.84-0.009,z+side*.84+0.009,VITRAL_RECESS+0.012,metal)

func _arc_strip(a0: float,a1: float,z0: float,z1: float,inset: float,mat: Material) -> void:
    var count: int=maxi(1,int(ceil((a1-a0)*55.0)))
    for j in range(count):
        var a: float=lerpf(a0,a1,float(j)/float(count));var b: float=lerpf(a0,a1,float(j+1)/float(count))
        quad(_roof(a,z0,inset),_roof(b,z0,inset),_roof(b,z1,inset),_roof(a,z1,inset),mat,_vault_normal((a+b)*0.5))

func _vitral_arch(z: float,index: int) -> void:
    _recess_reveal(z)
    for side in range(2):
        var offset: float=0.0 if side==0 else PI-1.18
        # Native amber glass tiles: thin silver leading, fine ribbed surfaces, no disconnected luminous cubes.
        for row in range(34):
            var a: float=offset+float(row)*1.18/34.0
            var b: float=offset+float(row+1)*1.18/34.0
            for col in range(8):
                var z0: float=z-.82+float(col)*1.64/8.0
                var z1: float=z0+1.64/8.0
                var mat: Material=glass_palette[(row*7+col*3+index*5+side)%glass_palette.size()]
                _arc_strip(a+0.002,b-0.002,z0+0.004,z1-0.004,VITRAL_RECESS+0.010,mat)
            _arc_strip(a,a+0.0025,z-.83,z+.83,VITRAL_RECESS+0.021,metal)
        for col in range(9):
            var zz: float=z-.83+float(col)*1.66/8.0
            _arc_strip(offset,offset+1.18,zz-0.004,zz+0.004,VITRAL_RECESS+0.024,metal)
        var file: String=["glass_builder.jpg","glass_musician.jpg","glass_player.jpg","glass_reader.jpg"][(index+side)%4]
        _figure(file,z,side==0)
    # Thick projecting fluorescent bank. White sections run along Z, across the arch bank.
    _arc_strip(1.18,PI-1.18,z-.85,z+.85,.08,metal)
    for edge in [-1.0,1.0]:
        for k in range(48):
            var a: float=lerpf(1.18,PI-1.18,float(k)/48.0)
            var b: float=lerpf(1.18,PI-1.18,float(k+1)/48.0)
            quad(_roof(a,z+edge*.85,.08),_roof(b,z+edge*.85,.08),_roof(b,z+edge*.85,.28),_roof(a,z+edge*.85,.28),metal,Vector3(0,0,edge))
    for j in range(44):
        var a: float=lerpf(1.18,PI-1.18,(float(j)+.5)/44.0)
        var p: Vector3=_roof(a,z,.18)
        var tangent:=Vector3(-RX*sin(a),RY*cos(a),0).normalized()
        var inward:=Vector3(-tangent.y,tangent.x,0)
        var basis:=Basis(tangent,inward,Vector3.BACK)
        box(Vector3(.132,.17,1.59),p,metal,basis)
        box(Vector3(.052,.038,1.43),p+inward*.122,glow,basis)
        for segment in range(12):
            box(Vector3(.112,.034,.108),p+inward*.112+Vector3(0,0,-.66+float(segment)*.12),_lens_material(),basis)
        for end in [-1.0,1.0]:box(Vector3(.14,.19,.055),p+Vector3(0,0,float(end)*.785),metal,basis)
    # The side vitral reveals remain readable, with concealed light set back from the lip.
    for side in [-1.0,1.0]:
        var aa: float=.015 if side>0.0 else PI-1.18
        for edge in [-1.0,1.0]:_arc_strip(aa,aa+1.165,z+edge*.85-.012,z+edge*.85+.012,VITRAL_RECESS+.11,glow)
        var light:=OmniLight3D.new();light.name="RecessedVitralWash"
        light.position=_roof(.55 if side>0.0 else PI-.55,z,VITRAL_RECESS+.10)
        light.light_color=Color(1.0,.96,.84);light.light_energy=.34;light.omni_range=3.6
        light.omni_attenuation=1.4;light.shadow_enabled=false;add_child(light)
    var light:=OmniLight3D.new();light.name="ArchLight"+str(index);light.position=Vector3(CX,6.65,z)
    light.light_color=Color(1.0,.98,.94);light.light_energy=.95;light.omni_range=6.6;light.omni_attenuation=1.1;light.shadow_enabled=false;add_child(light)

var lens: StandardMaterial3D
func _lens_material() -> StandardMaterial3D:
    if lens==null:
        lens=_material(Color("#d8ddd6"),0.18,0.20);lens.emission_enabled=true;lens.emission=Color("#f0f4e8");lens.emission_energy_multiplier=0.48
    return lens

func _figure(file: String,z: float,right: bool) -> void:
    for j in range(14):
        var t0: float=float(j)/14.0;var t1: float=float(j+1)/14.0
        var a: float=lerpf(0.015,0.33,t0);var b: float=lerpf(0.015,0.33,t1)
        if not right:a=PI-a;b=PI-b
        _art_quad(file,_roof(a,z-.81,VITRAL_RECESS+0.030),_roof(a,z+.81,VITRAL_RECESS+0.030),_roof(b,z+.81,VITRAL_RECESS+0.030),_roof(b,z-.81,VITRAL_RECESS+0.030),Rect2(0,1.0-t1,1,t1-t0),true)

func _art_quad(file: String,a: Vector3,b: Vector3,c: Vector3,d: Vector3,uv: Rect2,emitting: bool=false) -> void:
    if not picture_surfaces.has(file):
        var st := SurfaceTool.new();st.begin(Mesh.PRIMITIVE_TRIANGLES)
        var mat := StandardMaterial3D.new();mat.albedo_texture=load(ART+file);mat.roughness=0.30;mat.cull_mode=BaseMaterial3D.CULL_DISABLED
        if emitting:mat.emission_enabled=true;mat.emission_texture=mat.albedo_texture;mat.emission=Color.WHITE;mat.emission_energy_multiplier=0.22
        picture_surfaces[file]={"surface":st,"material":mat}
    var st: SurfaceTool=picture_surfaces[file].surface
    var normal := (b-a).cross(d-a).normalized()
    if normal.dot(Vector3(CX-(a.x+b.x+c.x+d.x)*0.25,-1,0))<0.0:normal=-normal
    var points: Array[Vector3]=[a,c,b,a,d,c]
    var uvs: Array[Vector2]=[uv.position+Vector2(0,uv.size.y),uv.position+Vector2(uv.size.x,0),uv.end,uv.position+Vector2(0,uv.size.y),uv.position,uv.position+Vector2(uv.size.x,0)]
    for i in range(6):st.set_normal(normal);st.set_uv(uvs[i]);st.add_vertex(points[i])

func _finish_pictures() -> void:
    for file in picture_surfaces:
        var data: Dictionary=picture_surfaces[file];var st: SurfaceTool=data.surface
        var mesh := st.commit();mesh.surface_set_material(0,data.material)
        var node := MeshInstance3D.new();node.name="PhotoVitralFigures";node.mesh=mesh;add_child(node)
    picture_surfaces.clear()

func _vault_y(x: float) -> float:
    return SPRING+RY*sqrt(maxf(0.0,1.0-pow(x/RX,2.0)))

func _end(direction: float,start: float) -> void:
    # Segmented white end cladding. Each front panel has its own dark, recessed joint.
    var xs: Array[float]=[-RX,-8.212,-4.512,-3.70,3.70,4.512,8.212,RX]
    for i in range(-9,10):
        var x: float=float(i)*.98
        if absf(x)<RX:xs.append(x)
    xs.sort()
    var seam:=_material(Color("#343631"),0,.87)
    for i in range(xs.size()-1):
        var a: float=xs[i];var b: float=xs[i+1]
        if b-a<.0001:continue
        var x: float=(a+b)*.5
        var bottom: float=5.30 if absf(x)<3.70 else 4.62 if absf(x)>4.512 and absf(x)<8.212 else -.55
        var ya: float=maxf(bottom,_vault_y(a));var yb: float=maxf(bottom,_vault_y(b))
        var z0: float=start;var z1: float=start+direction*.30
        # Complete recessed substrate is visible only in 20 mm seams between front panels.
        for zz in [start+direction*.035,z1]:
            quad(Vector3(CX+a,bottom,zz),Vector3(CX+b,bottom,zz),Vector3(CX+b,yb,zz),Vector3(CX+a,ya,zz),seam,Vector3(0,0,-direction if zz!=z1 else direction))
        var left: float=a+.010;var right: float=b-.010
        var plan:=PackedVector2Array([Vector2(CX+left,bottom),Vector2(CX+right,bottom),Vector2(CX+right,maxf(bottom,_vault_y(right))),Vector2(CX+left,maxf(bottom,_vault_y(left)))])
        extrusion(plan,minf(z0,z0+direction*.030),maxf(z0,z0+direction*.030),end_plaster)
        quad(Vector3(CX+a,bottom,start+direction*.035),Vector3(CX+a,bottom,z1),Vector3(CX+b,bottom,z1),Vector3(CX+b,bottom,start+direction*.035),end_plaster,Vector3.DOWN)
        quad(Vector3(CX+a,ya,start+direction*.035),Vector3(CX+b,yb,start+direction*.035),Vector3(CX+b,yb,z1),Vector3(CX+a,ya,z1),end_plaster,Vector3.UP)
    # Close exposed jamb thickness without filling any stair or tunnel opening.
    for side in [-1.0,1.0]:
        for edge in [Vector2(3.70,5.30),Vector2(4.512,4.62),Vector2(8.212,4.62)]:
            var x: float=CX+side*edge.x
            quad(Vector3(x,0,start),Vector3(x,0,start+direction*.30),Vector3(x,edge.y,start+direction*.30),Vector3(x,edge.y,start),end_plaster,Vector3(side,0,0))
    # 172154: two broad stair flights, intermediate landing, yellow first/last nosings and wall handrails.
    for flight in range(2):
        for i in range(18):
            var y: float=FY+float(flight)*2.70+float(i+1)*0.15
            var distance: float=float(flight)*6.60+(float(i)+0.5)*0.30
            _solid(Vector3(7.20,0.18,0.30),Vector3(CX,y-0.09,start+direction*distance),stair_stone)
            box(Vector3(7.18,0.010,0.055),Vector3(CX,y+0.007,start+direction*(distance-0.117)),yellow if i in [0,17] else floor_light)
        if flight==0:_solid(Vector3(7.20,0.20,1.20),Vector3(CX,FY+2.60,start+direction*6.0),floor_taupe)
        for side in [-1.0,1.0]:
            for h in [0.76,1.02]:
                var a := Vector3(CX+side*3.43,FY+float(flight)*2.70+float(h),start+direction*(float(flight)*6.60-0.10))
                var b := Vector3(a.x,FY+float(flight+1)*2.70+float(h),start+direction*(float(flight)*6.60+5.40))
                rod(a,b,0.028,metal)
                for j in range(5):
                    var p: Vector3=a.lerp(b,float(j)/4.0)
                    rod(p,p+Vector3(side*0.15,-0.10,0),0.018,metal)
                if flight==0:rod(b,b+Vector3(0,0,direction*1.2),0.028,metal)
    var top: float=FY+5.40
    _solid(Vector3(7.20,0.20,4.0),Vector3(CX,top-0.10,start+direction*14.0),floor_taupe)
    for side in [-1.0,1.0]:
        _solid(Vector3(0.30,9.0,15.8),Vector3(CX+side*3.76,FY+4.50,start+direction*7.8),vestibule_stone)
        for row in range(10):box(Vector3(0.008,0.004,15.5),Vector3(CX+side*3.60,FY+float(row)*0.60,start+direction*7.75),floor_taupe)
    # Rising soffit leaves continuous headroom all the way up to the upper hall.
    for j in range(10):
        var a: float=float(j)*1.60;var b: float=float(j+1)*1.60
        var ya: float=5.40+a*0.28;var yb: float=5.40+b*0.28
        quad(Vector3(CX-3.9,ya,start+direction*a),Vector3(CX+3.9,ya,start+direction*a),Vector3(CX+3.9,yb,start+direction*b),Vector3(CX-3.9,yb,start+direction*b),white,Vector3.DOWN)
        box(Vector3(7.5,0.15,0.18),Vector3(CX,ya-0.10,start+direction*a),white)
        box(Vector3(5.8,0.027,0.055),Vector3(CX,ya-0.19,start+direction*a),glow)
    var sign_file: String="exit_surazhskaya.svg" if direction<0 else "exit_tolstogo.svg"
    var sign := Vector3(CX,4.66,start-direction*0.38)
    box(Vector3(4.25,0.78,0.10),sign,metal)
    picture(sign_file,Vector2(4.12,0.66),sign+Vector3(0,0,-direction*0.058),0 if direction<0 else PI)
    for x in [-1.65,1.65]:rod(Vector3(CX+float(x),5.15,start-direction*0.38),Vector3(CX+float(x),5.02,start-direction*0.38),0.024,metal)
    foot_grille(start-direction*0.30,7.1)
    _upper_hall(direction,start,top)

func _upper_hall(direction: float,start: float,floor_y: float) -> void:
    # Upper vestibule has side continuations beyond the fare gates, not a wall sealing the stairs.
    _solid(Vector3(19.0,0.20,10.0),Vector3(CX,floor_y-0.10,start+direction*21.0),floor_taupe)
    box(Vector3(19.3,0.22,10.0),Vector3(CX,9.72,start+direction*21.0),white)
    _solid(Vector3(19.0,3.13,0.25),Vector3(CX,floor_y+1.565,start+direction*26.12),vestibule_stone)
    for side in [-1.0,1.0]:
        _solid(Vector3(5.9,3.13,0.25),Vector3(CX+side*6.55,floor_y+1.565,start+direction*15.88),vestibule_stone)
        box(Vector3(0.15,3.13,10.0),Vector3(CX+side*9.6,floor_y+1.565,start+direction*21.0),black)
        for z in [18.7,23.3]:_solid(Vector3(0.42,3.13,0.42),Vector3(CX+side*4.05,floor_y+1.565,start+direction*float(z)),vestibule_stone)
        var continuation := Marker3D.new();continuation.name=("North" if direction<0 else "South")+("Left" if side<0 else "Right")+"ExitContinuation"
        continuation.position=Vector3(CX+side*8.2,floor_y,start+direction*21.0);get_node("PassengerAnchors").add_child(continuation)
    for i in range(6):
        var z: float=start+direction*(16.4+float(i)*1.65)
        box(Vector3(18.5,0.13,0.16),Vector3(CX,9.55,z),white)
        box(Vector3(5.6,0.028,0.06),Vector3(CX,9.46,z),glow)
    for lane in range(5):
        var x: float=CX-2.48+float(lane)*1.24
        var z: float=start+direction*18.3
        box(Vector3(0.26,0.91,0.96),Vector3(x,floor_y+0.455,z),metal)
        box(Vector3(0.28,0.055,0.98),Vector3(x,floor_y+0.94,z),black)
        box(Vector3(0.09,0.04,0.15),Vector3(x,floor_y+1.00,z-direction*0.28),glow)
        rod(Vector3(x,floor_y+0.78,z),Vector3(x+0.47,floor_y+0.78,z-direction*0.08),0.023,metal)
        rod(Vector3(x,floor_y+0.78,z),Vector3(x+0.16,floor_y+0.40,z+direction*0.28),0.023,metal)
    _controller_booth(Vector3(CX-5.6,floor_y,start+direction*18.8))
    var light := OmniLight3D.new();light.position=Vector3(CX,8.9,start+direction*18.8);light.light_energy=1.10;light.omni_range=9.0;add_child(light)

func _controller_booth(p: Vector3) -> void:
    box(Vector3(1.80,0.70,1.50),p+Vector3(0,0.35,0),vestibule_stone)
    box(Vector3(1.88,0.12,1.58),p+Vector3(0,2.23,0),metal)
    var glass := _material(Color(0.52,0.65,0.63,0.26),0.10,0.14);glass.transparency=BaseMaterial3D.TRANSPARENCY_ALPHA
    box(Vector3(1.74,1.44,0.018),p+Vector3(0,1.45,0.73),glass)
    for side in [-1.0,1.0]:
        box(Vector3(0.018,1.44,1.42),p+Vector3(side*0.88,1.45,0),glass)
        for z in [-0.73,0.73]:box(Vector3(0.035,1.58,0.035),p+Vector3(side*0.88,1.45,float(z)),metal)
    box(Vector3(1.55,0.06,0.55),p+Vector3(0,1.0,0.22),timber)
    box(Vector3(0.38,0.28,0.035),p+Vector3(0.3,1.19,0.15),black)

func _information_furniture(z: float) -> void:
    # Three square information pylons, readable from all four platform approaches.
    for side in [-1.0,1.0]:box(Vector3(0.48,0.39,1.72),Vector3(CX,FY+0.195,z+side*1.42),bench_base)
    for i in range(15):
        if i in [6,7,8]:continue
        var seat_z: float=z-2.04+float(i)*.292
        var outline:=PackedVector2Array([Vector2(CX-.316,FY+.3975),Vector2(CX+.316,FY+.3975),Vector2(CX+.33,FY+.4115),Vector2(CX+.33,FY+.4485),Vector2(CX+.316,FY+.4625),Vector2(CX-.316,FY+.4625),Vector2(CX-.33,FY+.4485),Vector2(CX-.33,FY+.4115)])
        extrusion(outline,seat_z-.1365,seat_z+.1365,oak)
    for side in [-1.0,1.0]:
        for seam_z in [-.48,0.0,.48]:
            for face in [-1.0,1.0]:
                box(Vector3(.004,.365,.010),Vector3(CX+face*.242,FY+.195,z+side*1.42+float(seam_z)),black)
    var steel := _material(Color("#79756b"),0.64,0.40)
    box(Vector3(0.66,3.85,0.66),Vector3(CX,FY+1.925,z),steel)
    var panel := Vector3(CX,FY+2.08,z)
    box(Vector3(1.01,2.30,1.01),panel,metal)
    for face in range(4):
        var yaw: float=float(face)*PI/2.0
        var outward := Vector3(sin(yaw),0,cos(yaw))
        var file: String="pylon_routes.jpg" if face%2==0 else "pylon_exits.jpg"
        picture(file,Vector2(0.89,2.10),panel+outward*0.512,yaw)
        # Separate extruded corner rails and illuminated poster surround.
        var basis := Basis(Vector3.UP,yaw)
        for edge in [-1.0,1.0]:
            box(Vector3(0.035,2.20,0.028),panel+outward*0.526+basis.x*edge*0.462,steel,basis)
        for edge in [-1.0,1.0]:
            box(Vector3(0.93,0.035,0.028),panel+outward*0.526+Vector3(0,edge*1.075,0),steel,basis)
        var head := Vector3(CX,FY+3.57,z)
        box(Vector3(0.90,0.52,0.045),head+outward*0.38,black,basis)
        for i in range(15):box(Vector3(0.029,0.47,0.025),head+outward*0.410+basis.x*(-0.42+float(i)*0.06),metal,basis)
    for side in [-1.0,1.0]:
        var p := Vector3(CX,FY+4.41,z+side*0.18)
        box(Vector3(1.87,1.10,0.10),p,black)
        picture("advert.jpg",Vector2(1.76,0.98),p+Vector3(0,0,side*0.056),0 if side>0 else PI)
    for side in [-1.0,1.0]:
        var pts: Array[Vector3]=[Vector3(CX-0.58,FY+1.03,z),Vector3(CX-0.63,FY+0.98,z+side*0.48),Vector3(CX-0.54,FY+0.93,z+side*0.62),Vector3(CX+0.54,FY+0.93,z+side*0.62),Vector3(CX+0.63,FY+0.98,z+side*0.48),Vector3(CX+0.58,FY+1.03,z)]
        for j in range(pts.size()-1):rod(pts[j],pts[j+1],0.026,metal)

func _railway() -> void:
    var detail := preload("res://modules/stations/institut_kultury/track_detail.gd").new();detail.name="DetailedStationTracks"
    detail.start_z=track_min_z;detail.finish_z=track_max_z;add_child(detail)
    for x in [.992,-11.732]:
        for direction in [-1.0,1.0]:
            var end: float=NORTH if direction<0.0 else SOUTH
            var length: float=absf((track_min_z if direction<0.0 else track_max_z)-end)
            var pieces: int=ceili((length-.30)/.5)
            for i in range(pieces):
                var a: float=.30+float(i)*.5;var b: float=minf(length,a+.5)
                var mid: float=end+direction*(a+b)*.5
                box(Vector3(3.8,.20,b-a),Vector3(float(x),4.72,mid),vestibule_stone)
                for side in [-1.0,1.0]:
                    box(Vector3(.20,5.17,b-a),Vector3(float(x)+side*1.95,2.035,mid),vestibule_stone)
                    for h in [.6,1.0,1.5,2.0,2.5]:
                        rod(Vector3(float(x)+side*1.82,float(h),end+direction*a),Vector3(float(x)+side*1.82,float(h),end+direction*b),.018,black)
            for side in [-1.0,1.0]:
                for j in range(int(length/.8)):
                    box(Vector3(.025,.55,.055),Vector3(float(x)+side*1.83,1.65,end+direction*(float(j)+.5)*.8),metal)

func _driver_equipment() -> void:
    var infrastructure := get_node("StationInfrastructure")
    infrastructure.set("_amber",Color(1.0,0.16,0.055))
    var displays: Array=infrastructure.get("_displays")
    for display in displays:
        for i in range(70,76):display.set_instance_color(i,Color(1.0,0.16,0.055))
    for node in infrastructure.get_children():
        if node is Node3D and "Portal" in str(node.name):
            var north: bool=node.position.z<MID
            var direction: float=-1.0 if north else 1.0
            node.position.y=TZ_CLOCK_Y;node.position.z=_tz_portal_z(direction)-direction*(TZ_HEADER_FRONT+.09)
            node.set_meta("mount","PortalWallStandoffs")
            node.visible=str(node.name) in ["Track1Portal1Clock","Track2Portal2Clock"]
    for side in [-1.0,1.0]:
        _tz_head_markers(side)
        _tz_clock_brackets(side)
        var direction: float=-side
        var end: float=NORTH if direction<0 else SOUTH
        var yaw: float=0 if direction<0 else PI
        var root := Node3D.new();root.name="Track%dHeadMirror" % (1 if side>0.0 else 2);root.position=Vector3(CX+side*4.66,FY+1.36,_tz_stop_z(side)+direction*TZ_MIRROR_LEAD);add_child(root);_tz_aim_mirror(root,side)
        var back_mat:=_material(Color("#808586"),0,.84)
        back_mat.transparency=BaseMaterial3D.TRANSPARENCY_DISABLED;back_mat.cull_mode=BaseMaterial3D.CULL_DISABLED
        var back_mesh:=BoxMesh.new();back_mesh.size=Vector3(.61,1.56,.05);back_mesh.material=back_mat
        var back:=MeshInstance3D.new();back.name="OpaqueMatteMirrorBack";back.mesh=back_mesh;back.position.z=-.015;root.add_child(back)
        var mirror := MeshInstance3D.new();mirror.set_script(preload("res://modules/stations/institut_kultury/driver_mirrors.gd"));mirror.name="ReflectingSurface"
        var q := QuadMesh.new();q.size=Vector2(0.57,1.52);mirror.mesh=q;mirror.set_meta("mirror_size",q.size);mirror.position.z=0.022;root.add_child(mirror)
        var frame := _material(Color("#d8d8c7"),0.18,0.42)
        var points: Array[Vector3]=[]
        for corner in range(4):
            var c := Vector2(0.205*(1 if corner in [0,3] else -1),0.65*(1 if corner in [0,1] else -1))
            for j in range(9):
                var a: float=float(corner)*PI/2.0+float(j)*PI/16.0;points.append(Vector3(c.x+0.10*cos(a),c.y+0.10*sin(a),0))
        for i in range(points.size()):_local_rod(root,points[i],points[(i+1)%points.size()],0.030,frame)
        _local_rod(root,Vector3(0,-1.36,0),Vector3(0,-0.73,0),0.060,_material(Color("#285278"),0.35,0.45))
        var camera := Vector3(CX+side*4.1,4.74,end-direction*0.35)
        box(Vector3(0.14,0.12,0.28),camera,white,Basis(Vector3.UP,yaw))
        sphere(Vector3(0.065,0.065,0.025),camera+Vector3(0,0,-direction*0.15),black)

func _local_rod(root: Node3D,a: Vector3,b: Vector3,r: float,mat: Material) -> void:
    var mesh := CylinderMesh.new();mesh.top_radius=r;mesh.bottom_radius=r;mesh.height=a.distance_to(b);mesh.material=mat;mesh.radial_segments=10
    var node := MeshInstance3D.new();node.mesh=mesh;node.position=(a+b)*0.5
    var axis := Vector3.UP.cross((b-a).normalized())
    if axis.length_squared()>0.00001:node.basis=Basis(axis.normalized(),Vector3.UP.angle_to((b-a).normalized()))
    root.add_child(node)

func _small_details() -> void:
    for z in [12.0,35.0,63.0]:
        var p := Vector3(CX+1.35,FY+0.025,float(z))
        cylinder(0.22,0.022,p,black);cylinder(0.19,0.024,p,metal)
        for i in range(12):
            var a: float=float(i)*TAU/12.0
            box(Vector3(0.018,0.009,0.045),p+Vector3(sin(a)*0.14,0.017,cos(a)*0.14),black,Basis(Vector3.UP,a))
    for direction in [-1.0,1.0]:
        var end: float=NORTH if direction<0 else SOUTH
        for side in [-1.0,1.0]:
            var x: float=CX+side*3.58
            picture("sos.svg",Vector2(0.30,0.50),Vector3(x,2.25,end+direction*0.65),-side*PI/2.0)
            picture("no_smoking.svg",Vector2(0.18,0.18),Vector3(x,2.72,end+direction*0.65),-side*PI/2.0)


func _tz_portal_z(direction: float) -> float:
    return NORTH if direction<0.0 else SOUTH

func _tz_stop_z(side: float) -> float:
    var north_stop: float=NORTH+STOP_PORTAL_CLEARANCE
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
        box(Vector3(0.04,0.1,.26),Vector3(CX+side*8.73,0.4+(float(i)+.5)*0.1,z),chalk if i%2==0 else ink)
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
    var source:=preload("res://modules/stations/institut_kultury/track_detail.gd").new()
    var ballast: Material=source.call("_grain",Color("#383b38"),false)
    source.free()
    var h: float=FY-.20+.55
    var y: float=(FY-.20-.55)*.5
    _tz_solid("PlatformFoundation",Vector3(10,h,SOUTH-NORTH),Vector3(CX,y,(NORTH+SOUTH)*.5),wall_stone)
    for interval in [Vector2(ZA,NORTH),Vector2(SOUTH,ZB)]:
        if interval.y-interval.x>.001:
            _tz_solid("StairSupportSlab",Vector3(TZ_TAIL_HALF*2.0,.20,interval.y-interval.x),Vector3(CX,FY-.10,(interval.x+interval.y)*.5),floor_taupe)
            _tz_solid("StairFoundation",Vector3(TZ_TAIL_HALF*2.0,h,interval.y-interval.x),Vector3(CX,y,(interval.x+interval.y)*.5),wall_stone)
    for x in [.992,-11.732]:
        _tz_collision("StationTrackFoundation",Vector3(3.18,.22,SOUTH-NORTH),Vector3(float(x),-.44,(NORTH+SOUTH)*.5))
    for side in [-1.0,1.0]:
        _tz_solid("TrackShoulder",Vector3(0.808,.22,SOUTH-NORTH),Vector3(CX+side*8.356,-.44,(NORTH+SOUTH)*.5),ballast)
        _tz_solid("WallFoot",Vector3(0.28,.55,SOUTH-NORTH),Vector3(CX+side*8.90,-.275,(NORTH+SOUTH)*.5),wall_stone)
    # Close the authored stub floor up to the lining. Optional geometry owns
    # its own final collision envelope; no hidden collider crosses the rails.
    for x in [.992,-11.732]:
        for direction in [-1.0,1.0]:
            var start: float=_tz_portal_z(direction)
            var length: float=absf((track_min_z if direction<0.0 else track_max_z)-start)
            for side in [-1.0,1.0]:
                box(Vector3(0.46,.22,length),Vector3(float(x)+side*1.82,-.44,start+direction*length*.5),ballast)

    for direction in [-1.0,1.0]:
        var start: float=_tz_portal_z(direction)
        for flight in range(2):
            _tz_stair_body(start+direction*float(flight)*6.6,direction,7.2,18,.30,.15,float(flight)*2.7,.18,vestibule_stone)
        _tz_under_landing(start+direction*6.0,7.2,1.2,FY+2.5,vestibule_stone)
        _tz_under_landing(start+direction*14.0,7.2,4.0,FY+5.2,vestibule_stone)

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
