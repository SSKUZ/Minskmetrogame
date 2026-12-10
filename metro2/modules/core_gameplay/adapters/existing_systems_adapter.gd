extends RefCounted
## Explicit adapter, never installed as an autoload. No geometry/audio preloads.
var core: Node
var train: Node3D
var legacy: Node
var passengers: Node
var world: Dictionary = {}
var owned: bool = false
var locked: bool = true
var _saved: Array = []
func configure(session: Node, existing_train: Node3D, gameplay: Node, passenger_system: Node, world_callbacks: Dictionary) -> void:
    core = session
    train = existing_train
    legacy = gameplay
    passengers = passenger_system
    world = world_callbacks.duplicate()
func bindings() -> Dictionary:
    var result: Dictionary = world.duplicate()
    result.merge({"sample":sample,"claim_control":claim_control,"release_control":release_control,
        "drive":drive,"doors":doors,"departure_lock":departure_lock,"player_mode":player_mode}, true)
    return result
func _world(name: String, data: Dictionary) -> bool:
    var callback: Callable = world.get(name, Callable())
    return callback.is_valid() and callback.call(data) == true
func _pause(node: Node) -> void:
    if not is_instance_valid(node): return
    _saved.append({"node":node,"physics":node.is_physics_processing(),"process":node.is_processing()})
    node.set_physics_process(false)
    node.set_process(false)
func claim_control(data: Dictionary) -> bool:
    if owned or not is_instance_valid(train): return false
    if not _world("exclusive_control", data): return false
    _saved.clear()
    # Pause the old service coordinators, keeping the player, door animation,
    # cab, audio, passengers and loaded train resource instances alive.
    if is_instance_valid(legacy):
        legacy.automatic.disable()
        legacy.timetable.cancel()
        _pause(legacy.automatic)
        _pause(legacy)
    if is_instance_valid(train.info_binding): _pause(train.info_binding)
    if is_instance_valid(passengers): passengers.process_priority = core.process_priority + 5
    owned = true
    train.set_meta("cab_trip_session",core)
    locked = true
    return true
func release_control(_data: Dictionary = {}) -> bool:
    if not owned: return true
    locked = true
    train.cab_runtime.command("master", -1.0)
    # Integration chooses the next owner explicitly, using the final trip state;
    # re-enabling the historical terminal-reversal loop here would be unsafe.
    if not _world("release_exclusive_control", {"state":core.snapshot()}): return false
    owned = false
    train.remove_meta("cab_trip_session")
    return true
func player_mode(data: Dictionary) -> bool:
    var callback: Callable = world.get("player_mode",Callable())
    if not callback.is_valid() or not owned or not is_instance_valid(train.cab_runtime): return false
    if str(data.get("mode",""))!="driver": return callback.call(data)==true
    var trip: Dictionary = data.get("trip",core.route.trip)
    # The world/train boundary owns coordinate conversion. A generic adapter
    # must not negate signs for an unverified rotated route.
    if not train.has_method("engine_direction_for_core"): return false
    var assigned: int = int(train.call("engine_direction_for_core",int(trip.get("direction",0))))
    if assigned not in [-1,1]: return false
    var previous: int = int(train.cab_runtime.active_trip_direction)
    var previous_reversor: int = int(train.cab_runtime.direction)
    if not train.cab_runtime.bind_trip_direction(assigned,true): return false
    # Cab assignment does not operate the manual reversor or mutate the trip.
    if callback.call(data)==true: return true
    train.cab_runtime.bind_trip_direction(previous,true)
    train.cab_runtime.direction = previous_reversor
    return false

func sample() -> Dictionary:
    var callback: Callable = world.get("sample", Callable())
    if not callback.is_valid() or not owned or not is_instance_valid(train): return {}
    var supplied = callback.call()
    if not supplied is Dictionary: return {}
    var f: Dictionary = supplied.duplicate(true)
    f["speed_mps"] = float(train.speed)
    f["doors_closed"] = train.door_system.can_move()
    f["doors_open"] = bool(train.door_system.target_open) and float(train.door_system.openness) >= 0.99
    if is_instance_valid(passengers):
        f["doorways_clear"] = bool(f.get("doorways_clear", false)) and passengers.doors_clear()
    return f
func drive(data: Dictionary) -> bool:
    if not owned or not is_instance_valid(train) or not is_instance_valid(train.cab_runtime): return false
    var demand: float = float(data.get("master", -1))
    if locked: demand = -1.0
    var binding: Node = train.info_binding
    if is_instance_valid(binding): binding.applying_auto_input = true
    train.throttle = false
    train.brake = false
    train.cab_runtime.command("master", clampf(demand, -1.0, 1.0))
    if is_instance_valid(binding): binding.applying_auto_input = false
    return true
func departure_lock(data: Dictionary) -> bool:
    locked = bool(data.get("locked", true))
    # Cab inputs can arrive after this physics callback. Integration must bind
    # its existing traction guard to this ACK, not merely display a lock label.
    return _world("traction_interlock", {"locked":locked})
func doors(data: Dictionary) -> bool:
    if not owned or not is_instance_valid(train.door_system): return false
    if not bool(data.get("open", false)):
        if not bool(core.facts.get("doorways_clear", false)): return false
        train.door_system.request_close()
        return true
    if absf(float(train.speed)) > float(core.rules.stopped_mps): return false
    # Platform side is surveyed by the station adapter; never open both sides.
    var side: int = int(core.facts.get("platform_side", 0))
    if side not in [-1, 1] or int(core.facts.get("track", 0)) != int(core.route.trip.track): return false
    return train.door_system.request_side(side, float(train.speed))
