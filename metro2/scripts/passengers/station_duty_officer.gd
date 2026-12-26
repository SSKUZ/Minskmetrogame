extends "res://scripts/passengers/passenger_agent.gd"
## A service role in the passenger family. Inspection ownership stays in TZ67.
const MODEL: String = "res://assets/passengers/station_duty_officer/station_duty_officer.glb"
const PROFILE: String = "res://assets/passengers/station_duty_officer/model.json"
var _profile: Dictionary = {}
const STATES: Array[String] = ["IDLE", "WATCH_TRAIN", "WALK", "TURN", "APPROACH_DOOR", "ENTER_TRAIN", "INSPECT_CAR", "EXIT_TRAIN", "WALK_TO_NEXT_CAR", "APPROACH_PLAYER", "WARN_PLAYER", "RAISE_SIGNAL", "HOLD_SIGNAL", "LOWER_SIGNAL", "RETURN_TO_WAITING"]
var duty_state: String = "IDLE"
var station_id: String = ""
var velocity_mps: float = 0.0
var signal_blend: float = 0.0
var gaze_yaw: float = 0.0
var _bones: Dictionary = {}
var _foot_locks: Dictionary = {}
var _foot_previous: Dictionary = {}
var _turn_phase: float = 0.0
var _signal_target: float = 0.0
var _body_shape: CapsuleShape3D
var _body_query: PhysicsShapeQueryParameters3D
var collision_exclusions: Array[RID] = []
var moved_m: float = 0.0
var blocked: bool = false

func initialize_duty(terminal_id: String) -> void:
    _profile = JSON.parse_string(FileAccess.get_file_as_string(PROFILE))
    station_id = terminal_id
    name = "StationDutyOfficer"
    set_meta("npc_role", "StationDutyOfficer")
    id = -6801 if terminal_id == "uruchye" else -6802
    wants_board = false
    walk_speed = 1.05
    radius = 0.23
    var scene: PackedScene = load(MODEL) as PackedScene
    if scene == null:
        push_error("TZ68: duty officer resource unavailable")
        return
    visual = scene.instantiate()
    add_child(visual)
    _refine_materials()
    animation.setup(visual, 68)
    animation._pace = 1.0
    for node in visual.find_children("*", "Skeleton3D", true, false):
        skeleton = node
        break
    if skeleton != null:
        for i in skeleton.get_bone_count():
            _bones[str(skeleton.get_bone_name(i)).get_slice(":", str(skeleton.get_bone_name(i)).get_slice_count(":")-1).to_lower()] = i
        hips = int(_bones.get("hips", -1))
        if hips >= 0: pelvis_rest = skeleton.get_bone_global_rest(hips).origin
    if animation.player != null:
        animation.player.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
        animation.play("Idle")
    _body_shape = CapsuleShape3D.new()
    _body_shape.radius = radius
    _body_shape.height = 1.56
    _body_query = PhysicsShapeQueryParameters3D.new()
    _body_query.shape = _body_shape
    _body_query.collide_with_areas = false
    var body: AnimatableBody3D = AnimatableBody3D.new()
    body.name = "DutyOfficerBody"
    body.sync_to_physics = false
    body.collision_layer = 1 << 16 # Existing walking WORLD mask; no player control changes.
    body.collision_mask = 0
    add_child(body)
    var capsule: CollisionShape3D = CollisionShape3D.new()
    capsule.shape = _body_shape
    capsule.position.y = .86
    body.add_child(capsule)
    collision_exclusions.append(body.get_rid())
    process_priority = 25
    # Duty service advances both motion and animation after passenger movement.
    set_process(false)

func set_duty_state(next: String) -> void:
    if next not in STATES: return
    duty_state = next
    _signal_target = 1.0 if next in ["RAISE_SIGNAL", "HOLD_SIGNAL"] else 0.0

