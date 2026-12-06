extends "res://modules/stations/grushevka/station_builder.gd"

# TZ75.5: portable head-stop envelope; original Station Base frames remain intact.
const TZ_CONSIST_LENGTH := 80.72875107237697
const TZ_NOSE_LOCAL_Z := -10.055000305175781
const TZ_CLOCK_Y := 4.15
const TZ_HEADER_FRONT := 0.2
const TZ_MIRROR_LEAD := 1.10
const TZ_TAIL_HALF := 4.312
## Owner-photo reproduction: one central column row, open golden lattice crowns and a pear vestibule.
const ART := "res://modules/stations/grushevka/art/"
const NORTH := -8.0
const SOUTH := 92.112
const CEILING_Y := 5.45
const CROWN_RADIUS := 3.57
var light_stone: StandardMaterial3D
var dark_stone: StandardMaterial3D
var green_stone: ShaderMaterial
var rounded_meshes: Dictionary={}
var ring_mesh: TorusMesh
var marble_stone: StandardMaterial3D
var stairs_stone: StandardMaterial3D
var service_stone: StandardMaterial3D
var end_brown: StandardMaterial3D
var track_vault: StandardMaterial3D
var wall_plinth: ShaderMaterial
var service_door_beige: StandardMaterial3D
var column_yellow: StandardMaterial3D
var ceiling_green: StandardMaterial3D
var lattice_gold: StandardMaterial3D
var tactile: StandardMaterial3D
var name_mesh: ArrayMesh
var layout: Dictionary
var pear_material: ShaderMaterial
var bench_mesh: ArrayMesh
var health_material: ShaderMaterial
var health_playlist: Dictionary
var health_screen_index := 0

func _ready() -> void:
    super._ready();begin_station()
    layout=JSON.parse_string(FileAccess.get_file_as_string(ART+"station_layout.json"))
    for child in get_children():
        if child is OmniLight3D:child.queue_free()
    light_stone=_photo("floor_light.jpg",Vector2(0.60,0.60),.29)
    dark_stone=_photo("floor_dark.jpg",Vector2(0.60,0.60),0.36)
    green_stone=ShaderMaterial.new();green_stone.shader=preload("res://modules/stations/grushevka/black_granite.gdshader")
    green_stone.set_shader_parameter("stone",load(ART+"plinth_green.jpg"))
    marble_stone=_photo("marble.jpg",Vector2(0.95,0.60),0.37)
    stairs_stone=_photo("stair_granite.jpg",Vector2(1.10,0.30),0.62)
    # Concrete remains inside tunnel throats; photographed brown stone is limited to hall end frames.
    service_stone=_material(Color("#969996"),0.0,0.95)
    end_brown=_photo("marble.jpg",Vector2(1.05,.60),.40)
    end_brown.albedo_color=Color("#a08270")
    track_vault=_material(Color("#232323"),.08,.57)
    wall_plinth=ShaderMaterial.new()
    wall_plinth.shader=preload("res://modules/stations/grushevka/owner_plinth.gdshader")
    wall_plinth.set_shader_parameter("stone",load(ART+"plinth_owner_11689.jpg"))
    service_door_beige=_material(Color("#e9dfc8"),.04,.38)
    column_yellow=_material(Color("#e8bc4e"),.08,.22)
    column_yellow.metallic_specular=.58
    ceiling_green=_material(Color("#747770"),.58,.33)
    lattice_gold=_material(Color("#d6aa38"),.42,.37)
    tactile=_material(Color("#d6b13c"),0.0,0.69)
    white=_material(Color("#eee1bd"),.05,.43)
    granite=dark_stone
    _floor();_walls();_ceiling()
    for i in range(layout.column_z_m.size()):
        var z: float=float(layout.column_z_m[i])
        _column(z);_crown(z,CROWN_RADIUS if i==0 else float(layout.main_column_pitch_m)*0.5);_canopy_lights(z)
    for z in layout.bench_z_m:_bench(float(z))
    _setup_health_screens()
    for z in layout.television_z_m:_televisions(float(z))
    _lift_core();_elongated_core();_circulation_markers()
    _stair_exit();_service_end();_railway();_portal_masonry();_driver_equipment();_small_details()
    _tz_integrity();flush()

func _photo(file: String,slab: Vector2,roughness: float) -> StandardMaterial3D:
    var mat := StandardMaterial3D.new();mat.albedo_texture=load(ART+file);mat.roughness=roughness
    mat.uv1_triplanar=true;mat.uv1_world_triplanar=true;mat.uv1_triplanar_sharpness=8.0
    mat.uv1_scale=Vector3(1.0/slab.x,1.0/slab.y,1.0/slab.x)
    mat.texture_filter=BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
    return mat

func _solid(size: Vector3,p: Vector3,mat: Material) -> void:
    box(size,p,mat)
    var root := StaticBody3D.new();root.position=p;root.name="StationStructure"
    var shape := BoxShape3D.new();shape.size=size
    var collision := CollisionShape3D.new();collision.shape=shape;root.add_child(collision);add_child(root)

func _floor() -> void:
    _solid(Vector3(10,0.20,SOUTH-NORTH),Vector3(CX,FY-0.10,(NORTH+SOUTH)*.5),_material(Color("#88877c"),0,.8))
    for row in range(175):
        for col in range(16):
            _tz_paving(Vector3(.595,.010,.595),Vector3(CX-4.8+(float(col)+0.5)*0.6,FY+0.008,ZA+(float(row)+0.5)*0.6),light_stone)
    for i in range(layout.column_z_m.size()):
        var z: float=float(layout.column_z_m[i])
        _tz_paving(Vector3(2.18,0.012,2.18),Vector3(CX,FY+0.017,z),dark_stone)
        # Asymmetric black triangular inlays clustered between the pillars, as in 171110/171306.
        for side in [-1.0,1.0]:
            for j in range(2):
                var x: float=CX+side*(0.75+float(j%3)*0.65)
                var zz: float=z+1.55+float(j)*0.75
                var p := Vector3(x,FY+0.021,zz)
                var turn: float=float((i+j)%4)*PI/2.0
                var basis := Basis(Vector3.UP,turn)
                triangle(p+basis*Vector3(-0.48,0,-0.34),p+basis*Vector3(0.48,0,-0.34),p+basis*Vector3(0.15,0,0.35),dark_stone,Vector3.UP)
    _core_floor_band()
    for side in [-1.0,1.0]:
        _tz_paving(Vector3(0.35,0.022,105),Vector3(CX+side*4.825,FY+0.017,MID),light_stone)
        _tz_paving(Vector3(0.16,0.012,105),Vector3(CX+side*4.54,FY+0.032,MID),tactile)
        _tz_paving(Vector3(0.18,0.012,105),Vector3(CX+side*4.36,FY+0.033,MID),dark_stone)
        for i in range(875):
            if ZA+float(i)*.12-.01<NORTH or ZA+float(i)*.12+.01>SOUTH: continue
            for dx in [-0.048,0.0,0.048]:cylinder(0.009,0.003,Vector3(CX+side*4.54+float(dx),FY+0.040,ZA+float(i)*0.12),tactile)

func _walls() -> void:
    var length: float=SOUTH-NORTH
    var plinth_top: float=float(layout.wall_plinth.height_m)
    for side in [-1.0,1.0]:
        var x: float=CX+side*8.90
        # Keep the backing behind the complete milk face; it must not occlude y=1..2m.
        var wall_top: float=float(layout.lighting.milk_panel_top_y_m)
        _solid(Vector3(.20,wall_top,length),Vector3(x+side*.04,wall_top*.5,(NORTH+SOUTH)*.5),white)
        var stone_count: int=ceili(length)
        for row in range(2):
            for i in range(stone_count):
                var z: float=NORTH+(float(i)+.5)*length/float(stone_count)
                box(Vector3(.014,.496,length/float(stone_count)-.004),Vector3(x-side*.133,.25+float(row)*.50,z),wall_plinth)
        var panel_pitch: float=1.65
        for i in range(floori((NORTH-.8)/panel_pitch),ceili((SOUTH-.8)/panel_pitch)):
            var a: float=maxf(NORTH,.8+float(i)*panel_pitch)
            var b: float=minf(SOUTH,.8+float(i+1)*panel_pitch)
            if b<=a:continue
            box(Vector3(.24,wall_top-plinth_top,b-a-.006),Vector3(x,(plinth_top+wall_top)*.5,(a+b)*.5),white)
            box(Vector3(.018,wall_top-plinth_top,.014),Vector3(x-side*.13,(plinth_top+wall_top)*.5,a),metal)
        for i in range(6):
            var z: float=0.8+float(i)*16.5
            _nameplate(Vector3(x-side*0.16,2.56,z),-side*PI/2.0)
            if z+8.0<SOUTH-3.0:
                # Track 1 runs toward -Z (Malinovka); the opposite track toward +Z.
                # Reversed station ORDER keeps all text readable on the other wall.
                var route: String="wall_route_malinovka.svg" if side>0.0 else "wall_route_uruchye.svg"
                picture(route,Vector2(4.10,.7175),Vector3(x-side*0.16,2.65,z+8.0),-side*PI/2.0,true)
        # Three separate photo-based surfaces: wall panels, dark track hood,
        # then the narrow pale return rising from the platform-edge light.
        var segments: int=int(layout.lighting.profile_segments)
        var pale_end: float=float(layout.lighting.upper_pale_end_angle_rad)
        for j in range(segments):
            var t0: float=float(j)*PI*.5/float(segments)
            var t1: float=float(j+1)*PI*.5/float(segments)
            var dark0: Vector2=_track_hood(side,t0)
            var dark1: Vector2=_track_hood(side,t1)
            var pale0: Vector2=_wall_return(side,t0)
            var pale1: Vector2=_wall_return(side,t1)
            _roof_strip(dark0,dark1,track_vault,side)
            if t0<pale_end:
                _roof_strip(pale0,_wall_return(side,minf(t1,pale_end)),white,side)
        # Narrow native seams follow the upper rolled panels only.
        var seam_pitch: float=float(layout.lighting.upper_panel_pitch_m)
        for k in range(ceili(length/seam_pitch)+1):
            var zz: float=minf(SOUTH,NORTH+float(k)*seam_pitch)
            for j in range(16):
                var p0: Vector2=_wall_return(side,float(j)*pale_end/16.0)
                var p1: Vector2=_wall_return(side,float(j+1)*pale_end/16.0)
                rod(Vector3(p0.x,p0.y-.008,zz),Vector3(p1.x,p1.y-.008,zz),.004,metal)
        var lip_x: float=CX+side*float(layout.lighting.wall_lip_x_m)
        var lip_y: float=float(layout.lighting.wall_lip_y_m)
        # Housing joins the hood; white lenses are safely below it.
        box(Vector3(.24,.09,length),Vector3(lip_x,lip_y-.035,(NORTH+SOUTH)*.5),black)
        var count: int=ceili(length/float(layout.lighting.wall_panel_pitch_m))
        var pitch: float=length/float(count)
        var previous_lens: float=minf(float(layout.lighting.wall_panel_length_m),pitch-.028)
        var dark_gap: float=(pitch-previous_lens)*float(layout.lighting.wall_panel_gap_multiplier)
        for i in range(count):
            var zz: float=NORTH+(float(i)+.5)*pitch
            box(Vector3(float(layout.lighting.wall_panel_width_m),.024,pitch-dark_gap),Vector3(lip_x,lip_y-.092,zz),glow)
        # Spaced, shadow-free real lights wash the panels and boarding edge.
        var wash_count: int=ceili(length/11.4)
        for i in range(wash_count):
            var light := OmniLight3D.new()
            light.position=Vector3(lip_x-side*.08,lip_y-.19,NORTH+(float(i)+.5)*length/float(wash_count))
            light.light_color=Color(1.0,.97,.90);light.light_energy=1.20
            light.omni_range=7.0;light.omni_attenuation=1.10;light.shadow_enabled=false
            add_child(light)

