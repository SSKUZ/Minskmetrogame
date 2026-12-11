extends RefCounted
## Instance window, not a second resource loader or train controller.
const Stops = preload("res://integration/station_stop_adapter.gd")
var stops: RefCounted = Stops.new()
var bindings: RefCounted
var parent: Node3D
var route: Array = []
var locations: Dictionary = {}
var segments: Array = []
var held: Dictionary = {}
var ports: Dictionary = {}
var _busy := false
var binding_registry: RefCounted
var native_manager: Node
var physical_order: Array = []
var native_route_context: Dictionary = {}

func configure(coordinator: RefCounted, root: Node3D, order: Array, world: Dictionary) -> void:
    bindings = coordinator
    parent = root
    route = order.duplicate()
    native_route_context = world.get("native_route_context", {}).duplicate()
    physical_order = native_route_context.get("station_ids", route).duplicate()
    locations = world.get("locations", {}).duplicate(true)
    segments = world.get("segments", []).duplicate(true)
    ports = world.get("ports", {}).duplicate()
    binding_registry = world.get("binding_registry")

func provenance(value: Variant) -> bool:
    if not value is Dictionary: return false
    var commit: String = str(value.get("commit", ""))
    return commit.length() == 40 and commit.is_valid_hex_number(false) and not str(value.get("path", "")).is_empty() and not str(value.get("anchor", "")).is_empty()

func preflight(id: String, direction: int, native_basis: Basis) -> Dictionary:
    if not locations.has(id): return fail("LOCATION_FRAME_UNCONFIRMED", id)
    var item: Dictionary = locations[id]
    if not provenance(item.get("source_marker")): return fail("LOCATION_PROVENANCE_MISSING", id)
    if typeof(item.get("station_to_world")) != TYPE_TRANSFORM3D: return fail("TRANSFORM_MISSING", id)
    if typeof(item.get("trip_positive_world")) != TYPE_VECTOR3: return fail("TRIP_AXIS_UNCONFIRMED", id)
    var selector: Dictionary = item.get("arrivals", {}).get(str(direction), {})
    for key in ["track_id", "physical_direction", "assigned_cab_direction", "active_cab"]:
        if not selector.has(key): return fail("ARRIVAL_BINDING_UNCONFIRMED", id + ":" + key)
    var query: Dictionary = selector.duplicate(true)
    query.merge({"station_id": id, "trip_direction": direction, "trip_direction_domain": "core",
        "station_to_world": item.station_to_world, "trip_positive_world": item.trip_positive_world,
        "train_basis_world": native_basis}, true)
    var boarding: Dictionary = item.get("boarding_by_track", {}).get(str(int(query.track_id)), item.get("boarding_binding", {}))
    if not boarding.is_empty(): query.boarding_binding = boarding
    for record in item.get("depot_stops", []):
        var registered: Dictionary = stops.register_depot_binding(id, record)
        if not registered.ready: return registered
    for record in item.get("spawns", []):
        var registered: Dictionary = stops.register_spawn_binding(id, record)
        if not registered.ready: return registered
    return {"ready": true, "query": query, "error": null}

func coordinates(id: String, direction: int, native_basis: Basis, spawn: bool = false, require_boarding: bool = true) -> Dictionary:
    var checked := preflight(id, direction, native_basis)
    if not checked.ready: return checked
    var query: Dictionary = checked.query
    if spawn: return stops.resolve_spawn_pose(query)
    query.required_contracts = ["alignment", "tunnel_socket"] if id in route else ["alignment"]
    if id in route and require_boarding: query.required_contracts.append("boarding_bounds")
    return stops.resolve_train_alignment(query)

func window_ids(station: String) -> Array:
    var index := physical_order.find(station)
    if index < 0: return []
    var result: Array = []
    for i in range(maxi(0, index - 1), mini(physical_order.size(), index + 2)): result.append(physical_order[i])
    return result

func window_ready(station: String) -> bool:
    if _busy: return false
    var needed := window_ids(station)
    if needed.is_empty(): return false
    for id in needed:
        if not held.has(id): return false
    for i in range(route.size() - 1):
        if not route[i] in needed or not route[i + 1] in needed: continue
        var linked := false
        for record in held.values():
            var endpoints: Array = record.get("endpoints", [])
            if route[i] in endpoints and route[i + 1] in endpoints: linked = true
        if not linked: return false
    return true

