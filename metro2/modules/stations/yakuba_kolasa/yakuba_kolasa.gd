# TZ79.1: module-scoped source revision for automatic PCK repack; runtime unchanged.
extends "res://modules/stations/yakuba_kolasa/station_builder.gd"

# TZ75.4: conservative V106 bounds, inherited train stop and track frames retained.
const V106_NOSE_LOCAL_Z := -10.055000305175781
const V106_FULL_LENGTH := 80.72875107237697
const HEAD_STOP_NORTH := STOP_Z+V106_NOSE_LOCAL_Z
const HEAD_STOP_SOUTH := 2.0*MID-HEAD_STOP_NORTH
const BOARDING_MIN_Z := -2.62
const BOARDING_MAX_Z := 81.524
const WALL_STOP_OFFSET := 8.7
## Yakuba Kolasa V64: 40 owner photographs; thirteen opposing relief pairs.
const ART := "res://modules/stations/yakuba_kolasa/art/"
const PORTAL_SETBACK := 1.0
const PORTAL_CLOCK_HEIGHT := 4.75
const NORTH := -2.80
const SOUTH := 82.024
const PITCH := 6.80
const COL_X := 2.60
const ESCALATOR_PITCH := 2.05
const ESCALATOR_STEP_WIDTH := 1.30
const GIRDER_START := -1.10+PITCH-0.505
const GIRDER_END := -1.10+11.0*PITCH+0.505
const UPPER_HALL_LENGTH := 19.40
const UPPER_GATE_DISTANCE := 15.20
var wall_stone: StandardMaterial3D
var column_stones: Array[StandardMaterial3D]=[]
var stair_stone: StandardMaterial3D
var trim: StandardMaterial3D
var yellow: StandardMaterial3D
var floor_stone: StandardMaterial3D
var floor_dark: StandardMaterial3D
var lettering: StandardMaterial3D
var station_letters_mat: StandardMaterial3D
var bench_oak: StandardMaterial3D
var _depths: Dictionary={}
var _relief_meshes: Dictionary={}
var _relief_materials: Dictionary={}

# Shared per-character geometry: the same glyph is repeated on both track walls.
const PHOTO_LETTERS := "res://modules/stations/yakuba_kolasa/art/photo_letter_meshes.json"
var _photo_letters: Dictionary={}
var _station_letter_meshes: Dictionary={}
var _station_letter_advances: Dictionary={}
var _bench_frame_material: StandardMaterial3D
var _television_screen_material: StandardMaterial3D
var _local_rod_mesh_cache: Dictionary={}

func _ready() -> void:
    var line_work: RefCounted=_line_work()
    if line_work!=null: line_work.begin(self)
    if not await _line_checkpoint(): return
    super._ready()
    if not await _line_checkpoint(): return
    begin_station()
    if not await _line_checkpoint(): return
    white=_photo("ceiling_paint.jpg",Vector2(0.9,0.9),0.88)
    if not await _line_checkpoint(): return
    wall_stone=preload("res://modules/stations/yakuba_kolasa/art/wall_pale_uniform.tres")
    if not await _line_checkpoint(): return
    granite=_photo("wall_plinth.jpg",Vector2(1.2,0.50),0.40)
    if not await _line_checkpoint(): return
    stair_stone=_photo("stair_grey.jpg",Vector2(0.60,0.60),0.72)
    if not await _line_checkpoint(): return
    stair_stone.albedo_color=Color(1.10,1.10,1.07)
    if not await _line_checkpoint(): return
    floor_stone=_photo("floor_red.jpg",Vector2(0.60,1.20),0.40)
    if not await _line_checkpoint(): return
    floor_dark=_photo("floor_tan.jpg",Vector2(0.55,1.20),0.43)
    if not await _line_checkpoint(): return
    floor_dark.albedo_color=Color(1.22,1.32,1.40)
    if not await _line_checkpoint(): return
    trim=_material(Color("#c4b28d"),0.16,0.38)
    if not await _line_checkpoint(): return
    lettering=_material(Color("#aa8b47"),0.65,0.30)
    if not await _line_checkpoint(): return
    station_letters_mat=_photo("ceiling_paint.jpg",Vector2(0.09,0.09),0.43)
    if not await _line_checkpoint(): return
    station_letters_mat.albedo_color=Color("#9b7d43");station_letters_mat.metallic=.78;station_letters_mat.roughness=.43
    if not await _line_checkpoint(): return
    bench_oak=_photo("bench_oak.jpg",Vector2(0.48,0.60),0.40)
    if not await _line_checkpoint(): return
    bench_oak.albedo_color=Color(0.99,0.92,0.77)
    if not await _line_checkpoint(): return
    yellow=_material(Color("#d5ae3c"),0.0,0.68)
    if not await _line_checkpoint(): return
    var data: Dictionary=JSON.parse_string(FileAccess.get_file_as_string(ART+"relief_heights.json"))
    _depths=data["depths"]
    if not await _line_checkpoint(): return
    await _floor()
    if not await _line_checkpoint(): return
    await _walls()
    if not await _line_checkpoint(): return
    await _columns_and_girders()
    if not await _line_checkpoint(): return
    await _ceilings()
    if not await _line_checkpoint(): return
    await _stairs(-1.0,NORTH)
    if not await _line_checkpoint(): return
    await _escalators(SOUTH)
    if not await _line_checkpoint(): return
    await _signs()
    if not await _line_checkpoint(): return
    await _track_details()
    if not await _line_checkpoint(): return
    var trackwork := preload("res://modules/stations/yakuba_kolasa/trackwork.gd").new()
    if not await _line_checkpoint(): return
    trackwork.name="DetailedTrackwork";add_child(trackwork)
    if not await _line_checkpoint(): return
    await _close_portal_joints()
    if not await _line_checkpoint(): return
    await _portal_equipment()
    if not await _line_checkpoint(): return
    await _floor_fittings()
    for z in [18.0,47.0,73.0]:
        if not await _line_checkpoint(): return
        await _television(float(z),false)
    for side in [-1.0,1.0]:
        if not await _line_checkpoint(): return
        for bay in [3,6,9]:
            if not await _line_checkpoint(): return
            await _bench(Vector3(CX+side*COL_X,FY,-1.1+(float(bay)+0.5)*PITCH))
    if not await _line_checkpoint(): return
    await _close_track_foundations()
    if not await _line_checkpoint(): return
    await flush()
    if line_work!=null: line_work.finish(self)
func _photo(file: String,slab: Vector2,roughness: float) -> StandardMaterial3D:
    var mat := StandardMaterial3D.new()
    mat.albedo_texture=load(ART+file)
    mat.transparency=BaseMaterial3D.TRANSPARENCY_DISABLED
    mat.cull_mode=BaseMaterial3D.CULL_DISABLED
    mat.roughness=roughness
    mat.uv1_triplanar=true;mat.uv1_world_triplanar=true;mat.uv1_triplanar_sharpness=8.0
    mat.uv1_scale=Vector3(1.0/slab.x,1.0/slab.y,1.0/slab.x)
    mat.texture_filter=BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
    return mat