func can_cross(from: Vector3, to: Vector3, people: Array) -> bool:
    var a: Vector2 = Vector2(from.x, from.z)
    var b: Vector2 = Vector2(to.x, to.z)
    for other in people:
        if other == self or not is_instance_valid(other): continue
        var p: Vector3 = other.global_position
        var clearance: float = radius + float(other.get("radius")) + 0.035
        var center: Vector2 = Vector2(p.x, p.z)
        if absf(p.y - from.y) > 1.4: continue
        if a.distance_to(center) < clearance and (b-a).dot(a-center) > 0: continue
        if navigation.distance_to_segment(center, a, b) < clearance: return false
    if not is_inside_tree() or get_world_3d() == null: return false
    # Sweep the whole body, not a ray through a column or closed door.
    _body_query.transform = Transform3D(Basis.IDENTITY, from + Vector3(0, 0.86, 0))
    _body_query.motion = to-from
    _body_query.margin = 0.015
    _body_query.exclude = collision_exclusions
    var fractions: PackedFloat32Array = get_world_3d().direct_space_state.cast_motion(_body_query)
    if fractions.is_empty() or fractions[0] < 0.999: return false
    _body_query.transform.origin = to + Vector3(0, 0.86, 0)
    _body_query.motion = Vector3.ZERO
    return get_world_3d().direct_space_state.intersect_shape(_body_query, 1).is_empty()

func move_towards(goal: Vector3, dt: float, people: Array, stopping_distance: float = 0.02) -> bool:
    var offset: Vector3 = goal-global_position
    var horizontal: Vector2 = Vector2(offset.x, offset.z)
    var distance: float = horizontal.length()
    if distance <= stopping_distance and absf(offset.y) < 0.035:
        velocity_mps = move_toward(velocity_mps, 0, dt*2.8)
        return velocity_mps < 0.04
    var heading: float = atan2(offset.x, offset.z)
    var turn: float = absf(angle_difference(global_rotation.y, heading))
    var desired_speed: float = minf(walk_speed, sqrt(maxf(0, 2.4*distance)))
    desired_speed *= clampf(1.0-turn/1.8, 0.0, 1.0)
    if duty_state in ["ENTER_TRAIN", "EXIT_TRAIN"]: desired_speed = minf(desired_speed, 0.42)
    velocity_mps = move_toward(velocity_mps, desired_speed, dt*1.6)
    global_rotation.y = rotate_toward(global_rotation.y, heading, dt*1.6)
    if turn > 0.7 and velocity_mps < 0.12:
        _turn_phase += dt*4.5
        set_duty_state("TURN")
        # Small alternating foot placements accompany the turn; no rigid mannequin spin.
    var amount: float = minf(distance, velocity_mps*dt)
    var point: Vector3 = global_position
    if distance > 0.001:
        point += Vector3(offset.x, 0, offset.z)/distance*amount
        point.y = move_toward(point.y, goal.y, amount*0.45)
    blocked = not can_cross(global_position, point, people)
    if blocked:
        velocity_mps = 0.0
        return false
    moved_m += global_position.distance_to(point)
    global_position = point
    return false

func animate(dt: float, looking: Vector3 = Vector3.ZERO, look: bool = false) -> void:
    clock += dt
    if skeleton != null: skeleton.clear_bones_global_pose_override()
    var walk: bool = velocity_mps > 0.025
    var clip: String = "Walk" if walk else ("Talk" if duty_state == "WARN_PLAYER" else "Idle")
    animation.play(clip)
    if animation.player != null:
        # Footfall phase comes from actual distance, including slowdown at doors.
        animation.player.speed_scale = maxf(0.01, velocity_mps*float(_profile.walk_cycle_seconds)/maxf(.1,float(_profile.stride_m))) if walk else 1.0
        animation.player.advance(dt)
    if skeleton == null: return
    skeleton.force_update_all_bone_transforms()
    if hips >= 0:
        var pelvis: Vector3 = skeleton.get_bone_global_pose(hips).origin
        visual.position.x = -(pelvis.x-pelvis_rest.x)
        visual.position.z = -(pelvis.z-pelvis_rest.z)
    signal_blend = move_toward(signal_blend, _signal_target, dt/0.85)
    var yaw: float = sin(clock*0.32)*0.12
    if look:
        var local: Vector3 = global_transform.basis.inverse()*(looking-global_position)
        yaw = clampf(atan2(local.x, local.z), -0.75, 0.75)
    elif duty_state == "INSPECT_CAR":
        yaw = sin(clock*1.25)*0.48
    gaze_yaw = move_toward(gaze_yaw, yaw, dt*0.7)
    _rotate_add("head", Quaternion(Vector3.UP, gaze_yaw))
    _rotate_add("neck", Quaternion(Vector3.UP, gaze_yaw*0.18))
    if signal_blend > 0.001: _signal_pose()
    _disc_wrist()
    if not walk:
        _rotate_add("spine", Quaternion(Vector3.FORWARD, sin(clock*.47)*.009))
        if duty_state == "TURN" or (velocity_mps < .12 and _turn_phase > 0):
            _rotate_add("leftupleg", Quaternion(Vector3.RIGHT, sin(_turn_phase)*.065))
            _rotate_add("rightupleg", Quaternion(Vector3.RIGHT, -sin(_turn_phase)*.065))
    _plant_feet(walk)
    if duty_state != "TURN": _turn_phase = 0

