extends Node3D
## Authored underground terminal depot. All dimensions in metres, native portable meshes.
## Decorative trains are independent static scenery, never player V106 instances.
signal terminal_arrival(train: Node3D)
const DATA := "res://modules/depots/depot_malinovka/depot_layout.json"
var layout: Dictionary
var batches: Dictionary={}
var mats: Dictionary={}
var _arrival_train: Node3D
var _arrival_empty := false
var _arrival_driver := false
var _arrival_reported := false
var _stable_time := 0.0
var _previous_head := Vector3.ZERO

func _ready() -> void:
    layout=JSON.parse_string(FileAccess.get_file_as_string(DATA))
    _materials()
    _hall()
    _tracks()
    _entrance()
    _services()
    _turnouts()
    _stone_finishes()
    _structural_shadows()
    _wall_joints()
    _ceiling_detail()
    for data in layout.parked_consists:
        _parked_train(data)
    _markers()
    _flush()
    set_process(false)

func _mat(id: String,colour: Color,metal: float=0.0,rough: float=0.6,emission: float=0.0) -> void:
    var m=StandardMaterial3D.new()
    m.albedo_color=colour;m.metallic=metal;m.roughness=rough
    if emission>0.0:
        m.emission_enabled=true;m.emission=colour;m.emission_energy_multiplier=emission
    mats[id]=m

func _materials() -> void:
    _mat("concrete",Color("#c9c4b8"),0.05,0.64)
    _mat("beam",Color("#d9d4c7"),0.02,0.60)
    _mat("floor",Color("#aaa99f"),0.22,0.27)
    _mat("mortar",Color("#6a6158"),0.0,0.95)
    _mat("brick0",Color("#9a5c3c"),0.0,0.86)
    _mat("brick1",Color("#ad6e48"),0.0,0.80)
    _mat("brick2",Color("#87513c"),0.0,0.85)
    _mat("steel",Color("#858f91"),0.80,0.25)
    _mat("rail",Color("#a1a7aa"),0.92,0.19)
    _mat("dark",Color("#161d22"),0.20,0.52)
    _mat("pit",Color("#414a4b"),0.10,0.78)
    _mat("yellow",Color("#e9b82d"),0.15,0.36)
    _mat("red",Color("#ad282d"),0.20,0.40)
    _mat("blue",Color("#235381"),0.45,0.30)
    _mat("blue_dark",Color("#193c60"),0.35,0.33)
    _mat("cream",Color("#e3d5ab"),0.32,0.32)
    _mat("roof",Color("#767f85"),0.60,0.38)
    _mat("glass",Color("#203641"),0.72,0.13)
    _mat("glass_glint",Color("#7f9da3"),0.70,0.20)
    _mat("white_light",Color(1.0,0.96,0.85),0.0,0.3,1.8)
    _mat("warm_light",Color(1.0,0.67,0.28),0.0,0.3,2.4)
    _mat("red_light",Color("#c34a39"),0.1,0.3,1.0)

    _surface("concrete",Color("#ccc6b8"),0,0.68)
    _surface("column",Color("#d2c4ac"),5,0.70)
    _surface("wall",Color("#929e9b"),6,0.87)
    _surface("beam",Color("#c8bdab"),0,0.78)
    _surface("ceiling",Color("#b9b3a5"),7,0.88)
    _surface("floor",Color("#b9b8ad"),3,0.35)
    _surface("stone",Color("#343c39"),2,0.32)
    _surface("blue",Color("#235381"),4,0.29)
    _surface("blue_dark",Color("#193c60"),4,0.34)
    _surface("brick0",Color("#9a5c3c"),1,0.86)
    _surface("brick1",Color("#aa6843"),1,0.83)
    _surface("brick2",Color("#8d543c"),1,0.87)
    _mat("brick_edge",Color("#684b38"),0.0,0.92)
    _mat("fixture",Color("#434b4c"),0.65,0.32)
    _mat("bolt",Color("#6a6f6b"),0.78,0.33)
    _mat("lantern_glass",Color(0.95,0.78,0.46,0.22),0.05,0.12)
    var glass: StandardMaterial3D=mats["lantern_glass"]
    glass.transparency=BaseMaterial3D.TRANSPARENCY_ALPHA
    glass.cull_mode=BaseMaterial3D.CULL_DISABLED

func _surface(id: String,colour: Color,finish: int,roughness: float) -> void:
    var material=ShaderMaterial.new()
    material.shader=preload("res://modules/depots/depot_malinovka/art/industrial_surface.gdshader")
    material.set_shader_parameter("base_color",colour)
    material.set_shader_parameter("finish",finish)
    material.set_shader_parameter("base_roughness",roughness)
    mats[id]=material

func _instance(kind: String,size: Vector3,p: Vector3,material: String,basis: Basis=Basis.IDENTITY) -> void:
    # Compatibility lights are selected per geometry instance, so keep local bounds.
    var key=kind+":"+material+":%d:%d" % [int(floor(p.x/6.0)),int(floor(p.z/12.0))]
    if not batches.has(key):batches[key]={"kind":kind,"material":material,"poses":[]}
    batches[key].poses.append(Transform3D(basis*Basis.from_scale(size),p))

