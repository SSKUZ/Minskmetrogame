extends Node3D
const Behaviour = preload("res://scripts/passengers/passenger_behaviour.gd")
const Animator = preload("res://scripts/passengers/passenger_animation.gd")
var id := 0
var group_id := -1
var state := "waiting"
var space := "platform"
var walk_speed := 1.1
var current_speed := 0.0
var radius := 0.24
var door_id := -1
var car: Node3D
var slot: Dictionary = {}
var path: Array[Vector3] = []
var animation = Animator.new()
var visual: Node3D
var clock := 0.0
var destination := 1
var wants_board := true
var navigation: RefCounted
var aisle:=Rect2()
var detour: Array[Vector3]=[]
var blocked_for:=0.0
var motion_obstruction: Dictionary={}
var _next_motion_probe:=0.0
var replan_delay:=0.0
var passenger_manager: Node3D
var skeleton: Skeleton3D
var hips := -1
var pelvis_rest := Vector3.ZERO

func setup(scene: PackedScene, number: int) -> void:
    id = number
    walk_speed = 0.96 + float(number%5)*0.065
    visual = scene.instantiate()
    add_child(visual)
    _refine_materials()
    animation.setup(visual,id)
    # Match the authored 1.067 s / approximately 1.26 m walk cycle to the
    # actual navigation speed so planted feet do not skate over the floor.
    animation._pace=clampf(walk_speed*1.0667/1.26,.72,1.08)
    animation.play("Idle")
    process_priority=20
    for node in visual.find_children("*","Skeleton3D",true,false):
        skeleton=node
        for i in skeleton.get_bone_count():
            if str(skeleton.get_bone_name(i)).to_lower().ends_with("hips"):
                hips=i;pelvis_rest=skeleton.get_bone_global_rest(i).origin;break
        if hips>=0: break

    var behaviour := Behaviour.new()
    behaviour.name="CalmPassengerActivities"
    add_child(behaviour)
    behaviour.setup(self)

func _refine_materials() -> void:
    # Imported characters keep their real surfaces and textures. Correct only
    # the lightweight PBR response and two-sided cloth rendering shared by all
    # LODs; this adds no geometry, materials or draw calls.
    for node in visual.find_children("*","MeshInstance3D",true,false):
        var mesh_node: MeshInstance3D=node as MeshInstance3D
        if mesh_node.mesh==null: continue
        for surface in mesh_node.mesh.get_surface_count():
            var material: Material=mesh_node.mesh.surface_get_material(surface)
            if not material is BaseMaterial3D: continue
            var pbr: BaseMaterial3D=material as BaseMaterial3D
            var title: String=str(pbr.resource_name).to_lower()
            if "outfit" in title or "cloth" in title or "uniform" in title or "vest" in title:
                pbr.cull_mode=BaseMaterial3D.CULL_DISABLED
                pbr.roughness=maxf(pbr.roughness,.74)
                pbr.metallic=minf(pbr.metallic,.04)
            elif "shoe" in title or "leather" in title:
                pbr.roughness=clampf(pbr.roughness,.42,.68)
            elif "skin" in title:
                pbr.roughness=maxf(pbr.roughness,.58)

var _settled_clip: String=""
var step_credit:=0.0

func resting_pose() -> bool:
    return path.is_empty() and (state=="seated" or (space=="train" and state=="riding"))

func station_bench_weight() -> float:
    if not has_meta("station_bench"): return 0.0
    if state=="seated": return 1.0
    if state not in ["sittingDown","benchStanding"] or animation.player==null: return 0.0
    var length: float=maxf(.01,animation.player.current_animation_length)
    var weight: float=smoothstep(.15,.80,animation.player.current_animation_position/length)
    return 1.0-weight if state=="benchStanding" else weight