func _rotate_add(key: String, delta: Quaternion) -> void:
    var bone: int = int(_bones.get(key, -1))
    if bone >= 0:
        var pose: Transform3D = skeleton.get_bone_global_pose(bone)
        pose.basis *= Basis(delta)
        skeleton.set_bone_global_pose_override(bone, pose, 1.0, true)
        skeleton.force_update_all_bone_transforms()

func _disc_wrist() -> void:
    var bone: int=int(_bones.get("righthand",-1))
    if bone<0: return
    var pose: Transform3D=skeleton.get_bone_global_pose(bone)
    # Handle crosses the native YZ palm along Z. At rest it points down;
    # in the existing signal state it points up. Finger geometry and prop
    # remain in one hand space through the entire transition.
    var lowered: Basis=Basis(Vector3(0,0,1),Vector3(-1,0,0),Vector3.DOWN)
    var raised: Basis=Basis(Vector3(0,0,1),Vector3(1,0,0),Vector3.UP)
    var rotation: Quaternion=lowered.get_rotation_quaternion().slerp(raised.get_rotation_quaternion(),signal_blend)
    pose.basis=skeleton.global_basis.inverse()*global_basis*Basis(rotation)
    skeleton.set_bone_global_pose_override(bone,pose,1.0,true)
    skeleton.force_update_all_bone_transforms()

func _signal_pose() -> void:
    # Solve shoulder/elbow in world space so the hand stays above shoulder height.
    var shoulder: int = int(_bones.get("rightarm", -1))
    var elbow: int = int(_bones.get("rightforearm", -1))
    var hand: int = int(_bones.get("righthand", -1))
    if shoulder < 0 or elbow < 0 or hand < 0: return
    var pose: Transform3D = skeleton.global_transform
    var a: Vector3 = pose*skeleton.get_bone_global_pose(shoulder).origin
    var b: Vector3 = pose*skeleton.get_bone_global_pose(elbow).origin
    var c: Vector3 = pose*skeleton.get_bone_global_pose(hand).origin
    var forward: Vector3 = global_basis.z.normalized()
    var right: Vector3 = -global_basis.x.normalized()
    var elbow_target: Vector3 = a+right*.20+Vector3.UP*.13+forward*.08
    var hand_target: Vector3 = a+right*.13+Vector3.UP*.42+forward*.11
    _aim(shoulder, b-a, (elbow_target-a).normalized(), signal_blend)
    b = pose*skeleton.get_bone_global_pose(elbow).origin
    c = pose*skeleton.get_bone_global_pose(hand).origin
    _aim(elbow, c-b, (hand_target-b).normalized(), signal_blend)
    # Keep the enamel face visible to the cab while the pre-shaped derivative
    # hand remains wrapped around the handle.  Wrist motion is deliberately
    # small so shoulder and elbow retain an anatomical line.
    _rotate_add("righthand", Quaternion(Vector3.UP, -.16*signal_blend))
    _rotate_add("righthand", Quaternion(Vector3.FORWARD, .08*signal_blend))