func _box(size: Vector3,p: Vector3,material: String) -> void:
    # Subdivide long visible slabs/walls so distant lamps cannot consume local light slots.
    var nx=maxi(1,int(ceilf(size.x/6.0)))
    var nz=maxi(1,int(ceilf(size.z/12.0)))
    var cell=Vector3(size.x/float(nx),size.y,size.z/float(nz))
    for ix in range(nx):
        for iz in range(nz):
            var centre=p+Vector3(-size.x*0.5+(float(ix)+0.5)*cell.x,0,-size.z*0.5+(float(iz)+0.5)*cell.z)
            _instance("box",cell,centre,material)

func _rod(a: Vector3,b: Vector3,r: float,material: String) -> void:
    var vector=b-a
    if vector.length_squared()<0.00001:return
    var y=vector.normalized()
    var x=Vector3.RIGHT if absf(y.dot(Vector3.RIGHT))<0.95 else Vector3.FORWARD
    var z=x.cross(y).normalized();x=y.cross(z).normalized()
    _instance("cylinder",Vector3(r*2,vector.length(),r*2),(a+b)*0.5,material,Basis(x,y,z))

func _solid(size: Vector3,p: Vector3,material: String) -> void:
    _box(size,p,material)
    var body=StaticBody3D.new();body.position=p
    var shape=BoxShape3D.new();shape.size=size
    var hit=CollisionShape3D.new();hit.shape=shape;body.add_child(hit);add_child(body)

func _light(p: Vector3,energy: float,radius: float,warm: bool=false) -> void:
    var lamp=OmniLight3D.new();lamp.position=p;lamp.light_energy=energy
    lamp.light_color=Color(1.0,0.81,0.60) if warm else Color(1.0,0.96,0.88)
    lamp.omni_range=radius;lamp.omni_attenuation=0.7;lamp.shadow_enabled=false
    add_child(lamp)

func _hall() -> void:
    _solid(Vector3(26,0.30,144),Vector3(9,-1.80,72),"pit")
    # Floor lanes leave real recessed inspection channels, rather than black decals.
    var edges=[-4.0]
    for tx in layout.tracks:edges.append(float(tx)-0.62);edges.append(float(tx)+0.62)
    edges.append(22.0)
    for i in range(0,edges.size()-1,2):
        var a=float(edges[i]);var b=float(edges[i+1])
        _solid(Vector3(b-a,0.24,144),Vector3((a+b)*0.5,-0.20,72),"floor")
        for z in range(0,145,3):_box(Vector3(b-a,0.002,0.009),Vector3((a+b)*0.5,-0.078,float(z)),"pit")
    _solid(Vector3(0.35,9.6,144),Vector3(-4.175,3.0,72),"mortar")
    _solid(Vector3(0.35,9.6,144),Vector3(22.175,3.0,72),"wall")
    _solid(Vector3(26.7,0.28,144.5),Vector3(9,7.74,72),"ceiling")
    _solid(Vector3(26.7,9.6,0.35),Vector3(9,3.0,144.175),"wall")
    # Individual brick courses use instancing; no dependency on another module's art.
    for row in range(25):
        for j in range(288):
            var z=(float(j)+0.5)*0.50+(0.25 if row%2==1 else 0.0)
            if z>143.99:continue
            var y=0.10+float(row)*0.20
            # Recessed mortar, dark shoulders and a shallow irregular fired face.
            _box(Vector3(0.050,0.185,0.48),Vector3(-3.981,y,z),"brick_edge")
            var face_y=y+sin(float(j*17+row*13))*0.002
            _box(Vector3(0.016,0.171,0.466),Vector3(-3.949,face_y,z),"brick%d" % ((j*7+row*11)%3))
    for z in range(6,145,12):
        _box(Vector3(26,0.55,0.65),Vector3(9,7.24,float(z)),"beam")
        for x in layout.hall.column_rows:
            if z==18:continue # Clear the crossover throat, never run rails through columns.
            var xx=float(x)
            _solid(Vector3(0.77,7.15,0.77),Vector3(xx,3.495,float(z)),"column")
            _column_shell(xx,float(z))
            _box(Vector3(1.05,0.45,1.05),Vector3(xx,0.145,float(z)),"pit")
            _hazard(xx,float(z))
            # Haunched concrete beam knees carry the transverse beams.
            for side in [-1.0,1.0]:
                _instance("box",Vector3(1.4,0.40,0.65),Vector3(xx+side*0.68,6.88,float(z)),"beam",Basis(Vector3.FORWARD,side*0.27))
    for tx in layout.tracks:
        for z in range(8,140,8):
            var x=float(tx)
            _box(Vector3(0.55,0.10,3.2),Vector3(x,6.99,float(z)),"steel")
            _box(Vector3(0.46,0.025,3.05),Vector3(x,6.925,float(z)),"white_light")
            for dx in [-0.255,0.255]:_box(Vector3(0.025,0.075,3.22),Vector3(x+float(dx),6.94,float(z)),"fixture")
            for dz in [-1.57,1.57]:
                _box(Vector3(0.52,0.08,0.055),Vector3(x,6.94,float(z)+float(dz)),"fixture")
                for dx in [-0.20,0.20]:_instance("cylinder",Vector3(0.018,0.008,0.018),Vector3(x+float(dx),6.895,float(z)+float(dz)),"bolt")
            for dz in [-1.25,1.25]:_rod(Vector3(x,7.04,float(z)+dz),Vector3(x,7.60,float(z)+dz),0.012,"steel")
    # Limit overlapping local lights: mobile Forward+/Compatibility selects a small
    # per-object light set, and dense competing lights cause visible switching.
    # Emissive fixtures remain at every authored location; broad pools are staggered.
    for z in range(12,140,16):
        for x in [3.8,15.0]:_light(Vector3(x,6.68,float(z)),1.7,12.0)
    for x in [0.992,6.6,12.2,17.8]:
        _box(Vector3(3.55,4.4,0.12),Vector3(float(x),2.12,143.94),"steel")
        for y in range(15):_box(Vector3(3.48,0.012,0.018),Vector3(float(x),0.20+float(y)*0.27,143.865),"pit")
        for dx in [-0.95,-0.32,0.32,0.95]:_box(Vector3(0.58,0.38,0.025),Vector3(float(x)+float(dx),2.65,143.855),"glass_glint")