func _floor() -> void:
    if not await _line_checkpoint(): return
    # Station Base markers and original 105 m envelope stay intact. Only the
    # visible slab wings end at the moved portals; centre backing remains below stairs.
    (get_node("IslandPlatform") as MeshInstance3D).hide()
    var portal_low: float=_portal_z(-1.0)
    var portal_high: float=_portal_z(1.0)
    var portal_length: float=portal_high-portal_low
    box(Vector3(10.0,.20,portal_length),Vector3(CX,FY-.10,(portal_low+portal_high)*.5),floor_stone)
    box(Vector3(8.704,.20,portal_low-ZA),Vector3(CX,FY-.10,(ZA+portal_low)*.5),floor_stone)
    box(Vector3(8.704,.20,ZB-portal_high),Vector3(CX,FY-.10,(ZB+portal_high)*.5),floor_stone)
    # Parallel reddish granite fields and narrow beige/brown strips, not a square grid.
    var red: Array[StandardMaterial3D]=[]
    for i in range(4):
        if not await _line_checkpoint(): return
        var m := floor_stone.duplicate() as StandardMaterial3D
        m.albedo_color=Color(0.91+float(i)*0.035,0.91+float(i)*0.035,0.89+float(i)*0.035)
        m.uv1_offset=Vector3(float(i)*0.37,0,float(i)*0.23);red.append(m)
    for row in range(88):
        if row%8==0 and not await _line_checkpoint(): return
        for col in range(14):
            box(Vector3(0.598,0.008,1.194),Vector3(CX-3.90+float(col)*0.60,FY+0.005,ZA+0.6+float(row)*1.20),red[(row*3+col)%4])
    for x in [-4.05,-3.32,-2.05,-1.46,0.0,1.46,2.05,3.32,4.05]:
        if not await _line_checkpoint(): return
        box(Vector3(0.15 if absf(float(x))<3.0 else 0.22,0.012,105),Vector3(CX+float(x),FY+0.014,MID),floor_dark)
    var edge := _photo("floor_tan.jpg",Vector2(0.6,1.2),0.6)
    edge.albedo_color=Color(1.08,1.07,1.03)
    for side in [-1.0,1.0]:
        if not await _line_checkpoint(): return
        box(Vector3(0.45,0.014,portal_length),Vector3(CX+side*4.77,FY+0.011,(portal_low+portal_high)*.5),edge)
        box(Vector3(0.19,0.013,portal_length),Vector3(CX+side*4.43,FY+0.017,(portal_low+portal_high)*.5),yellow)
        # Tactile studs stay at their exact original coordinates; yield per
        # 32 rows instead of per stud to avoid thousands of tiny awaits.
        for i in range(1312):
            if i%32==0 and not await _line_checkpoint(): return
            var z: float=ZA+0.04+float(i)*0.08
            if z-.011<portal_low or z+.011>portal_high: continue
            for dx in [-0.058,0.0,0.058]:
                cylinder(0.011,0.004,Vector3(CX+side*4.43+float(dx),FY+0.026,z),yellow)

func _walls() -> void:
    if not await _line_checkpoint(): return
    var joint := _material(Color("#b5b4aa"),0.0,0.85)
    for side in [-1.0,1.0]:
        if not await _line_checkpoint(): return
        var x: float=CX+side*8.90
        var base: float=FY+0.57
        box(Vector3(0.28,base,105),Vector3(x,base*0.5,MID),granite)
        box(Vector3(0.28,6.4-base,105),Vector3(x,(6.4+base)*0.5,MID),wall_stone)
        box(Vector3(0.30,0.016,105),Vector3(x-side*0.02,base,MID),trim)
        for row in range(7):
            if not await _line_checkpoint(): return
            var y: float=base+float(row)*0.65
            box(Vector3(0.006,0.0035,105),Vector3(x-side*0.144,y,MID),joint)
            for i in range(88):
                if i%16==0 and not await _line_checkpoint(): return
                var z: float=ZA+float(i)*1.20
                box(Vector3(0.006,0.65,0.0035),Vector3(x-side*0.145,y+0.325,z),joint)
        for y in [6.01,6.08]:
            if not await _line_checkpoint(): return
            rod(Vector3(x-side*0.20,float(y),ZA),Vector3(x-side*0.20,float(y),ZB),0.016,lettering)
        rod(Vector3(x-side*0.18,5.98,ZA),Vector3(x-side*0.18,5.98,ZB),0.013,black)
        for i in range(62):
            if not await _line_checkpoint(): return
            box(Vector3(0.055,0.045,0.035),Vector3(x-side*0.20,5.98,ZA+float(i)*1.70),metal)
        for z in [4.0,23.0,42.0,61.0,80.0]:
            if not await _line_checkpoint(): return
            await _name("ПЛОШЧА  ЯКУБА  КОЛАСА" if side>0 else "ПЛОЩАДЬ  ЯКУБА  КОЛАСА",Vector3(x-side*0.19,3.54,float(z)),-side*PI/2.0)
            picture("route_track1.svg" if side>0 else "route_track2.svg",Vector2(4.80,0.86),Vector3(x-side*0.20,2.87,float(z)),-side*PI/2.0,true)

func _name(value: String,p: Vector3,yaw: float) -> void:
    if not await _line_checkpoint(): return
    if _photo_letters.is_empty():_photo_letters=JSON.parse_string(FileAccess.get_file_as_string(PHOTO_LETTERS))
    var glyphs: Dictionary=_photo_letters.glyphs
    var spacing: float=float(_photo_letters.spacing_m)
    var total: float=float(maxi(value.length()-1,0))*spacing
    for letter in value:total+=float(glyphs[letter].advance_m)
    var frame:=Node3D.new();frame.name="FacetedBronzeStationLetters"
    frame.position=p;frame.rotation.y=yaw;add_child(frame)
    var cursor: float=-total*.5
    for letter in value:
        if not await _line_checkpoint(): return
        var advance: float=float(glyphs[letter].advance_m)
        if not _station_letter_meshes.has(letter):
            _station_letter_meshes[letter]=_photo_letter_mesh(glyphs[letter])
        if _station_letter_meshes[letter]!=null:
            var node:=MeshInstance3D.new();node.name="RecessedBronzeLetter"
            node.mesh=_station_letter_meshes[letter];node.position=Vector3(cursor+advance*.5,0,0)
            frame.add_child(node)
        cursor+=advance+spacing
    frame.set_meta("portable_letter_geometry",{"data":PHOTO_LETTERS,"profile":"Photo-derived low wide geometric bronze forms; raised rim and recessed stroke centre","height_m":.24,"stroke_valley_depth_m":.034,"reference":"11449.jpg"})

func _photo_letter_mesh(glyph: Dictionary) -> ArrayMesh:
    var points: Array=glyph.vertices
    if points.is_empty():return null
    var st:=SurfaceTool.new();st.begin(Mesh.PRIMITIVE_TRIANGLES)
    var indices: Array=glyph.indices
    for i in range(0,indices.size(),3):
        var aa: Array=points[int(indices[i])];var bb: Array=points[int(indices[i+1])];var cc: Array=points[int(indices[i+2])]
        var a:=Vector3(aa[0],aa[1],aa[2]);var b:=Vector3(bb[0],bb[1],bb[2]);var c:=Vector3(cc[0],cc[1],cc[2])
        var normal: Vector3=(b-a).cross(c-a).normalized()
        for v in [a,c,b]:
            st.set_normal(normal);st.set_uv(Vector2(v.x,v.y));st.add_vertex(v)
    var mesh: ArrayMesh=st.commit();mesh.surface_set_material(0,station_letters_mat)
    return mesh