func _aim(bone: int, from: Vector3, direction: Vector3, blend: float = 1.0) -> void:
    if from.length_squared() < .00001 or direction.length_squared() < .00001: return
    var world_basis: Basis = skeleton.global_basis*skeleton.get_bone_global_pose(bone).basis
    var q: Quaternion = Quaternion(from.normalized(), direction.normalized())
    var target: Basis = Basis(Quaternion.IDENTITY.slerp(q, blend))*world_basis
    var pose: Transform3D = skeleton.get_bone_global_pose(bone)
    pose.basis = skeleton.global_basis.inverse()*target
    # Same native global-pose override mechanism as PassengerBehaviour.
    skeleton.set_bone_global_pose_override(bone, pose, 1.0, true)
    skeleton.force_update_all_bone_transforms()

func _plant_feet(walking: bool) -> void:
    for side in ["left", "right"]:
        var foot: int = int(_bones.get(side+"foot", -1))
        var knee: int = int(_bones.get(side+"leg", -1))
        var thigh: int = int(_bones.get(side+"upleg", -1))
        if foot < 0 or knee < 0 or thigh < 0: continue
        var pose: Transform3D = skeleton.global_transform
        var ankle: Vector3 = pose*skeleton.get_bone_global_pose(foot).origin
        var rest_height: float = skeleton.get_bone_global_rest(foot).origin.y
        var previous: Vector3 = _foot_previous.get(side, ankle)
        var rising: bool = ankle.y > previous.y+.002
        _foot_previous[side] = ankle
        var contact: bool = ankle.y-global_position.y < rest_height+.032 and not rising
        if walking and animation.player != null:
            var phase: float = fposmod(animation.player.current_animation_position/float(_profile.walk_cycle_seconds),1.0)
            var mask: Array = _profile.get("stance_masks_128",{}).get(side,[])
            if not mask.is_empty(): contact = bool(mask[mini(mask.size()-1,int(phase*mask.size()))])
        if not walking: contact = true
        if duty_state == "TURN": contact = sin(_turn_phase+(0.0 if side=="left" else PI)) < 0
        if _foot_locks.has(side) and ankle.distance_to(_foot_locks[side])>.27: _foot_locks.erase(side)
        if contact and not _foot_locks.has(side):
            _foot_locks[side] = ankle
        if not contact or (walking and _foot_locks.has(side) and ankle.distance_to(_foot_locks[side])>.27):
            _foot_locks.erase(side)
        var target: Vector3 = _foot_locks.get(side, ankle)
        # Foot support ray includes the car floor and platform/threshold height.
        var ray = PhysicsRayQueryParameters3D.create(target+Vector3.UP*.28, target-Vector3.UP*.4)
        ray.exclude = collision_exclusions
        var hit: Dictionary = get_world_3d().direct_space_state.intersect_ray(ray)
        if hit.is_empty() or hit.normal.y < .55: continue
        target.y = hit.position.y+maxf(.035, rest_height)
        if _foot_locks.has(side): _foot_locks[side] = target
        var hip: Vector3 = pose*skeleton.get_bone_global_pose(thigh).origin
        var mid: Vector3 = pose*skeleton.get_bone_global_pose(knee).origin
        var upper: float = hip.distance_to(mid)
        var lower: float = mid.distance_to(ankle)
        var length: float = clampf(hip.distance_to(target), .05, upper+lower-.002)
        var axis: Vector3 = (target-hip).normalized()
        var bend: Vector3 = mid-hip-axis*(mid-hip).dot(axis)
        if bend.length_squared() < .0001: bend = global_basis.z
        bend = bend.normalized()
        var along: float = (upper*upper-lower*lower+length*length)/(2*length)
        var knee_target: Vector3 = hip+axis*along+bend*sqrt(maxf(0, upper*upper-along*along))
        _aim(thigh, mid-hip, knee_target-hip)
        mid = pose*skeleton.get_bone_global_pose(knee).origin
        ankle = pose*skeleton.get_bone_global_pose(foot).origin
        _aim(knee, ankle-mid, target-mid)

func saved_pose() -> Dictionary:
    return {"position":global_position,"heading":global_rotation.y,"clock":clock,
        "duty_state":duty_state,"signal_blend":signal_blend,"station":station_id}

