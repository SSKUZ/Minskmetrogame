extends "res://scripts/passengers/passenger_agent.gd"
## The shared walker first rejects static and neighbour conflicts, then checks
## the actual displacement including the final snap to its current waypoint.
func step(dt: float, people: Array, nearby: Array=[]) -> bool:
    if not is_instance_valid(passenger_manager):
        passenger_manager=get_tree().get_first_node_in_group("mini_route_passengers") as Node3D
    return super.step(dt,people,nearby)

func motion_clear(point: Vector3) -> bool:
    return not is_instance_valid(passenger_manager) or passenger_manager.body_clear(self,point)
