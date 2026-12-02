extends Node3D
## Shared maintenance crew: original passenger clothes and rig, fitted skinned vests.
const Animator = preload("res://scripts/passengers/passenger_animation.gd")
const FITTING: String = "res://assets/passengers/workers/fitting.json"
const CREWS: String = "res://scripts/depot/worker_crew.json"
# Explicit paths retain both derivative models in the existing package planner.
const MODELS: Array[String] = ["res://assets/passengers/workers/man-casual-worker.glb", "res://assets/passengers/workers/man-shirt-worker.glb"]
@export_enum("uruchye", "malinovka") var crew_layout: String = "uruchye"
var workers: Array[Dictionary] = []

func _ready() -> void:
    var fitting: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(FITTING))
    var crews: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(CREWS))
    var positions: Array = crews.layouts.get(crew_layout, [])
    for i in positions.size():
        var scene: PackedScene = load(MODELS[i%MODELS.size()]) as PackedScene
        if scene == null: continue
        var profile: Dictionary = fitting.models[i%fitting.models.size()]
        var record: Dictionary = positions[i]
        var xyz: Array = record.position
        var home: Vector3 = Vector3(float(xyz[0]), float(xyz[1]), float(xyz[2]))
        var root: Node3D = Node3D.new()
        root.name = "TrackWorker%02d" % (i+1)
        root.position = home
        root.rotation.y = float(record.get("heading", 0))
        add_child(root)
        var visual: Node3D = scene.instantiate() as Node3D
        root.add_child(visual)
        var animator = Animator.new()
        animator.setup(visual, 100+i)
        animator._pace = 1.0
        if animator.player != null:
            animator.player.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
        animator.play("Idle")
        var skeleton: Skeleton3D
        for node in visual.find_children("*", "Skeleton3D", true, false):
            skeleton = node
            break
        var hips: int = -1
        var rest: Vector3 = Vector3.ZERO
        if skeleton != null:
            for bone in skeleton.get_bone_count():
                if str(skeleton.get_bone_name(bone)).to_lower().ends_with("hips"):
                    hips = bone
                    rest = skeleton.get_bone_global_rest(bone).origin
                    break
        var patrol: float = float(record.get("patrol_z_m", 0))
        workers.append({"root":root,"visual":visual,"animator":animator,"skeleton":skeleton,
            "hips":hips,"rest":rest,"profile":profile,"home":home,"end":home+Vector3(0,0,patrol),
            "patrol":absf(patrol)>.01,"returning":false,"pause":float(i%4)*1.1,
            "velocity":0.0,"turn_phase":0.0})

func _process(delta: float) -> void:
    var dt: float = minf(delta, .1)
    for worker in workers:
        var root: Node3D = worker.root
        var animator = worker.animator
        var old_position: Vector3 = root.position
        var turning: bool = false
        if bool(worker.patrol):
            if float(worker.pause)>0:
                worker.pause = maxf(0, float(worker.pause)-dt)
                worker.velocity = move_toward(float(worker.velocity),0,dt*1.1)
            else:
                var target: Vector3 = worker.home if bool(worker.returning) else worker.end
                var offset: Vector3 = target-root.position
                var distance: float = offset.length()
                if distance < .015:
                    worker.returning = not bool(worker.returning)
                    worker.pause = 4.0
                    worker.velocity = 0.0
                else:
                    var heading: float = atan2(offset.x,offset.z)
                    var angle: float = absf(angle_difference(root.rotation.y,heading))
                    root.rotation.y = rotate_toward(root.rotation.y,heading,dt*1.05)
                    turning = angle>.15
                    # Stop before a U-turn; never slide backwards while facing away.
                    var speed: float = minf(.62,sqrt(1.6*distance))*clampf(1.0-angle/1.2,0,1)
                    worker.velocity = move_toward(float(worker.velocity),speed,dt*.8)
                    root.position = root.position.move_toward(target,float(worker.velocity)*dt)
        var moved: float = root.position.distance_to(old_position)
        var walking: bool = moved>.0001
        animator.play("Walk" if walking else "Idle")
        if animator.player != null:
            var profile: Dictionary = worker.profile
            animator.player.speed_scale = moved/maxf(dt,.001)*float(profile.walk_cycle_seconds)/maxf(.1,float(profile.stride_m)) if walking else 1.0
            animator.player.advance(dt)
        var skeleton: Skeleton3D = worker.skeleton
        if skeleton == null: continue
        skeleton.force_update_all_bone_transforms()
        if int(worker.hips)>=0:
            var pelvis: Vector3 = skeleton.get_bone_global_pose(int(worker.hips)).origin
            var rest: Vector3 = worker.rest
            var visual: Node3D = worker.visual
            # Retain authored hip bob, suppress only in-place source X/Z drift.
            visual.position.x = -(pelvis.x-rest.x)
            visual.position.z = -(pelvis.z-rest.z)
        # Original shoulder/elbow/wrist rotations are never rewritten. Small
        # alternating leg lifts accompany a slow standing turn, using local poses.
        if turning and not walking:
            worker.turn_phase = float(worker.turn_phase)+dt*5.0
            for side in ["Left", "Right"]:
                var bone: int = skeleton.find_bone(side+"UpLeg")
                if bone<0: continue
                var step: float = sin(float(worker.turn_phase)+(0.0 if side=="Left" else PI))*.045
                skeleton.set_bone_pose_rotation(bone,skeleton.get_bone_pose_rotation(bone)*Quaternion(Vector3.RIGHT,step))