func restore_pose(saved: Dictionary) -> void:
    global_position = saved.get("position", global_position)
    global_rotation.y = float(saved.get("heading", global_rotation.y))
    clock = float(saved.get("clock", 0))
    signal_blend = float(saved.get("signal_blend", 0))
    set_duty_state(str(saved.get("duty_state", "IDLE")))

var _observe_pause:=0.0
var _observe_phase:=""
var _observe_goal:=Vector3(INF,INF,INF)
var _observe_focus:=Vector3.ZERO
var _mirror_glance_left:=0.0
var _observe_actions:=0
var _observe_rng:=RandomNumberGenerator.new()

func observe_platform(home: Vector3,focus: Vector3,people: Array,dt: float,serving: bool, phase: String="", mirror: Vector3=Vector3(INF,INF,INF)) -> void:
    if _observe_phase.is_empty(): _observe_rng.seed=absi(id)
    var next_phase: String=phase if not phase.is_empty() else ("train" if serving else "waiting")
    if _observe_phase!=next_phase:
        _observe_phase=next_phase
        _observe_pause=0.0
        _mirror_glance_left=1.5 if next_phase=="dispatch" and mirror.is_finite() else 0.0
        _observe_goal=Vector3(INF,INF,INF)
    _observe_pause-=dt
    _mirror_glance_left=maxf(0.0,_mirror_glance_left-dt)
    if _mirror_glance_left>0.0: focus=mirror+Vector3.UP*1.55
    if _observe_pause<=0.0 and not _observe_goal.is_finite():
        _observe_pause=_observe_rng.randf_range(3.2,8.5)
        _observe_actions+=1
        var home_distance: float=global_position.distance_to(home)
        if not serving:
            _choose_platform_gaze(home,people)
            if home_distance>.22 or _observe_actions%3==0:
                var step: float=_observe_rng.randf_range(.52,.92)*(-1.0 if _observe_rng.randf()<.5 else 1.0)
                _set_observe_goal(home if home_distance>.22 else home+Vector3(0,0,step),people)
        elif next_phase=="dispatch" and _mirror_glance_left>0.0 and home.distance_to(mirror)>.4:
            var towards_mirror: Vector3=home.move_toward(mirror,.95)
            _set_observe_goal(towards_mirror,people)
    if _observe_goal.is_finite():
        set_duty_state("WALK")
        if move_towards(_observe_goal,dt,people,.04) or blocked:
            _observe_goal=Vector3(INF,INF,INF)
            _observe_pause=maxf(_observe_pause,1.8)
    else:
        velocity_mps=move_toward(velocity_mps,0.0,dt*2.8)
        var toward: Vector3=(focus if serving else _observe_focus)-global_position
        var bearing: float=atan2(toward.x,toward.z)
        var head_turn: float=angle_difference(global_rotation.y,bearing)
        var target_yaw: float=bearing-clampf(head_turn,-.42,.42)
        if Vector2(toward.x,toward.z).length()>.5:
            global_rotation.y=rotate_toward(global_rotation.y,target_yaw,dt*.7)
        set_duty_state("WATCH_TRAIN" if serving else "IDLE")
    animate(dt,focus if serving else _observe_focus,true)

func _set_observe_goal(point: Vector3,people: Array) -> void:
    if not navigation.platform.grow(-.32).has_point(Vector2(point.x,point.z)): return
    if not navigation.clear_segment(global_position,point) or not can_cross(global_position,point,people): return
    _observe_goal=point

func _choose_platform_gaze(home: Vector3,people: Array) -> void:
    var direction: float=-1.0 if _observe_rng.randf()<.5 else 1.0
    var centre: float=navigation.platform.get_center().x
    _observe_focus=home+Vector3(clampf(centre-home.x,-2.5,2.5),1.45,direction*8.0)
    if _observe_actions%3!=1: return
    var best:=36.0
    for person in people:
        if not is_instance_valid(person) or person.space!="platform": continue
        var distance: float=home.distance_squared_to(person.global_position)
        if distance<1.0 or distance>=best: continue
        best=distance
        _observe_focus=person.global_position+Vector3.UP*1.45
