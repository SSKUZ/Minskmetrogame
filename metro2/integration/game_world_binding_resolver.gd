extends RefCounted
## Portable registry -> existing V05. No scene construction, guessed coordinates,
## population controller, collision simulation or route extrapolation.
const PATH := "res://integration/game_world_bindings.json"
const StopAdapter = preload("res://integration/station_stop_adapter.gd")
const STOP_PATH := "res://integration/station_stop_bindings.json"
var registry: Dictionary = {}
var stops: Dictionary = {}
var error: Dictionary = {}
var _stop_adapter: RefCounted = StopAdapter.new()
var _active_locations: Dictionary = {}

func read() -> bool:
    if not registry.is_empty(): return true
    var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(PATH))
    var snapshot: Variant = JSON.parse_string(FileAccess.get_file_as_string(STOP_PATH))
    if not data is Dictionary or not snapshot is Dictionary:
        error = {"code": "WORLD_BINDING_REGISTRY_INVALID", "message": PATH}
        return false
    registry = data
    stops = snapshot
    return true

func pose(value: Variant) -> Variant:
    if not value is Dictionary or not value.get("origin") is Array or not value.get("basis") is Array: return null
    if value.get("units") != "metres": return null
    if value.origin.size() != 3 or value.basis.size() != 3: return null
    var rows: Array = value.basis
    for vector in [value.origin] + rows:
        if not vector is Array or vector.size() != 3: return null
        for number in vector:
            if not (number is int or number is float) or not is_finite(float(number)): return null
    var basis := Basis(_vector(rows[0]), _vector(rows[1]), _vector(rows[2]))
    if not basis.is_equal_approx(basis.orthonormalized()) or absf(basis.determinant() - 1.0) > 0.0001: return null
    return Transform3D(basis, _vector(value.origin))

func apply(input: Dictionary) -> Dictionary:
    if not read(): return {"ready": false, "error": error}
    if not input.get("locations", {}) is Dictionary: return fail("WORLD_BINDING_INVALID", "locations")
    var world := input.duplicate(true)
    var locations: Dictionary = world.get("locations", {}).duplicate(true)
    var native: Dictionary = world.get("native_route_context", {})
    if not native.is_empty():
        var checked: Dictionary = _native_context(native)
        if not checked.ready: return checked
    for id in registry.locations:
        var entry: Dictionary = registry.locations[id]
        if entry.validation_status != "CONFIRMED" and not native.get("station_frames", {}).has(id): continue
        var frame: Variant = pose(entry.get("station_transform", entry.transform))
        if native.get("station_frames", {}).has(id): frame = native.station_frames[id]
        if frame == null: return fail("SPATIAL_BINDING_INVALID", str(id))
        if not native.get("station_frames", {}).has(id) and entry.get("station_transform", entry.transform) != entry.transform: return fail("SPATIAL_BINDING_INVALID", str(id))
        if entry.has("placement_resolution") and not native.get("station_frames", {}).has(id):
            var derived: Dictionary = _resolve_placement(str(id), entry.placement_resolution)
            if not derived.ready: return derived
            if not frame.is_equal_approx(derived.station_transform): return fail("SPATIAL_DERIVATION_CONFLICT", str(id))
        var source_marker: Dictionary = entry.source_marker
        if native.get("station_frames", {}).has(id):
            # This explicit profile uses the already authored WEB LinePath.
            # Keep current module-local markers; do not reproject its ten roots.
            frame = native.station_frames[id]
            source_marker = native.layout_source
        var location: Dictionary = locations.get(id, {}).duplicate(true)
        if location.has("station_to_world") and location.station_to_world != frame:
            return fail("SPATIAL_BINDING_CONFLICT", str(id) + ": explicitly reconcile the pinned frame")
        location.station_to_world = frame
        location.source_marker = source_marker
        location.trip_positive_world = _vector(entry.trip_positive_world)
        if stops.stations.has(id) and typeof(world.get("native_train_basis")) == TYPE_BASIS:
            var arrivals := _arrivals(str(id), frame, location.trip_positive_world, world.native_train_basis)
            if not arrivals.ready: return arrivals
            if location.has("arrivals") and location.arrivals != arrivals.arrivals: return fail("TRACK_DIRECTION_BINDING_CONFLICT", str(id))
            location.arrivals = arrivals.arrivals
        location.spatial_contract = {"coordinate_space": "station_local", "stop_marker": entry.get("stop_marker", {}),
            "platform_bounds": entry.get("platform_bounds", {}), "tunnel_sockets": entry.get("tunnel_sockets", {}),
            "spawn_pose": entry.get("spawn_pose", {})}
        location.connection_bindings = []
        for segment in registry.get("segments", []):
            if segment.get("from") == id or segment.get("to") == id: location.connection_bindings.append(segment.duplicate(true))
        locations[id] = location
    _active_locations = locations.duplicate(true)
    world.locations = locations
    world.spatial_segments = registry.get("segments", []).duplicate(true)
    world.binding_registry = self
    world.resolve_player_spawn = passenger_spawn
    return {"ready": true, "world_bindings": world, "error": null}