func _columns_and_girders() -> void:
    if not await _line_checkpoint(): return
    var ceramic := _material(Color("#bca679"),0.12,0.43)
    var base_mat := _photo("base_marble.jpg",Vector2(1.0,0.24),0.44)
    for side in [-1.0,1.0]:
        if not await _line_checkpoint(): return
        var x: float=CX+side*COL_X
        box(Vector3(1.0,0.42,GIRDER_END-GIRDER_START),Vector3(x,6.14,(GIRDER_START+GIRDER_END)*0.5),white)
        # Remove only the first and last column of each row: four in total.
        for i in range(1,12):
            if not await _line_checkpoint(): return
            var z: float=-1.1+float(i)*PITCH
            var p := Vector3(x,FY,z)
            box(Vector3(1.01,0.20,1.01),p+Vector3(0,0.10,0),base_mat)
            box(Vector3(0.96,3.44,0.96),p+Vector3(0,1.92,0),ceramic)
            box(Vector3(0.97,1.15,0.97),p+Vector3(0,4.215,0),white)
            box(Vector3(0.99,0.028,0.99),p+Vector3(0,3.655,0),metal)
            # Pair i shares every relief face with the opposite column. The order
            # is deterministic and follows the photographic walk through the hall.
            var motif := "relief_%02d" % (i+1)
            for face in range(4):
                if not await _line_checkpoint(): return
                var yaw: float=float(face)*PI/2.0
                var basis := Basis(Vector3.UP,yaw)
                await _relief_panel("lower_ornament",Vector2(0.945,1.96),0.023,p+basis*Vector3(0,1.18,0.505),yaw)
                await _relief_panel(motif,Vector2(0.975,1.03),0.042,p+basis*Vector3(0,2.675,0.525),yaw)
                await _relief_panel("upper_ornament",Vector2(0.945,0.45),0.023,p+basis*Vector3(0,3.415,0.505),yaw)
                # Physical octagonal rim surrounds the figurative relief.
                var outline := [Vector2(-0.34,-0.51),Vector2(0.34,-0.51),Vector2(0.48,-0.35),Vector2(0.48,0.35),Vector2(0.34,0.51),Vector2(-0.34,0.51),Vector2(-0.48,0.35),Vector2(-0.48,-0.35)]
                for j in range(8):
                    if not await _line_checkpoint(): return
                    var a: Vector2=outline[j];var b: Vector2=outline[(j+1)%8]
                    rod(p+basis*Vector3(a.x,a.y+2.675,0.552),p+basis*Vector3(b.x,b.y+2.675,0.552),0.009,trim)
                for dx in [-0.475,0.0,0.475]:
                    if not await _line_checkpoint(): return
                    box(Vector3(0.012,1.94,0.014),p+basis*Vector3(float(dx),1.18,0.529),trim,basis)
    # Long diffusers run continuously along the four girder edges.
    for side in [-1.0,1.0]:
        if not await _line_checkpoint(): return
        for face in [-1.0,1.0]:
            if not await _line_checkpoint(): return
            for j in range(49):
                if not await _line_checkpoint(): return
                var z: float=-2.3+float(j)*1.76
                var a: float=maxf(GIRDER_START,z-0.845)
                var b: float=minf(GIRDER_END,z+0.845)
                if b>a:box(Vector3(0.055,0.065,b-a),Vector3(CX+side*COL_X+face*0.43,6.14,(a+b)*0.5),glow)

func _relief_panel(asset: String,size: Vector2,depth: float,p: Vector3,yaw: float) -> void:
    if not await _line_checkpoint(): return
    var key := asset
    if not _relief_meshes.has(key):
        var mat := StandardMaterial3D.new()
        mat.albedo_texture=load(ART+asset+".jpg")
        mat.normal_enabled=true;mat.normal_texture=load(ART+asset+"_normal.png");mat.normal_scale=0.65
        mat.roughness=0.37;mat.metallic=0.16
        mat.cull_mode=BaseMaterial3D.CULL_DISABLED
        mat.texture_filter=BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
        _relief_materials[key]=mat
        var values: Array=_depths[asset]
        var st := SurfaceTool.new()
        st.begin(Mesh.PRIMITIVE_TRIANGLES)
        # One vertex per grid point rather than six duplicates per cell.
        # Preserve the original coordinates, normals, UVs and triangle winding.
        for row in range(49):
            if row%8==0 and not await _line_checkpoint(): return
            for col in range(41):
                var u: float=float(col)/40.0
                var v: float=float(row)/48.0
                var index: int=row*41+col
                var h: float=float(values[index])
                var left: float=float(values[row*41+maxi(0,col-1)])
                var right: float=float(values[row*41+mini(40,col+1)])
                var up: float=float(values[maxi(0,row-1)*41+col])
                var down: float=float(values[mini(48,row+1)*41+col])
                st.set_normal(Vector3(-(right-left)*depth*20.0/size.x,-(up-down)*depth*24.0/size.y,1.0).normalized())
                st.set_uv(Vector2(u,v))
                st.add_vertex(Vector3((u-0.5)*size.x,(0.5-v)*size.y,(h-0.5)*depth))
        for row in range(48):
            if row%8==0 and not await _line_checkpoint(): return
            for col in range(40):
                var top_left: int=row*41+col
                var bottom_left: int=(row+1)*41+col
                st.add_index(top_left)
                st.add_index(top_left+1)
                st.add_index(bottom_left)
                st.add_index(top_left+1)
                st.add_index(bottom_left+1)
                st.add_index(bottom_left)
        st.generate_tangents()
        var mesh := st.commit();mesh.surface_set_material(0,mat);_relief_meshes[key]=mesh
    var label := "Relief"+asset
    if not batches.has(label):batches[label]={"kind":"custom","mesh":_relief_meshes[key],"mat":_relief_materials[key],"poses":[]}
    batches[label].poses.append(Transform3D(Basis(Vector3.UP,yaw),p))

