extends "res://scripts/passengers/passenger_agent.gd"
## Keep the existing path/animation controller; validate physical clearance.
func step(dt: float, people: Array, nearby: Array=[]) -> bool:
    if path.is_empty(): return true
    if not is_instance_valid(passenger_manager):
        passenger_manager=get_tree().get_first_node_in_group("mini_route_passengers") as Node3D
    var manager: Node3D=passenger_manager
    if is_instance_valid(manager):
        var goal: Vector3=detour[0] if not detour.is_empty() else path[0]
        var next: Vector3=position.move_toward(goal,walk_speed*minf(dt,.1))
        if not manager.body_clear(self,(get_parent() as Node3D).to_global(next)):
            blocked_for+=dt
            animation.play("Idle")
            replan_delay=maxf(0.0,replan_delay-dt)
            if blocked_for>.3 and replan_delay<=0.0 and manager.take_walking_replan():
                replan_delay=.4
                var along: Vector3=(goal-position).normalized()
                for sign_side in [-1.0,1.0]:
                    var around: Vector3=position+Vector3.UP.cross(along)*(.55*sign_side)
                    var region: Rect2=navigation.platform if space=="platform" else aisle
                    if not region.has_point(Vector2(around.x,around.z)): continue
                    if not navigation.clear_segment(position,around,[],space=="platform"): continue
                    if manager.body_clear(self,(get_parent() as Node3D).to_global(around)):
                        detour.push_front(around)
                        break
            return false
    return super.step(dt,people,nearby)
