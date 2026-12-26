extends Node
## Calm, deterministic activities layered on the original passenger skeleton.
var agent: Node3D
var skeleton: Skeleton3D
var bones: Dictionary = {}
var age := 0.0
var phase := 0.0
var activity := 0
var blend := 0.0
var activity_blend := 0.0
var phone: Node3D
var _active := false
var _next_activity := 0.0
var _forced_activity := -1
var _is_child := false
var _activity_turn := 0
var _grip_meshes: Array[MeshInstance3D] = []

func setup(owner_agent: Node3D) -> void:
    agent=owner_agent
    skeleton=agent.skeleton
    phase=float(agent.id)*1.731
    activity=[0,1,3][(agent.id+int(agent.id/4))%3]
    _next_activity=8.0+float(agent.id%11)*1.3
    _is_child=bool(agent.get_meta("passenger_child",false))
    process_priority=35
    if skeleton==null: return
    for i in range(skeleton.get_bone_count()):
        var key := str(skeleton.get_bone_name(i)).get_slice(":",str(skeleton.get_bone_name(i)).get_slice_count(":")-1).to_lower()
        bones[key]=i
    phone=_phone_prop()
    for node in agent.visual.find_children("*","MeshInstance3D",true,false):
        var mesh: MeshInstance3D=node as MeshInstance3D
        if mesh.find_blend_shape_by_name("PhoneGrip")>=0: _grip_meshes.append(mesh)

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

func _phone_prop() -> Node3D:
    if not bones.has("righthand"): return null
    var attachment := BoneAttachment3D.new()
    attachment.bone_name=skeleton.get_bone_name(int(bones.get("righthand",0)))
    attachment.name="PassengerPhone"
    skeleton.add_child(attachment)
    # Native fingers extend along +Y; retain the palm-local handset contact.
    var handset := Node3D.new()
    handset.name="Handset"
    handset.position=Vector3(-.035,.098,-.006)
    attachment.add_child(handset)
    _box(handset,Vector3(0.011,0.13,0.068),Vector3.ZERO,_mat(Color("#161c22")))
    _box(handset,Vector3(0.002,0.107,0.058),Vector3(-.0065,.001,0),_mat(Color("#91b4c0")))
    attachment.hide()
    return attachment

func _pose(name: String) -> Transform3D:
    return skeleton.get_bone_global_pose(int(bones[name]))

func _apply_bone(name: String,pose: Transform3D,weight: float=1.0) -> void:
    if bones.has(name): skeleton.set_bone_global_pose_override(int(bones[name]),pose,weight,true)

func _aim(pose: Transform3D,from: Vector3,to: Vector3) -> Transform3D:
    if from.length_squared()>0.00001 and to.length_squared()>0.00001:
        pose.basis=Basis(Quaternion(from.normalized(),to.normalized()))*pose.basis
    return pose

func _arm(side: String,target: Vector3,weight: float,elbow_degrees: float=-1.0) -> void:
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
    if elbow_degrees>=0.0:
        # Set the internal elbow angle from the actual upper/forearm lengths.
        distance=sqrt(maxf(0.0,l1*l1+l2*l2-2.0*l1*l2*cos(deg_to_rad(elbow_degrees))))
    var direction := offset.normalized()
    # Keep the elbow outside the torso. A shared centre bend was the source of
    # the handcuff-like pose visible on models with narrow shoulders.
    var bend := Vector3(-0.12 if side=="right" else 0.12,-1.0,-0.18)
    bend=(bend-direction*bend.dot(direction)).normalized()
    var along := (l1*l1-l2*l2+distance*distance)/(2.0*distance)
    var elbow := a.origin+direction*along+bend*sqrt(maxf(0,l1*l1-along*along))
    var wrist := a.origin+direction*distance
    var upper_delta: Basis=Basis(Quaternion((b.origin-a.origin).normalized(),(elbow-a.origin).normalized()))
    var lower_delta: Basis=Basis(Quaternion((c.origin-b.origin).normalized(),(wrist-elbow).normalized()))
    a.basis=upper_delta*a.basis
    b.basis=lower_delta*b.basis
    c.basis=lower_delta*c.basis
    b.origin=elbow
    c.origin=wrist
    _apply_bone(upper,a,weight)
    _apply_bone(fore,b,weight)
    _apply_bone(hand,c,weight)
    skeleton.force_update_all_bone_transforms()