func _resolve_placement(id: String, resolution: Dictionary) -> Dictionary:
    var from_id: String = str(resolution.get("from_station_id", ""))
    var from: Dictionary = registry.locations.get(from_id, {})
    if from.get("validation_status") != "CONFIRMED": return fail("PLACEMENT_CHAIN_UNCONFIRMED", from_id)
    var request := resolution.duplicate(true)
    request.station_id = id
    request.from_station_to_world = pose(from.get("station_transform", from.get("transform")))
    var pairs: Array = []
    for stored in resolution.get("socket_pairs", []):
        var pair: Dictionary = stored.duplicate(true)
        pair.from_local_pose = pose(stored.get("from_local_pose"))
        pair.to_local_pose = pose(stored.get("to_local_pose"))
        pairs.append(pair)
    request.socket_pairs = pairs
    return _stop_adapter.resolve_station_placement(request)

func _arrivals(id: String, frame: Transform3D, core_positive: Vector3, native: Basis) -> Dictionary:
    if absf(core_positive.length() - 1.0) > 0.0001 or absf(native.determinant() - 1.0) > 0.0001 or not native.is_equal_approx(native.orthonormalized()):
        return fail("DIRECTION_FRAME_INVALID", id)
    var result: Dictionary = {}
    for direction in [-1, 1]:
        var station_travel: Vector3 = frame.basis.inverse() * core_positive * float(direction)
        var projection: float = station_travel.dot(Vector3.BACK)
        var engine: float = (-native.z).dot(core_positive * float(direction))
        if absf(absf(projection) - 1.0) > 0.0001 or absf(absf(engine) - 1.0) > 0.0001:
            return fail("DIRECTION_FRAME_INVALID", id)
        var physical: int = 1 if projection > 0 else -1
        var candidates: Array = []
        for marker in stops.stations[id].markers.stops:
            if int(marker.direction_z) == physical: candidates.append(marker)
        if candidates.size() != 1: return fail("TRACK_DIRECTION_AMBIGUOUS", id)
        var assigned: int = 1 if engine > 0 else -1
        # TZ67 track is a logical route selector; V05 track is the actual
        # station rail. Preserve both, rather than silently opening the wrong side.
        result[str(direction)] = {"track_id": int(candidates[0].track), "physical_direction": physical,
            "trip_track": 1 if direction == 1 else 2, "assigned_cab_direction": assigned,
            "active_cab": stops.train_reference.cab_by_engine_direction[str(assigned)]}
    return {"ready": true, "arrivals": result, "error": null}