func _ceilings() -> void:
    if not await _line_checkpoint(): return
    box(Vector3(5.22,0.14,SOUTH-NORTH-0.20),Vector3(CX,6.76,(NORTH+SOUTH)*0.5),white)
    for side in [-1.0,1.0]:
        if not await _line_checkpoint(): return
        # Keep the roof above the tracks while removing its overlap into the ascents.
        box(Vector3(5.36,0.13,105),Vector3(CX+side*6.23,6.48,MID),white)
        box(Vector3(0.95,0.13,SOUTH-NORTH-0.20),Vector3(CX+side*3.08,6.48,(NORTH+SOUTH)*0.5),white)
    # The central rib is a chevron in plan, with two broad diagonal arms.
    for i in range(36):
        if not await _line_checkpoint(): return
        var z: float=-2.6+float(i)*2.43
        if z-0.78<NORTH+0.10 or z+0.30>SOUTH-0.10:continue
        var apex := Vector3(CX,6.54,z-0.78)
        _beam(Vector3(CX-2.16,6.54,z+0.30),apex,0.15,0.26,white)
        _beam(apex,Vector3(CX+2.16,6.54,z+0.30),0.15,0.26,white)
    for side in [-1.0,1.0]:
        if not await _line_checkpoint(): return
        for i in range(44):
            if not await _line_checkpoint(): return
            var z: float=ZA+float(i)*2.43
            var inner: float=3.10 if z>NORTH+0.10 and z+1.21<SOUTH-0.10 else 3.65
            _beam(Vector3(CX+side*inner,6.27,z),Vector3(CX+side*8.85,6.27,z),0.15,0.29,white)
            _beam(Vector3(CX+side*inner,6.27,z),Vector3(CX+side*5.62,6.27,z+1.21),0.13,0.29,white)
            _beam(Vector3(CX+side*5.62,6.27,z+1.21),Vector3(CX+side*8.85,6.27,z),0.13,0.29,white)
    for child in get_children():
        if not await _line_checkpoint(): return
        if child is OmniLight3D:
            child.position.y=6.18;child.light_energy=1.40;child.light_color=Color(1.0,0.98,0.94)
    for z in [8.0,35.0,61.0,83.0]:
        if not await _line_checkpoint(): return
        var light := OmniLight3D.new();light.position=Vector3(CX,6.55,float(z));light.light_energy=0.50;light.omni_range=16.0;light.shadow_enabled=false;add_child(light)

    # Gentle upward spot lights reveal the existing chevron relief.
    for z in [20.485,42.355,64.225]:
        if not await _line_checkpoint(): return
        var light := SpotLight3D.new()
        light.name="CeilingReliefLight";light.position=Vector3(CX+0.55,6.12,float(z));light.rotation.x=PI/2.0
        light.light_color=Color(1.0,0.98,0.94);light.light_energy=0.28
        light.spot_range=8.0;light.spot_angle=80.0
        light.shadow_enabled=true;light.shadow_bias=0.06;light.shadow_normal_bias=1.0;add_child(light)

func _beam(a: Vector3,b: Vector3,width: float,height: float,mat: Material) -> void:
    var d := b-a
    var basis := Basis(Vector3.UP,atan2(d.x,d.z))
    box(Vector3(width,height,d.length()),(a+b)*0.5,mat,basis)

func _stairs(direction: float,start: float) -> void:
    if not await _line_checkpoint(): return
    var width := 7.1
    var rise := 0.13
    var run := 0.30
    var landing := 0.90
    var top: float=FY+36*rise
    for i in range(36):
        if not await _line_checkpoint(): return
        var h: float=float(i+1)*rise
        var z: float=start+direction*(float(i)*run+(landing if i>=20 else 0.0))
        box(Vector3(width,h,run+0.003),Vector3(CX,FY+h*0.5,z),stair_stone)
        if i in [0,19,20,35]:box(Vector3(width,0.016,0.06),Vector3(CX,FY+h+0.009,z-direction*0.12),yellow)
    box(Vector3(width,0.18,landing),Vector3(CX,FY+20*rise-0.09,start+direction*6.30),stair_stone)
    var finish: float=start+direction*(35*run+landing+run*0.5)
    box(Vector3(width,0.20,3.8),Vector3(CX,top-0.10,finish+direction*1.8),floor_stone)
    await _exit_hall(direction,start,width,top,UPPER_HALL_LENGTH)
    for side in [-1.0,1.0]:
        if not await _line_checkpoint(): return
        var x: float=CX+side*(width*0.5-0.045)
        var points := [Vector2(-0.30,0),Vector2(5.85,20*rise),Vector2(6.75,20*rise),Vector2(11.55,36*rise)]
        for i in range(points.size()-1):
            if not await _line_checkpoint(): return
            var a: Vector2=points[i];var b: Vector2=points[i+1]
            rod(Vector3(x,FY+0.88+a.y,start+direction*a.x),Vector3(x,FY+0.88+b.y,start+direction*b.x),0.027,metal)
        rod(Vector3(x,FY+0.88,start),Vector3(x,FY+0.67,start-direction*0.20),0.027,metal)
    board("exit_stairs.jpg",Vector3(CX,4.72,start-direction*0.45),Vector2(5.75,0.84))
    foot_grille(start-direction*0.7,7.35)

func _escalators(start: float) -> void:
    if not await _line_checkpoint(): return
    var width := 7.10
    var rise := 4.65
    var run := 9.20
    var lower := 1.20
    var tan := _photo("escalator_wood.jpg",Vector2(0.7,1.8),0.40)
    var rubber := _material(Color("#20241f"),0.05,0.60)
    var stepmat := _material(Color("#5d625b"),0.45,0.50)
    var half_step: float=ESCALATOR_STEP_WIDTH*0.5
    var half_case: float=ESCALATOR_PITCH*0.5
    var side_width: float=half_case-half_step
    await _exit_hall(1.0,start,width,FY+rise,UPPER_HALL_LENGTH)
    # Full lower slab and full-height upper landing close the machine pit and rear view.
    box(Vector3(width+0.04,0.16,14.9),Vector3(CX,FY-0.08,start+7.25),floor_stone)
    box(Vector3(width+0.04,rise+0.05,4.40),Vector3(CX,FY+(rise-0.05)*0.5,start+12.5),floor_stone)
    var body := PackedVector2Array([Vector2(-0.18,0.025),Vector2(lower,0.025),Vector2(lower+run,rise-0.16),Vector2(12.30,rise-0.16)])
    var casing := PackedVector2Array([Vector2(-0.16,0.76),Vector2(lower,0.76),Vector2(lower+run,rise+0.76),Vector2(12.25,rise+0.76)])
    # Three complete housings touch at their sides. There is no open trench between lanes.
    for lane in range(3):
        if not await _line_checkpoint(): return
        var x: float=CX+(float(lane)-1.0)*ESCALATOR_PITCH
        await _closed_ramp_strip(x-half_case-0.006,x+half_case+0.006,start,body,tan)
        for i in range(49):
            if not await _line_checkpoint(): return
            var t: float=float(i)/48.0
            var z: float=start+lower+t*run
            var h: float=maxf(0.045,rise*t)
            box(Vector3(ESCALATOR_STEP_WIDTH,h,0.205),Vector3(x,FY+h*0.5,z),stepmat)
            for groove in range(14):
                if not await _line_checkpoint(): return
                box(Vector3(0.006,0.007,0.185),Vector3(x-half_step+0.05+float(groove)*(ESCALATOR_STEP_WIDTH-0.10)/13.0,FY+h+0.004,z),black)
        box(Vector3(ESCALATOR_STEP_WIDTH,0.04,1.25),Vector3(x,FY+0.02,start+0.48),stepmat)
        for side in [-1.0,1.0]:
            if not await _line_checkpoint(): return
            var x0: float=x+side*half_step
            var x1: float=x+side*half_case
            await _closed_ramp_strip(minf(x0,x1)-0.006,maxf(x0,x1)+0.006,start,casing,tan)
            var bx: float=x+side*(half_step+side_width*0.5)
            var offsets := [Vector2(0.0,0.0),Vector2(lower,0.0),Vector2(lower+run,rise),Vector2(12.20,rise)]
            for i in range(offsets.size()-1):
                if not await _line_checkpoint(): return
                var p0: Vector2=offsets[i];var p1: Vector2=offsets[i+1]
                rod(Vector3(bx,FY+p0.y+0.82,start+p0.x),Vector3(bx,FY+p1.y+0.82,start+p1.x),0.045,rubber)
                rod(Vector3(x0,FY+p0.y+0.70,start+p0.x),Vector3(x0,FY+p1.y+0.70,start+p1.x),0.022,metal)
            cylinder(0.085,0.57,Vector3(bx,FY+0.285,start+0.06),metal)
            picture("escalator_warning.svg",Vector2(0.22,0.25),Vector3(bx,FY+0.31,start-0.05),PI)
            box(Vector3(0.15,0.68,0.26),Vector3(bx,FY+0.34,start-0.10),metal)
        box(Vector3(ESCALATOR_STEP_WIDTH,0.012,0.06),Vector3(x,FY+0.047,start+0.03),yellow)
        var indicator := _material(Color("#0f9d57") if lane==0 else Color("#bc274a"),0,0.4)
        indicator.emission_enabled=true;indicator.emission=indicator.albedo_color
        box(Vector3(0.08,0.10,0.02),Vector3(x-half_step-side_width*0.5,FY+0.58,start-0.245),indicator)
    # Marble cheeks meet the outer housings and overlap the existing hall walls.
    for side in [-1.0,1.0]:
        if not await _line_checkpoint(): return
        var x0: float=CX+side*ESCALATOR_PITCH*1.5
        var x1: float=CX+side*(width*0.5+0.025)
        await _closed_ramp_strip(minf(x0,x1)-0.006,maxf(x0,x1)+0.006,start,casing,wall_stone)
    board("exit_escalators.jpg",Vector3(CX,4.71,start-0.48),Vector2(5.75,0.84))
    foot_grille(start-0.46,7.25)