func _hazard(x: float,z: float) -> void:
    # One continuous UV unwrap across all eight faces, including chamfered corners.
    if not mats.has("hazard"):
        var paint=StandardMaterial3D.new()
        paint.albedo_texture=preload("res://modules/depots/depot_malinovka/art/hazard_wrap.svg")
        paint.roughness=0.56;paint.texture_repeat=true
        mats["hazard"]=paint
    var section=[Vector2(-0.386,-0.427),Vector2(0.386,-0.427),Vector2(0.427,-0.386),Vector2(0.427,0.386),Vector2(0.386,0.427),Vector2(-0.386,0.427),Vector2(-0.427,0.386),Vector2(-0.427,-0.386)]
    var perimeter=0.0
    for i in range(section.size()):perimeter+=section[i].distance_to(section[(i+1)%section.size()])
    var st=SurfaceTool.new();st.begin(Mesh.PRIMITIVE_TRIANGLES)
    var distance=0.0
    var period=perimeter/8.0
    for i in range(section.size()):
        var a: Vector2=section[i];var b: Vector2=section[(i+1)%section.size()]
        var length=a.distance_to(b)
        var normal=Vector3(b.y-a.y,0,a.x-b.x).normalized()
        var points=[Vector3(a.x,0.53,a.y),Vector3(b.x,0.53,b.y),Vector3(b.x,1.17,b.y),Vector3(a.x,1.17,a.y)]
        var uvs=[Vector2(distance/period,0.64/period),Vector2((distance+length)/period,0.64/period),Vector2((distance+length)/period,0),Vector2(distance/period,0)]
        for index in [0,1,2,0,2,3]:
            st.set_normal(normal);st.set_uv(uvs[index]);st.add_vertex(points[index])
        distance+=length
    var mesh=st.commit();mesh.surface_set_material(0,mats["hazard"])
    var node=MeshInstance3D.new();node.name="ContinuousDiagonalColumnSafetyBand"
    node.mesh=mesh;node.position=Vector3(x,0,z);add_child(node)

func _tracks() -> void:
    for tx in layout.tracks:
        var x=float(tx)
        _solid(Vector3(1.20,0.12,144),Vector3(x,-1.63,72),"pit")
        for side in [-1.0,1.0]:
            _box(Vector3(0.16,1.48,144),Vector3(x+side*0.70,-0.85,72),"concrete")
            _box(Vector3(0.13,0.045,144),Vector3(x+side*0.762,-0.065,72),"steel")
            _box(Vector3(0.035,0.11,144),Vector3(x+side*0.762,0.0,72),"rail")
            _box(Vector3(0.075,0.04,144),Vector3(x+side*0.762,0.067,72),"rail")
            _box(Vector3(0.065,0.012,130),Vector3(x+side*1.35,-0.071,72),"yellow")
            for z in range(1,144):
                _box(Vector3(0.23,0.025,0.16),Vector3(x+side*0.762,-0.03,float(z)),"steel")
            # Covered and sectionalised contact rail with ceramic supports.
            _box(Vector3(0.09,0.11,104),Vector3(x+side*1.52,0.20,86),"steel")
            _box(Vector3(0.21,0.045,104),Vector3(x+side*1.52,0.29,86),"pit")
            for z in range(34,138,3):_instance("cylinder",Vector3(0.10,0.15,0.10),Vector3(x+side*1.52,0.08,float(z)),"cream")
        for z in [20.0,70.0,120.0]:
            for dx in [-0.24,0.24]:_rod(Vector3(x+float(dx),-1.52,float(z)),Vector3(x+float(dx),-0.10,float(z)),0.023,"yellow")
            for rung in range(5):_rod(Vector3(x-0.24,-1.40+float(rung)*0.28,float(z)),Vector3(x+0.24,-1.40+float(rung)*0.28,float(z)),0.018,"yellow")
        for z in [8.0,132.0]:
            _solid(Vector3(2.6,0.18,1.2),Vector3(x,-0.14,float(z)),"steel")
            for dx in range(17):_box(Vector3(0.035,0.018,1.16),Vector3(x-1.23+float(dx)*0.15,-0.04,float(z)),"pit")
        _box(Vector3(2.0,0.20,0.3),Vector3(x,0.20,137),"yellow")
        for dx in [-0.70,0.70]:_rod(Vector3(x+float(dx),0.2,137),Vector3(x+float(dx),0.65,137.4),0.09,"dark")
    # Main inbound rail remains continuous into the rectangular tunnel.
    var x=float(layout.tracks[0])
    for side in [-1.0,1.0]:
        _box(Vector3(0.075,0.04,32),Vector3(x+side*0.762,0.067,-16),"rail")
        _box(Vector3(0.035,0.12,32),Vector3(x+side*0.762,-0.01,-16),"steel")
    for i in range(45):_box(Vector3(2.3,0.14,0.22),Vector3(x,-0.14,-31.6+float(i)*0.70),"pit")
    _box(Vector3(0.09,0.12,32),Vector3(x-1.50,0.20,-16),"steel")
    _box(Vector3(0.22,0.05,32),Vector3(x-1.50,0.30,-16),"pit")