func _track_hood(side: float,angle: float) -> Vector2:
    var edge: float=float(layout.lighting.wall_lip_x_m)
    var wall: float=8.78
    var y0: float=float(layout.lighting.milk_panel_top_y_m)
    var y1: float=float(layout.lighting.wall_lip_y_m)
    return Vector2(CX+side*(wall-(wall-edge)*(1.0-cos(angle))),y0+(y1-y0)*sin(angle))

func _wall_return(side: float,angle: float) -> Vector2:
    var edge: float=float(layout.lighting.wall_lip_x_m)
    var inner: float=float(layout.lighting.upper_return_inner_x_m)
    var y0: float=float(layout.lighting.wall_lip_y_m)
    return Vector2(CX+side*(inner+(edge-inner)*cos(angle)),y0+(CEILING_Y-y0)*sin(angle))

func _roof_strip(p0: Vector2,p1: Vector2,mat: Material,side: float) -> void:
    # Closed 45 mm shell, assembled into the existing material/space sectors.
    var normal := Vector3(-side*absf(p1.y-p0.y),-absf(p1.x-p0.x),0).normalized()
    var d := Vector3(0,.045,0)
    var spans: int=ceili((SOUTH-NORTH)/5.7)
    for i in range(spans):
        var za: float=lerpf(NORTH,SOUTH,float(i)/float(spans))
        var zb: float=lerpf(NORTH,SOUTH,float(i+1)/float(spans))
        var a := Vector3(p0.x,p0.y,za);var b := Vector3(p1.x,p1.y,za)
        var c := Vector3(p1.x,p1.y,zb);var e := Vector3(p0.x,p0.y,zb)
        quad(a,b,c,e,mat,normal)
        quad(a+d,e+d,c+d,b+d,mat,-normal)
        if i==0:quad(a,a+d,b+d,b,mat,Vector3.BACK*-1.0)
        if i==spans-1:quad(e,c,c+d,e+d,mat,Vector3.BACK)

func _nameplate(p: Vector3,yaw: float) -> void:
    if name_mesh==null:
        var data: Dictionary=JSON.parse_string(FileAccess.get_file_as_string(ART+"name_relief.json"))
        var nx: int=data.width;var ny: int=data.height;var values: Array=data["values"]
        var size := Vector2(3.20,0.75);var depth: float=data.depth_m
        var mat := StandardMaterial3D.new();mat.albedo_texture=load(ART+"nameplate.jpg");mat.roughness=0.43;mat.metallic=0.48;mat.cull_mode=BaseMaterial3D.CULL_DISABLED
        var st := SurfaceTool.new();st.begin(Mesh.PRIMITIVE_TRIANGLES)
        for y in range(ny-1):
            for x in range(nx-1):
                for offset in [Vector2i(0,0),Vector2i(1,0),Vector2i(1,1),Vector2i(0,0),Vector2i(1,1),Vector2i(0,1)]:
                    var ix: int=x+offset.x;var iy: int=y+offset.y
                    var u: float=float(ix)/float(nx-1);var v: float=float(iy)/float(ny-1)
                    var dx: float=(float(values[iy*nx+mini(ix+1,nx-1)])-float(values[iy*nx+maxi(ix-1,0)]))*depth*float(nx)/size.x
                    var dy: float=(float(values[mini(iy+1,ny-1)*nx+ix])-float(values[maxi(iy-1,0)*nx+ix]))*depth*float(ny)/size.y
                    st.set_normal(Vector3(-dx,dy,1).normalized());st.set_uv(Vector2(u,v))
                    st.add_vertex(Vector3((u-0.5)*size.x,(0.5-v)*size.y,float(values[iy*nx+ix])*depth))
        st.generate_tangents();name_mesh=st.commit();name_mesh.surface_set_material(0,mat)
    var node := MeshInstance3D.new();node.name="PhotoMatchedRaisedGrushaLetters";node.mesh=name_mesh;node.position=p;node.rotation.y=yaw;add_child(node)
    box(Vector3(3.24,0.79,0.045),p-Basis(Vector3.UP,yaw)*Vector3(0,0,0.024),black,Basis(Vector3.UP,yaw))

func _ceiling() -> void:
    for i in range(18):
        var a: float=lerpf(NORTH+.20,SOUTH-.20,float(i)/18.0)
        var b: float=lerpf(NORTH+.20,SOUTH-.20,float(i+1)/18.0)
        box(Vector3(18.06,.18,b-a),Vector3(CX,CEILING_Y+.19,(a+b)*.5),ceiling_green)
    _unified_grey_ceiling()
    _entrance_lattice()

func _unified_grey_point(x: float,outer: float) -> Vector2:
    # One continuous profile replaces the former stepped flat/rolled grey panels.
    var start_y: float=CEILING_Y+.085
    var edge: Vector2=_wall_return(1.0,float(layout.lighting.upper_pale_end_angle_rad))
    var blend_start: float=3.0
    var t: float=clampf((absf(x)-blend_start)/(outer-blend_start),0.0,1.0)
    var t2: float=t*t;var t3: float=t2*t
    var end_slope: float=-(CEILING_Y-float(layout.lighting.wall_lip_y_m))*cos(float(layout.lighting.upper_pale_end_angle_rad))/((float(layout.lighting.wall_lip_x_m)-float(layout.lighting.upper_return_inner_x_m))*sin(float(layout.lighting.upper_pale_end_angle_rad)))
    var y: float=(2.0*t3-3.0*t2+1.0)*start_y+(-2.0*t3+3.0*t2)*edge.y+(t3-t2)*end_slope*(outer-blend_start)
    return Vector2(x,y)

func _grey_quad(st: SurfaceTool,a: Vector3,b: Vector3,c: Vector3,d: Vector3,normal: Vector3) -> void:
    st.set_normal(normal)
    for p in [a,b,c,a,c,d]:st.add_vertex(p)

func _unified_grey_ceiling() -> void:
    var outer: float=absf(_wall_return(1.0,float(layout.lighting.upper_pale_end_angle_rad)).x-CX)
    var count: int=18
    var span: float=(SOUTH-NORTH)/float(count)
    var st := SurfaceTool.new();st.begin(Mesh.PRIMITIVE_TRIANGLES)
    var shell := Vector3(0,.035,0)
    for i in range(96):
        var p0: Vector2=_unified_grey_point(lerpf(-outer,outer,float(i)/96.0),outer)
        var p1: Vector2=_unified_grey_point(lerpf(-outer,outer,float(i+1)/96.0),outer)
        var a := Vector3(p0.x,p0.y,0);var b := Vector3(p1.x,p1.y,0)
        var c := Vector3(p1.x,p1.y,span);var d := Vector3(p0.x,p0.y,span)
        var normal := Vector3(p1.y-p0.y,-(p1.x-p0.x),0).normalized()
        _grey_quad(st,a,b,c,d,normal)
        _grey_quad(st,a+shell,d+shell,c+shell,b+shell,-normal)
        _grey_quad(st,a,a+shell,b+shell,b,Vector3.FORWARD)
        _grey_quad(st,d,c,c+shell,d+shell,Vector3.BACK)
        if i==0:_grey_quad(st,a,d,d+shell,a+shell,Vector3.LEFT)
        if i==95:_grey_quad(st,b,b+shell,c+shell,c,Vector3.RIGHT)
    var mat := ShaderMaterial.new()
    mat.shader=preload("res://modules/stations/grushevka/unified_grey_ceiling.gdshader")
    var mesh: ArrayMesh=st.commit();mesh.surface_set_material(0,mat)
    var multi := MultiMesh.new();multi.transform_format=MultiMesh.TRANSFORM_3D
    multi.mesh=mesh;multi.instance_count=count
    for i in range(count):
        multi.set_instance_transform(i,Transform3D(Basis.IDENTITY,Vector3(CX,0,NORTH+float(i)*span)))
    var node := MultiMeshInstance3D.new();node.name="UnifiedGreyCeiling";node.multimesh=multi;add_child(node)


