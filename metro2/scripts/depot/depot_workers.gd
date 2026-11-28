extends Node3D
## Purposeful maintenance rounds in the existing hall's clear pedestrian corridors.
const Pose = preload("res://scripts/passengers/passenger_behaviour.gd")
const Animator = preload("res://scripts/passengers/passenger_animation.gd")
const Face = preload("res://scripts/passengers/passenger_face.gd")
const Garment = preload("res://scripts/depot/worker_vest.gd")
const Route = preload("res://scripts/depot/route_profile.gd")
var workers: Array[Dictionary] = []
var steel: StandardMaterial3D
var rubber: StandardMaterial3D
var blue: StandardMaterial3D
var paper: StandardMaterial3D

func _mat(color: Color,metal: float=0.0) -> StandardMaterial3D:
    var m := StandardMaterial3D.new()
    m.albedo_color=color
    m.metallic=metal
    m.roughness=0.75
    return m

func _box(parent: Node3D,size: Vector3,p: Vector3,m: Material) -> MeshInstance3D:
    var mesh := BoxMesh.new()
    mesh.size=size
    mesh.material=m
    var node := MeshInstance3D.new()
    node.mesh=mesh
    node.position=p
    parent.add_child(node)
    return node

func _task(point: Vector3,look: Vector3,kind: String,duration: float) -> Dictionary:
    return {"point":point,"look":look,"kind":kind,"duration":duration}

func _cart(point: Vector3) -> Node3D:
    var cart := Node3D.new()
    cart.name="MaintenanceToolCart"
    cart.position=point
    add_child(cart)
    _box(cart,Vector3(0.44,0.045,0.68),Vector3(0,1.08,0),steel)
    _box(cart,Vector3(0.40,0.04,0.60),Vector3(0,0.24,0),blue)
    for x in [-0.17,0.17]:
        for z in [-0.25,0.25]:
            _box(cart,Vector3(0.025,0.97,0.025),Vector3(x,0.575,z),steel)
            var wheel := CylinderMesh.new()
            wheel.top_radius=0.06
            wheel.bottom_radius=0.06
            wheel.height=0.035
            wheel.radial_segments=12
            wheel.material=rubber
            var node := MeshInstance3D.new()
            node.mesh=wheel
            node.rotation.z=PI*0.5
            node.position=Vector3(x,0.045,z)
            cart.add_child(node)
    _box(cart,Vector3(0.24,0.14,0.31),Vector3(0.05,1.17,0.09),blue)
    # An open, shallow tool tray, lid and a few identifiable hand tools.
    _box(cart,Vector3(0.25,0.015,0.32),Vector3(0.05,1.32,0.25),blue).rotation.x=-0.65
    _box(cart,Vector3(0.035,0.014,0.21),Vector3(-0.12,1.112,-0.12),steel)
    _box(cart,Vector3(0.085,0.015,0.045),Vector3(-0.12,1.114,-0.23),steel)
    _box(cart,Vector3(0.025,0.018,0.18),Vector3(-0.04,1.112,-0.14),rubber)
    _box(cart,Vector3(0.014,0.014,0.10),Vector3(-0.04,1.112,-0.25),steel)
    return cart

func _hand_tool(skeleton: Skeleton3D,bones: Dictionary,kind: int) -> Node3D:
    if not bones.has("righthand"):return null
    var hand := BoneAttachment3D.new()
    hand.name="MaintenanceHandTool"
    hand.bone_name=skeleton.get_bone_name(int(bones.righthand))
    skeleton.add_child(hand)
    if kind==0:
        _box(hand,Vector3(0.025,0.22,0.014),Vector3(0,0.085,0),steel)
        _box(hand,Vector3(0.07,0.045,0.018),Vector3(0,0.205,0),steel)
    elif kind==1:
        _box(hand,Vector3(0.045,0.14,0.045),Vector3(0,0.05,0),rubber)
        _box(hand,Vector3(0.062,0.03,0.062),Vector3(0,0.13,0),steel)
    else:
        _box(hand,Vector3(0.16,0.23,0.012),Vector3(0,0.10,-0.01),blue)
        _box(hand,Vector3(0.14,0.20,0.002),Vector3(0,0.10,-0.018),paper)
    hand.hide()
    return hand