func _entrance() -> void:
    var x=float(layout.tracks[0])
    _solid(Vector3(3.88,0.22,32),Vector3(x,4.56,-16),"concrete")
    _solid(Vector3(3.88,0.22,32),Vector3(x,-0.35,-16),"pit")
    for side in [-1.0,1.0]:
        _solid(Vector3(0.25,4.8,32),Vector3(x+side*2.065,2.10,-16),"concrete")
        for y in [0.9,1.2,1.6]:_rod(Vector3(x+side*1.91,float(y),-32),Vector3(x+side*1.91,float(y),0),0.025,"dark")
    _solid(Vector3(26.7,3.15,0.30),Vector3(9,6.025,-0.15),"beam")
    _solid(Vector3(3.402,4.6,0.30),Vector3(-2.649,2.15,-0.15),"concrete")
    _solid(Vector3(19.418,4.6,0.30),Vector3(12.641,2.15,-0.15),"concrete")
    for z in [-28.0,-20.0,-12.0,-4.0]:
        _box(Vector3(0.32,0.05,1.1),Vector3(x,4.40,float(z)),"white_light")
        _light(Vector3(x,3.8,float(z)),0.65,9.5)

func _guard(a: Vector3,b: Vector3) -> void:
    var count=maxi(1,int(ceilf(a.distance_to(b)/1.8)))
    for i in range(count+1):
        var p=a.lerp(b,float(i)/float(count))
        _rod(p,p+Vector3.UP*0.98,0.026,"yellow")
        _box(Vector3(0.13,0.025,0.13),p+Vector3.UP*0.0125,"steel")
    for h in [0.45,0.98]:_rod(a+Vector3.UP*float(h),b+Vector3.UP*float(h),0.024,"yellow")

func _services() -> void:
    for z in range(4,142,8):
        _wall_lantern(float(z))
    for h in [1.0,1.18,3.75,4.0,4.2]:_rod(Vector3(-3.80,float(h),0),Vector3(-3.80,float(h),144),0.035,"steel")
    for x in [3.8,9.4,15.0]:
        for dx in [-0.28,0.28]:_box(Vector3(0.045,0.13,140),Vector3(float(x)+float(dx),6.65,72),"steel")
        for z in range(2,143):_box(Vector3(0.56,0.025,0.035),Vector3(float(x),6.62,float(z)),"steel")
        for dx in [-0.16,-0.05,0.08,0.18]:_rod(Vector3(float(x)+float(dx),6.70,2),Vector3(float(x)+float(dx),6.70,142),0.014,"dark")
    for tx in [6.6,12.2,17.8]:
        for side in [-1.0,1.0]:_guard(Vector3(float(tx)+side*1.72,-0.07,38),Vector3(float(tx)+side*1.72,-0.07,126))
    for z in [30.0,54.0,90.0,126.0]:
        # Backplate touches the face of an existing column, including the first at Z=30.
        _box(Vector3(0.49,0.79,0.045),Vector3(3.8,1.9,float(z)+0.4475),"fixture")
        _box(Vector3(0.42,0.72,0.20),Vector3(3.8,1.9,float(z)+0.55),"red")
        _box(Vector3(0.34,0.63,0.015),Vector3(3.8,1.9,float(z)+0.6575),"red")
        for dx in [-0.195,0.195]:
            for dy in [-0.30,0.30]:
                _instance("sphere",Vector3(0.025,0.025,0.012),Vector3(3.8+float(dx),1.9+float(dy),float(z)+0.66),"bolt")
        _rod(Vector3(3.93,1.84,float(z)+0.675),Vector3(3.93,1.98,float(z)+0.675),0.012,"steel")
        _box(Vector3(0.65,1.25,0.40),Vector3(21.3,0.55,float(z)),"steel")
        _box(Vector3(0.56,1.10,0.02),Vector3(21.3,0.57,float(z)-0.21),"beam")
        for dx in [-0.16,0,0.16]:_instance("sphere",Vector3(0.04,0.04,0.02),Vector3(21.3+float(dx),0.6,float(z)-0.23),"red_light")
    for i in range(4):
        _box(Vector3(2.6,0.20,1.8),Vector3(20.3,0.0,16+float(i)*28),"pit")
        for j in range(10):_box(Vector3(2.55,0.015,0.025),Vector3(20.3,0.11,15.2+float(i)*28+float(j)*0.17),"steel")

func _parked_train(data: Dictionary) -> void:
    var x=float(layout.tracks[int(data.track)])
    var head=float(data.head_z)
    for i in range(int(data.cars)):
        _car(x,head-9.75-float(i)*19.806,i==0,i==int(data.cars)-1)
    # A full-height invisible collision boundary keeps scenery inaccessible to pedestrians.
    var body=StaticBody3D.new();body.name="DecorativeConsistNoPassengerAccess";body.position=Vector3(x,2.0,head-39.612)
    var shape=BoxShape3D.new();shape.size=Vector3(3.20,5.0,79.224)
    var collision=CollisionShape3D.new();collision.shape=shape;body.add_child(collision);add_child(body)