func _shared_geometry(label: String,mesh: Mesh,p: Vector3,mat: Material) -> void:
    var key:=label+str(mesh.get_instance_id())+"_%d" % floori(p.z/5.7)
    if not batches.has(key):batches[key]={"kind":label,"mesh":mesh,"mat":mat,"poses":[]}
    batches[key].poses.append(Transform3D(Basis.IDENTITY,p))

func _round(radius: float,height: float,p: Vector3,mat: Material) -> void:
    var key: String=str(radius)+":"+str(height)+":"+str(mat.get_instance_id())
    if not rounded_meshes.has(key):
        var mesh:=CylinderMesh.new();mesh.top_radius=radius;mesh.bottom_radius=radius;mesh.height=height;mesh.radial_segments=64;mesh.material=mat
        rounded_meshes[key]=mesh
    _shared_geometry("RoundedColumn",rounded_meshes[key],p,mat)

func _column(z: float) -> void:
    # Remove the service-door obstruction, including its base, rings and collision.
    # The independent ceiling crown/light cadence remains unchanged.
    if layout.omitted_pillar_z_m.has(z):return
    _round(0.70,0.29,Vector3(CX,FY+0.145,z),green_stone)
    _round(0.62,CEILING_Y-FY-0.36,Vector3(CX,(FY+0.28+CEILING_Y-0.08)*0.5,z),column_yellow)
    for a in [0.0,PI/2.0,PI,PI*1.5]:
        var x: float=CX+0.623*cos(float(a));var zz: float=z+0.623*sin(float(a))
        rod(Vector3(x,FY+0.29,zz),Vector3(x,CEILING_Y-0.09,zz),0.004,black)
    annulus(Vector3(CX,0,z),0.620,0.625,FY+2.15,FY+2.156,black,96)
    _round(0.96,0.06,Vector3(CX,CEILING_Y-0.12,z),black)
    annulus(Vector3(CX,0,z),0.93,0.98,CEILING_Y-0.16,CEILING_Y-0.15,lattice_gold,96)
    for h in [0.13,0.32]:
        if ring_mesh==null:
            ring_mesh=TorusMesh.new();ring_mesh.inner_radius=.78;ring_mesh.outer_radius=.84;ring_mesh.rings=64;ring_mesh.ring_segments=12;ring_mesh.material=metal
        _shared_geometry("ColumnBaseRing",ring_mesh,Vector3(CX,FY+float(h),z),metal)
    for i in range(6):
        var a: float=float(i)*TAU/6.0
        rod(Vector3(CX+0.81*cos(a),FY+0.03,z+0.81*sin(a)),Vector3(CX+0.81*cos(a),FY+0.34,z+0.81*sin(a)),0.023,metal)
    var collision := StaticBody3D.new();collision.position=Vector3(CX,(FY+CEILING_Y)*0.5,z)
    var shape := CylinderShape3D.new();shape.radius=0.64;shape.height=CEILING_Y-FY
    var c := CollisionShape3D.new();c.shape=shape;collision.add_child(c);add_child(collision)

func _crown(z: float,half_span: float) -> void:
    var radius := CROWN_RADIUS
    # Clip every crown at its cell boundary. Adjacent lobes join without overlapping lattice.
    for j in range(96):
        var a: float=float(j)*TAU/96.0;var b: float=float(j+1)*TAU/96.0
        var pa := Vector3(CX+radius*cos(a),CEILING_Y-0.025,z+clampf(radius*sin(a),-half_span,half_span))
        var pb := Vector3(CX+radius*cos(b),CEILING_Y-0.025,z+clampf(radius*sin(b),-half_span,half_span))
        triangle(Vector3(CX,CEILING_Y-0.025,z),pa,pb,black,Vector3.DOWN)
        if absf(radius*sin((a+b)*0.5))<=half_span:
            rod(pa-Vector3(0,0.105,0),pb-Vector3(0,0.105,0),0.018,lattice_gold)
    for i in range(-14,15):
        var offset: float=float(i)*.24
        var reach: float=sqrt(maxf(0.0,radius*radius-offset*offset))
        var gap: float=sqrt(maxf(0.0,0.99*0.99-offset*offset)) if absf(offset)<0.99 and not layout.omitted_pillar_z_m.has(z) else 0.0
        for axis in range(2):
            if axis==1 and absf(offset)>half_span:continue
            var clipped: float=minf(reach,half_span) if axis==0 else reach
            for side in [-1.0,1.0]:
                var length: float=clipped-gap
                if length<=0.0:continue
                var middle: float=side*(clipped+gap)*0.5
                var size := Vector3(0.012,0.090,length) if axis==0 else Vector3(length,0.090,0.012)
                var p := Vector3(CX+offset,CEILING_Y-0.10,z+middle) if axis==0 else Vector3(CX+middle,CEILING_Y-0.10,z+offset)
                box(size,p,lattice_gold)

func _canopy_lights(z: float) -> void:
    var index: int=layout.column_z_m.find(z)
    var previous: float=NORTH if index<=0 else float(layout.column_z_m[index-1])
    if index<2:
        # Preserve entrance/lift bay cadence, with shorter housings inside the rolled return.
        _straight_light_bay(previous,z)
    else:
        # Exactly one pair at a real crown junction, never a subdivided pitch.
        _crown_joint_lights(previous,z)
    # Keep the original count and positions of real lights; fixture geometry is separate.
    for side in [-1.0,1.0]:
        var light := OmniLight3D.new();light.position=Vector3(CX+side*2.80,4.85,z);light.light_energy=1.55;light.omni_range=7.2;light.light_color=Color(1.0,.98,.91);add_child(light)

func _crown_joint_lights(from_z: float,to_z: float) -> void:
    var half_pitch: float=(to_z-from_z)*0.5
    if half_pitch<=0.0 or half_pitch>CROWN_RADIUS:return
    # Equal-radius crown outlines intersect at this exact longitudinal plane.
    # Fit the entire 18 cm-wide housing outside both yellow edges, not just its centre.
    var nearest_edge: float=maxf(0.0,half_pitch-0.09)
    var notch_x: float=sqrt(maxf(0.0,CROWN_RADIUS*CROWN_RADIUS-nearest_edge*nearest_edge))
    var nominal_length: float=float(layout.lighting.canopy_fixture_length_m)
    var edge_gap: float=float(layout.lighting.canopy_joint_edge_gap_m)
    var length: float=minf(nominal_length,float(layout.lighting.transverse_light_outer_x_m)-notch_x-edge_gap)
    if length<=.10:return
    var z: float=(from_z+to_z)*0.5
    for side in [-1.0,1.0]:
        var x: float=CX+side*(notch_x+edge_gap+length*0.5)
        var p := Vector3(x,CEILING_Y-0.20,z)
        _fixture_mounts(p,length)
        box(Vector3(length,0.075,0.18),p,metal)
        box(Vector3(length-0.07,0.026,0.12),p-Vector3(0,0.046,0),glow)

func _straight_light_bay(from_z: float,to_z: float) -> void:
    var count: int=maxi(1,int(ceilf((to_z-from_z)/float(layout.main_column_pitch_m))))
    var pitch: float=(to_z-from_z)/float(count)
    var outer: float=float(layout.lighting.transverse_light_outer_x_m)
    var inner: float=float(layout.lighting.canopy_fixture_x_m)-float(layout.lighting.canopy_fixture_length_m)*.5
    var length: float=minf(outer-inner,pitch*.60)
    for i in range(count):
        var z: float=from_z+(float(i)+0.5)*pitch
        for side in [-1.0,1.0]:
            var p := Vector3(CX+side*(inner+length*.5),CEILING_Y-0.20,z)
            # Owner markup: the long edge crosses the platform (+X), between crowns.
            # A matching bank runs on the opposite side at every longitudinal bay.
            _fixture_mounts(p,length)
            box(Vector3(length,0.075,0.18),p,metal)
            box(Vector3(length-0.07,0.026,0.12),p-Vector3(0,0.046,0),glow)

func _bench(z: float) -> void:
    var profile := PackedVector2Array([Vector2(-0.42,0.44),Vector2(-0.46,0.37),Vector2(-0.39,0.31),Vector2(-0.29,0.24),Vector2(-0.29,0.06),Vector2(0.29,0.06),Vector2(0.29,0.24),Vector2(0.39,0.31),Vector2(0.46,0.37),Vector2(0.42,0.44)])
    var shifted := PackedVector2Array()
    for p in profile:shifted.append(Vector2(CX+p.x,FY+p.y))
    extrusion(shifted,z-1.05,z+1.05,metal)
    if bench_mesh==null:bench_mesh=_bench_boards()
    _shared_geometry("CurvedBeechBench",bench_mesh,Vector3(CX,FY,z),bench_mesh.surface_get_material(0))
    for i in range(int(layout.bench.modules)+1):
        var zz: float=z-1.04+float(i)*float(layout.bench.module_pitch_m)
        for j in range(24):
            var a: float=-PI*.5+float(j)*PI/24.0;var b: float=-PI*.5+float(j+1)*PI/24.0
            var aa:=Vector3(CX+.45*sin(a),FY+.434+.07*cos(a),zz)
            var bb:=Vector3(CX+.45*sin(b),FY+.434+.07*cos(b),zz)
            quad(aa-Vector3(0,0,.009),bb-Vector3(0,0,.009),bb+Vector3(0,0,.009),aa+Vector3(0,0,.009),metal,Vector3.UP)