func _ready() -> void:
    process_priority=35
    steel=_mat(Color("#737c80"),0.65)
    rubber=_mat(Color("#303637"))
    blue=_mat(Color("#3c6272"),0.15)
    paper=_mat(Color("#e1ddcd"))
    var files := ["res://assets/passengers/man-casual-low.glb","res://assets/passengers/man-shirt-low.glb"]
    # Inner lanes bypass the hall's columns at +/-8.1 m and all inspection pits.
    var lanes := [-15.9,-8.8,8.8,15.9]
    for i in range(8):
        var scene := load(files[i%2]) as PackedScene
        if scene==null:continue
        var lane: float=lanes[i%4]
        var side := signf(lane)
        var outer := absf(lane)>12.0
        var start := 425.0 if i<4 else 482.0
        var x := Route.CENTER_X+lane
        var cart_side := side if outer else -side
        var home := Vector3(x,5.735,start)
        var cart := _cart(home+Vector3(cart_side*0.56,0,0))
        var root := Node3D.new()
        root.name="TrackWorker%02d"%(i+1)
        root.position=home
        root.rotation.y=atan2(cart_side,0.0)
        add_child(root)
        var visual := scene.instantiate() as Node3D
        root.add_child(visual)
        var animator := Animator.new()
        animator.setup(visual,100+i)
        animator.play("Idle")
        var skeleton: Skeleton3D
        for node in visual.find_children("*","Skeleton3D",true,false):skeleton=node;break
        if skeleton==null:
            root.queue_free()
            continue
        var pose := Pose.new()
        root.add_child(pose)
        pose.set_process(false)
        pose.skeleton=skeleton
        for bone_id in range(skeleton.get_bone_count()):
            var name := str(skeleton.get_bone_name(bone_id))
            pose.bones[name.get_slice(":",name.get_slice_count(":")-1).to_lower()]=bone_id
        Garment.fit(visual,skeleton,pose.bones)
        var face := Face.new()
        root.add_child(face)
        face.setup(visual,skeleton,100+i)
        var tool := _hand_tool(skeleton,pose.bones,i%3)
        var tasks: Array=[_task(home,cart.position,"tools",7.0+float(i%3)*2.0)]
        if outer:
            var z := 433.0 if i<4 else 497.0
            var turn := Vector3(x,home.y,z)
            var cabinet := Vector3(Route.CENTER_X+side*17.15,home.y,z)
            tasks.append(_task(turn,turn+Vector3(side,0,0),"waypoint",0))
            tasks.append(_task(cabinet,cabinet+Vector3(side,0,0),"cabinet",8.0+float(i%3)))
            tasks.append(_task(turn,home,"waypoint",0))
        var inspect := Vector3(x,home.y,start+25.0)
        tasks.append(_task(inspect,Vector3(Route.CENTER_X+side*10.8,home.y,inspect.z),"inspect",6.0+float(i%4)))
        tasks.append(_task(home,cart.position,"pause",3.0))
        var hips: int=int(pose.bones.get("hips",-1))
        var pelvis := skeleton.get_bone_global_rest(hips).origin if hips>=0 else Vector3.ZERO
        workers.append({"root":root,"visual":visual,"animator":animator,"skeleton":skeleton,"pose":pose,"face":face,"tool":tool,"cart":cart,
            "tasks":tasks,"task":0,"mode":"turn","remaining":0.0,"task_age":0.0,"blend":0.0,"id":i,"hips":hips,"pelvis":pelvis,"speed":0.68+float(i%3)*0.045})

