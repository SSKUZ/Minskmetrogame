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

    for id in ["concrete","beam"]:
        var finish: StandardMaterial3D=mats[id]
        finish.albedo_texture=preload("res://modules/depots/depot_malinovka/art/concrete.svg")
        finish.uv1_triplanar=true;finish.uv1_world_triplanar=true
        finish.uv1_scale=Vector3(0.7,0.7,0.7)
    var floor_finish: StandardMaterial3D=mats["floor"]
    floor_finish.albedo_texture=preload("res://modules/depots/depot_malinovka/art/floor.svg")
    floor_finish.uv1_triplanar=true;floor_finish.uv1_world_triplanar=true
    floor_finish.uv1_scale=Vector3(0.5,0.5,0.5)

func _instance(kind: String,size: Vector3,p: Vector3,material: String,basis: Basis=Basis.IDENTITY) -> void:
    var key=kind+":"+material
    if not batches.has(key):batches[key]={"kind":kind,"material":material,"poses":[]}
    batches[key].poses.append(Transform3D(basis*Basis.from_scale(size),p))

func _box(size: Vector3,p: Vector3,material: String) -> void:
    _instance("box",size,p,material)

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
    _solid(Vector3(0.35,9.6,144),Vector3(22.175,3.0,72),"concrete")
    _solid(Vector3(26.7,0.28,144.5),Vector3(9,7.74,72),"beam")
    _solid(Vector3(26.7,9.6,0.35),Vector3(9,3.0,144.175),"concrete")
    # Individual brick courses use instancing; no dependency on another module's art.
    for row in range(25):
        for j in range(288):
            var z=(float(j)+0.5)*0.50+(0.25 if row%2==1 else 0.0)
            if z>143.99:continue
            _box(Vector3(0.035,0.185,0.48),Vector3(-3.983,0.10+float(row)*0.20,z),"brick%d" % ((j*7+row*11)%3))
    for z in range(6,145,12):
        _box(Vector3(26,0.55,0.65),Vector3(9,7.24,float(z)),"beam")
        for x in layout.hall.column_rows:
            var xx=float(x)
            _solid(Vector3(0.85,7.15,0.85),Vector3(xx,3.495,float(z)),"concrete")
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
            for dz in [-1.25,1.25]:_rod(Vector3(x,7.04,float(z)+dz),Vector3(x,7.60,float(z)+dz),0.012,"steel")
    for z in range(10,140,16):
        for x in [1.0,14.0]:_light(Vector3(float(x),6.55,float(z)),2.0,18.0)
    for x in [0.992,6.6,12.2,17.8]:
        _box(Vector3(3.55,4.4,0.12),Vector3(float(x),2.12,143.94),"steel")
        for y in range(15):_box(Vector3(3.48,0.012,0.018),Vector3(float(x),0.20+float(y)*0.27,143.865),"pit")
        for dx in [-0.95,-0.32,0.32,0.95]:_box(Vector3(0.58,0.38,0.025),Vector3(float(x)+float(dx),2.65,143.855),"glass_glint")
    _label("ДЕПО МАЛИНОВКА",Vector3(8.7,5.25,143.90),PI,0.016)
    _label("ПОДЗЕМНЫЙ ОТСТОЙ · СЛУЖЕБНАЯ ЗОНА",Vector3(8.7,4.70,143.89),PI,0.007)

func _hazard(x: float,z: float) -> void:
    # Narrow native diagonal paint strips sit on a contrasting waist band.
    for side in [-1.0,1.0]:
        _box(Vector3(0.858,0.64,0.008),Vector3(x,0.83,z+side*0.43),"dark")
        for i in range(5):
            _instance("box",Vector3(0.10,0.62,0.009),Vector3(x-0.31+float(i)*0.155,0.83,z+side*0.436),"yellow",Basis(Vector3.FORWARD,-0.30))
        _box(Vector3(0.008,0.64,0.858),Vector3(x+side*0.43,0.83,z),"yellow")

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
            _box(Vector3(0.09,0.11,136),Vector3(x+side*1.52,0.20,70),"steel")
            _box(Vector3(0.21,0.045,136),Vector3(x+side*1.52,0.29,70),"pit")
            for z in range(4,138,3):_instance("cylinder",Vector3(0.10,0.15,0.10),Vector3(x+side*1.52,0.08,float(z)),"cream")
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
    _label("МАЛИНОВКА · ДЕПО",Vector3(x,5.25,0.04),PI,0.009)

func _guard(a: Vector3,b: Vector3) -> void:
    var count=maxi(1,int(ceilf(a.distance_to(b)/1.8)))
    for i in range(count+1):
        var p=a.lerp(b,float(i)/float(count))
        _rod(p,p+Vector3.UP*0.98,0.026,"yellow")
        _box(Vector3(0.13,0.025,0.13),p+Vector3.UP*0.0125,"steel")
    for h in [0.45,0.98]:_rod(a+Vector3.UP*float(h),b+Vector3.UP*float(h),0.024,"yellow")

func _services() -> void:
    for z in range(4,142,8):
        _rod(Vector3(-3.75,2.55,float(z)),Vector3(-3.24,2.55,float(z)),0.023,"steel")
        _instance("sphere",Vector3(0.18,0.34,0.18),Vector3(-3.23,2.45,float(z)),"warm_light")
        for dx in [-0.10,0.10]:_rod(Vector3(-3.23+float(dx),2.24,float(z)),Vector3(-3.23+float(dx),2.66,float(z)),0.009,"steel")
        _light(Vector3(-3.0,2.45,float(z)),0.24,4.5,true)
    for h in [1.0,1.18,3.75,4.0,4.2]:_rod(Vector3(-3.80,float(h),0),Vector3(-3.80,float(h),144),0.035,"steel")
    for x in [3.8,9.4,15.0]:
        for dx in [-0.28,0.28]:_box(Vector3(0.045,0.13,140),Vector3(float(x)+float(dx),6.65,72),"steel")
        for z in range(2,143):_box(Vector3(0.56,0.025,0.035),Vector3(float(x),6.62,float(z)),"steel")
        for dx in [-0.16,-0.05,0.08,0.18]:_rod(Vector3(float(x)+float(dx),6.70,2),Vector3(float(x)+float(dx),6.70,142),0.014,"dark")
    for tx in [6.6,12.2,17.8]:
        for side in [-1.0,1.0]:_guard(Vector3(float(tx)+side*1.72,-0.07,24),Vector3(float(tx)+side*1.72,-0.07,126))
    for z in [18.0,54.0,90.0,126.0]:
        _box(Vector3(0.42,0.72,0.20),Vector3(3.8,1.9,float(z)+0.55),"red")
        _label("ПК",Vector3(3.8,2.02,float(z)+0.66),0.0,0.004)
        _box(Vector3(0.65,1.25,0.40),Vector3(21.3,0.55,float(z)),"steel")
        _box(Vector3(0.56,1.10,0.02),Vector3(21.3,0.57,float(z)-0.21),"beam")
        _label("ОТКЛЮЧЕНО",Vector3(21.3,0.95,float(z)-0.235),PI,0.002)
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
        var node=MultiMeshInstance3D.new();node.name="Depot_"+key.replace(":","_");node.multimesh=mm;add_child(node)
    batches.clear()