func _bench_boards() -> ArrayMesh:
    var seat := StandardMaterial3D.new()
    seat.albedo_texture=load(ART+str(layout.bench.texture))
    seat.roughness=.25;seat.metallic_specular=.58
    seat.vertex_color_use_as_albedo=true
    seat.texture_filter=BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
    var st := SurfaceTool.new();st.begin(Mesh.PRIMITIVE_TRIANGLES)
    var width: float=float(layout.bench.module_width_m)
    var half_length: float=float(layout.bench.module_length_m)*0.5
    var thickness: float=float(layout.bench.wood_thickness_m)
    for i in range(int(layout.bench.modules)):
        var zz: float=-0.78+float(i)*float(layout.bench.module_pitch_m)
        st.set_color(Color(1.0,1.0-float(i%2)*0.018,1.0-float(i%3)*0.012))
        for j in range(32):
            var a: float=-PI*0.5+float(j)*PI/32.0
            var b: float=-PI*0.5+float(j+1)*PI/32.0
            for edge in [-1.0,1.0]:
                # Broad UVs describe each board once; no world-space mirrored tiling.
                var verts: Array[Vector3]=[]
                var uvs: Array[Vector2]=[]
                var normals: Array[Vector3]=[]
                for sample in [Vector2(0,0),Vector2(1,0),Vector2(1,1),Vector2(0,0),Vector2(1,1),Vector2(0,1)]:
                    var angle: float=lerpf(a,b,sample.x)
                    var x: float=half_length*sin(angle)
                    var y: float=0.43+0.07*cos(angle)-(thickness if edge<0.0 else 0.0)
                    verts.append(Vector3(x,y,zz+(sample.y-0.5)*width))
                    uvs.append(Vector2((x+half_length)/(half_length*2.0),sample.y+float(i)*0.173))
                    normals.append(Vector3(0.07*sin(angle),half_length*cos(angle),0).normalized()*edge)
                # Input order is clockwise from above, reversed for the underside.
                var order: Array=[0,1,2,3,4,5] if edge>0.0 else [0,2,1,3,5,4]
                for n in order:
                    st.set_normal(normals[n]);st.set_uv(uvs[n]);st.add_vertex(verts[n])
            # Closed wooden end caps show board thickness at the two long side edges.
            for side in [-1.0,1.0]:
                var p0 := Vector3(half_length*sin(a),0.43+0.07*cos(a),zz+side*width*0.5)
                var p1 := Vector3(half_length*sin(b),0.43+0.07*cos(b),zz+side*width*0.5)
                var points: Array[Vector3]=[p0,p1,p1-Vector3(0,thickness,0),p0,p1-Vector3(0,thickness,0),p0-Vector3(0,thickness,0)]
                var order: Array=[0,1,2,3,4,5] if side>0.0 else [0,2,1,3,5,4]
                for n in order:
                    st.set_normal(Vector3(0,0,side));st.set_uv(Vector2(points[n].x/(half_length*2.0)+0.5,(points[n].y-0.43)/thickness));st.add_vertex(points[n])
        for end in [-1.0,1.0]:
            var p := Vector3(end*half_length,0.43-thickness*0.5,zz)
            # The tiny vertical end face is emitted into the same portable mesh.
            var face: Array[Vector2]=[Vector2(-1,-1),Vector2(1,-1),Vector2(1,1),Vector2(-1,-1),Vector2(1,1),Vector2(-1,1)]
            if end>0.0:face.reverse()
            for v in face:
                st.set_normal(Vector3(end,0,0));st.set_uv((v+Vector2.ONE)*0.5)
                st.add_vertex(p+Vector3(0,v.x*thickness*0.5,v.y*width*0.5))
    st.generate_tangents()
    var mesh := st.commit();mesh.surface_set_material(0,seat)
    return mesh

func _televisions(z: float) -> void:
    for side in [-1.0,1.0]:
        var p := Vector3(CX+side*1.45,4.40,z)
        box(Vector3(1.35,0.82,0.16),p,black)
        # Each original double-sided housing keeps Ozon on +Z; only -Z cycles ZOZH.
        picture(str(health_playlist.static_texture),Vector2(1.24,0.70),p+Vector3(0,0,0.086),0.0)
        _health_screen(Vector2(1.24,0.70),p+Vector3(0,0,-0.086),PI)
        rod(p+Vector3(0,0.43,0),p+Vector3(0,0.98,0),0.018,metal)

func _setup_health_screens() -> void:
    health_playlist=JSON.parse_string(FileAccess.get_file_as_string(ART+"health_playlist.json"))
    health_material=ShaderMaterial.new()
    health_material.shader=preload("res://modules/stations/grushevka/health_screen.gdshader")
    for i in range(3):
        health_material.set_shader_parameter(["poster_a","poster_b","poster_c"][i],load(ART+str(health_playlist.slides[i].file)))
    health_material.set_shader_parameter("slide_seconds",float(health_playlist.slide_seconds))
    health_material.set_shader_parameter("crossfade_seconds",float(health_playlist.crossfade_seconds))
    health_material.set_shader_parameter("poster_aspect",float(health_playlist.poster_aspect))

func _health_screen(size: Vector2,p: Vector3,yaw: float) -> void:
    var material := health_material.duplicate() as ShaderMaterial
    material.set_shader_parameter("screen_aspect",size.x/size.y)
    material.set_shader_parameter("phase_offset",float(health_screen_index)*2.4)
    health_screen_index+=1
    var mesh := QuadMesh.new();mesh.size=size;mesh.material=material
    var screen := MeshInstance3D.new();screen.name="HealthyLifestyleScreen"+str(health_screen_index)
    screen.mesh=mesh;screen.position=p;screen.rotation.y=yaw
    screen.transform=construction_transform*screen.transform
    screen.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
    screen.set_meta("playlist","res://modules/stations/grushevka/art/health_playlist.json")
    add_child(screen)


func _structure_marker(name: String,p: Vector3) -> void:
    var marker := Marker3D.new();marker.name=name;marker.position=p
    get_node("PassengerAnchors").add_child(marker)

func _circulation_markers() -> void:
    get_node("PassengerAnchors/ServiceApproach").position=Vector3(CX,FY,float(layout.service_end.front_z_m)-0.43)
    _structure_marker("LiftDoorApproach",Vector3(CX,FY,float(layout.lift.centre_z_m)+float(layout.lift.length_m)*.5+.85))
    for side in [-1.0,1.0]:
        _structure_marker("LiftBypass"+("Left" if side<0 else "Right"),Vector3(CX+side*2.80,FY,float(layout.lift.centre_z_m)))
        _structure_marker("LongCoreBypass"+("Left" if side<0 else "Right"),Vector3(CX+side*2.85,FY,float(layout.long_core.centre_z_m)))
        _structure_marker("ServiceDoorApproach"+("Left" if side<0 else "Right"),Vector3(CX+side*(float(layout.service_end.width_m)*0.5+0.65),FY,float(layout.service_end.side_door_z_m)))
        _structure_marker("ServiceEndAlcove"+("Left" if side<0 else "Right"),Vector3(CX+side*(float(layout.service_end.width_m)*.5+.65),FY,SOUTH-0.5))

func _lift_core() -> void:
    var info: Dictionary=layout.lift
    var z: float=float(info.centre_z_m);var w: float=float(info.width_m);var length: float=float(info.length_m)
    var h: float=CEILING_Y-FY
    var half: float=w*0.5;var dz: float=length*0.5;var door: float=1.24
    # Door is on the +Z end towards the long core; both long side faces are closed.
    for side in [-1.0,1.0]:
        _solid(Vector3(.16,h,length),Vector3(CX+side*(half-.08),FY+h*.5,z),column_yellow)
    _solid(Vector3(w,h,.16),Vector3(CX,FY+h*.5,z-dz+.08),column_yellow)
    var cheek: float=(w-door)*.5
    for side in [-1.0,1.0]:
        _solid(Vector3(cheek,h,.16),Vector3(CX+side*(door*.5+cheek*.5),FY+h*.5,z+dz-.08),column_yellow)
        box(Vector3(.024,.40,length),Vector3(CX+side*(half+.012),FY+.20,z),green_stone)
        box(Vector3(w,.40,.024),Vector3(CX,FY+.20,z+side*(dz+.012)),green_stone)
        for zz in [-dz,0.0,dz]:rod(Vector3(CX+side*(half+.017),FY+.41,z+zz),Vector3(CX+side*(half+.017),CEILING_Y-.1,z+zz),.004,black)
    _solid(Vector3(door,h-2.35,.16),Vector3(CX,FY+2.35+(h-2.35)*.5,z+dz-.08),column_yellow)
    box(Vector3(w-.32,.12,length-.32),Vector3(CX,CEILING_Y-.06,z),column_yellow)
    box(Vector3(1.36,2.30,.12),Vector3(CX,FY+1.15,z+dz-.02),metal)
    for side in [-1.0,1.0]:
        _solid(Vector3(.588,2.16,.035),Vector3(CX+side*.300,FY+1.08,z+dz+.052),black)
    box(Vector3(1.28,.045,.13),Vector3(CX,FY+.024,z+dz+.035),metal)
    box(Vector3(.105,.26,.035),Vector3(CX+.83,FY+1.11,z+dz+.08),metal)
    sphere(Vector3(.032,.032,.025),Vector3(CX+.83,FY+1.17,z+dz+.103),glow)
    picture("lift.svg",Vector2(.90,.25),Vector3(CX,FY+2.56,z+dz+.09),0)
    picture("accessible.svg",Vector2(.18,.20),Vector3(CX+.73,FY+2.28,z+dz+.09),0)