func _car(x: float,z: float,front_cab: bool,rear_cab: bool) -> void:
    _box(Vector3(2.64,2.64,19.5),Vector3(x,2.38,z),"blue")
    _box(Vector3(2.68,0.46,19.48),Vector3(x,1.20,z),"blue_dark")
    _box(Vector3(2.69,0.17,19.49),Vector3(x,1.77,z),"cream")
    _box(Vector3(2.69,0.07,19.49),Vector3(x,1.50,z),"cream")
    _box(Vector3(2.30,0.20,19.48),Vector3(x,3.78,z),"roof")
    for side in [-1.0,1.0]:
        _instance("box",Vector3(0.27,0.27,19.48),Vector3(x+side*1.20,3.63,z),"roof",Basis(Vector3.FORWARD,side*0.45))
        var face=x+side*1.326
        for door in [-6.6,-2.2,2.2,6.6]:
            _box(Vector3(0.035,2.05,1.22),Vector3(face,2.22,z+float(door)),"steel")
            for half in [-1.0,1.0]:
                _box(Vector3(0.043,1.98,0.58),Vector3(face+side*0.022,2.23,z+float(door)+half*0.30),"blue")
                _box(Vector3(0.049,0.75,0.41),Vector3(face+side*0.028,2.65,z+float(door)+half*0.30),"dark")
                _box(Vector3(0.052,0.67,0.33),Vector3(face+side*0.034,2.65,z+float(door)+half*0.30),"glass")
                _box(Vector3(0.055,0.14,0.58),Vector3(face+side*0.033,1.77,z+float(door)+half*0.30),"cream")
            _box(Vector3(0.08,0.08,1.30),Vector3(face+side*0.08,1.17,z+float(door)),"steel")
        for offset in [-8.35,-4.4,0.0,4.4,8.35]:
            _box(Vector3(0.035,1.05,1.90),Vector3(face+side*0.025,2.64,z+float(offset)),"dark")
            for half in [-1.0,1.0]:
                _box(Vector3(0.047,0.90,0.87),Vector3(face+side*0.035,2.64,z+float(offset)+half*0.46),"glass")
                _box(Vector3(0.050,0.05,0.87),Vector3(face+side*0.04,3.04,z+float(offset)+half*0.46),"glass_glint")
        for y in [1.08,1.27,1.40,3.25]:
            _rod(Vector3(face+side*0.025,float(y),z-9.6),Vector3(face+side*0.025,float(y),z+9.6),0.012,"steel")
    for bogie in [-6.3,6.3]:
        _box(Vector3(1.85,0.36,2.9),Vector3(x,0.59,z+float(bogie)),"dark")
        for axle in [-0.85,0.85]:
            var zz=z+float(bogie)+float(axle)
            _rod(Vector3(x-0.96,0.40,zz),Vector3(x+0.96,0.40,zz),0.07,"steel")
            for side in [-1.0,1.0]:
                _rod(Vector3(x+side*0.69,0.40,zz),Vector3(x+side*0.82,0.40,zz),0.33,"dark")
                _rod(Vector3(x+side*0.815,0.40,zz),Vector3(x+side*0.84,0.40,zz),0.23,"steel")
                _box(Vector3(0.12,0.23,0.28),Vector3(x+side*1.02,0.54,zz),"dark")
    for zz in [-3.6,0.0,3.4]:_box(Vector3(1.90,0.47,1.65),Vector3(x,0.70,z+float(zz)),"dark")
    for zz in [-7.3,-4.0,0,4.0,7.3]:
        _box(Vector3(1.30,0.08,0.75),Vector3(x,3.92,z+float(zz)),"dark")
        for j in range(7):_box(Vector3(1.26,0.015,0.025),Vector3(x,3.97,z+float(zz)-0.30+float(j)*0.10),"steel")
    for end in [-1.0,1.0]:
        var zz=z+end*9.77
        var cab=(end>0.0 and front_cab) or (end<0.0 and rear_cab)
        _box(Vector3(2.48,2.55,0.08),Vector3(x,2.33,zz),"blue_dark")
        _box(Vector3(0.68,1.73,0.10),Vector3(x,2.16,zz+end*0.025),"blue")
        if cab:
            for side in [-1.0,1.0]:
                _box(Vector3(0.86,0.92,0.11),Vector3(x+side*0.69,2.91,zz+end*0.03),"dark")
                _box(Vector3(0.76,0.81,0.12),Vector3(x+side*0.69,2.91,zz+end*0.04),"glass")
                _rod(Vector3(x+side*0.49,2.58,zz+end*0.11),Vector3(x+side*0.87,2.88,zz+end*0.11),0.009,"dark")
                _instance("sphere",Vector3(0.18,0.16,0.07),Vector3(x+side*0.94,1.71,zz+end*0.09),"red_light")
            _box(Vector3(0.74,0.22,0.12),Vector3(x,3.47,zz+end*0.05),"dark")
        else:
            _box(Vector3(0.50,0.70,0.12),Vector3(x,2.77,zz+end*0.05),"glass")
            for side in [-1.0,1.0]:
                _rod(Vector3(x+side*0.95,1.20,zz+end*0.10),Vector3(x+side*0.95,2.45,zz+end*0.10),0.018,"steel")
        _box(Vector3(0.34,0.22,0.47),Vector3(x,0.69,zz+end*0.21),"dark")
        for side in [-1.0,1.0]:_rod(Vector3(x+side*0.24,0.75,zz),Vector3(x+side*0.29,0.53,zz+end*0.30),0.023,"dark")