func _process(delta: float) -> void:
    var dt := minf(delta,0.1)
    for w in workers:
        var root: Node3D=w.root
        var animator: RefCounted=w.animator
        var skeleton: Skeleton3D=w.skeleton
        var pose: Node=w.pose
        var task: Dictionary=w.tasks[w.task]
        var target: Vector3=task.point
        var direction: Vector3=target-root.position if w.mode=="walk" else (task.look as Vector3)-root.position
        var heading := atan2(direction.x,direction.z) if direction.length_squared()>0.0001 else root.rotation.y
        root.rotation.y=lerp_angle(root.rotation.y,heading,1.0-exp(-dt*3.0))
        var moving := false
        if w.mode=="walk":
            var distance := root.position.distance_to(target)
            if distance<0.012:
                root.position=target
                w.mode="turn"
            elif absf(angle_difference(root.rotation.y,heading))<0.35 and float(w.blend)<0.03:
                root.position=root.position.move_toward(target,float(w.speed)*dt)
                moving=true
        elif w.mode=="turn":
            if absf(angle_difference(root.rotation.y,heading))<0.035:
                w.mode="task"
                w.remaining=task.duration
                w.task_age=0.0
        elif w.mode=="task":
            w.remaining=float(w.remaining)-dt
            w.task_age=float(w.task_age)+dt
            if float(w.remaining)<=0.0:w.mode="release"
        elif float(w.blend)<=0.001:
            w.task=(int(w.task)+1)%w.tasks.size()
            w.mode="walk"
        if moving:
            animator.play("Walk")
            if animator.player!=null:animator.player.speed_scale=float(w.speed)/1.1
        else:animator.play("Idle")
        skeleton.clear_bones_global_pose_override()
        skeleton.force_update_all_bone_transforms()
        # Root motion belongs to the route, never to the imported clip.
        if int(w.hips)>=0:
            var pelvis := skeleton.get_bone_global_pose(int(w.hips))
            if not moving:
                pelvis.origin=w.pelvis
                skeleton.set_bone_global_pose_override(int(w.hips),pelvis,1.0,true)
            var visual: Node3D=w.visual
            var local: Vector3=skeleton.transform*pelvis.origin
            var rest: Vector3=skeleton.transform*(w.pelvis as Vector3)
            visual.position.x=-(local.x-rest.x)
            visual.position.z=-(local.z-rest.z)
        var working: bool=w.mode=="task" and str(task.kind) in ["tools","cabinet","inspect"]
        w.blend=move_toward(float(w.blend),1.0 if working else 0.0,dt*1.7)
        var weight: float=w.blend
        if is_instance_valid(w.tool):w.tool.visible=working and task.kind!="tools" and weight>0.85
        if weight<=0.001:continue
        var spine: int=int(pose.bones.get("spine2",-1))
        if spine>=0:
            var torso := skeleton.get_bone_global_pose(spine)
            torso.basis=torso.basis*Basis(Vector3.RIGHT,0.09 if task.kind=="tools" else 0.025)
            skeleton.set_bone_global_pose_override(spine,torso,weight,true)
        skeleton.force_update_all_bone_transforms()
        if pose.bones.has("head"):
            var head: Transform3D=pose._pose("head")
            head.basis=head.basis*Basis(Vector3.RIGHT,0.22 if task.kind=="tools" else 0.06)
            pose._apply_bone("head",head,weight)
        if task.kind=="tools":
            var cart: Node3D=w.cart
            var outward: Vector3=(root.position-cart.position).normalized()
            var reach: Vector3=cart.global_position+outward*0.20+Vector3(0,1.11,-0.09)
            reach.z+=sin(float(w.task_age)*1.4)*0.018
            pose._arm("right",skeleton.to_local(reach),weight)
        elif pose.bones.has("rightarm"):
            var shoulder: Vector3=pose._pose("rightarm").origin
            var wrist := shoulder+Vector3(-0.015,-0.20,0.30)
            if task.kind=="cabinet":wrist=shoulder+Vector3(-0.02,-0.10,0.39)
            pose._arm("right",wrist,weight)