func _reading_wrist(weight: float) -> void:
    var hand: Transform3D=_pose("righthand")
    var forearm: Transform3D=_pose("rightforearm")
    var fingers: Vector3=(hand.origin-forearm.origin).normalized()
    # Native +Y follows the fingers, exactly along the forearm.
    # Rotate the palm around this axis without flexing the wrist.
    var face: Vector3=_reading_eye()
    var normal: Vector3=face-hand.origin
    normal=(normal-fingers*normal.dot(fingers)).normalized()
    if normal.length_squared()<.001: return
    var across: Vector3=(-normal).cross(fingers).normalized()
    hand.basis=Basis(-normal,fingers,across).orthonormalized()
    _apply_bone("righthand",hand,weight)

func _reading_eye() -> Vector3:
    if not bones.has("head"): return _pose("rightarm").origin+Vector3(0,.30,0)
    var head: Transform3D=_pose("head")
    var rest: Transform3D=skeleton.get_bone_global_rest(int(bones["head"]))
    return head.origin+head.basis*(rest.basis.inverse()*Vector3(0,.08,.07))

func _look_at_phone(weight: float) -> void:
    if phone==null: return
    var handset: Node3D=phone.get_node("Handset") as Node3D
    var hand: Transform3D=_pose("righthand")
    var centre: Vector3=hand*handset.position
    # A small prop-only adjustment finishes screen alignment without bending
    # the wrist to force the phone upright or moving it away from the palm.
    var toward_face: Vector3=(hand.basis.inverse()*(_reading_eye()-centre)).normalized()
    var screen_angle: float=Vector3.LEFT.angle_to(toward_face)
    var screen_turn: Quaternion=Quaternion(Vector3.LEFT,toward_face)
    handset.basis=Basis(Quaternion.IDENTITY.slerp(screen_turn,minf(1.0,.20/maxf(screen_angle,.001))))
    if not bones.has("head"): return
    var head: Transform3D=_pose("head")
    var rest: Transform3D=skeleton.get_bone_global_rest(int(bones["head"]))
    var forward: Vector3=(head.basis*(rest.basis.inverse()*Vector3(0,0,1))).normalized()
    var sight: Vector3=(centre-_reading_eye()).normalized()
    var angle: float=forward.angle_to(sight)
    var turn: Quaternion=Quaternion(forward,sight)
    head.basis=Basis(Quaternion.IDENTITY.slerp(turn,minf(1.0,.70/maxf(angle,.001))))*head.basis
    _apply_bone("head",head,weight)

func _hand_pose(side: String, euler: Vector3, weight: float) -> void:
    var key: String=side+"hand"
    if not bones.has(key): return
    var hand: Transform3D=_pose(key)
    hand.basis=hand.basis*Basis.from_euler(euler)
    _apply_bone(key,hand,weight)

func request_activity(next: int) -> void:
    _forced_activity=next if next in [0,1,3] else 0
    activity=_forced_activity
    _next_activity=INF

func release_activity() -> void:
    _forced_activity=-1
    _next_activity=age+7.0+float(abs(agent.id)%7)

var _settled_onboard: bool=false