func _elongated_core() -> void:
    var info: Dictionary=layout.long_core
    var z: float=float(info.centre_z_m);var width: float=float(info.width_m);var length: float=float(info.length_m)
    var radius: float=width*0.5;var straight: float=length-width;var h: float=CEILING_Y-FY
    _solid(Vector3(width,h,straight),Vector3(CX,FY+h*0.5,z),column_yellow)
    for side in [-1.0,1.0]:
        var centre := Vector3(CX,FY,z+side*straight*0.5)
        _round(radius,h,centre+Vector3(0,h*0.5,0),column_yellow)
        _round(radius+0.012,0.40,centre+Vector3(0,0.20,0),green_stone)
        var body := StaticBody3D.new();body.position=centre+Vector3(0,h*0.5,0)
        var shape := CylinderShape3D.new();shape.radius=radius;shape.height=h
        var collision := CollisionShape3D.new();collision.shape=shape;body.add_child(collision);add_child(body)
        box(Vector3(0.025,0.40,straight),Vector3(CX+side*(radius+0.014),FY+0.20,z),green_stone)
        for row in range(2):rod(Vector3(CX+side*(radius+0.018),FY+0.40+float(row)*1.90,z-straight*0.5),Vector3(CX+side*(radius+0.018),FY+0.40+float(row)*1.90,z+straight*0.5),0.004,black)
        for j in range(5):
            var zz: float=z-straight*0.5+float(j)*straight/4.0
            rod(Vector3(CX+side*(radius+0.018),FY+0.40,zz),Vector3(CX+side*(radius+0.018),CEILING_Y-0.1,zz),0.004,black)

func _stair_exit() -> void:
    # Only the photographed public exit is built; the opposite platform end is the service core.
    for flight in range(2):
        for i in range(16):
            var y: float=FY+float(flight)*2.40+float(i+1)*0.15
            var distance: float=float(flight)*6.0+(float(i)+0.5)*0.30
            _solid(Vector3(7.2,0.18,0.30),Vector3(CX,y-0.09,NORTH-distance),stairs_stone)
            box(Vector3(7.18,0.012,0.055),Vector3(CX,y+0.008,NORTH-distance+0.12),tactile if i in [0,15] else light_stone)
        if flight==0:_solid(Vector3(7.2,0.20,1.20),Vector3(CX,FY+2.30,NORTH-5.40),light_stone)
        for side in [-1.0,1.0]:
            var x: float=CX+side*3.72
            var a := Vector3(x,FY+float(flight)*2.4,NORTH-float(flight)*6.0)
            var b := Vector3(x,FY+float(flight+1)*2.4,NORTH-float(flight)*6.0-4.8)
            for face in [-1.0,1.0]:quad(a+Vector3(float(face)*0.12,0,0),b+Vector3(float(face)*0.12,0,0),b+Vector3(float(face)*0.12,1.03,0),a+Vector3(float(face)*0.12,1.03,0),marble_stone,Vector3(face,0,0))
            quad(a+Vector3(-0.12,1.03,0),b+Vector3(-0.12,1.03,0),b+Vector3(0.12,1.03,0),a+Vector3(0.12,1.03,0),marble_stone,Vector3.UP)
            for h in [0.76,1.00]:
                rod(a+Vector3(-side*0.17,float(h),0),b+Vector3(-side*0.17,float(h),0),0.028,metal)
                if flight==0:rod(b+Vector3(-side*0.17,float(h),0),b+Vector3(-side*0.17,float(h),-1.2),0.028,metal)
            if flight==0:
                box(Vector3(0.24,1.03,1.2),b+Vector3(0,0.515,-0.60),marble_stone)
    for side in [-1.0,1.0]:_solid(Vector3(.28,7.92,7.0),Vector3(CX+side*3.86,FY+3.96,NORTH-3.5),marble_stone)
    for j in range(7):
        var a: float=float(j);var b: float=float(j+1)
        quad(Vector3(CX-3.99,5.45+a*0.52,NORTH-a),Vector3(CX+3.99,5.45+a*0.52,NORTH-a),Vector3(CX+3.99,5.45+b*0.52,NORTH-b),Vector3(CX-3.99,5.45+b*0.52,NORTH-b),white,Vector3.DOWN)
    var top: float=FY+4.8
    _solid(Vector3(7.2,0.20,2.6),Vector3(CX,top-0.10,NORTH-12.1),light_stone)
    # A shallow entry soffit meets the platform ceiling above the lower stair.
    box(Vector3(7.6,0.75,0.30),Vector3(CX,4.98,NORTH),white)
    for side in [-1.0,1.0]:
        _solid(Vector3(0.30,3.28,10.7),Vector3(CX+side*6.75,top+1.64,NORTH-12.2),marble_stone)
        # Upper gallery overlooks the stair, with actual railings and two supporting piers.
        _solid(Vector3(3.15,0.20,3.4),Vector3(CX+side*5.175,top-0.10,NORTH-11.7),light_stone)
        for d in [10.4,13.4,16.4]:
            rod(Vector3(CX+side*3.69,top+0.20,NORTH-float(d)),Vector3(CX+side*3.69,top+1.07,NORTH-float(d)),0.026,metal)
        for h in [0.61,1.05]:rod(Vector3(CX+side*3.69,top+float(h),NORTH-10.4),Vector3(CX+side*3.69,top+float(h),NORTH-17.5),0.028,metal)
        # The low stair-side wall is opened at the gallery: no extra column blocks the stair width.
        _solid(Vector3(0.42,3.12,0.46),Vector3(CX+side*3.91,top+1.56,NORTH-13.0),marble_stone)
    for side in [-1.0,1.0]:
        box(Vector3(.18,.30,12.0),Vector3(CX+side*6.82,9.0,NORTH-13.0),ceiling_green)
    _upper_pear_hall(top)
    board("exit.svg",Vector3(CX,4.23,NORTH+0.12),Vector2(5.8,0.72))
    foot_grille(NORTH+0.30,7.1)

func _upper_pear_hall(floor_y: float) -> void:
    var z: float=NORTH-17.8
    _solid(Vector3(13.5,0.20,5.2),Vector3(CX,floor_y-0.10,NORTH-16.0),light_stone)
    box(Vector3(13.8,0.16,12.0),Vector3(CX,9.14,NORTH-13.0),ceiling_green)
    for i in range(138):box(Vector3(13.7,0.009,0.012),Vector3(CX,9.048,NORTH-7.1-float(i)*0.086),black)
    for x in [-4.7,-2.4,0.0,2.4,4.7]:
        box(Vector3(0.11,0.025,10.8),Vector3(CX+float(x),9.02,NORTH-13.0),glow)
    # Substrate and sculpted branch ribbons contain no baked visitors from the source photographs.
    _solid(Vector3(11.8,3.12,0.28),Vector3(CX,floor_y+1.56,z),white)
    _pear_relief(Vector3(CX,floor_y,z+0.17))
    for side in [-1.0,1.0]:
        _solid(Vector3(5.75,0.20,4.1),Vector3(CX+side*9.625,floor_y-0.10,z+1.8),light_stone)
        box(Vector3(5.6,0.16,4.1),Vector3(CX+side*9.7,9.14,z+1.8),ceiling_green)
        for zz in [-0.28,3.9]:box(Vector3(7.5,3.1,0.20),Vector3(CX+side*8.75,floor_y+1.55,z+float(zz)),marble_stone)
        box(Vector3(0.10,3.1,4.1),Vector3(CX+side*12.55,floor_y+1.55,z+1.8),black)
        var anchor := Marker3D.new();anchor.name="Vestibule"+("Left" if side<0 else "Right")+"Continuation";anchor.position=Vector3(CX+side*10.6,floor_y,z+1.8);get_node("PassengerAnchors").add_child(anchor)
        for gate in range(3):
            var x: float=CX+side*7.65;var gz: float=z+0.60+float(gate)*1.10
            box(Vector3(0.85,0.90,0.25),Vector3(x,floor_y+0.45,gz),metal)
            rod(Vector3(x,floor_y+0.78,gz),Vector3(x-0.05,floor_y+0.78,gz+0.44),0.024,metal)
    for side in [-1.0,1.0]:
        var relief_wash := SpotLight3D.new();relief_wash.name="PearReliefShadowWash"
        relief_wash.position=Vector3(CX+side*3.4,floor_y+2.9,z+3.4);add_child(relief_wash)
        relief_wash.look_at(Vector3(CX+side*2.2,floor_y+1.5,z+0.2),Vector3.UP)
        relief_wash.light_color=Color(1.0,0.92,0.88);relief_wash.light_energy=0.72
        relief_wash.spot_range=7.0;relief_wash.spot_angle=64.0;relief_wash.shadow_enabled=true
        relief_wash.shadow_bias=0.035;relief_wash.shadow_normal_bias=0.20
    for side in [-1.0,1.0]:
        _solid(Vector3(.85,3.12,.28),Vector3(CX+side*6.325,floor_y+1.56,z-.14),marble_stone)
    _controller_booth(Vector3(CX-9.9,floor_y,z+2.0))
    var light := OmniLight3D.new();light.position=Vector3(CX,8.5,z+2.5);light.light_energy=1.35;light.omni_range=8;light.light_color=Color(1.0,0.93,0.87);add_child(light)
    for side in [-1.0,1.0]:
        var wash := OmniLight3D.new();wash.position=Vector3(CX+side*3.2,8.7,z+0.5);wash.light_color=Color(1.0,0.75,0.73);wash.light_energy=0.28;wash.omni_range=3.8;add_child(wash)