func prepare_window(station: String, protected_locations: Array, direction: int, native_basis: Basis) -> Dictionary:
    if _busy: return fail("STREAM_BUSY", station)
    var keep: Array = window_ids(station)
    if keep.is_empty(): return fail("STATION_NOT_FOUND", station)
    if native_route_context.get("mode") == "assembled_full_line":
        if station == "uruchye" and not "depot" in keep: keep.append("depot")
        if station == "malinovka" and not "depot_malinovka" in keep: keep.append("depot_malinovka")
    for id in protected_locations:
        if not id in keep: keep.append(id)
    # Validate the complete window before constructing its first instance.
    for id in keep:
        if not locations.has(id): return fail("LOCATION_FRAME_UNCONFIRMED", str(id))
        if id in route:
            var pose := coordinates(str(id), direction, native_basis, false, false)
            if not pose.ready: return pose
    _busy = true
    for id in keep:
        var result: Dictionary = await acquire_location(str(id))
        if not result.ready:
            _busy = false
            return result
    # Build only connectors whose actual two endpoints are resident. A provider
    # must initialize the existing tunnel provider from surveyed socket/path data.
    for segment in segments:
        if not segment is Dictionary:
            _busy = false
            return fail("TUNNEL_BINDING_INVALID", "segment")
        if not segment.get("from", "") in keep or not segment.get("to", "") in keep: continue
        var key: String = "segment:" + str(segment.get("id", ""))
        if held.has(key): continue
        if not provenance(segment.get("source_marker")) or not segment.get("module_id", "") in ["tunnel_16m", "tunnel_connector"]:
            _busy = false
            return fail("TUNNEL_SOCKET_BINDING_UNCONFIRMED", key)
        var tunnel_context: Dictionary = segment.get("parameters", {}).duplicate(true)
        if segment.has("native_segment"):
            tunnel_context.native_segment = segment.native_segment.duplicate(true)
            tunnel_context.endpoints = [segment.from, segment.to]
            var native_result: Dictionary = await bindings.load_module("tunnel_16m", parent, tunnel_context)
            if not native_result.ready:
                _busy = false
                return native_result
            held[key] = {"result": native_result, "endpoints": [segment.from, segment.to]}
            continue
        var sockets: Dictionary = {}
        for endpoint in ["from", "to"]:
            var pose: Dictionary = coordinates(str(segment[endpoint]), direction, native_basis, false, false)
            if not pose.ready:
                _busy = false
                return pose
            var socket_id: String = str(segment.get(endpoint + "_socket", ""))
            for socket in pose.get("tunnel_socket", []):
                if str(socket.record.get("id", "")) == socket_id: sockets[endpoint] = socket
            if not sockets.has(endpoint):
                _busy = false
                return fail("TUNNEL_SOCKET_BINDING_UNCONFIRMED", key + ":" + endpoint)
        tunnel_context.world_binding = {"source_marker": segment.source_marker, "sockets": sockets,
            "path": segment.get("path", [])}
        var result: Dictionary = await bindings.load_module(str(segment.module_id), parent, tunnel_context)
        if not result.ready:
            _busy = false
            return result
        held[key] = {"result": result, "endpoints": [segment.from, segment.to]}
    # Each adjacent loaded pair must have a real connector, never an empty gap.
    for i in range(route.size() - 1):
        if not route[i] in keep or not route[i + 1] in keep: continue
        var found := false
        for record in held.values():
            if record.get("endpoints", []).has(route[i]) and record.get("endpoints", []).has(route[i + 1]): found = true
        if not found:
            _busy = false
            return fail("TUNNEL_LINK_MISSING", str(route[i]) + " -> " + str(route[i + 1]))
    for key in held.keys():
        var endpoints: Array = held[key].get("endpoints", [key])
        var retain := false
        for id in endpoints:
            if id in keep: retain = true
        if retain: continue
        var can_release: Callable = ports.get("can_release_location", Callable())
        if not can_release.is_valid() or can_release.call(endpoints) != true: continue
        if is_instance_valid(native_manager):
            var line: Node = native_manager.get("_line") as Node
            if not is_instance_valid(line):
                _busy = false
                return fail("NPC_WORLD_CONTEXT_MISSING", str(key))
            var indexes: Array = []
            for id in endpoints:
                if not id in route: continue
                for record in line.stations:
                    if str(record.module_id) == id: indexes.append(int(record.index))
            var occupied := false
            for index in indexes:
                if not native_manager.can_unload_platform(index): occupied = true
            if occupied: continue
            for index in indexes: native_manager.remove_platform(index)
        var released: Dictionary = await bindings.release_module(str(held[key].result.release.owner_token))
        if not released.ready:
            _busy = false
            return released
        held.erase(key)
    if is_instance_valid(native_manager):
        var boarding: Dictionary = bind_native_platforms(native_manager)
        if not boarding.ready:
            _busy = false
            return boarding
    _busy = false
    return {"ready": true, "locations": keep, "error": null}