func _exit_hall(direction: float,start: float,width: float,top: float,length: float) -> void:
    if not await _line_checkpoint(): return
    var roof_y: float=top+2.90
    for side in [-1.0,1.0]:
        if not await _line_checkpoint(): return
        var x: float=CX+side*(width*0.5+0.14)
        box(Vector3(0.28,roof_y+0.10-FY,length),Vector3(x,(roof_y+0.10+FY)*0.5,start+direction*(length*0.5-0.30)),wall_stone)
        box(Vector3(0.29,0.09,length),Vector3(x,FY+0.045,start+direction*(length*0.5-0.30)),black)
        _end_wall_sticker("no_smoking.svg",Vector2(.22,.22),Vector3(x,FY+1.9,start-direction*.303),direction,"NoSmokingWallSticker")
        _end_wall_sticker("sos_info.svg",Vector2(.25,.39),Vector3(x,FY+.94,start-direction*.303),direction,"SOSWallSticker")
        if direction<0.0 and side>0.0:
            _end_wall_sticker("developer_sticker.jpg",Vector2(.22,.22),Vector3(x,FY+1.42,start-direction*.303),direction,"DeveloperWallSticker")
        _camera_box(Vector3(x-side*0.16,4.92,start-direction*0.5),0.0 if direction<0 else PI)
    box(Vector3(width+0.55,0.20,length),Vector3(CX,roof_y,start+direction*(length*0.5-0.30)),white)
    box(Vector3(width+0.55,roof_y+0.10-5.34,0.40),Vector3(CX,(roof_y+0.10+5.34)*0.5,start-direction*0.36),white)
    for i in range(14):
        if not await _line_checkpoint(): return
        var z: float=start+direction*float(i)*1.4
        box(Vector3(width+0.1,0.20,0.16),Vector3(CX,roof_y-0.20,z),white)
        if i%2==0:box(Vector3(5.60,0.035,0.07),Vector3(CX,roof_y-0.33,z),glow)
    box(Vector3(width+0.55,roof_y+0.10-FY,0.24),Vector3(CX,(roof_y+0.10+FY)*0.5,start+direction*(length-0.45)),wall_stone)
    await _upper_landing(direction,start,width,top,length)

func _signs() -> void:
    if not await _line_checkpoint(): return
    for bay in [1,5,9]:
        if not await _line_checkpoint(): return
        var z: float=-1.1+(float(bay)+0.5)*PITCH
        for side in [-1.0,1.0]:
            if not await _line_checkpoint(): return
            var p := Vector3(CX+side*COL_X,5.55,z)
            var size := Vector2(3.95,0.60)
            box(Vector3(0.075,0.68,4.03),p,metal)
            for face in [-1.0,1.0]:
                if not await _line_checkpoint(): return
                picture("platform_track1.jpg" if side>0.0 else "platform_track2.jpg",size,p+Vector3(face*0.043,0,0),face*PI/2.0)
            for dz in [-1.75,1.75]:
                if not await _line_checkpoint(): return
                rod(p+Vector3(0,0.34,float(dz)),Vector3(p.x,5.98,z+float(dz)),0.020,metal)

func _bench(p: Vector3) -> void:
    if not await _line_checkpoint(): return
    if _bench_frame_material==null:
        _bench_frame_material=_material(Color("#514339"),0.25,0.61)
    var brown := _bench_frame_material
    box(Vector3(0.60,0.38,2.45),p+Vector3(0,0.19,0),brown)
    for i in range(5):
        if not await _line_checkpoint(): return
        var z: float=p.z-0.98+float(i)*0.49
        await _rounded_bench_box(Vector3(0.63,0.10,0.46),Vector3(p.x,p.y+0.43,z),bench_oak,0.025)
        for dx in [-0.14,0.14]:
            if not await _line_checkpoint(): return
            box(Vector3(0.009,0.008,0.455),Vector3(p.x+float(dx),p.y+0.485,z),brown)
        if i<4:box(Vector3(0.68,0.065,0.037),Vector3(p.x,p.y+0.46,z+0.244),brown)

func _television(z: float,_event: bool) -> void:
    if not await _line_checkpoint(): return
    var p := Vector3(CX,5.15,z)
    box(Vector3(1.56,0.95,0.13),p,black)
    for dx in [-0.48,0.48]:
        if not await _line_checkpoint(): return
        rod(p+Vector3(float(dx),0.50,0),Vector3(CX+float(dx),6.65,z),0.015,metal)
        box(Vector3(0.14,0.02,0.16),Vector3(CX+float(dx),6.65,z),metal)
    if _television_screen_material==null:
        _television_screen_material=_material(Color("#111719"),0.35,0.15)
    for face in [-1.0,1.0]:
        if not await _line_checkpoint(): return
        box(Vector3(1.48,0.86,0.006),p+Vector3(0,0,face*0.07),_television_screen_material)

func _floor_fittings() -> void:
    if not await _line_checkpoint(): return
    for z in [11.0,37.0,65.0]:
        if not await _line_checkpoint(): return
        cylinder(0.20,0.014,Vector3(CX+0.3,FY+0.023,float(z)),metal)
        for i in range(6):
            if not await _line_checkpoint(): return
            box(Vector3(0.012,0.016,0.25),Vector3(CX+0.22+float(i)*0.032,FY+0.030,float(z)),black)
        box(Vector3(0.35,0.018,0.38),Vector3(CX-0.25,FY+0.025,float(z)+3.4),trim)
        for i in range(8):
            if not await _line_checkpoint(): return
            box(Vector3(0.20,0.022,0.018),Vector3(CX-0.25,FY+0.030,float(z)+3.26+float(i)*0.036),black)