func _pear_relief(origin: Vector3) -> void:
    var branch := ShaderMaterial.new();branch.shader=preload("res://modules/stations/grushevka/art/pear_surface.gdshader")
    branch.set_shader_parameter("tint",Color("#b8ac95"))
    branch.set_shader_parameter("metalness",0.08)
    var data: Dictionary=JSON.parse_string(FileAccess.get_file_as_string(ART+"pear_relief_paths.json"))
    for side in [-1.0,1.0]:
        for path in data.branches:
            var line := PackedVector2Array()
            for segment in path.curves:
                var a := Vector2(segment[0][0],segment[0][1]);var b := Vector2(segment[1][0],segment[1][1]);var c := Vector2(segment[2][0],segment[2][1]);var d := Vector2(segment[3][0],segment[3][1])
                for i in range(25):
                    var t: float=float(i)/24.0
                    var p: Vector2=a.bezier_interpolate(b,c,d,t)
                    var vertex := Vector2(side*p.x,p.y)
                    if line.is_empty() or line[line.size()-1].distance_squared_to(vertex)>0.000001:line.append(vertex)
            for shape in Geometry2D.offset_polyline(line,float(path.width)*0.72,Geometry2D.JOIN_ROUND,Geometry2D.END_ROUND):
                var indices := Geometry2D.triangulate_polygon(shape)
                for i in range(0,indices.size(),3):
                    var a: Vector2=shape[indices[i]];var b: Vector2=shape[indices[i+1]];var c: Vector2=shape[indices[i+2]]
                    triangle(origin+Vector3(a.x,a.y,0.07),origin+Vector3(b.x,b.y,0.07),origin+Vector3(c.x,c.y,0.07),branch,Vector3.BACK)
                for i in range(shape.size()):
                    var a: Vector2=shape[i];var b: Vector2=shape[(i+1)%shape.size()]
                    quad(origin+Vector3(a.x,a.y,0),origin+Vector3(b.x,b.y,0),origin+Vector3(b.x,b.y,0.07),origin+Vector3(a.x,a.y,0.07),branch)
        for point in data.fruits:_pear(origin+Vector3(side*float(point[0]),float(point[1]),0.14),0.075,0.25)
    _pear(origin+Vector3(0,0,0.04),0.73,2.02)

func _pear_radius(t: float) -> float:
    # Photo-matched lower lobe and tapering neck; cubic Hermite interpolation avoids polygonal rings.
    var profile: Array=layout.pear.profile
    for i in range(profile.size()-1):
        var a := Vector2(float(profile[i][0]),float(profile[i][1]))
        var b := Vector2(float(profile[i+1][0]),float(profile[i+1][1]))
        if t>b.x:continue
        var before: Array=profile[maxi(0,i-1)];var after: Array=profile[mini(profile.size()-1,i+2)]
        var m0: float=(b.y-float(before[1]))/maxf(0.001,b.x-float(before[0]))
        var m1: float=(float(after[1])-a.y)/maxf(0.001,float(after[0])-a.x)
        var u: float=clampf((t-a.x)/(b.x-a.x),0.0,1.0)
        return maxf(0.0,(2*u*u*u-3*u*u+1)*a.y+(u*u*u-2*u*u+u)*m0*(b.x-a.x)+(-2*u*u*u+3*u*u)*b.y+(u*u*u-u*u)*m1*(b.x-a.x))
    return float(profile[-1][1])

func _pear_vertex(t: float,angle: float,p: Vector3,width: float,height: float,depth: float) -> Vector3:
    var r: float=_pear_radius(t)
    var lean: float=-0.035*sin(t*PI)
    return p+Vector3((cos(angle)*r+lean)*width,t*height,sin(angle)*r*depth)

func _pear(p: Vector3,width: float,height: float) -> void:
    if pear_material==null:
        pear_material=ShaderMaterial.new();pear_material.shader=preload("res://modules/stations/grushevka/art/pear_surface.gdshader")
    var large: bool=height>1.0
    var depth: float=width*(0.31 if large else 0.45)
    var rows: int=64 if large else 20;var sides: int=72 if large else 24
    var st := SurfaceTool.new();st.begin(Mesh.PRIMITIVE_TRIANGLES)
    for row in range(rows):
        for col in range(sides):
            for uv in [Vector2(0,0),Vector2(1,0),Vector2(1,1),Vector2(0,0),Vector2(1,1),Vector2(0,1)]:
                var t: float=(float(row)+uv.y)/float(rows)
                var angle: float=(float(col)+uv.x)*PI/float(sides)
                var slope: float=(_pear_radius(minf(1.0,t+0.001))-_pear_radius(maxf(0.0,t-0.001)))/0.002
                var normal := Vector3(cos(angle)/width,-slope/height,sin(angle)/depth).normalized()
                st.set_normal(normal);st.set_uv(Vector2(angle/PI,t));st.add_vertex(_pear_vertex(t,angle,p,width,height,depth))
    var mesh := st.commit();mesh.surface_set_material(0,pear_material)
    var node := MeshInstance3D.new();node.name="SculptedPearBasRelief";node.mesh=mesh;add_child(node)
    var bronze := _material(Color("#514d42"),0.48,0.48)
    var stem := p+Vector3(0,height,0.015)
    rod(stem,stem+Vector3(-width*0.04,height*0.075,0.018),width*0.026,bronze)
    _pear_leaf(stem+Vector3(0,height*0.075,0.028),Vector2(width*0.30,height*0.075),bronze)
    if large:
        for side in [-1.0,1.0]:
            _pear_leaf(p+Vector3(side*width*0.19,height*0.17,depth*0.98),Vector2(width*0.075,height*0.043),bronze,side*0.35)

func _pear_leaf(p: Vector3,size: Vector2,mat: Material,tilt: float=0.0) -> void:
    var basis := Basis(Vector3.BACK,tilt)
    var centre := p+Vector3(0,0,0.012)
    for i in range(20):
        var a: float=float(i)*TAU/20.0;var b: float=float(i+1)*TAU/20.0
        var pa := Vector3(cos(a)*size.x*0.5,sin(a)*size.y*0.5,0)
        var pb := Vector3(cos(b)*size.x*0.5,sin(b)*size.y*0.5,0)
        pa.x*=0.6+0.4*absf(cos(a));pb.x*=0.6+0.4*absf(cos(b))
        triangle(centre,p+basis*pa,p+basis*pb,mat,Vector3.BACK)
    rod(p-basis*Vector3(size.x*0.45,0,0),p+basis*Vector3(size.x*0.45,0,0),0.004,mat)

func _service_end() -> void:
    var info: Dictionary=layout.service_end
    var radius: float=float(info.width_m)*0.5
    var z: float=float(info.centre_z_m)
    var back: float=float(info.closed_end_z_m)
    var height: float=CEILING_Y+0.03-FY
    var yellow_h: float=float(info.lower_panel_height_m)
    # Hollow enclosure: only the +X flank's existing door is a walk-through secret.
    # Opaque door meshes remain visible; no trigger or teleport is necessary.
    var door_z: float=float(info.side_door_z_m)
    for side in [-1.0,1.0]:
        var x: float=CX+side*(radius-.09)
        if side>0.0:
            for span in [Vector2(z,door_z-.60),Vector2(door_z+.60,back)]:
                _solid(Vector3(.18,height,span.y-span.x),Vector3(x,FY+height*.5,(span.x+span.y)*.5),end_brown)
            _solid(Vector3(.18,height-2.26,1.20),Vector3(x,FY+(height+2.26)*.5,door_z),end_brown)
        else:
            _solid(Vector3(.18,height,back-z),Vector3(x,FY+height*.5,(z+back)*.5),end_brown)
    _solid(Vector3(radius*2.0,.12,back-z),Vector3(CX,FY+height-.06,(z+back)*.5),end_brown)
    _solid(Vector3(radius*2.0,height,.18),Vector3(CX,FY+height*.5,back-.09),end_brown)
    var yellow_end: float=back-float(info.brown_end_return_m)
    for side in [-1.0,1.0]:
        # Lower yellow cladding continues around both sides, with a recessed door.
        # Brown stone remains above the panels and on the terminal return only.
        var x: float=CX+side*(radius+.07)
        for span in [Vector2(z,door_z-.60),Vector2(door_z+.60,yellow_end)]:
            _solid(Vector3(.14,yellow_h,span.y-span.x),Vector3(x,FY+yellow_h*.5,(span.x+span.y)*.5),column_yellow)
        _solid(Vector3(.14,yellow_h-2.26,1.20),Vector3(x,FY+(yellow_h+2.26)*.5,door_z),column_yellow)
        for dz in [-.60,.60]:
            box(Vector3(.15,2.26,.035),Vector3(x,FY+1.13,door_z+float(dz)),column_yellow)
        for j in range(8):
            var zz: float=lerpf(z,back,float(j)/7.0)
            if zz<yellow_end and absf(zz-door_z)>.64:
                rod(Vector3(CX+side*(radius+.146),FY+.04,zz),Vector3(CX+side*(radius+.146),FY+yellow_h,zz),.004,metal)
        _service_door(Vector3(CX+side*(radius+0.025),FY,float(info.side_door_z_m)),side*PI*0.5)
    # A thin semicircular wall replaces the filled cylinder; the whole room is usable.
    var body := StaticBody3D.new();body.name="RoundedServiceNoseShell";add_child(body)
    var room_stone := _material(Color("#8b8b80"),0,.76)
    for j in range(64):
        var a: float=PI+float(j)*PI/64.0;var b: float=PI+float(j+1)*PI/64.0
        var p0 := Vector3(CX+radius*cos(a),FY,z+radius*sin(a))
        var p1 := Vector3(CX+radius*cos(b),FY,z+radius*sin(b))
        var normal := Vector3(cos((a+b)*0.5),0,sin((a+b)*0.5))
        quad(p0,p1,p1+Vector3(0,yellow_h,0),p0+Vector3(0,yellow_h,0),column_yellow,normal)
        quad(p0+Vector3(0,yellow_h,0),p1+Vector3(0,yellow_h,0),p1+Vector3(0,height,0),p0+Vector3(0,height,0),black,normal)
        var inner0 := Vector3(CX+(radius-.18)*cos(a),FY,z+(radius-.18)*sin(a))
        var inner1 := Vector3(CX+(radius-.18)*cos(b),FY,z+(radius-.18)*sin(b))
        quad(inner1,inner0,inner0+Vector3(0,height,0),inner1+Vector3(0,height,0),room_stone,-normal)
        var wall_shape := BoxShape3D.new();wall_shape.size=Vector3(2.0*(radius-.08)*sin((b-a)*.5)+.012,height,.18)
        var wall_collision := CollisionShape3D.new();wall_collision.shape=wall_shape
        wall_collision.position=Vector3(CX+(radius-.09)*cos((a+b)*.5),FY+height*.5,z+(radius-.09)*sin((a+b)*.5))
        wall_collision.rotation.y=PI*.5-(a+b)*.5;body.add_child(wall_collision)
        if j%6==0:rod(p0+normal*0.006+Vector3(0,0.03,0),p0+normal*0.006+Vector3(0,yellow_h,0),0.005,ceiling_green)
    var rows: int=int(ceilf((height-yellow_h)/0.062))
    for h in range(rows):
        var y: float=FY+yellow_h+0.025+float(h)*0.062
        for j in range(48):
            var a: float=PI+float(j)*PI/48.0;var b: float=PI+float(j+1)*PI/48.0
            rod(Vector3(CX+(radius+0.018)*cos(a),y,z+(radius+0.018)*sin(a)),Vector3(CX+(radius+0.018)*cos(b),y,z+(radius+0.018)*sin(b)),0.011,ceiling_green)
    for j in range(64):
        var a: float=PI+float(j)*PI/64.0;var b: float=PI+float(j+1)*PI/64.0
        triangle(Vector3(CX,FY+height,z),Vector3(CX+radius*cos(a),FY+height,z+radius*sin(a)),Vector3(CX+radius*cos(b),FY+height,z+radius*sin(b)),end_brown,Vector3.UP)
    _service_secret_room(radius,z,back,height)
    for side in [-1.0,1.0]:
        var gate := Vector3(CX+side*4.70,FY+0.5,SOUTH-0.2)
        for dx in [-0.40,0.40]:rod(gate+Vector3(float(dx),-0.5,0),gate+Vector3(float(dx),0.5,0),0.028,metal)
        rod(gate+Vector3(-0.4,0.5,0),gate+Vector3(0.4,0.5,0),0.028,metal)

