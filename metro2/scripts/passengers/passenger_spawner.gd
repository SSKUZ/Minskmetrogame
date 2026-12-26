extends RefCounted
const Agent = preload("res://scripts/passengers/passenger_agent.gd")
const LIBRARY := "res://assets/passengers/manifest.json"
# Explicit original resources let the existing pack planner retain every model.
const MODELS := ["res://assets/passengers/boy-low.glb","res://assets/passengers/elder-man-low.glb","res://assets/passengers/elder-woman-low.glb","res://assets/passengers/girl-low.glb","res://assets/passengers/man-casual-low.glb","res://assets/passengers/man-hoodie-low.glb","res://assets/passengers/man-jacket-low.glb","res://assets/passengers/man-shirt-low.glb","res://assets/passengers/woman-coat-low.glb","res://assets/passengers/woman-longhair-low.glb","res://assets/passengers/woman-skirt-low.glb","res://assets/passengers/woman-suit-low.glb"]
var cache: Dictionary = {}

func spawn(parent: Node3D,count: int,navigation: RefCounted,available_doors: Array) -> Array:
    var result: Array=[]
    for i in count: result.append(spawn_one(parent,i,count,navigation,available_doors))
    finish_groups(result)
    return result

var _variants: Array = []

func spawn_one(parent: Node3D,i: int,count: int,navigation: RefCounted,available_doors: Array,stable_id: int=-1) -> Node3D:
    if _variants.is_empty():
        var manifest: Dictionary=JSON.parse_string(FileAccess.get_file_as_string(LIBRARY))
        _variants=manifest.models.filter(func(m):return str(m.file).ends_with("-low.glb"))
    var variants: Array=_variants
    var filename: String=variants[i%variants.size()].file
    if not cache.has(filename): cache[filename]=load("res:/" + "/assets/passengers/"+filename)
    var a: Node3D=create_passenger(parent,cache[filename],stable_id if stable_id>=0 else i,filename)
    # Adjacent companions share a door and remain together in one car.
    # Each eight-person sequence has singles, one pair and one trio.
    var group_slot: int=i%8
    var group_start: int=i
    a.group_id=-1
    if group_slot in [1,2]:
        group_start=i-group_slot+1
        a.group_id=group_start
    elif group_slot in [4,5,6]:
        group_start=i-group_slot+4
        a.group_id=group_start
    var companion: int=i-group_start
    var z: float=lerpf(navigation.platform.position.y+2.0,navigation.platform.end.y-2.0,float(group_start)/maxf(1,count-1))+float(companion)*.66
    var edge: float=-1.0 if group_start%2==0 else 1.0
    var inward: float=1.30 if group_start%3!=0 else 3.20
    var x: float=navigation.platform.get_center().x+edge*(navigation.platform.size.x*.5-inward)
    var point:=Vector3(x+float(companion%2)*.42,navigation.height,z)
    a.rotation.y=float((i*7)%16)*TAU/16.0
    point=navigation.free_point(point)
    a.position=point
    return a

func create_passenger(parent: Node3D,scene: PackedScene,person_id: int,filename: String) -> Node3D:
    var person=Agent.new()
    person.name="Passenger%02d"%person_id
    parent.add_child(person)
    person.set_meta("passenger_model",filename)
    person.set_meta("passenger_child",filename.begins_with("boy-") or filename.begins_with("girl-"))
    person.setup(scene,person_id)
    return person

func finish_groups(result: Array) -> void:
    for a in result:
        if a.group_id<0: continue
        var companions: Array=result.filter(func(b):return b.group_id==a.group_id)
        var slowest: float=a.walk_speed
        for b in companions: slowest=minf(slowest,b.walk_speed)
        for b in companions:
            b.walk_speed=slowest
            for peer in companions:
                if peer!=b:
                    b.set_meta("social_peer",weakref(peer))
                    var offset: Vector3=peer.position-b.position
                    if offset.length_squared()>.04: b.rotation.y=atan2(offset.x,offset.z)
                    break