func bind_navigation(id: String, track: int, navigation: Dictionary, source_marker: Dictionary) -> Dictionary:
    if not read() or not stops.stations.has(id) or track not in [1, 2]: return fail("BOARDING_BINDING_UNKNOWN", id)
    if not _provenance(source_marker): return fail("BOARDING_SOURCE_UNCONFIRMED", id)
    for key in ["area", "walk", "height", "obstacles"]:
        if not navigation.has(key): return fail("NAVIGATION_DATA_INCOMPLETE", id + ":" + key)
    var area: Variant = _rect(navigation.area)
    var walk: Variant = _rect(navigation.walk)
    if area == null or walk == null or not area.encloses(walk): return fail("NAVIGATION_DATA_INVALID", id)
    if not _number(navigation.height) or not navigation.obstacles is Array: return fail("NAVIGATION_DATA_INVALID", id)
    for obstacle in navigation.obstacles:
        if _rect(obstacle) == null: return fail("NAVIGATION_OBSTACLE_INVALID", id)
    var marks: Dictionary = stops.stations[id].markers
    var interval: Variant = marks.get("boarding_z", marks.get("boarding_threshold_z"))
    # Full navigation plus actual stop evidence, not the decorative platform slab.
    var lo: float = area.position.y
    var hi: float = area.end.y
    if interval is Array:
        lo = maxf(lo, float(interval[0]))
        hi = minf(hi, float(interval[1]))
    if hi <= lo: return fail("BOARDING_INTERVAL_EMPTY", id)
    return {"ready": true, "binding": {"station_id": id, "track_id": track, "coordinate_space": "station_local",
        "kind": "prepared_navigation", "source_marker": source_marker.duplicate(true),
        "bounds": AABB(Vector3(area.position.x, float(navigation.height), lo), Vector3(area.size.x, 0, hi - lo)),
        "navigation": navigation.duplicate(true), "waiting_walk": walk,
        "stop_source": stops.stations[id].source, "door_approaches_ready": false}, "error": null}

func passenger_spawn(id: String, spawn_id: String, service: Node, station_index: int, facing: Basis, direction: int) -> Dictionary:
    # Delegate candidate search, obstacle checks, actual floor and capsule checks
    # to the existing native player service. This is called by the game, never CI.
    if not read() or not stops.stations.has(id): return fail("STATION_NOT_FOUND", id)
    if spawn_id != "passenger_platform": return fail("SPAWN_ID_UNKNOWN", spawn_id)
    if direction not in [-1, 1] or not facing.is_equal_approx(facing.orthonormalized()) or absf(facing.determinant() - 1.0) > 0.0001:
        return fail("PLAYER_LOOK_UNCONFIRMED", id)
    for method in ["platform_spawn", "_safe_platform_spawn"]:
        if not is_instance_valid(service) or not service.has_method(method): return fail("PLAYER_SPAWN_SERVICE_UNBOUND", method)
    var manager: Node = service.line.passengers as Node
    if not is_instance_valid(manager) or not manager.platform_spawn_ready(station_index): return fail("PLAYER_NAVIGATION_UNREADY", id)
    if str(service.line.stations[station_index].module_id) != id: return fail("STATION_CONTEXT_MISMATCH", id)
    var spawn_record: Dictionary = {}
    for record in registry.spawns:
        if record.module_id == id and record.spawn_id == spawn_id: spawn_record = record
    if spawn_record.is_empty(): return fail("SPAWN_SOURCE_UNCONFIRMED", id)
    var station: Node3D = service.line.station_instance(station_index) as Node3D
    if not is_instance_valid(station): return fail("STATION_INSTANCE_MISSING", id)
    var point: Vector3
    if spawn_record.get("marker_validation_status") == "CONFIRMED":
        var marker: Node3D = station.get_node_or_null(NodePath(str(spawn_record.marker_path))) as Node3D
        if marker == null: return fail("PASSENGER_MARKER_MISSING", id)
        var expected: Variant = pose(spawn_record.candidate_transform)
        var actual: Transform3D = station.global_transform.affine_inverse() * marker.global_transform
        if expected == null or not actual.is_equal_approx(expected): return fail("PASSENGER_MARKER_VERSION_CONFLICT", id)
        point = marker.global_position
    else:
        # Preserve the four previously agreed stations' existing native route.
        point = service.platform_spawn(station_index)
    var location: Dictionary = _active_locations.get(id, {})
    if typeof(location.get("trip_positive_world")) != TYPE_VECTOR3: return fail("STATION_WORLD_BINDING_UNRESOLVED", id)
    var train: Node3D = service.train.train as Node3D
    if not is_instance_valid(train): return fail("NATIVE_TRAIN_MISSING", id)
    var directions: Dictionary = _arrivals(id, station.global_transform, location.trip_positive_world, train.global_transform.basis)
    if not directions.ready: return directions
    var selector: Dictionary = directions.arrivals[str(direction)]
    var safe: Vector3 = service.call("_safe_platform_spawn", station_index, point)
    if not is_finite(safe.x) or not is_finite(safe.y) or not is_finite(safe.z): return fail("SAFE_PLAYER_SPAWN_UNRESOLVED", id)
    return {"ready": true, "module_id": id, "spawn_id": spawn_id, "spawn_type": "player_passenger",
        "transform": Transform3D(facing, safe), "coordinate_space": "world", "direction": direction,
        "source_marker": spawn_record.source_marker.duplicate(true), "candidate_anchor_world": point,
        "platform_id": id + ":track" + str(selector.track_id), "physical_track_id": selector.track_id,
        "physical_direction": selector.physical_direction, "trip_direction_domain": "core",
        "validation_status": "RUNTIME_CONFIRMED", "error": null}