func _label(text: String,p: Vector3,yaw: float,pixel: float) -> void:
    var label=Label3D.new();label.text=text;label.position=p;label.rotation.y=yaw
    label.font_size=40;label.pixel_size=pixel;label.modulate=Color("#ece5cf")
    label.outline_size=3;label.outline_modulate=Color("#27312f")
    add_child(label)

func _markers() -> void:
    var links=Node3D.new();links.name="Connections";add_child(links)
    for spec in [["TunnelEntry",Vector3(0.992,0,-32)],["TrainStop",Vector3(0.992,0,124)],["ViewerStart",Vector3(0.992,2.6,-7)]]:
        var marker=Marker3D.new();marker.name=spec[0];marker.position=spec[1];links.add_child(marker)
    set_meta("passenger_access",false)
    set_meta("terminal_menu_pending",true)

## The future line controller must supply confirmed empty/driver state explicitly.
## Nothing auto-departs Malinovka or invents passenger state in this standalone module.
func arm_terminal_arrival(train: Node3D,passengers_remaining: int,driver_present: bool) -> bool:
    if train==null or passengers_remaining!=0 or not driver_present:return false
    _arrival_train=train;_arrival_empty=true;_arrival_driver=true;_arrival_reported=false
    _stable_time=0.0;_previous_head=to_local(train.global_position)
    set_process(true)
    return true

func _process(delta: float) -> void:
    if not is_instance_valid(_arrival_train):set_process(false);return
    var p=to_local(_arrival_train.global_position)
    var speed=p.distance_to(_previous_head)/maxf(delta,0.001)
    _previous_head=p
    if absf(p.x-0.992)<0.6 and absf(p.z-124.0)<1.5 and speed<0.10:
        _stable_time+=delta
        if _stable_time>=2.0 and not _arrival_reported and _arrival_empty and _arrival_driver:
            _arrival_reported=true;terminal_arrival.emit(_arrival_train);set_process(false)
    else:_stable_time=0.0

func _flush() -> void:
    for key in batches:
        var data: Dictionary=batches[key]
        var mesh: PrimitiveMesh
        if data.kind=="cylinder":
            var c=CylinderMesh.new();c.top_radius=0.5;c.bottom_radius=0.5;c.height=1.0;c.radial_segments=12
            mesh=c
        elif data.kind=="sphere":
            var ball=SphereMesh.new();ball.radius=0.5;ball.height=1.0;ball.radial_segments=12;ball.rings=6
            mesh=ball
        else:
            var cube=BoxMesh.new();cube.size=Vector3.ONE;mesh=cube
        mesh.material=mats[data.material]
        var mm=MultiMesh.new();mm.transform_format=MultiMesh.TRANSFORM_3D
        mm.mesh=mesh;mm.instance_count=data.poses.size()
        for i in range(mm.instance_count):mm.set_instance_transform(i,data.poses[i])
        var node=MultiMeshInstance3D.new();node.name="Depot_"+key.replace(":","_");node.multimesh=mm
        if data.material in ["white_light","warm_light","red_light"]:
            node.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
        add_child(node)
    batches.clear()


func _wall_lantern(z: float) -> void:
    var p=Vector3(-3.52,2.55,z)
    _box(Vector3(0.055,0.42,0.24),Vector3(-3.916,2.78,z),"fixture")
    for dz in [-0.08,0.08]:
        _rod(Vector3(-3.87,2.88,z+float(dz)),Vector3(-3.52,2.88,z+float(dz)),0.018,"fixture")
    _instance("sphere",Vector3(0.37,0.14,0.37),p+Vector3.UP*0.26,"fixture")
    _instance("cylinder",Vector3(0.30,0.045,0.30),p-Vector3.UP*0.245,"fixture")
    _instance("sphere",Vector3(0.20,0.37,0.20),p,"warm_light")
    _instance("sphere",Vector3(0.26,0.43,0.26),p,"lantern_glass")
    for i in range(8):
        var angle=float(i)*TAU/8.0
        var offset=Vector3(sin(angle)*0.145,0,cos(angle)*0.145)
        _rod(p+offset-Vector3.UP*0.21,p+offset+Vector3.UP*0.20,0.008,"fixture")
    for h in [-0.21,0.0,0.20]:
        for i in range(20):
            var a=float(i)*TAU/20.0;var b=float(i+1)*TAU/20.0
            _rod(p+Vector3(sin(a)*0.147,float(h),cos(a)*0.147),p+Vector3(sin(b)*0.147,float(h),cos(b)*0.147),0.008,"fixture")
    for dz in [-0.09,0.09]:
        _instance("sphere",Vector3(0.028,0.028,0.028),Vector3(-3.88,2.66,z+float(dz)),"bolt")
    var origin=p+Vector3(0.10,-0.17,0)
    var target=Vector3(-2.10,-0.07,z)
    var light=SpotLight3D.new();light.name="CagedLanternDownlight"
    light.position=origin;light.basis=Basis.looking_at(target-origin)
    light.light_color=Color(1.0,0.74,0.44);light.light_energy=1.65
    light.spot_angle=43.0;light.spot_range=5.1;light.spot_attenuation=1.1
    # Static lantern shafts and emissive glass provide the visual detail;
    # per-lantern realtime shadow maps are disproportionately costly on WebGL.
    light.shadow_enabled=false;light.shadow_bias=0.035
    add_child(light)
    # Avoid a second omni light competing with the lantern spotlight.
    _light_shaft(origin,target,1.10)