func _process(_delta: float) -> void:
    if resting_pose():
        if _settled_clip==state: return
        _settled_clip=state
        if skeleton!=null: skeleton.clear_bones_global_pose_override()
        animation.hold_pose(state=="seated")
        visual.rotation=Vector3.ZERO
    else:
        _settled_clip=""
    if skeleton==null or hips<0: return
    var pelvis: Vector3=skeleton.transform*skeleton.get_bone_global_pose(hips).origin
    visual.position.x=-pelvis.x
    visual.position.z=-pelvis.z if state in ["sittingDown","seated","standingUp","benchStanding"] else -(pelvis.z-pelvis_rest.z)
    if state in ["seated","benchStanding"]: visual.position.y=float(slot.get("height",position.y))-position.y-pelvis.y
    elif state not in ["sittingDown","standingUp"]: visual.position.y=0
    if has_meta("station_bench"):
        var bench: Dictionary=get_meta("station_bench")
        var offset: Vector3=basis.inverse()*(bench.point-position)*station_bench_weight()
        visual.position.x+=offset.x
        visual.position.z+=offset.z

func follow(points: Array[Vector3], next_state: String) -> void:
    if path.is_empty(): current_speed=0.0
    detour.clear()
    blocked_for=0.0
    _next_motion_probe=0.0
    path = points
    state = next_state
    animation.play("Walk")

func motion_clear(_point: Vector3) -> bool:
    return true

