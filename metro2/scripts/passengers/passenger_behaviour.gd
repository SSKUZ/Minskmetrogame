extends Node
## Calm, deterministic activities layered on the original passenger skeleton.
var agent: Node3D
var skeleton: Skeleton3D
var bones: Dictionary = {}
var age := 0.0
var phase := 0.0
var activity := 0
var blend := 0.0
var phone: Node3D
var leaflet: Node3D
var _next_activity := 0.0
var _activity_weight := 0.0
var _changing := false
var _gaze := 0.0

func setup(owner_agent: Node3D) -> void:
    agent=owner_agent
    skeleton=agent.skeleton
    phase=float(agent.id)*1.731
    activity=(agent.id+int(agent.id/4))%4
    _next_activity=8.0+float(agent.id%11)*1.3
    process_priority=35
    if skeleton==null: return
    for i in range(skeleton.get_bone_count()):
        var key := str(skeleton.get_bone_name(i)).get_slice(":",str(skeleton.get_bone_name(i)).get_slice_count(":")-1).to_lower()
        bones[key]=i
    phone=_prop("phone")
    leaflet=_prop("leaflet")

func _mat(color: Color) -> StandardMaterial3D:
    var m := StandardMaterial3D.new()
    m.albedo_color=color
    m.roughness=0.75
    return m

func _box(parent: Node3D,size: Vector3,p: Vector3,material: Material) -> void:
    var mesh := BoxMesh.new()
    mesh.size=size
    mesh.material=material
    var node := MeshInstance3D.new()
    node.mesh=mesh
    node.position=p
    parent.add_child(node)

func _prop(kind: String) -> Node3D:
    if not bones.has("righthand"): return null
    var attachment := BoneAttachment3D.new()
    attachment.bone_name=skeleton.get_bone_name(int(bones.get("righthand",0)))
    attachment.name="Passenger"+kind.capitalize()
    skeleton.add_child(attachment)
    var holder := Node3D.new()
    holder.name=kind.capitalize()+"WristProp"
    attachment.add_child(holder)
    if kind=="phone":
        _box(holder,Vector3(0.068,0.13,0.011),Vector3(0,0.065,-0.015),_mat(Color("#161c22")))
        _box(holder,Vector3(0.058,0.107,0.002),Vector3(0,0.067,-0.022),_mat(Color("#91b4c0")))
    else:
        _box(holder,Vector3(0.15,0.22,0.003),Vector3(0,0.10,-0.012),_mat(Color("#e4ded0")))
        for row in range(5): _box(holder,Vector3(0.11,0.005,0.001),Vector3(0,0.04+float(row)*0.025,-0.014),_mat(Color("#687789")))
    holder.hide()
    return holder

func _pose(name: String) -> Transform3D:
    return skeleton.get_bone_global_pose(int(bones[name]))

func _apply_bone(name: String,pose: Transform3D,weight: float=1.0) -> void:
    if bones.has(name): skeleton.set_bone_global_pose_override(int(bones[name]),pose,weight,true)

func _aim(pose: Transform3D,from: Vector3,to: Vector3) -> Transform3D:
    if from.length_squared()>0.00001 and to.length_squared()>0.00001:
        pose.basis=Basis(Quaternion(from.normalized(),to.normalized()))*pose.basis
    return pose

func _arm(side: String,target: Vector3,weight: float) -> void:
    var upper := side+"arm"
    var fore := side+"forearm"
    var hand := side+"hand"
    if not bones.has(upper) or not bones.has(fore) or not bones.has(hand): return
    var a := _pose(upper)
    var b := _pose(fore)
    var c := _pose(hand)
    var l1 := a.origin.distance_to(b.origin)
    var l2 := b.origin.distance_to(c.origin)
    var offset := target-a.origin
    var distance := clampf(offset.length(),absf(l1-l2)+0.015,l1+l2-0.012)
    var direction := offset.normalized()
    var bend := Vector3(-0.45 if side=="right" else 0.45,-0.8,0.3)
    bend=(bend-direction*bend.dot(direction)).normalized()
    var along := (l1*l1-l2*l2+distance*distance)/(2.0*distance)
    var elbow := a.origin+direction*along+bend*sqrt(maxf(0,l1*l1-along*along))
    var wrist := a.origin+direction*distance
    a=_aim(a,b.origin-a.origin,elbow-a.origin)
    var wrist_rotation := Quaternion((c.origin-b.origin).normalized(),(wrist-elbow).normalized())
    b=_aim(b,c.origin-b.origin,wrist-elbow)
    b.origin=elbow
    c.basis=Basis(wrist_rotation)*c.basis
    c.origin=wrist
    _apply_bone(upper,a,weight)
    _apply_bone(fore,b,weight)
    _apply_bone(hand,c,weight)