func _light_shaft(a: Vector3,b: Vector3,radius: float) -> void:
    if not mats.has("shaft"):
        var material=ShaderMaterial.new()
        material.shader=preload("res://modules/depots/depot_malinovka/art/light_shaft.gdshader")
        mats["shaft"]=material
    var y=(a-b).normalized()
    var x=Vector3.FORWARD.cross(y).normalized()
    var z=x.cross(y).normalized()
    var mesh=CylinderMesh.new()
    mesh.top_radius=0.035;mesh.bottom_radius=radius;mesh.height=a.distance_to(b)
    mesh.radial_segments=32;mesh.rings=8;mesh.cap_top=false;mesh.cap_bottom=false
    mesh.material=mats["shaft"]
    var node=MeshInstance3D.new();node.name="SoftLanternLightShaft"
    node.mesh=mesh;node.transform=Transform3D(Basis(x,y,z),(a+b)*0.5)
    node.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
    add_child(node)

func _stone_finishes() -> void:
    # Stone base courses and coping are discrete native blocks with recessed joints.
    for i in range(96):
        var z=(float(i)+0.5)*1.5
        _box(Vector3(0.08,0.68,1.49),Vector3(-3.884,0.26,z),"stone")
        _box(Vector3(0.08,0.68,1.49),Vector3(21.948,0.26,z),"stone")
        _box(Vector3(0.12,0.045,1.495),Vector3(-3.86,0.62,z),"steel")
        _box(Vector3(0.38,0.07,1.49),Vector3(-1.35,-0.035,z),"stone")
    for z in range(6,145,12):
        if z==18:continue
        for xx in layout.hall.column_rows:
            var x=float(xx)
            for side in [-1.0,1.0]:
                _box(Vector3(1.10,0.43,0.035),Vector3(x,0.145,float(z)+side*0.545),"stone")
                _box(Vector3(0.035,0.43,1.10),Vector3(x+side*0.545,0.145,float(z)),"stone")
            for h in [1.50,2.70,3.90,5.10,6.30]:
                for side in [-1.0,1.0]:
                    _instance("sphere",Vector3(0.032,0.032,0.008),Vector3(x+side*0.24,float(h),float(z)-0.427),"pit")
    for tx in layout.tracks:
        for side in [-1.0,1.0]:
            for z in range(36,144):
                _box(Vector3(0.16,0.03,0.32),Vector3(float(tx)+side*0.91,-0.04,float(z)),"steel")
                for dz in [-0.10,0.10]:
                    _instance("cylinder",Vector3(0.032,0.022,0.032),Vector3(float(tx)+side*0.91,-0.014,float(z)+float(dz)),"bolt")

func _turnout_point(from_x: float,to_x: float,t: float) -> Vector3:
    var ease=t*t*(3.0-2.0*t)
    return Vector3(lerpf(from_x,to_x,ease),0,3.0+t*28.0)

func _rail_piece(a: Vector3,b: Vector3,head_width: float=0.075) -> void:
    var direction=(b-a).normalized()
    var basis=Basis(Vector3.UP,atan2(direction.x,direction.z))
    var middle=(a+b)*0.5
    var length=a.distance_to(b)+0.003
    _instance("box",Vector3(0.13,0.027,length),middle+Vector3(0,-0.066,0),"steel",basis)
    _instance("box",Vector3(0.032,0.11,length),middle,"steel",basis)
    _instance("box",Vector3(head_width,0.040,length),middle+Vector3(0,0.067,0),"rail",basis)

func _turnouts() -> void:
    # Static maintenance crossovers, not a dispatch or moving-switch implementation.
    # A continuous concrete throat closes pit openings only in the first 34 metres.
    for tx in layout.tracks:
        _solid(Vector3(1.24,0.24,34),Vector3(float(tx),-0.20,17),"floor")
    for pair in range(3):
        var source=float(layout.tracks[pair]);var destination=float(layout.tracks[pair+1])
        for i in range(64):
            var t0=float(i)/64.0;var t1=float(i+1)/64.0
            var a=_turnout_point(source,destination,t0)
            var b=_turnout_point(source,destination,t1)
            var tangent=(b-a).normalized();var across=Vector3(tangent.z,0,-tangent.x)
            for side in [-1.0,1.0]:
                var taper=clampf(minf(t0+0.02,1.02-t1)*12.0,0.16,1.0)
                _rail_piece(a+across*side*0.762,b+across*side*0.762,0.075*taper)
        for i in range(48):
            var t=(float(i)+0.5)/48.0
            var p=_turnout_point(source,destination,t)
            var tangent=(_turnout_point(source,destination,minf(t+0.002,1.0))-_turnout_point(source,destination,maxf(t-0.002,0.0))).normalized()
            var across=Vector3(tangent.z,0,-tangent.x)
            var basis=Basis(Vector3.UP,atan2(tangent.x,tangent.z))
            _instance("box",Vector3(2.45,0.10,0.20),p+Vector3(0,-0.115,0),"pit",basis)
            for side in [-1.0,1.0]:
                var pad=p+across*side*0.762
                _instance("box",Vector3(0.28,0.025,0.24),pad+Vector3(0,-0.057,0),"steel",basis)
                for shift in [-0.12,0.12]:
                    _instance("cylinder",Vector3(0.032,0.022,0.032),pad+across*float(shift)+Vector3(0,-0.032,0),"bolt")
        # Paired wing/check rails at both crossings and tapered switch tongues.
        for data in [[source+0.762,12.55,1.0],[destination-0.762,21.45,-1.0]]:
            var x=float(data[0]);var z=float(data[1]);var sign=float(data[2])
            _rail_piece(Vector3(x,0,z-1.15),Vector3(x+sign*0.18,0,z),0.055)
            _rail_piece(Vector3(x+sign*0.18,0,z),Vector3(x+sign*0.40,0,z+1.15),0.055)
            _rail_piece(Vector3(x-sign*0.12,0,z-1.2),Vector3(x-sign*0.12,0,z+1.2),0.045)
        var drive=Vector3(source-1.85,0.08,5.6)
        _box(Vector3(0.45,0.18,0.62),drive,"fixture")
        for z in [4.8,5.4]:
            _rod(Vector3(source-1.55,-0.01,float(z)),Vector3(source+0.90,-0.01,float(z)),0.022,"steel")
        _rod(drive+Vector3(0,0.12,0),drive+Vector3(0,0.48,0),0.025,"steel")
        _box(Vector3(0.18,0.20,0.035),drive+Vector3(0,0.50,0),"yellow")