func bind_native_platforms(manager: Node) -> Dictionary:
    if binding_registry == null: return fail("BINDING_REGISTRY_MISSING", "boarding")
    native_manager = manager
    for id in held:
        if not id in route: continue
        var frame: Transform3D = locations[id].station_to_world
        var actual: Dictionary = binding_registry.navigation_from_manager(str(id), manager, frame)
        if not actual.ready: return actual
        var by_track: Dictionary = {}
        for track in [1, 2]:
            var bound: Dictionary = binding_registry.bind_navigation(str(id), track, actual.navigation, actual.source_marker)
            if not bound.ready: return bound
            var binding: Dictionary = bound.binding
            binding.ready = true
            by_track[str(track)] = binding
        locations[id].boarding_by_track = by_track
    return {"ready": true, "error": null}

func acquire_location(id: String) -> Dictionary:
    if held.has(id): return held[id].result
    if not locations.has(id): return fail("LOCATION_FRAME_UNCONFIRMED", id)
    var parameters: Dictionary = locations[id].get("parameters", {}).duplicate(true)
    parameters.station_id = id if id in route else ""
    parameters.world_binding = locations[id]
    var result: Dictionary = await bindings.load_module(id, parent, parameters)
    if not result.ready: return result
    if not result.instance is Node3D:
        await bindings.release_module(str(result.release.owner_token))
        return fail("LOCATION_INSTANCE_INVALID", id)
    # Whole-module placement only. Geometry, platforms and local markers stay intact.
    result.instance.global_transform = locations[id].station_to_world
    held[id] = {"result": result}
    if is_instance_valid(native_manager) and id in route:
        var line: Node = native_manager.get("_line") as Node
        if not is_instance_valid(line): return fail("NPC_WORLD_CONTEXT_MISSING", id)
        var found := false
        for record in line.stations:
            if str(record.module_id) != id: continue
            found = true
            await native_manager.add_platform(record, result.instance)
            if not native_manager.platform_ready(int(record.index)):
                return fail("NATIVE_PLATFORM_UNREADY", str(native_manager.platform_error(int(record.index))))
        if not found: return fail("NPC_STATION_CONTEXT_MISSING", id)
    return result

func shutdown() -> void:
    while _busy: await parent.get_tree().process_frame
    var keys: Array = held.keys()
    keys.reverse()
    for key in keys:
        await bindings.release_module(str(held[key].result.release.owner_token))
    held.clear()

func fail(code: String, message: String) -> Dictionary:
    return {"ready": false, "error": {"code": code, "message": message}}

func spawn_candidate(id: String, direction: int, native_basis: Basis) -> Dictionary:
    var checked := preflight(id, direction, native_basis)
    if not checked.ready: return checked
    return stops.resolve_spawn_candidate(checked.query)

func update_motion(_direction: int, _speed: float) -> void:
    # Native LineTrain compatibility port, no motion integration.
    pass

func approach_limit(distance: float, direction: int, bounds: AABB) -> float:
    var host: Node = native_route_context.get("line") as Node
    if not is_instance_valid(host): return distance
    var ranges: Array = []
    for id in held:
        var endpoints: Array = held[id].get("endpoints",[])
        if not endpoints.is_empty():
            for link in segments:
                if "segment:"+str(link.id) == str(id) and link.has("native_segment"):
                    ranges.append(Vector2(float(link.native_segment.low),float(link.native_segment.high)))
        elif id in route:
            var record: Dictionary = host._record(str(id))
            ranges.append(Vector2(float(record.low),float(record.high)))
        else:
            var node: Node3D = held[id].result.instance as Node3D
            if node != null and node.has_meta("native_world_bounds"):
                var box: AABB = node.get_meta("native_world_bounds")
                ranges.append(Vector2(box.position.z,box.end.z))
    var low := distance
    var high := distance
    var changed := true
    var connected := false
    while changed:
        changed = false
        for interval in ranges:
            if interval.x > high+0.001 or interval.y < low-0.001: continue
            connected = true
            if interval.x < low or interval.y > high:
                low = minf(low,interval.x)
                high = maxf(high,interval.y)
                changed = true
    if not connected: return distance
    return low-bounds.position.z if direction > 0 else high-bounds.end.z