func _track_details() -> void:
    if not await _line_checkpoint(): return
    for x in [0.992,-11.732]:
        if not await _line_checkpoint(): return
        for direction in [-1.0,1.0]:
            if not await _line_checkpoint(): return
            var end: float=_portal_z(direction)
            box(Vector3(3.94,0.20,8.12),Vector3(x,4.90,end+direction*3.9),wall_stone)
            for side in [-1.0,1.0]:
                if not await _line_checkpoint(): return
                box(Vector3(0.14,5.02,8.12),Vector3(x+side*1.94,2.31,end+direction*3.9),wall_stone)
                for h in [0.70,1.1,1.5,1.9,2.35,2.65]:
                    if not await _line_checkpoint(): return
                    rod(Vector3(x+side*1.84,float(h),end),Vector3(x+side*1.84,float(h),end+direction*7.8),0.015,black)
            # Exactly match the authored 2.01 m outer half-width. The opt-in
            # connector can now remove this end face; hiding it restores the stub.
            box(Vector3(4.02,5.45,0.14),Vector3(x,2.275,end+direction*8.0),black)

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
            var first_track: bool="Track1" in str(node.name)
            node.position.x=(0.992 if first_track else -11.732)+(0.15 if first_track else -0.15)
            node.position.y=PORTAL_CLOCK_HEIGHT
            var at_north: bool="Portal1" in str(node.name)
            var outward: float=-1.0 if at_north else 1.0
            node.position.z=_portal_z(outward)-outward*.12
            node.set_meta("mount","RecessedPortalHeader")
            node.set_meta("portal_z_m",_portal_z(outward))
            # Track 1 leads toward -Z, Track 2 toward +Z; rear clocks are hidden.
            node.visible=str(node.name)=="Track1Portal1Clock" or str(node.name)=="Track2Portal2Clock"
    for direction in [-1.0,1.0]:
        if not await _line_checkpoint(): return
        var end: float=_portal_z(direction)
        for side in [-1.0,1.0]:
            if not await _line_checkpoint(): return
            var tx: float=CX+side*6.362
            var yaw: float=0.0 if direction<0.0 else PI
            if side==-direction:
                var root := Node3D.new();root.name="Track%dHeadMirror" % (1 if side>0.0 else 2);root.position=Vector3(CX+side*4.58,FY+1.42,HEAD_STOP_NORTH+direction*1.10 if side>0.0 else HEAD_STOP_SOUTH+direction*1.10);root.rotation.y=yaw-side*direction*deg_to_rad(15.0);add_child(root)
                var mirror := MeshInstance3D.new();mirror.set_script(preload("res://modules/stations/yakuba_kolasa/driver_mirrors.gd"));mirror.name="ReflectingSurface";mirror.position.z=0.016
                var q := QuadMesh.new();q.size=Vector2(0.60,1.56);mirror.mesh=q;mirror.set_meta("mirror_size",q.size);root.add_child(mirror)
                var pts: Array[Vector3]=[]
                for corner in range(4):
                    if not await _line_checkpoint(): return
                    var c := Vector2(0.235*(1.0 if corner in [0,3] else -1.0),0.70*(1.0 if corner in [0,1] else -1.0))
                    for j in range(9):
                        if not await _line_checkpoint(): return
                        var a: float=float(corner)*PI/2.0+float(j)*PI/16.0;pts.append(Vector3(c.x+0.11*cos(a),c.y+0.11*sin(a),0))
                # A physically closed opaque case is independent of the one-sided reflection.
                var case_material:=_material(Color("#808586"),0.0,.84)
                case_material.transparency=BaseMaterial3D.TRANSPARENCY_DISABLED
                case_material.cull_mode=BaseMaterial3D.CULL_DISABLED
                var case_mesh:=BoxMesh.new();case_mesh.size=Vector3(.64,1.60,.05)
                case_mesh.material=case_material
                var back:=MeshInstance3D.new();back.name="OpaqueGreyMirrorBack"
                back.mesh=case_mesh;back.position=Vector3(0,0,-.020)
                root.add_child(back)
                back.set_meta("portable_mirror_case",{"size_m":Vector3(.64,1.60,.05),"front_z_m":.005,"rear_z_m":-.045,"opacity":1.0})
                for i in range(pts.size()):
                    if not await _line_checkpoint(): return
                    _local_rod(root,pts[i],pts[(i+1)%pts.size()],0.032,white)
                _local_rod(root,Vector3(0,-1.42,0),Vector3(0,-0.80,0),0.075,_material(Color("#285476"),0.3,0.42))
                for dx in [-0.42,0.42]:
                    if not await _line_checkpoint(): return
                    _local_rod(root,Vector3(float(dx),-1.42,0),Vector3(float(dx),-0.52,0.10),0.023,metal)
                _local_rod(root,Vector3(-0.42,-0.52,0.10),Vector3(0.42,-0.52,0.10),0.023,metal)
                await _head_stop_markers(side,HEAD_STOP_NORTH if side>0.0 else HEAD_STOP_SOUTH,direction)
                var p := Vector3(tx-side*1.42,PORTAL_CLOCK_HEIGHT,end-direction*.16)
                box(Vector3(0.72,0.46,0.08),p,black)
                picture("platform_cctv.jpg",Vector2(0.66,0.371),p+Vector3(0,0,-direction*0.048),yaw)
            _camera_box(Vector3(CX+side*3.95,4.56,end-direction*0.35),yaw)

func _local_rod(parent: Node3D,a: Vector3,b: Vector3,r: float,mat: Material) -> void:
    var height := a.distance_to(b)
    var key := str(mat.get_instance_id())+":"+str(r)+":"+str(height)
    if not _local_rod_mesh_cache.has(key):
        var cylinder_mesh := CylinderMesh.new()
        cylinder_mesh.top_radius=r;cylinder_mesh.bottom_radius=r
        cylinder_mesh.height=height;cylinder_mesh.radial_segments=10;cylinder_mesh.material=mat
        _local_rod_mesh_cache[key]=cylinder_mesh
    var n := MeshInstance3D.new();n.mesh=_local_rod_mesh_cache[key];n.position=(a+b)*0.5
    var d := (b-a).normalized();var axis := Vector3.UP.cross(d)
    if axis.length_squared()>0.00001:n.basis=Basis(axis.normalized(),Vector3.UP.angle_to(d))
    parent.add_child(n)

func _camera_box(p: Vector3,yaw: float) -> void:
    var b := Basis(Vector3.UP,yaw)
    box(Vector3(0.17,0.13,0.30),p,white,b)
    box(Vector3(0.19,0.02,0.34),p+Vector3(0,0.09,0),white,b)
    sphere(Vector3(0.075,0.075,0.015),p+b*Vector3(0,0,0.16),black)
    rod(p+Vector3(0,0.1,0),p+Vector3(0,0.3,0),0.014,metal)


func _closed_ramp_strip(x0: float,x1: float,start: float,points: PackedVector2Array,mat: Material) -> void:
    if not await _line_checkpoint(): return
    # Closed six-face segments, including the floor and both end caps; standard mesh surfaces.
    var bottom: float=FY-0.06
    for i in range(points.size()-1):
        if not await _line_checkpoint(): return
        var a: Vector2=points[i];var b: Vector2=points[i+1]
        var z0: float=start+a.x;var z1: float=start+b.x
        var y0: float=FY+a.y;var y1: float=FY+b.y
        quad(Vector3(x0,bottom,z0),Vector3(x1,bottom,z0),Vector3(x1,bottom,z1),Vector3(x0,bottom,z1),mat,Vector3.DOWN)
        quad(Vector3(x0,y0,z0),Vector3(x0,y1,z1),Vector3(x1,y1,z1),Vector3(x1,y0,z0),mat,Vector3.UP)
        quad(Vector3(x0,bottom,z0),Vector3(x0,bottom,z1),Vector3(x0,y1,z1),Vector3(x0,y0,z0),mat,Vector3.LEFT)
        quad(Vector3(x1,bottom,z0),Vector3(x1,y0,z0),Vector3(x1,y1,z1),Vector3(x1,bottom,z1),mat,Vector3.RIGHT)
        if i==0:
            quad(Vector3(x0,bottom,z0),Vector3(x0,y0,z0),Vector3(x1,y0,z0),Vector3(x1,bottom,z0),mat,Vector3.FORWARD)
        if i==points.size()-2:
            quad(Vector3(x0,bottom,z1),Vector3(x1,bottom,z1),Vector3(x1,y1,z1),Vector3(x0,y1,z1),mat,Vector3.BACK)