func _column_shell(x: float,z: float) -> void:
    # Separate chamfered faces receive local lights instead of one hall-wide material batch.
    var section=[Vector2(-0.385,-0.425),Vector2(0.385,-0.425),Vector2(0.425,-0.385),Vector2(0.425,0.385),Vector2(0.385,0.425),Vector2(-0.385,0.425),Vector2(-0.425,0.385),Vector2(-0.425,-0.385)]
    var st=SurfaceTool.new();st.begin(Mesh.PRIMITIVE_TRIANGLES)
    for i in range(section.size()):
        var a: Vector2=section[i]
        var b: Vector2=section[(i+1)%section.size()]
        var normal=Vector3(b.y-a.y,0,a.x-b.x).normalized()
        var points=[Vector3(a.x,-0.08,a.y),Vector3(b.x,-0.08,b.y),Vector3(b.x,7.07,b.y),Vector3(a.x,7.07,a.y)]
        for index in [0,1,2,0,2,3]:
            var p: Vector3=points[index]
            st.set_normal(normal);st.set_uv(Vector2(p.x+p.z,p.y));st.add_vertex(p)
    var mesh=st.commit();mesh.surface_set_material(0,mats["column"])
    var node=MeshInstance3D.new();node.name="ChamferedWarmConcreteColumn"
    node.mesh=mesh;node.position=Vector3(x,0,z)
    node.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_ON
    add_child(node)

func _structural_shadows() -> void:
    # Broad ceiling luminaires cast directional column/beam shadows across the aisles.
    for i in range(4):
        var z=20.0+float(i)*32.0
        var left=i%2==0
        var p=Vector3(6.6 if left else 17.8,6.78,z)
        if i%2==1:
            _box(Vector3(0.55,0.10,1.55),Vector3(p.x,6.99,z),"fixture")
            _box(Vector3(0.46,0.025,1.42),Vector3(p.x,6.925,z),"white_light")
        var target=Vector3(16.2 if left else 4.0,0.15,z+2.2)
        var lamp=SpotLight3D.new();lamp.name="CeilingStructuralShadowLight"
        lamp.position=p;lamp.basis=Basis.looking_at(target-p)
        lamp.light_color=Color(1.0,0.96,0.87);lamp.light_energy=3.6
        lamp.spot_angle=57.0;lamp.spot_range=15.0;lamp.spot_attenuation=0.85
        lamp.shadow_enabled=true;lamp.shadow_bias=0.025;lamp.shadow_normal_bias=0.12
        lamp.shadow_blur=0.6
        add_child(lamp)

func _wall_joints() -> void:
    # Cool cast wall panels contrast with the warmer fine-aggregate columns.
    for z in range(3,144,3):
        _box(Vector3(0.009,6.42,0.009),Vector3(21.996,3.89,float(z)),"pit")
        for h in [1.25,2.45,3.65,4.85,6.05]:
            for dz in [-0.14,0.14]:
                _instance("sphere",Vector3(0.010,0.025,0.025),Vector3(21.991,float(h),float(z)+float(dz)),"pit")
    for h in [1.20,2.40,3.60,4.80,6.00,7.20]:
        _box(Vector3(0.009,0.006,143.5),Vector3(21.995,float(h),72),"pit")
    for x in range(-3,22,3):
        _box(Vector3(0.009,6.45,0.009),Vector3(float(x),3.88,143.995),"pit")

func _ceiling_detail() -> void:
    # Concrete coffers: panel seams, slight edge recesses, bearing shadows and tie holes.
    for z in range(0,144,3):
        _box(Vector3(26.0,0.012,0.018),Vector3(9,7.592,float(z)),"pit")
    for x in [-2.0,3.8,9.4,15.0,20.0]:
        _box(Vector3(0.018,0.012,143.8),Vector3(float(x),7.592,72),"pit")
    for z in range(6,145,12):
        for x in range(-3,22,3):
            for dz in [-0.38,0.38]:
                _box(Vector3(0.09,0.035,0.05),Vector3(float(x),7.505,float(z)+float(dz)),"pit")
    # Shallow, dark beam/slab reveals are geometry and survive future mesh extraction.
    for z in range(6,145,12):
        for side in [-1.0,1.0]:
            _box(Vector3(25.8,0.035,0.022),Vector3(9,7.565,float(z)+side*0.35),"pit")