func bind_doors(binding: Dictionary, manager: Node, actual_train: Node3D, station_to_world: Transform3D) -> Dictionary:
    if not binding.get("ready", false) or not is_instance_valid(manager): return fail("BOARDING_BINDING_UNREADY", "navigation")
    # The existing manager supports axis-aligned global Rect2, not arbitrary
    # rotated floor polygons. Reject a rotated frame rather than enlarge its AABB.
    var z: Vector3 = station_to_world.basis.z
    if absf(z.x) > 0.0001 or absf(z.y) > 0.0001 or absf(absf(z.z) - 1.0) > 0.0001:
        return fail("NPC_ROTATED_NAVIGATION_ADAPTATION_REQUIRED", str(binding.station_id))
    if not is_instance_valid(actual_train): return fail("NATIVE_TRAIN_MISSING", str(binding.station_id))
    var layout: RefCounted = manager.get("layout") as RefCounted
    if layout == null or not layout.has_method("select_platform") or layout.doors.is_empty(): return fail("NATIVE_DOOR_LAYOUT_UNREADY", str(binding.station_id))
    if layout.cars.size() != 4: return fail("NATIVE_CONSIST_INCOMPLETE", str(binding.station_id))
    for car in layout.cars:
        if not is_instance_valid(car) or not actual_train.is_ancestor_of(car): return fail("DOOR_LAYOUT_TRAIN_MISMATCH", str(binding.station_id))
    var record: Dictionary = binding.duplicate(true)
    var height: float = (station_to_world * Vector3(0, binding.bounds.position.y, 0)).y
    var box: AABB = station_to_world * binding.bounds
    var original: RefCounted = manager.get("navigation") as RefCounted
    if original == null: return fail("NATIVE_NAVIGATION_UNREADY", str(binding.station_id))
    var nav: RefCounted = original.get_script().new()
    if not nav.read_prepared(binding.navigation, station_to_world): return fail("NATIVE_NAVIGATION_UNREADY", str(binding.station_id))
    var count: int = layout.select_platform(Rect2(box.position.x, box.position.z, box.size.x, box.size.z), height, nav)
    if count <= 0: return fail("NO_USABLE_NATIVE_DOORS", str(binding.station_id))
    record.native_train_to_world = actual_train.global_transform
    record.door_approaches_ready = true
    record.usable_doors = count
    record.validation_status = "RUNTIME_CONFIRMED"
    return {"ready": true, "binding": record, "error": null}

func navigation_from_manager(id: String, manager: Node, station_to_world: Transform3D) -> Dictionary:
    if not is_instance_valid(manager): return fail("PASSENGER_SERVICE_MISSING", id)
    var line: Node = manager.get("_line") as Node
    if not is_instance_valid(line): return fail("NPC_WORLD_CONTEXT_MISSING", id)
    if not station_to_world.basis.y.is_equal_approx(Vector3.UP) or absf(station_to_world.basis.z.x) > 0.0001:
        return fail("NPC_ROTATED_NAVIGATION_ADAPTATION_REQUIRED", id)
    var index := -1
    for record in line.stations:
        if str(record.module_id) == id: index = int(record.index)
    if index < 0 or not manager.platform_spawn_ready(index): return fail("PLATFORM_COLLISION_UNREADY", id)
    var nav: RefCounted = manager.get("_platforms")[index].navigation
    var data: Dictionary = nav.portable_data()
    var frame := station_to_world.affine_inverse()
    var local: Dictionary = {"height": (frame * Vector3(0, float(data.height), 0)).y, "obstacles": []}
    for key in ["area", "walk"]:
        local[key] = _local_rect(data[key], float(data.height), frame)
    for obstacle in data.obstacles: local.obstacles.append(_local_rect(obstacle, float(data.height), frame))
    return {"ready": true, "navigation": local, "source_marker": registry.boarding[id].navigation_source, "error": null}

