extends RefCounted
## Adopts the existing WEB LinePath/LineTrain. No train/path construction,
## physical tick, timetable, coordinate approximation or legacy FullLine load.
const ResourceAdapter = preload("res://integration/native_route_resource_adapter.gd")
const SOURCE := "4889e2ccf741c3362b20f77b6671a1c78f5063dd"
const PUBLISHED_SOURCE := "958cbc068c2bf95f3eff9ae95e67a62a7c6444b2"
const ORDER := ["uruchye", "borisovsky_trakt", "vostok", "moskovskaya", "park_chelyuskintsev", "akademiya_nauk", "yakuba_kolasa", "ploshchad_pobedy", "oktyabrskaya", "ploshchad_lenina"]
var line: Node3D
var actor: Node3D
var resource_adapter: Node
var adopted := false

func bind_existing(native_line: Node3D, module_access: RefCounted, input: Dictionary) -> Dictionary:
    if is_instance_valid(line): return fail("NATIVE_ROUTE_ALREADY_BOUND", "one host per session")
    if not is_instance_valid(native_line) or not native_line.is_inside_tree() or not native_line.global_transform.is_equal_approx(Transform3D.IDENTITY):
        return fail("NATIVE_ROUTE_FRAME_UNSUPPORTED", "Bind the existing world-aligned WEB line")
    var path: RefCounted = native_line.get("path") as RefCounted
    var train: Node3D = native_line.get("train") as Node3D
    if path == null or path.get_script().resource_path != "res://modules/line/line_path.gd" or not is_instance_valid(train):
        return fail("NATIVE_ROUTE_CONTROLLER_UNBOUND", "Existing LinePath and LineTrain required")
    if train.get("line") != native_line or train.get_script().resource_path != "res://modules/line/line_train.gd":
        return fail("NATIVE_ROUTE_CONTROLLER_UNBOUND", "Do not adopt a standalone preview")
    if absf(float(train.get("speed"))) > 0.0001: return fail("NATIVE_HANDOFF_REQUIRES_STOP", "source actor is moving")
    var legacy: Node = native_line.get("gameplay") as Node
    var passengers: Node = native_line.get("passengers") as Node
    if not is_instance_valid(legacy) or not is_instance_valid(passengers) or bool(legacy.get("running")):
        return fail("NATIVE_SERVICES_NOT_PREPARED", "Adopt prepared services before the old session starts")
    var ids: Array = []
    var frames: Dictionary = {}
    for record in path.stations:
        var id: String = str(record.module_id)
        ids.append(id)
        if not is_finite(float(record.root_z)): return fail("NATIVE_ROUTE_DATUM_INVALID", id)
        frames[id] = Transform3D(Basis.IDENTITY, Vector3(0, 0, float(record.root_z)))
    if ids != ORDER or native_line.get("stations") != path.stations:
        return fail("NATIVE_ROUTE_ORDER_CONFLICT", "Preserve the authored ten-station route")
    if not is_instance_valid(module_access) or not module_access.has_method("acquire_resources"):
        return fail("UNIFIED_LOADER_REQUIRED", "actual version-checked resource leases")
    var cab: Node = train.get("cab_runtime") as Node
    var root: Node3D = train.get("train") as Node3D
    if not is_instance_valid(cab) or not is_instance_valid(root) or not bool(cab.get("ready_for_play")):
        return fail("NATIVE_TRAIN_NOT_PREPARED", "Wait for the existing consist_ready")
    # Native player construction is reused, not a second passenger controller.
    legacy.call("_ensure_player")
    var player: CharacterBody3D = legacy.get("player") as CharacterBody3D
    if player == null: return fail("NATIVE_PLAYER_UNAVAILABLE", "legacy walking controller")
    line = native_line
    actor = train
    resource_adapter = ResourceAdapter.new()
    line.add_child(resource_adapter)
    resource_adapter.configure(module_access)
    line.pack_loader = resource_adapter
    line.streamer.pack_loader = resource_adapter
    var world: Dictionary = input.duplicate(true)
    world.native_train_basis = root.global_basis
    world.native_route_context = {"mode": "existing_authored_web", "line": line, "actor": actor,
        "station_ids": ids, "station_frames": frames, "layout_source": {"commit": SOURCE,
        "path": "metro2/modules/line/route_layout.json", "anchor": "/station_datums"},
        "published_source_commit": PUBLISHED_SOURCE, "full_line_package_required": false}
    var inventory: Dictionary = world.get("service_nodes", {}).duplicate()
    inventory.merge({"legacy": legacy, "player": player, "passengers": passengers, "motion_owner": actor}, true)
    world.service_nodes = inventory
    var locations: Dictionary = world.get("locations", {}).duplicate(true)
    # Only the actual native initial root is a candidate. Do not equate the
    # depot rail marker with the unchanged PlayerTrainPlacement transform.
    var depot: Dictionary = locations.get("depot", {}).duplicate(true)
    var direction: int = int(world.get("initial_directions", {}).get("depot", 0))
    var assigned: int = int(cab.get("active_trip_direction"))
    if direction in [-1, 1] and assigned in [-1, 1] and is_equal_approx(float(actor.distance), float(actor.spawn_z)):
        var physical: int = int(signf((-root.global_basis.z * float(assigned)).dot(line.global_basis.z)))
        var track: int = 1 if is_equal_approx(float(actor.track_x), 0.992) else 2 if is_equal_approx(float(actor.track_x), -11.732) else 0
        var selector := {"track_id": track, "physical_direction": physical, "assigned_cab_direction": assigned,
            "active_cab": str(cab.active_head.name), "trip_track": 1 if direction == 1 else 2}
        if track != 0:
            var candidate: Dictionary = selector.duplicate()
            candidate.merge({"coordinate_space": "station_local", "reference": "native_train_root",
                "local_pose": root.global_transform, "source_marker": {"commit": "40fa188132484db90cce6a7163077f98d5e2fad6",
                "path": "metro2/modules/line/line_train.gd", "anchor": "/_ready/spawn_z + _place_consist"},
                "safe": false, "validation_status": "PENDING_VALIDATION"}, true)
            depot.spawns = [candidate]
            depot.arrivals = {str(direction): selector}
            locations.depot = depot
    world.locations = locations
    # Initialization still checks real services/ports; this does not assert
    # that the rest of the 15-station TZ67 world has been assembled.
    return {"ready": true, "world_bindings": world, "host_bindings": {"v106": {"factory": adopt_train}},
        "resources_ready": false, "world_ready": false, "error": null}

func adopt_train(_resource: Resource, _descriptor: Dictionary, context: Dictionary) -> Node:
    if adopted or not is_instance_valid(actor) or actor.get_parent() != line or absf(float(actor.speed)) > 0.0001: return null
    if bool(line.gameplay.running): return null
    var parent: Node3D = context.get("parent") as Node3D
    if not is_instance_valid(parent) or not parent.is_inside_tree() or not parent.global_transform.is_equal_approx(Transform3D.IDENTITY): return null
    # Keep the existing native scenery/services inside the entry's disabled
    # construction world as well. Loading cannot expose a second visible world.
    if line.get_parent() != parent: line.reparent(parent, true)
    # Exclusive ownership is handed over later by TZ67, never here. Stop the
    # construction actor while transferring it into the disabled staging world.
    actor.service_ready = false
    actor.set_physics_process(false)
    line.remove_child(actor)
    adopted = true
    return actor

func fail(code: String, message: String) -> Dictionary:
    return {"ready": false, "error": {"code": code, "message": message}}