func _service_door(foot: Vector3,yaw: float) -> void:
    var basis := Basis(Vector3.UP,yaw)
    box(Vector3(1.13,2.26,0.09),foot+Vector3(0,1.13,0),service_door_beige,basis)
    box(Vector3(1.02,2.14,0.026),foot+Vector3(0,1.10,0)+basis*Vector3(0,0,0.058),service_door_beige,basis)
    rod(foot+basis*Vector3(0.35,0.93,0.084),foot+basis*Vector3(0.35,1.09,0.084),0.012,metal)
    picture("service_door.svg",Vector2(0.28,0.28),foot+Vector3(0,1.72,0)+basis*Vector3(0,0,0.075),yaw)

func _service_secret_room(radius: float,z: float,back: float,height: float) -> void:
    var room: Dictionary=layout.service_end.secret_room
    var art_z: float=SOUTH-.235 # In front of the retained central portal masonry.
    picture("secret_graffiti_11411.jpg",Vector2(5.32,3.546667),Vector3(CX,FY+2.08,art_z),PI)
    var caption := Label3D.new();caption.name="SecretChannelInvitation"
    caption.text="Подпишись по-братски\nна этот канал!\n@zvkadre"
    caption.font=load(ART+"station_route_sans.ttf");caption.font_size=64;caption.pixel_size=.004
    caption.modulate=Color("#f0e2b9");caption.outline_modulate=Color("#252729");caption.outline_size=10
    caption.position=Vector3(CX-radius+.205,FY+1.85,z+2.25);caption.rotation.y=PI*.5
    add_child(caption)
    for anchor_name in ["SecretDoorOutside","SecretDoorInside"]:
        var anchor := Marker3D.new();anchor.name=anchor_name
        anchor.position=Vector3(CX+radius+(.65 if anchor_name=="SecretDoorOutside" else -.75),FY,float(layout.service_end.side_door_z_m))
        anchor.set_meta("passage_width_m",float(room.passage_width_m))
        anchor.set_meta("passage_height_m",float(room.passage_height_m));add_child(anchor)
    box(Vector3(.24,.065,2.0),Vector3(CX,CEILING_Y-.15,(z+back)*.5),metal)
    box(Vector3(.18,.024,1.90),Vector3(CX,CEILING_Y-.195,(z+back)*.5),glow)
    var light := OmniLight3D.new();light.name="SecretRoomLight"
    light.position=Vector3(CX,FY+height-.55,(z+back)*.5)
    light.light_color=Color(1.0,.96,.86);light.light_energy=1.30
    light.omni_range=7.0;light.shadow_enabled=true;add_child(light)

func _portal_masonry() -> void:
    var opening: float=float(layout.lighting.portal_clear_height_m)
    var top: float=CEILING_Y+.28
    var thickness: float=float(layout.lighting.header_thickness_m)
    var outer: float=9.03
    var track_offset: float=0.992-CX
    var inner: float=track_offset-1.90
    var outside: float=track_offset+1.90
    for end in [NORTH,SOUTH]:
        # One full-span header overlaps tunnel roofs, piers and the hall ceiling.
        # The rail opening stays 3.8 x 4.6 m; the public stair is not infilled.
        _solid(Vector3(outer*2.0,top-opening,thickness),Vector3(CX,(top+opening)*0.5,float(end)),end_brown)
        for side in [-1.0,1.0]:
            _solid(Vector3(outer-outside,opening,thickness),Vector3(CX+side*(outer+outside)*0.5,opening*0.5,float(end)),end_brown)
            if end==NORTH:
                _solid(Vector3(inner-3.84,opening-FY,thickness),Vector3(CX+side*(inner+3.84)*0.5,(opening+FY)*0.5,float(end)),end_brown)
        if end==SOUTH:
            _solid(Vector3(inner*2.0,opening-FY,thickness),Vector3(CX,(opening+FY)*0.5,float(end)),end_brown)

func _controller_booth(p: Vector3) -> void:
    box(Vector3(1.80,0.70,1.50),p+Vector3(0,0.35,0),marble_stone)
    box(Vector3(1.88,0.12,1.58),p+Vector3(0,2.23,0),metal)
    var glass := _material(Color(0.52,0.65,0.63,0.26),0.10,0.14);glass.transparency=BaseMaterial3D.TRANSPARENCY_ALPHA
    box(Vector3(1.74,1.44,0.018),p+Vector3(0,1.45,0.73),glass)
    for side in [-1.0,1.0]:
        box(Vector3(0.018,1.44,1.42),p+Vector3(side*0.88,1.45,0),glass)
        for z in [-0.73,0.73]:box(Vector3(0.035,1.58,0.035),p+Vector3(side*0.88,1.45,float(z)),metal)
    box(Vector3(1.55,0.06,0.55),p+Vector3(0,1.0,0.22),timber)
    box(Vector3(0.38,0.28,0.035),p+Vector3(0.3,1.19,0.15),black)


func _railway() -> void:
    var detail := preload("res://modules/stations/grushevka/track_detail.gd").new();detail.name="DetailedStationTracks"
    detail.start_z=track_min_z;detail.finish_z=track_max_z;add_child(detail)
    for x in [.992,-11.732]:
        for direction in [-1.0,1.0]:
            var end: float=NORTH if direction<0.0 else SOUTH
            var length: float=absf((track_min_z if direction<0.0 else track_max_z)-end)
            for i in range(ceili((length-.20)/.5)):
                var a: float=.20+float(i)*.5;var b: float=minf(length,a+.5)
                var mid: float=end+direction*(a+b)*.5
                box(Vector3(3.8,.20,b-a),Vector3(float(x),4.7,mid),service_stone)
                for side in [-1.0,1.0]:
                    box(Vector3(.20,5.15,b-a),Vector3(float(x)+side*1.95,2.025,mid),service_stone)
                    for h in [.6,1.0,1.5,2.0,2.5]:rod(Vector3(float(x)+side*1.82,float(h),end+direction*a),Vector3(float(x)+side*1.82,float(h),end+direction*b),.018,black)
            for side in [-1.0,1.0]:
                for j in range(int(length/.8)):box(Vector3(.025,.55,.055),Vector3(float(x)+side*1.83,1.65,end+direction*(float(j)+.5)*.8),metal)