func _process(delta: float) -> void:
    if not is_instance_valid(agent) or skeleton==null: return
    if agent.space=="train" and agent.path.is_empty() and agent.state in ["riding","seated"]:
        if not _settled_onboard:
            skeleton.clear_bones_global_pose_override()
            agent.visual.rotation=Vector3.ZERO
            if phone!=null: phone.hide()
            for mesh in _grip_meshes:
                mesh.set_blend_shape_value(mesh.find_blend_shape_by_name("PhoneGrip"),0.0)
            blend=0.0
            activity_blend=0.0
            _settled_onboard=true
        return
    _settled_onboard=false
    age+=minf(delta,0.1)
    var calm: bool=agent.path.is_empty() and agent.state in ["seated","riding","waiting","queued","waitingNextTrain"]
    blend=move_toward(blend,1.0 if calm else 0.0,delta*1.8)
    skeleton.clear_bones_global_pose_override()
    var can_hold: bool=bones.has("rightarm") and bones.has("rightforearm") and bones.has("righthand")
    var phone_target: float=1.0 if calm and activity==1 and can_hold else 0.0
    activity_blend=move_toward(activity_blend,phone_target,delta*1.35)
    for mesh in _grip_meshes:
        mesh.set_blend_shape_value(mesh.find_blend_shape_by_name("PhoneGrip"),activity_blend)
    # The prop stays attached to the hand during both transitions. It appears
    # only after the hand reaches the pocket/chest path and disappears after
    # the return motion, never as an object floating in front of the torso.
    if phone!=null: phone.visible=activity_blend>.16 and can_hold
    if blend<=0.001:
        agent.visual.rotation.y=move_toward(agent.visual.rotation.y,0.0,delta*0.8)
        _active=false
        return
    skeleton.force_update_all_bone_transforms()
    var seated: bool=agent.state=="seated"
    if calm and _forced_activity<0 and age>=_next_activity:
        # Always return through neutral waiting before choosing the phone or
        # conversation. This gives the phone arm time to lower completely.
        if activity==0:
            activity=[1,3][(abs(agent.id)+_activity_turn)%2]
            _activity_turn+=1
        else:
            activity=0
        # Children retain shorter, quieter actions and do not mirror the adult
        # timing pattern. Adults periodically check the phone rather than
        # holding it forever.
        _next_activity=age+(8.0+float(agent.id%5)*1.3 if _is_child else 12.0+float(agent.id%9)*1.7)
    var social_turn := 0.0
    var peer_reference: WeakRef=agent.get_meta("social_peer",null) as WeakRef
    var peer: Node3D=peer_reference.get_ref() as Node3D if peer_reference!=null else null
    var social_active: bool=activity==3 and is_instance_valid(peer) and peer.space==agent.space and peer.path.is_empty() and peer.global_position.distance_squared_to(agent.global_position)<9.0
    if social_active:
        var direction: Vector3=agent.global_basis.inverse()*(peer.global_position-agent.global_position)
        social_turn=clampf(atan2(direction.x,direction.z),-0.55,0.55)
    # The seat and feet remain anchored. Conversation is a restrained upper
    # body turn; there is no continuous whole-body oscillation.
    agent.visual.rotation.y=0.0 if seated else social_turn*.10*blend
    var torso := _pose("spine2") if bones.has("spine2") else Transform3D.IDENTITY
    var reading: bool=activity_blend>.02
    if bones.has("spine2"):
        var turn: float=social_turn*.12 if social_active and not reading else 0.0
        torso.basis=Basis(Vector3.UP,turn)*torso.basis
        _apply_bone("spine2",torso,blend)
    if bones.has("head") and not reading:
        var head := _pose("head")
        var idle_glance: float=sin(age*.17+phase)*(.035 if _is_child else .07)
        var glance: float=social_turn*.72 if social_active else idle_glance
        head.basis=head.basis*Basis.from_euler(Vector3(0.0,glance,0.0))
        _apply_bone("head",head,blend)
    if reading and can_hold:
        var shoulder: Vector3=_pose("rightarm").origin
        var upper_length: float=shoulder.distance_to(_pose("rightforearm").origin)
        var fore_length: float=_pose("rightforearm").origin.distance_to(_pose("righthand").origin)
        var face_x: float=_reading_eye().x
        # Bring the palm toward the face's centre line, accounting for
        # the handset extending past the wrist along the straight hand.
        var wrist_x: float=lerpf(shoulder.x,face_x,fore_length/(fore_length+.098))
        var drop: float=upper_length*.80
        var lateral: float=wrist_x-shoulder.x
        var reach: float=sqrt(maxf(.0001,upper_length*upper_length+fore_length*fore_length-lateral*lateral-drop*drop))
        var target: Vector3=Vector3(wrist_x,shoulder.y-drop,shoulder.z+reach)
        _arm("right",target,blend*activity_blend,90.0)
        _reading_wrist(blend*activity_blend)
        skeleton.force_update_all_bone_transforms()
        _look_at_phone(blend*activity_blend)
    if social_active and not reading and bones.has("rightarm"):
        var shoulder: Vector3=_pose("rightarm").origin
        var gesture: float=.5+.5*sin(age*1.05+phase)
        _arm("right",shoulder+Vector3(-.10,-.27,.09+gesture*.035),blend*.22)
    if not seated and agent.space=="train" and is_instance_valid(agent.car) and agent.slot.has("grip"):
        # The reserved slot supplies a real car-local grip on the handrail.
        var world: Vector3=agent.car.to_global(agent.slot.grip)
        var grip := skeleton.to_local(world)
        _arm("left",grip,blend)
        _hand_pose("left",Vector3(0,0,.18),blend)
    _active=true
