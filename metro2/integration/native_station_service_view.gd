extends "res://modules/line/station_streamer.gd"
## Retain native readiness/guard/query APIs. The existing game_world_stream owns
## all instance creation/eviction through unified leases; never run two pumps.
func _pump() -> void:
    _busy = false

func attach_instance(index: int, instance: Node3D) -> void:
    instances[index] = instance
    _states[index] = State.SERVICE_READY
    _errors.erase(index)
    station_loaded.emit(index, instance)

func detach_instance(index: int, instance: Node3D) -> void:
    if instances.get(index) != instance: return
    instances.erase(index)
    _states.erase(index)
    _scene_bounds.erase(index)