func _driver_equipment() -> void:
    var infrastructure := get_node("StationInfrastructure")
    infrastructure.set("_amber",Color(1.0,0.60,0.08))
    var displays: Array=infrastructure.get("_displays")
    for display in displays:
        for i in range(70,76):display.set_instance_color(i,Color(1.0,0.60,0.08))
    for node in infrastructure.get_children():
        if node is Node3D and "Portal" in str(node.name):
            var north: bool=node.position.z<MID
            var direction: float=-1.0 if north else 1.0
            node.position.x=CX+(1.0 if str(node.name).begins_with("Track1") else -1.0)*float(layout.lighting.clock_axis_x_m)
            node.position.y=TZ_CLOCK_Y;node.position.z=_tz_portal_z(direction)-direction*(TZ_HEADER_FRONT+.09)
            node.set_meta("mount","OverTrackPortalHoodHangers")
            node.visible=str(node.name) in ["Track1Portal1Clock","Track2Portal2Clock"]
    for side in [-1.0,1.0]:
        _tz_head_markers(side)
        _tz_clock_brackets(side)
        var direction: float=-side
        var end: float=NORTH if direction<0 else SOUTH
        var yaw: float=0 if direction<0 else PI
        var root := Node3D.new();root.name="Track%dHeadMirror" % (1 if side>0.0 else 2);root.position=Vector3(CX+side*4.66,FY+1.36,_tz_stop_z(side)+direction*TZ_MIRROR_LEAD);add_child(root);_tz_aim_mirror(root,side)
        var back_mat:=_material(Color("#808586"),0,.84);back_mat.cull_mode=BaseMaterial3D.CULL_DISABLED
        var back_mesh:=BoxMesh.new();back_mesh.size=Vector3(.61,1.56,.05);back_mesh.material=back_mat
        var back:=MeshInstance3D.new();back.name="OpaqueMirrorBack";back.mesh=back_mesh;back.position.z=-.015;root.add_child(back)
        var mirror := MeshInstance3D.new();mirror.set_script(preload("res://modules/stations/grushevka/driver_mirrors.gd"));mirror.name="ReflectingSurface"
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
    # 1 m mirror-to-portal clearance + 1.10 m mirror lead; V106 envelope checked.
    return NORTH+2.10 if side>0.0 else SOUTH-2.10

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
    var edge: float=float(layout.lighting.wall_lip_x_m)
    var x: float=CX+side*float(layout.lighting.clock_axis_x_m)
    var z: float=_tz_portal_z(direction)-direction*(TZ_HEADER_FRONT+.0075)
    for dx in [-.82,.82]:
        var offset: float=absf(x+float(dx)-CX)
        var height: float
        var t: float
        if offset<edge:
            t=acos(clampf((offset-float(layout.lighting.upper_return_inner_x_m))/(edge-float(layout.lighting.upper_return_inner_x_m)),0,1))
            height=_wall_return(side,t).y
        else:
            t=acos(clampf((offset-edge)/(8.78-edge),0,1))
            height=_track_hood(side,t).y
        box(Vector3(.035,height-(TZ_CLOCK_Y+.23),.035),Vector3(x+float(dx),(height+TZ_CLOCK_Y+.23)*.5,z),metal)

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
        box(Vector3(0.05,0.12,.26),Vector3(CX+side*8.75,0.45+(float(i)+.5)*0.12,z),chalk if i%2==0 else ink)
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
    var source:=preload("res://modules/stations/grushevka/track_detail.gd").new()
    var ballast: Material=source.call("_grain",Color("#383b38"),false)
    source.free()
    var h: float=FY-.20+.55
    var y: float=(FY-.20-.55)*.5
    _tz_solid("PlatformFoundation",Vector3(10,h,SOUTH-NORTH),Vector3(CX,y,(NORTH+SOUTH)*.5),green_stone)
    for interval in [Vector2(ZA,NORTH),Vector2(SOUTH,ZB)]:
        if interval.y-interval.x>.001:
            _tz_solid("StairSupportSlab",Vector3(TZ_TAIL_HALF*2.0,.20,interval.y-interval.x),Vector3(CX,FY-.10,(interval.x+interval.y)*.5),light_stone)
            _tz_solid("StairFoundation",Vector3(TZ_TAIL_HALF*2.0,h,interval.y-interval.x),Vector3(CX,y,(interval.x+interval.y)*.5),green_stone)
    for x in [.992,-11.732]:
        _tz_collision("StationTrackFoundation",Vector3(3.18,.22,SOUTH-NORTH),Vector3(float(x),-.44,(NORTH+SOUTH)*.5))
    for side in [-1.0,1.0]:
        _tz_solid("TrackShoulder",Vector3(0.823,.22,SOUTH-NORTH),Vector3(CX+side*8.3635,-.44,(NORTH+SOUTH)*.5),ballast)
        _tz_solid("WallFoot",Vector3(0.25,.55,SOUTH-NORTH),Vector3(CX+side*8.90,-.275,(NORTH+SOUTH)*.5),green_stone)
    # Close the authored stub floor up to the lining. Optional geometry owns
    # its own final collision envelope; no hidden collider crosses the rails.
    for x in [.992,-11.732]:
        for direction in [-1.0,1.0]:
            var start: float=_tz_portal_z(direction)
            var length: float=absf((track_min_z if direction<0.0 else track_max_z)-start)
            for side in [-1.0,1.0]:
                box(Vector3(0.46,.22,length),Vector3(float(x)+side*1.82,-.44,start+direction*length*.5),ballast)

    for flight in range(2):
        _tz_stair_body(NORTH-float(flight)*6.0,-1.0,7.2,16,.30,.15,float(flight)*2.4,.18,marble_stone)
    _tz_under_landing(NORTH-5.4,7.2,1.2,FY+2.2,marble_stone)
    _tz_under_landing(NORTH-12.1,7.2,2.6,FY+4.6,marble_stone)
    for end in [NORTH,SOUTH]:
        for side in [-1.0,1.0]:
            _tz_solid("PortalFootClosure",Vector3(.622,FY+.55,.40),Vector3(CX+side*4.151,(FY-.55)*.5,float(end)),green_stone)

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

func _fixture_mounts(p: Vector3,length: float) -> void:
    var bottom: float=p.y+.0375
    var top: float=CEILING_Y+.10
    for side in [-1.0,1.0]:
        box(Vector3(.026,top-bottom,.040),Vector3(p.x+side*length*.34,(top+bottom)*.5,p.z),metal)

func _core_floor_band() -> void:
    # One continuous dark stone island joins the lift and the long rounded core.
    var low: float=float(layout.lift.centre_z_m)-float(layout.lift.length_m)*.5-.80
    var high: float=float(layout.long_core.centre_z_m)+float(layout.long_core.length_m)*.5+.80
    var half: float=2.10;var radius: float=.55
    var plan:=PackedVector2Array()
    for corner in range(4):
        var centre:=Vector2(CX+(half-radius)*(1.0 if corner in [0,3] else -1.0),high-radius if corner in [0,1] else low+radius)
        for j in range(9):
            var a: float=float(corner)*PI*.5+float(j)*PI/16.0
            plan.append(centre+Vector2(cos(a),sin(a))*radius)
    var indices:=Geometry2D.triangulate_polygon(plan)
    for i in range(0,indices.size(),3):
        var a: Vector2=plan[indices[i]];var b: Vector2=plan[indices[i+1]];var c: Vector2=plan[indices[i+2]]
        triangle(Vector3(a.x,FY+.026,a.y),Vector3(b.x,FY+.026,b.y),Vector3(c.x,FY+.026,c.y),dark_stone,Vector3.UP)

func _grille_hole_half_width(z: float) -> float:
    var hole: float=0.0
    if absf(z-float(layout.lift.centre_z_m))<float(layout.lift.length_m)*.5+.10:
        hole=float(layout.lift.width_m)*.5+.10
    var radius: float=float(layout.long_core.width_m)*.5+.10
    var straight: float=(float(layout.long_core.length_m)-float(layout.long_core.width_m))*.5
    var distance: float=maxf(0.0,absf(z-float(layout.long_core.centre_z_m))-straight)
    if distance<radius:hole=maxf(hole,sqrt(maxf(0.0,radius*radius-distance*distance)))
    return hole

func _entrance_lattice() -> void:
    var low: float=float(layout.column_z_m[0])+CROWN_RADIUS
    var high: float=float(layout.column_z_m[1])-float(layout.main_column_pitch_m)*.5
    var length: float=high-low
    box(Vector3(CROWN_RADIUS*2.0,.025,length),Vector3(CX,CEILING_Y+.055,(low+high)*.5),black)
    for i in range(-14,15):
        var x: float=float(i)*.24
        var cuts: Array[Vector2]=[]
        if absf(x)<float(layout.lift.width_m)*.5+.10:
            cuts.append(Vector2(float(layout.lift.centre_z_m)-float(layout.lift.length_m)*.5-.10,float(layout.lift.centre_z_m)+float(layout.lift.length_m)*.5+.10))
        var radius: float=float(layout.long_core.width_m)*.5+.10
        if absf(x)<radius:
            var reach: float=(float(layout.long_core.length_m)-float(layout.long_core.width_m))*.5+sqrt(radius*radius-x*x)
            cuts.append(Vector2(float(layout.long_core.centre_z_m)-reach,float(layout.long_core.centre_z_m)+reach))
        var cursor: float=low
        for cut in cuts:
            if cut.x>cursor:box(Vector3(.012,.090,cut.x-cursor),Vector3(CX+x,CEILING_Y-.10,(cursor+cut.x)*.5),lattice_gold)
            cursor=maxf(cursor,cut.y)
        if cursor<high:box(Vector3(.012,.090,high-cursor),Vector3(CX+x,CEILING_Y-.10,(cursor+high)*.5),lattice_gold)
    for i in range(ceili(length/.24)+1):
        var z: float=minf(high,low+float(i)*.24)
        # Use the widest hole over the rib thickness; no rib intersects a yellow skin.
        var hole: float=maxf(_grille_hole_half_width(z-.006),_grille_hole_half_width(z+.006))
        if hole<.001:
            box(Vector3(CROWN_RADIUS*2.0,.090,.012),Vector3(CX,CEILING_Y-.10,z),lattice_gold)
        else:
            for side in [-1.0,1.0]:box(Vector3(CROWN_RADIUS-hole,.090,.012),Vector3(CX+side*(CROWN_RADIUS+hole)*.5,CEILING_Y-.10,z),lattice_gold)
    for z in [3.0,9.0,15.0,20.0]:
        for side in [-1.0,1.0]:
            var light:=OmniLight3D.new();light.position=Vector3(CX+side*2.80,4.85,float(z))
            light.light_energy=1.30;light.omni_range=5.8;light.omni_attenuation=1.25;light.light_color=Color(1.0,.98,.92);light.shadow_enabled=false;add_child(light)