func _close_portal_joints() -> void:
    if not await _line_checkpoint(): return
    # Four closed end assemblies, fitted to Yakuba Kolasa's 6.48 m side roof.
    # Preserve Station Base connections, running clearances and all column reliefs.
    var roof_top := 6.56
    for direction in [-1.0,1.0]:
        if not await _line_checkpoint(): return
        var end: float=_portal_z(direction)
        for side in [-1.0,1.0]:
            if not await _line_checkpoint(): return
            var tx: float=CX+side*6.362
            if side==-direction:
                # Physical 180 mm recesses in the portal header: retain the
                # masonry back, top, bottom and narrow webs around both cases.
                box(Vector3(3.96,.06,.36),Vector3(tx,4.47,end),wall_stone)
                box(Vector3(3.96,roof_top-5.0,.36),Vector3(tx,(roof_top+5.0)*.5,end),wall_stone)
                box(Vector3(3.96,.50,.18),Vector3(tx,4.75,end+direction*.09),wall_stone)
                var monitor_x: float=-side*1.42
                var clock_x: float=side*.15
                var cuts: Array[float]=[-1.98,monitor_x-.38,monitor_x+.38,clock_x-1.17,clock_x+1.17,1.98]
                cuts.sort()
                for i in range(cuts.size()-1):
                    if not await _line_checkpoint(): return
                    var centre: float=(cuts[i]+cuts[i+1])*.5
                    if absf(centre-clock_x)<1.17 or absf(centre-monitor_x)<.38: continue
                    box(Vector3(cuts[i+1]-cuts[i],.50,.36),Vector3(tx+centre,4.75,end),wall_stone)
                for dx in [-.80,.80]:
                    box(Vector3(.06,.08,.05),Vector3(tx+clock_x+float(dx),4.75,end-direction*.0225),metal)
                box(Vector3(.06,.08,.125),Vector3(tx+monitor_x,4.75,end-direction*.060),metal)
            else:
                box(Vector3(3.96,roof_top-4.44,.36),Vector3(tx,(roof_top+4.44)*.5,end),wall_stone)
            box(Vector3(0.94,roof_top-FY,0.36),Vector3(CX+side*4.01,(roof_top+FY)*0.5,end),wall_stone)
            box(Vector3(0.66,roof_top+0.45,0.36),Vector3(CX+side*8.57,(roof_top-0.45)*0.5,end),wall_stone)
    # Native upstands close the raised centre roof/girder seams.
    for side in [-1.0,1.0]:
        if not await _line_checkpoint(): return
        box(Vector3(0.18,0.44,SOUTH-NORTH-0.20),Vector3(CX+side*2.60,6.52,(NORTH+SOUTH)*0.5),white)

func _rounded_bench_box(size: Vector3,p: Vector3,mat: Material,radius: float=0.03) -> void:
    if not await _line_checkpoint(): return
    var r: float=minf(radius,minf(size.x,size.y)*0.49)
    var pts := PackedVector2Array()
    for corner in range(4):
        if not await _line_checkpoint(): return
        var center := Vector2(p.x+(size.x*0.5-r)*(1.0 if corner in [0,3] else -1.0),p.y+(size.y*0.5-r)*(1.0 if corner in [0,1] else -1.0))
        for j in range(7):
            if not await _line_checkpoint(): return
            var a: float=float(corner)*PI/2.0+float(j)*PI/12.0;pts.append(center+Vector2(cos(a),sin(a))*r)
    await extrusion(pts,p.z-size.z*0.5,p.z+size.z*0.5,mat)


func _upper_landing(direction: float,start: float,width: float,top: float,length: float) -> void:
    if not await _line_checkpoint(): return
    # Native, station-local architecture. Distances and named nodes remain extractable in metres.
    var root := Node3D.new();root.name="NorthUpperLanding" if direction<0.0 else "SouthUpperLanding"
    root.position=Vector3(CX,top,start);root.rotation.y=PI if direction<0.0 else 0.0
    root.set_meta("metres_per_unit",1.0);add_child(root)
    var front := 11.35 if direction<0.0 else 10.35
    box(Vector3(width+0.02,top-FY+0.04,length-front-0.20),Vector3(CX,(top+FY)*0.5-0.02,start+direction*(front+length-0.20)*0.5),floor_stone)
    var arrival := Marker3D.new();arrival.name="Arrival";arrival.position=Vector3(0,0,12.20)
    arrival.set_meta("role","waypoint");root.add_child(arrival)
    var steel := _material(Color("#a8aeac"),0.80,0.33)
    var dark := _material(Color("#263438"),0.15,0.24)
    var green := _material(Color("#249d65"),0.0,0.5)
    green.emission_enabled=true;green.emission=Color("#249d65");green.emission_energy_multiplier=0.40
    for i in range(4):
        if not await _line_checkpoint(): return
        var gate := Node3D.new();gate.name="Turnstile%02d" % (i+1)
        gate.position=Vector3(-2.65+float(i)*1.10,0,UPPER_GATE_DISTANCE)
        gate.set_meta("role","equipment");gate.set_meta("static_architecture",true);root.add_child(gate)
        _landing_box(gate,"Pedestal",Vector3(0.23,0.93,1.05),Vector3(0,0.465,0),steel)
        _landing_box(gate,"Top",Vector3(0.27,0.065,1.10),Vector3(0,0.9625,0),metal)
        _landing_box(gate,"Reader",Vector3(0.17,0.025,0.24),Vector3(0,1.01,-0.31),dark)
        _landing_box(gate,"FrontPanel",Vector3(0.15,0.33,0.018),Vector3(0,0.67,-0.535),dark)
        _landing_box(gate,"Indicator",Vector3(0.055,0.055,0.014),Vector3(0,0.78,-0.55),green)
        _local_rod(gate,Vector3(0.10,0.64,0),Vector3(0.22,0.64,0),0.09,steel)
        for angle in [0.0,TAU/3.0,2.0*TAU/3.0]:
            if not await _line_checkpoint(): return
            _local_rod(gate,Vector3(0.18,0.64,0),Vector3(0.77,0.64+0.27*sin(float(angle)),0.27*cos(float(angle))),0.018,steel)
        for z in [-0.35,0.35]:
            if not await _line_checkpoint(): return
            _landing_box(gate,"BasePlate",Vector3(0.33,0.022,0.23),Vector3(0,0.011,float(z)),steel)
    var booth := Node3D.new();booth.name="ControllerBooth";booth.position=Vector3(2.55,0,UPPER_GATE_DISTANCE+0.90)
    booth.set_meta("role","equipment");booth.set_meta("static_architecture",true);root.add_child(booth)
    var glass := _material(Color(0.64,0.77,0.79,0.26),0.05,0.17)
    glass.transparency=BaseMaterial3D.TRANSPARENCY_ALPHA;glass.cull_mode=BaseMaterial3D.CULL_DISABLED
    _landing_box(booth,"Floor",Vector3(1.43,0.045,1.80),Vector3(0,0.0225,0),steel)
    _landing_box(booth,"FrontApron",Vector3(1.42,0.80,0.055),Vector3(0,0.40,-0.875),wall_stone)
    for x in [-0.69,0.69]:
        if not await _line_checkpoint(): return
        _landing_box(booth,"SideApron",Vector3(0.055,0.80,1.75),Vector3(float(x),0.40,0),wall_stone)
        _landing_box(booth,"SideWindow",Vector3(0.018,1.26,1.68),Vector3(float(x),1.47,0),glass)
        for z in [-0.875,0.875]:
            if not await _line_checkpoint(): return
            _landing_box(booth,"CornerPost",Vector3(0.045,2.16,0.045),Vector3(float(x),1.10,float(z)),steel)
        _landing_box(booth,"WindowRail",Vector3(0.04,0.045,1.79),Vector3(float(x),0.83,0),steel)
    _landing_box(booth,"FrontWindow",Vector3(1.34,1.26,0.018),Vector3(0,1.47,-0.875),glass)
    _landing_box(booth,"Door",Vector3(1.32,2.02,0.022),Vector3(0,1.07,0.875),glass)
    for x in [-0.64,0.64]:
        if not await _line_checkpoint(): return
        _landing_box(booth,"DoorFrame",Vector3(0.035,2.10,0.04),Vector3(float(x),1.09,0.89),steel)
    _local_rod(booth,Vector3(-0.42,0.95,0.915),Vector3(-0.42,1.16,0.915),0.012,steel)
    _landing_box(booth,"Roof",Vector3(1.49,0.10,1.87),Vector3(0,2.20,0),steel)
    _landing_box(booth,"Desk",Vector3(1.23,0.055,0.55),Vector3(0,0.82,-0.31),trim)
    _landing_box(booth,"Monitor",Vector3(0.37,0.27,0.045),Vector3(0,1.02,-0.36),dark)
    _landing_box(booth,"MonitorStand",Vector3(0.05,0.13,0.10),Vector3(0,0.91,-0.36),steel)
    var light := OmniLight3D.new();light.name="LandingLight"
    light.position=Vector3(0,2.42,UPPER_GATE_DISTANCE-1.30);light.light_color=Color(1.0,0.98,0.94)
    light.light_energy=0.60;light.omni_range=7.0;light.shadow_enabled=false;root.add_child(light)