func step(dt: float,agents: Array,nearby: Array = []) -> bool:
    replan_delay=maxf(0,replan_delay-dt)
    if path.is_empty():return true
    if clock<_next_motion_probe:
        blocked_for+=dt
        return false
    var goal: Vector3=detour[0] if not detour.is_empty() else path[0]
    var offset:=goal-position
    var desired_heading: float=atan2(offset.x,offset.z)
    var turn: float=absf(angle_difference(rotation.y,desired_heading))
    var stopping_speed: float=sqrt(maxf(0.0,2.2*offset.length()))
    var desired_speed: float=minf(walk_speed,stopping_speed)*clampf(1.0-turn/1.65,.18,1.0)
    current_speed=move_toward(current_speed,desired_speed,dt*1.75)
    var amount:=minf(offset.length(),current_speed*dt)
    var desired:=goal if offset.length()-amount<.015 else position+offset.normalized()*amount
    var blocker: Node3D
    var frame:=get_parent() as Node3D
    var inverse:=frame.global_transform.affine_inverse()
    if not is_instance_valid(passenger_manager) and frame.has_method("take_walking_replan"): passenger_manager=frame
    var candidates: Array=nearby if is_instance_valid(passenger_manager) or not nearby.is_empty() else agents
    var start:=Vector2(position.x,position.z)
    var finish:=Vector2(desired.x,desired.z)
    for other in candidates:
        if other==self:continue
        var other_point: Vector3=inverse*other.global_position
        if absf(other_point.y-position.y)>1.25: continue
        var center:=Vector2(other_point.x,other_point.z)
        var clearance: float=radius+other.radius+0.025
        # Swept separation protects bodies even at a low animation rate.
        if start.distance_to(center)<clearance and (finish-start).dot(start-center)>0:continue
        if navigation.distance_to_segment(center,start,finish)<clearance:
            blocker=other;break
    var static_blocked := false
    if space=="platform" and navigation!=null and navigation.platform.has_point(Vector2(position.x,position.z)) and navigation.platform.has_point(Vector2(desired.x,desired.z)):
        static_blocked=not navigation.clear_segment(position,desired)
    var physical_blocked:=false
    if not is_instance_valid(blocker) and not static_blocked and desired!=position:
        physical_blocked=not motion_clear(frame.to_global(desired))
    if is_instance_valid(blocker) or static_blocked or physical_blocked:
        blocked_for+=dt
        if is_instance_valid(blocker):
            motion_obstruction={"kind":"npc","npc":blocker.id,"state":blocker.state}
        elif static_blocked:
            motion_obstruction={"kind":"navigation_segment","target":str(desired)}
        elif motion_obstruction.get("kind")!="capsule":
            motion_obstruction={"kind":"capsule"}
        var crossing: bool=state in ["alighting","boarding","returning"]
        if crossing and blocked_for>=.45:
            _next_motion_probe=clock+.12+float(id%4)*.02
        current_speed=move_toward(current_speed,0.0,dt*2.6)
        animation.play("Walk" if current_speed>.08 else "Idle")
        var may_detour: bool=space=="platform" and navigation.platform.has_point(Vector2(path[0].x,path[0].z))
        if space=="train":
            may_detour=aisle.has_point(Vector2(position.x,position.z)) and aisle.has_point(Vector2(path[0].x,path[0].z))
        # Door recovery replans the sill as a whole; the general walker still
        # handles aisle detours before a crossing reaches the aperture.
        if crossing and space=="platform": may_detour=false
        if may_detour and blocked_for>0.30 and replan_delay<=0:
            # A stable ID priority lets one head-on walker pass a waiting peer.
            var yield_time:=1.1 if is_instance_valid(blocker) and not blocker.path.is_empty() and blocker.id<id else 0.30
            if blocked_for>=yield_time and (not is_instance_valid(passenger_manager) or passenger_manager.take_walking_replan()):
                var people: Array=[]
                var waypoint: Vector3=position.move_toward(path[0],3.0)
                for other in candidates:
                    if other==self: continue
                    var other_point: Vector3=inverse*other.global_position
                    if absf(other_point.y-position.y)>1.25: continue
                    people.append({"position":other_point,"clearance":radius+other.radius+0.07})
                var region: Rect2=navigation.platform if space=="platform" else aisle
                var deadline: int=passenger_manager.route_deadline() if is_instance_valid(passenger_manager) else 0
                var replacement: Array[Vector3]=navigation.route(position,waypoint,people,region,space=="platform",deadline)
                if physical_blocked and not navigation.route_deferred and (replacement.is_empty() or (replacement.size()==1 and replacement[0]==waypoint)):
                    replacement.clear()
                    for side in [-1.0,1.0]:
                        var around: Vector3=position+Vector3.UP.cross(offset.normalized())*(.55*side)
                        if not region.has_point(Vector2(around.x,around.z)): continue
                        if not navigation.clear_segment(position,around,people,space=="platform"): continue
                        if deadline>0 and Time.get_ticks_usec()>=deadline: break
                        if motion_clear(frame.to_global(around)):
                            replacement.append(around)
                            break
                if not replacement.is_empty():detour=replacement
                replan_delay=0.7+float(id%3)*0.12
        return false
    blocked_for=0.0
    if not motion_obstruction.is_empty(): motion_obstruction.clear()
    animation.play("Walk")
    if animation.player!=null: animation.player.speed_scale=clampf(current_speed*1.0667/1.26,.08,1.08)
    position=desired
    if Vector2(offset.x,offset.z).length()>0.01:
        rotation.y=lerp_angle(rotation.y,desired_heading,minf(1,dt*(3.2 if turn>.55 else 5.2)))
    if position.distance_to(goal)<0.015:
        position=goal
        if not detour.is_empty():detour.pop_front()
        if detour.is_empty() and position.distance_to(path[0])<0.02:path.pop_front()
    if path.is_empty(): current_speed=move_toward(current_speed,0.0,dt*2.2)
    return path.is_empty()

func idle(dt: float, speed: float, acceleration: float) -> void:
    clock += dt
    if space=="platform" and path.is_empty() and state in ["waiting","waitingNextTrain"] and has_meta("platform_heading"):
        rotation.y=rotate_toward(rotation.y,float(get_meta("platform_heading")),dt*.7)
    if space=="train" and not is_instance_valid(car): car=get_parent() as Node3D
    if not resting_pose(): animation.balance(dt,clock,speed,acceleration,false,false)
    if state == "waiting" or state == "queued":
        current_speed=move_toward(current_speed,0.0,dt*2.2)
        animation.play("Idle")