func _local_rect(values: Array, height: float, frame: Transform3D) -> Array:
    var box: AABB = frame * AABB(Vector3(float(values[0]), height, float(values[1])), Vector3(float(values[2]), 0, float(values[3])))
    return [box.position.x, box.position.z, box.size.x, box.size.z]

func _rect(value: Variant) -> Variant:
    if not value is Array or value.size() != 4: return null
    for number in value:
        if not _number(number): return null
    if float(value[2]) <= 0 or float(value[3]) <= 0: return null
    return Rect2(float(value[0]), float(value[1]), float(value[2]), float(value[3]))

func _number(value: Variant) -> bool:
    return (value is int or value is float) and is_finite(float(value))

func _provenance(value: Dictionary) -> bool:
    var commit: String = str(value.get("commit", ""))
    return commit.length() == 40 and commit.is_valid_hex_number(false) and not str(value.get("path", "")).is_empty() and not str(value.get("anchor", "")).is_empty()

func _vector(value: Array) -> Vector3:
    return Vector3(float(value[0]), float(value[1]), float(value[2]))

func fail(code: String, message: String) -> Dictionary:
    return {"ready": false, "error": {"code": code, "message": message}}

func _native_context(context: Dictionary) -> Dictionary:
    if context.get("mode") == "assembled_full_line":
        var host: Node3D = context.get("line") as Node3D
        var profile: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://integration/full_line_profile.json"))
        if not is_instance_valid(host) or not profile is Dictionary or host.get("layout") != profile.layout:
            return fail("FULL_LINE_PROFILE_CONFLICT", "source-backed project layout")
        if context.get("station_ids") != profile.layout.station_module_ids or context.station_ids.size() != 15:
            return fail("FULL_LINE_ORDER_CONFLICT", "15 stations required")
        for record in host.path.stations:
            var frame: Variant = context.station_frames.get(str(record.module_id))
            if not frame is Transform3D or not frame.is_equal_approx(Transform3D(Basis.IDENTITY, Vector3(0,0,float(record.root_z)))):
                return fail("FULL_LINE_FRAME_CONFLICT", str(record.module_id))
        return {"ready": true, "error": null}
    if context.get("mode") != "existing_authored_web": return fail("NATIVE_ROUTE_PROFILE_UNKNOWN", str(context.get("mode")))
    var line: Node3D = context.get("line") as Node3D
    var actor: Node3D = context.get("actor") as Node3D
    if not is_instance_valid(line) or not is_instance_valid(actor) or actor.get("line") != line:
        return fail("NATIVE_ROUTE_CONTROLLER_UNBOUND", "Bind the actual existing LineTrain")
    if not line.global_transform.is_equal_approx(Transform3D.IDENTITY) or line.get("path") == null:
        return fail("NATIVE_ROUTE_FRAME_UNSUPPORTED", "Existing path is world-aligned")
    if context.get("layout_source", {}).get("commit") != "4889e2ccf741c3362b20f77b6671a1c78f5063dd" or context.layout_source.get("path") != "metro2/modules/line/route_layout.json":
        return fail("NATIVE_ROUTE_SOURCE_CONFLICT", "Keep the pinned saved route layout")
    var saved: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://modules/line/route_layout.json"))
    if not saved is Dictionary or line.get("layout") != saved:
        return fail("NATIVE_ROUTE_LAYOUT_CONFLICT", "Runtime layout differs from the prepared source")
    if context.get("station_ids") != saved.station_module_ids or context.station_ids.size() != 10:
        return fail("NATIVE_ROUTE_ORDER_CONFLICT", "Ten-station WEB profile")
    if context.get("station_frames", {}).size() != 10: return fail("NATIVE_ROUTE_FRAMES_INCOMPLETE", "ten roots required")
    for record in line.path.stations:
        var id: String = str(record.module_id)
        var frame: Variant = context.station_frames.get(id)
        var actual := Transform3D(Basis.IDENTITY, Vector3(0, 0, float(record.root_z)))
        if not frame is Transform3D or not frame.is_equal_approx(actual): return fail("NATIVE_ROUTE_DATUM_CONFLICT", id)
    return {"ready": true, "error": null}