func _landing_box(parent: Node3D,label: String,size: Vector3,p: Vector3,mat: Material) -> void:
    var mesh := BoxMesh.new();mesh.size=size;mesh.material=mat
    var node := MeshInstance3D.new();node.name=label;node.mesh=mesh;node.position=p;parent.add_child(node)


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

func _head_stop_markers(side: float,z: float,direction: float) -> void:
    var track: int=1 if side>0.0 else 2
    var x: float=0.992 if track==1 else -11.732
    var chalk:=_material(Color("#e9ebe5"),0.0,0.76)
    var ink:=_material(Color("#202321"),0.0,0.78)
    for span in [Vector2(-1.36,-.950),Vector2(-.670,.670),Vector2(.950,1.36)]:
        for i in range(10):
            if not await _line_checkpoint(): return
            var a: float=lerpf(span.x,span.y,float(i)/10.0)
            var b: float=lerpf(span.x,span.y,float(i+1)/10.0)
            box(Vector3(b-a,.025,.18),Vector3(x+(a+b)*.5,-.158,z),chalk if i%2==0 else ink)
    var wall_x: float=CX+side*WALL_STOP_OFFSET
    for i in range(16):
        if not await _line_checkpoint(): return
        box(Vector3(.035,.12,.26),Vector3(wall_x,.45+(float(i)+.5)*.12,z),chalk if i%2==0 else ink)
    var point:=Marker3D.new()
    point.name="Track%dNoseStop" % track
    point.position=Vector3(x,0,z)
    point.rotation.y=0.0 if direction>0.0 else PI
    point.set_meta("travel_direction_z",direction)
    point.set_meta("train_length_m",V106_FULL_LENGTH)
    point.set_meta("tail_z",z-direction*V106_FULL_LENGTH)
    point.set_meta("head_boarding_margin_m",z-BOARDING_MIN_Z if direction<0.0 else BOARDING_MAX_Z-z)
    point.set_meta("tail_boarding_margin_m",BOARDING_MAX_Z-z-V106_FULL_LENGTH if direction<0.0 else z-V106_FULL_LENGTH-BOARDING_MIN_Z)
    get_node("Connections").add_child(point)

func _close_track_foundations() -> void:
    if not await _line_checkpoint(): return
    var source:=preload("res://modules/stations/yakuba_kolasa/trackwork.gd").new()
    var ballast: Material=source.call("_grain",Color("#383b38"),false)
    source.free()
    var low: float=_portal_z(-1.0)
    var high: float=_portal_z(1.0)
    # Match the existing bed up to the inner plinth; retain the escape recess.
    for side in [-1.0,1.0]:
        if not await _line_checkpoint(): return
        box(Vector3(0.808000,.22,high-low),Vector3(CX+side*8.356000,-.44,(low+high)*.5),ballast)
        box(Vector3(0.28,.55,105.0),Vector3(CX+side*8.90,-.275,MID),granite)
        # Source wall top does not quite meet the existing ceiling underside.
        box(Vector3(0.28,0.015000,105.0),Vector3(CX+side*8.9,6.407500,MID),wall_stone)
    # Close the complete platform face down to the track foundation, including
    # the former open ends between the first steps and each moved portal.
    var height: float=FY-.20+.55
    var centre_y: float=(FY-.20-.55)*.5
    box(Vector3(10.0,height,high-low),Vector3(CX,centre_y,(low+high)*.5),granite)
    # Narrow tails continue under the stairs without entering either throat.
    box(Vector3(8.704,height,low-ZA),Vector3(CX,centre_y,(ZA+low)*.5),granite)
    box(Vector3(8.704,height,ZB-high),Vector3(CX,centre_y,(ZB+high)*.5),granite)

func _portal_z(direction: float) -> float:
    return NORTH-PORTAL_SETBACK if direction<0.0 else SOUTH+PORTAL_SETBACK


func _end_wall_sticker(file: String,size: Vector2,p: Vector3,direction: float,label: String) -> void:
    # The wall centre is start+direction*(length*.5-.30); its end face is start-direction*.30.
    var mat:=StandardMaterial3D.new();mat.albedo_texture=load(ART+file)
    mat.shading_mode=BaseMaterial3D.SHADING_MODE_UNSHADED
    mat.texture_filter=BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
    var mesh:=QuadMesh.new();mesh.size=size;mesh.material=mat
    var node:=MeshInstance3D.new();node.name=label;node.mesh=mesh
    node.position=p;node.rotation.y=0.0 if direction<0.0 else PI
    node.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF;add_child(node)
    node.set_meta("portable_wall_mount",{"wall_gap_m":.003,"asset":ART+file,"size_m":size,"surface":"exit side-wall end face"})