func _orient_prop(prop: Node3D) -> void:
    # Keep the long edge upright and the screen facing its owner's eyes.
    # BoneAttachment owns position; only the phone's local orientation changes.
    if prop==null or not bones.has("righthand") or not bones.has("head"):return
    skeleton.force_update_all_bone_transforms()
    var hand := _pose("righthand")
    var eye := _pose("head").origin+Vector3(0,0.07,0.04)
    var face := (eye-hand.origin-Vector3(0,0.065,0)).normalized()
    var right := Vector3.UP.cross(-face).normalized()
    if right.length_squared()<0.01:return
    var desired := Basis(right,(-face).cross(right).normalized(),-face)
    prop.basis=hand.basis.inverse()*desired

func _process(delta: float) -> void:
    if not is_instance_valid(agent) or skeleton==null:return
    var dt := minf(delta,0.1)
    age+=dt
    var calm: bool=agent.path.is_empty() and agent.state in ["seated","riding","waiting","queued","waitingNextTrain"]
    blend=move_toward(blend,1.0 if calm else 0.0,dt*1.8)
    if calm and age>=_next_activity:_changing=true
    _activity_weight=move_toward(_activity_weight,0.0 if _changing or not calm else 1.0,dt*1.6)
    if _changing and _activity_weight<=0.001:
        activity=(activity+1+int(agent.id/7)%3)%4
        _next_activity=age+12.0+float(agent.id%9)*1.7
        _changing=false
    skeleton.clear_bones_global_pose_override()
    var can_hold := bones.has("rightarm") and bones.has("rightforearm") and bones.has("righthand")
    var weight := blend*_activity_weight
    if phone!=null:phone.visible=calm and activity==1 and can_hold and weight>0.85
    if leaflet!=null:leaflet.visible=calm and activity==2 and can_hold and weight>0.85
    if is_instance_valid(agent.face):agent.face.set_expression(false,false)
    if blend<=0.001:
        agent.visual.rotation.y=move_toward(agent.visual.rotation.y,0.0,dt*0.8)
        return
    # Discard translation baked into idle/chair clips, keeping the seat/body anchor steady.
    if calm and bones.has("hips"):
        var hips := _pose("hips")
        hips.origin=skeleton.get_bone_global_rest(int(bones["hips"])).origin
        _apply_bone("hips",hips)
    skeleton.force_update_all_bone_transforms()
    var seated: bool=agent.state=="seated"
    var peer_reference: WeakRef=agent.get_meta("social_peer",null) as WeakRef
    var peer: Node3D=peer_reference.get_ref() as Node3D if peer_reference!=null else null
    var social := is_instance_valid(peer) and peer.space==agent.space and peer.path.is_empty() and peer.global_position.distance_squared_to(agent.global_position)<4.0
    var social_turn := 0.0
    if social:
        var direction: Vector3=agent.global_basis.inverse()*(peer.global_position-agent.global_position)
        social_turn=clampf(atan2(direction.x,direction.z),-0.8,0.8)
    var reading := activity in [1,2]
    var conversation := social and activity in [0,3]
    _gaze=lerpf(_gaze,social_turn if conversation else 0.0,1.0-exp(-dt*2.5))
    agent.visual.rotation.y=lerp_angle(agent.visual.rotation.y,0.0 if seated else _gaze*0.12,1.0-exp(-dt*3.0))
    if bones.has("spine2"):
        var torso := _pose("spine2")
        torso.basis=Basis(Vector3.UP,_gaze*0.12)*torso.basis
        _apply_bone("spine2",torso,blend)
    if bones.has("head"):
        var head := _pose("head")
        head.basis=Basis(Vector3.UP,_gaze*0.7)*head.basis*Basis(Vector3.RIGHT,0.10*weight if reading else 0.0)
        _apply_bone("head",head,blend)
    skeleton.force_update_all_bone_transforms()
    if reading and can_hold:
        var shoulder := _pose("rightarm").origin
        var head := _pose("head").origin if bones.has("head") else shoulder+Vector3(0,0.20,0)
        var target := Vector3(shoulder.x*0.85,head.y-0.18,head.z+0.28)
        _arm("right",target,weight)
        _orient_prop(phone if activity==1 else leaflet)
    elif conversation and activity==3 and can_hold:
        # A small open-arm gesture, never two hands clamped round one object.
        var shoulder := _pose("rightarm").origin
        _arm("right",shoulder+Vector3(-0.12,-0.30,0.18),weight*0.6)
    if not seated and agent.space=="train" and is_instance_valid(agent.car) and agent.slot.has("grip"):
        var world: Vector3=agent.car.to_global(agent.slot["grip"])
        _arm("left",skeleton.to_local(world),blend)
    if is_instance_valid(agent.face):
        # Partners take turns; movement represents conversation, not synthesized audio.
        var speaking := conversation and sin(age*0.55+float(agent.group_id)*0.8)*(1.0 if agent.id%2==0 else -1.0)>0.2
        agent.face.set_expression(speaking,conversation and activity==0)
