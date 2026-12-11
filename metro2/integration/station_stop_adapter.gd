extends RefCounted
## Pure coordinates only. No nodes, controls, scene creation, movement or fallback.
## resolve_stop_pose needs trip_positive_in_station and train_basis_station.
## World/alignment methods instead need station_to_world, trip_positive_world,
## train_basis_world. Axes describe the requested trip domain, never a reversor.
const DATA_PATH := "res://integration/station_stop_bindings.json"
const EPS := 0.0001 # Numeric consistency tolerance, never a placement offset.
var _data: Dictionary = {}
var _load_error := ""
var _depot_stops: Dictionary = {}
var _spawns: Dictionary = {}

func configure(data: Dictionary) -> void:
    _data = data.duplicate(true)
    _load_error = ""
    _depot_stops.clear()
    _spawns.clear()

func _load() -> bool:
    if not _data.is_empty():
        if not (_data.get("stations") is Dictionary and _data.get("depots") is Dictionary and _data.get("train_reference") is Dictionary):
            _load_error = "Missing station/depot/train-reference dictionaries"
            return false
        return true
    if not _load_error.is_empty(): return false
    var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(DATA_PATH))
    if not parsed is Dictionary:
        _load_error = "Coordinate binding data is missing or invalid"
        return false
    _data = parsed
    return _load()

func _result(q: Dictionary) -> Dictionary:
    return {"station_id":q.get("station_id", ""), "track_id":q.get("track_id", null),
        "physical_direction":q.get("physical_direction", null), "trip_direction":q.get("trip_direction", null),
        "trip_direction_domain":q.get("trip_direction_domain", ""),
        "assigned_cab_direction":q.get("assigned_cab_direction", null), "active_cab":q.get("active_cab", ""),
        "coordinate_space":"station_local", "local_pose":null, "world_pose":null,
        "train_alignment":null, "source_marker":{}, "ready":false, "error":null,
        "ready_contracts":{"stop":false,"world":false,"alignment":false,"boarding_bounds":false,"tunnel_socket":false,"SpawnPose":false}}

func _fail(r: Dictionary, code: String, message: String) -> Dictionary:
    r.ready = false
    r.error = {"code":code,"message":message}
    return r

func _number(v: Variant) -> bool:
    return typeof(v) in [TYPE_INT,TYPE_FLOAT] and is_finite(float(v))

func _integer(v: Variant) -> bool:
    return _number(v) and float(v) == float(int(v))

func _vector(v: Variant) -> Variant:
    if typeof(v) == TYPE_VECTOR3:
        return v if is_finite(v.x) and is_finite(v.y) and is_finite(v.z) else null
    if v is Array and v.size() == 3 and _number(v[0]) and _number(v[1]) and _number(v[2]):
        return Vector3(float(v[0]),float(v[1]),float(v[2]))
    return null

func _basis(b: Basis) -> bool:
    if _vector(b.x) == null or _vector(b.y) == null or _vector(b.z) == null: return false
    return absf(b.determinant()-1.0) <= EPS and b.is_equal_approx(b.orthonormalized())

func _pose(v: Variant) -> bool:
    return typeof(v) == TYPE_TRANSFORM3D and _vector(v.origin) != null and _basis(v.basis)

func _source(v: Variant) -> bool:
    if not v is Dictionary: return false
    for key in ["path","commit","anchor"]:
        if not v.get(key) is String or str(v[key]).is_empty(): return false
    var commit: String = str(v.commit)
    return commit.length() == 40 and commit.is_valid_hex_number(false)

func _selector(q: Dictionary) -> bool:
    return (q.get("station_id") is String and not str(q.station_id).is_empty()
        and _integer(q.get("track_id")) and int(q.track_id) in [1,2]
        and _integer(q.get("physical_direction")) and int(q.physical_direction) in [-1,1]
        and _integer(q.get("assigned_cab_direction")) and int(q.assigned_cab_direction) in [-1,1]
        and q.get("active_cab") is String)

func _key(q: Dictionary) -> String:
    return "%s:%d:%d:%d:%s" % [q.station_id,int(q.track_id),int(q.physical_direction),int(q.assigned_cab_direction),q.active_cab]

func _marker_binding(q: Dictionary) -> Dictionary:
    var r := _result(q)
    if not _load(): return _fail(r,"BINDING_DATA_INVALID",_load_error)
    if _data.get("units") != "metres": return _fail(r,"UNKNOWN_COORDINATE_SPACE","Bindings must use station-local metres")
    var id: String = str(q.get("station_id", ""))
    if _data.get("depots",{}).has(id):
        if not _selector(q): return _fail(r,"DEPOT_BINDING_UNCONFIRMED","Depot requires an exact track/direction/cab binding")
        var depot: Dictionary = _depot_stops.get(_key(q),{})
        if depot.is_empty(): return _fail(r,"DEPOT_BINDING_UNCONFIRMED","No authored depot stop is registered")
        r.source_marker = depot.source_marker.duplicate(true)
        r.local_pose = depot.local_pose
        r.native_train_anchor = depot.native_train_anchor
        r.reference_kind = "authored_depot_anchor"
        r.ready = true
        return r
    if not _data.get("stations",{}).has(id): return _fail(r,"STATION_NOT_FOUND","Unknown station ID")
    if not _integer(q.get("track_id")) or int(q.track_id) not in [1,2]: return _fail(r,"TRACK_NOT_FOUND","Track must be an authored track1 or2")
    if not _integer(q.get("physical_direction")) or int(q.physical_direction) not in [-1,1]: return _fail(r,"DIRECTION_UNSUPPORTED","Physical direction must be -1 or1 in station Z")
    if not _data.stations[id] is Dictionary: return _fail(r,"MARKER_INVALID","Station binding is not a dictionary")
    var entry: Dictionary = _data.stations[id]
    if not entry.get("markers") is Dictionary or not entry.get("source") is Dictionary or not entry.get("rail") is Dictionary or not entry.get("sockets") is Array:
        return _fail(r,"MARKER_INVALID","Station markers, provenance, rail or sockets are malformed")
    for key in ["marker_path","commit","marker_git_blob"]:
        if not (entry.source.get(key) is String) or str(entry.source[key]).is_empty(): return _fail(r,"MARKER_INVALID","Marker provenance is incomplete")
    var markers: Dictionary = entry.markers
    if markers.get("module_id") != id or markers.get("units") != "metres": return _fail(r,"MARKER_INVALID","Marker identity or units differ from station binding")
    var stops: Variant = markers.get("stops")
    if not stops is Array or stops.is_empty(): return _fail(r,"STOP_MARKER_MISSING","Missing or empty /stops array")
    var selected: Dictionary = {}
    var selected_index := -1
    var track_found := false
    for i in stops.size():
        var item: Variant = stops[i]
        if not item is Dictionary or not _integer(item.get("track")) or not _integer(item.get("direction_z")):
            return _fail(r,"MARKER_INVALID","Malformed stop selectors")
        if int(item.track) not in [1,2] or int(item.direction_z) not in [-1,1]: return _fail(r,"MARKER_INVALID","Invalid authored track or direction")
        if int(item.track) != int(q.track_id): continue
        track_found = true
        if int(item.direction_z) != int(q.physical_direction): continue
        if selected_index >= 0: return _fail(r,"MARKER_INVALID","Duplicate stop selector")
        selected = item
        selected_index = i
    if not track_found: return _fail(r,"TRACK_NOT_FOUND","Track is absent from station markers")
    if selected_index < 0: return _fail(r,"DIRECTION_UNSUPPORTED","No stop marker for this track and physical direction")
    var envelope: Variant = markers.get("consist_local_z")
    if not envelope is Array or envelope.size() != 2 or not _number(envelope[0]) or not _number(envelope[1]): return _fail(r,"MARKER_INVALID","Missing measured V106 envelope")
    if float(envelope[1]) <= float(envelope[0]): return _fail(r,"MARKER_INVALID","Invalid V106 envelope order")
    for key in ["nose_z","tail_z"]:
        if not _number(selected.get(key)): return _fail(r,"MARKER_INVALID","Missing finite " + key)
    var length: float = float(envelope[1])-float(envelope[0])
    if not _number(markers.get("consist_length_m")) or absf(length-float(markers.consist_length_m)) > EPS:
        return _fail(r,"MARKER_INVALID","Measured envelope and consist length disagree")
    if absf((float(selected.nose_z)-float(selected.tail_z))*float(q.physical_direction)-length) > EPS:
        return _fail(r,"MARKER_INVALID","Nose/tail planes disagree with direction or measured length")
    var track_x: Variant = null
    var socket_records: Array = []
    var socket_sides: Dictionary = {}
    for socket in entry.get("sockets",[]):
        if not socket is Dictionary or socket.get("track_id") != int(q.track_id): continue
        if not socket.get("record") is Dictionary: return _fail(r,"MARKER_INVALID","Socket record is malformed")
        var record: Dictionary = socket.get("record",{})
        var position: Variant = _vector(record.get("position"))
        if position == null or not _integer(record.get("outward_z")) or int(record.outward_z) not in [-1,1]: return _fail(r,"MARKER_INVALID","Invalid track socket")
        if track_x != null and absf(float(track_x)-position.x) > EPS: return _fail(r,"MARKER_INVALID","Station sockets disagree on track axis")
        if socket_sides.has(int(record.outward_z)): return _fail(r,"MARKER_INVALID","Duplicate socket direction on this track")
        socket_sides[int(record.outward_z)] = true
        track_x = position.x
        socket_records.append(socket.duplicate(true))
    if track_x == null: return _fail(r,"TRANSFORM_MISSING","No confirmed station-local track centre")
    var rail: Variant = entry.get("rail",{}).get("rail_head_y")
    if not _number(rail): return _fail(r,"MARKER_INVALID","Rail datum is absent")
    # This point is the leading conservative-envelope plane at rail datum.
    # It is NOT the old direction-dependent logical root_stop_z frame.
    r.head_position = Vector3(float(track_x),float(rail),float(selected.nose_z))
    r.expected_tail_z = float(selected.tail_z)
    r.envelope_local_z = Vector2(float(envelope[0]),float(envelope[1]))
    r.reference_kind = "leading_envelope_rail_datum"
    r.source_marker = {"path":entry.source.marker_path,"commit":entry.source.commit,
        "git_blob":entry.source.marker_git_blob,"anchor":"/stops/"+str(selected_index),"record":selected.duplicate(true)}
    r.tunnel_socket = socket_records
    r.ready_contracts.tunnel_socket = socket_records.size() == 2 and entry.rail.get("standard") == "MetroTunnelConnector/1"
    r.boarding_bounds = {"ready":false,"coordinate_space":"station_local","longitudinal_bounds_m":null,
        "error":"BOARDING_BOUNDS_UNCONFIRMED"}
    # Preserve real longitudinal evidence; neither a slab nor a Z interval is
    # silently promoted to a complete safe navigation/boarding volume.
    for key in ["boarding_z","boarding_threshold_z"]:
        if markers.has(key):
            var interval: Variant = markers[key]
            if not interval is Array or interval.size() != 2 or not _number(interval[0]) or not _number(interval[1]) or float(interval[0]) >= float(interval[1]):
                return _fail(r,"MARKER_INVALID","Authored boarding interval is invalid")
            r.boarding_bounds.longitudinal_bounds_m = markers[key].duplicate()
            r.boarding_bounds.source = entry.source.marker_path+"#/"+key
            break
    r.ready = true
    return r

func _directions(q: Dictionary, r: Dictionary) -> Dictionary:
    if _data.get("units") != "metres": return _fail(r,"UNKNOWN_COORDINATE_SPACE","Bindings must use station-local metres")
    if not _selector(q): return _fail(r,"CAB_UNDEFINED","An assigned engine direction and actual active_head.name are required")
    var reference: Dictionary = _data.get("train_reference",{})
    if reference.get("geometry_binding_confirmed") != true: return _fail(r,"TRAIN_GEOMETRY_UNCONFIRMED","V106 model provenance is not confirmed")
    if not reference.get("cab_by_engine_direction") is Dictionary: return _fail(r,"CAB_UNDEFINED","Cab direction binding is missing")
    var cab: String = str(reference.get("cab_by_engine_direction",{}).get(str(int(q.assigned_cab_direction)),""))
    if cab.is_empty() or cab != str(q.active_cab): return _fail(r,"CAB_DIRECTION_MISMATCH","Assigned direction does not match the V03 active cab")
    if not _integer(q.get("trip_direction")) or int(q.trip_direction) not in [-1,1] or q.get("trip_direction_domain") not in ["core","engine"]:
        return _fail(r,"DIRECTION_UNSUPPORTED","Trip direction must declare core or engine domain")
    if typeof(q.get("train_basis_station")) != TYPE_BASIS: return _fail(r,"TRANSFORM_MISSING","Native train basis in station coordinates is required")
    var basis: Basis = q.train_basis_station
    if not _basis(basis): return _fail(r,"TRANSFORM_INVALID","Train basis must preserve metres and handedness")
    var positive: Variant = _vector(q.get("trip_positive_in_station"))
    if positive == null: return _fail(r,"TRANSFORM_MISSING","Explicit positive trip axis in station space is required")
    if absf(positive.length()-1.0) > EPS: return _fail(r,"TRANSFORM_INVALID","Trip axis must be a unit direction")
    var travel := Vector3(0,0,float(q.physical_direction))
    if positive.dot(travel)*float(q.trip_direction) < 1.0-EPS: return _fail(r,"DIRECTION_MISMATCH","Trip axis and physical arrival direction disagree")
    if (-basis.z*float(q.assigned_cab_direction)).dot(travel) < 1.0-EPS:
        return _fail(r,"CAB_DIRECTION_MISMATCH","Active head would face away from the actual arrival")
    if q.trip_direction_domain == "engine" and positive.dot(-basis.z) < 1.0-EPS:
        return _fail(r,"DIRECTION_MISMATCH","Engine-positive axis must be the native train -Z axis")
    if basis.y.dot(Vector3.UP) < 1.0-EPS: return _fail(r,"TRANSFORM_INVALID","Train and station up axes disagree")
    r.ready = true
    return r

func _local(q: Dictionary) -> Dictionary:
    var r := _marker_binding(q)
    if not r.ready: return r
    r = _directions(q,r)
    if not r.ready: return r
    var basis: Basis = q.train_basis_station
    var reference: Dictionary = _data.train_reference
    var cab: String = str(q.active_cab)
    if r.reference_kind == "authored_depot_anchor":
        if not r.local_pose.basis.is_equal_approx(basis*r.native_train_anchor.basis):
            return _fail(r,"TRANSFORM_INVALID","Authored depot frame would rotate the native consist")
    else:
        r.local_pose = Transform3D(basis,r.head_position)
        if not reference.get("leading_extent_by_cab") is Dictionary: return _fail(r,"CAB_UNDEFINED","Cab envelope binding is missing")
        var extent: String = str(reference.get("leading_extent_by_cab",{}).get(cab,""))
        if extent not in ["min_z","max_z"]: return _fail(r,"CAB_UNDEFINED","No measured leading envelope for this cab")
        var body: Variant = _vector(reference.get("body_offset_m"))
        if body == null: return _fail(r,"TRAIN_GEOMETRY_UNCONFIRMED","Native body/rail offset is absent")
        var z: float = r.envelope_local_z.x if extent == "min_z" else r.envelope_local_z.y
        r.native_train_anchor = Transform3D(Basis.IDENTITY,Vector3(0,-body.y,z))
    r.ready_contracts.stop = true
    if q.has("boarding_binding"):
        var boarding: Variant = q.boarding_binding
        if not boarding is Dictionary or boarding.get("station_id") != q.station_id or boarding.get("track_id") != int(q.track_id):
            return _fail(r,"BOARDING_BOUNDS_UNCONFIRMED","Boarding bounds belong to a different station or track")
        if boarding.get("coordinate_space") != "station_local" or boarding.get("kind") not in ["prepared_navigation","authored_boarding"] or not _source(boarding.get("source_marker")):
            return _fail(r,"BOARDING_BOUNDS_UNCONFIRMED","Real navigation/authored boarding provenance is required; a platform slab is not accepted")
        if typeof(boarding.get("bounds")) != TYPE_AABB: return _fail(r,"BOARDING_BOUNDS_UNCONFIRMED","Actual boarding bounds are missing")
        var bounds: AABB = boarding.bounds
        if _vector(bounds.position) == null or _vector(bounds.size) == null or bounds.size.x <= 0 or bounds.size.z <= 0 or bounds.size.y < 0:
            return _fail(r,"MARKER_INVALID","Boarding bounds are invalid")
        r.boarding_bounds = boarding.duplicate(true)
        r.boarding_bounds.ready = true
        r.ready_contracts.boarding_bounds = true
    return r

func _world(q: Dictionary) -> Dictionary:
    var r := _result(q)
    if not _pose(q.get("station_to_world")): return _fail(r,"TRANSFORM_MISSING","A rigid, finite station-to-world Transform3D is required")
    if typeof(q.get("train_basis_world")) != TYPE_BASIS or not _basis(q.train_basis_world): return _fail(r,"TRANSFORM_MISSING","The unchanged native train world Basis is required")
    var trip_axis: Variant = _vector(q.get("trip_positive_world"))
    if trip_axis == null: return _fail(r,"TRANSFORM_MISSING","Explicit route-domain positive world axis is required")
    var frame: Transform3D = q.station_to_world
    var local := q.duplicate()
    local.train_basis_station = frame.basis.inverse()*q.train_basis_world
    local.trip_positive_in_station = frame.basis.inverse()*trip_axis
    r = _local(local)
    if not r.ready: return r
    r.world_pose = frame*r.local_pose
    r.arrival_direction_world = frame.basis*Vector3(0,0,float(q.physical_direction))
    r.coordinate_space = "world"
    r.ready_contracts.world = true
    if r.ready_contracts.boarding_bounds:
        r.boarding_bounds.world_bounds = frame*r.boarding_bounds.bounds
    if r.has("tunnel_socket"):
        for socket in r.tunnel_socket:
            var s: Dictionary = socket.record
            var socket_basis := Basis(Vector3.UP,PI if int(s.outward_z) < 0 else 0.0)
            socket.world_pose = frame*Transform3D(socket_basis,_vector(s.position))
    # Platform side is expressed in unchanged TRAIN coordinates, never inferred
    # from trip sign. The other real track establishes the island's inner side.
    var id: String = str(q.station_id)
    if _data.get("stations",{}).has(id) and _data.stations[id].get("platform_topology",{}).get("kind") == "island":
        var current_x: float = r.head_position.x
        var opposite_x: Variant = null
        for socket in _data.stations[id].sockets:
            if socket.track_id != int(q.track_id):
                var p: Variant = _vector(socket.record.get("position"))
                if p != null: opposite_x = p.x
        if opposite_x != null:
            var inner_world: Vector3 = frame.basis*Vector3(signf(float(opposite_x)-current_x),0,0)
            var side: float = q.train_basis_world.x.dot(inner_world)
            if absf(side) > 1.0-EPS: r.platform_side = 1 if side > 0 else -1
    return r

func _required(r: Dictionary, q: Dictionary) -> Dictionary:
    if not r.ready: return r
    var required: Variant = q.get("required_contracts",[])
    if not required is Array: return _fail(r,"CONTRACT_INVALID","required_contracts must be an array")
    for contract in required:
        if not r.ready_contracts.get(str(contract),false): return _fail(r,"CONTRACT_UNCONFIRMED","Required contract is not confirmed: "+str(contract))
    return r

func validate_stop_binding(q: Dictionary) -> Dictionary:
    # Full local binding validation, using supplied frames/axes and source data
    # only. No scene execution, placement or cab assignment is performed.
    return _required(_local(q),q)

func resolve_stop_pose(q: Dictionary) -> Dictionary:
    return _required(_local(q),q)

func resolve_world_pose(q: Dictionary) -> Dictionary:
    return _required(_world(q),q)

func resolve_train_alignment(q: Dictionary) -> Dictionary:
    var r := _world(q)
    if not r.ready: return r
    # Match the actual leading plane. Retain the supplied native basis even
    # when car04 leads: no 180-degree reversal of the consist is generated.
    r.train_alignment = r.world_pose*r.native_train_anchor.affine_inverse()
    if not r.train_alignment.basis.is_equal_approx(q.train_basis_world): return _fail(r,"TRANSFORM_INVALID","Alignment would rotate the native consist")
    if r.reference_kind == "leading_envelope_rail_datum":
        var tail_z: float = r.envelope_local_z.y if int(q.assigned_cab_direction) == 1 else r.envelope_local_z.x
        var body_y: float = float(_data.train_reference.body_offset_m[1])
        var local_tail: Vector3 = q.station_to_world.affine_inverse()*(r.train_alignment*Vector3(0,-body_y,tail_z))
        if absf(local_tail.z-float(r.expected_tail_z)) > EPS: return _fail(r,"MARKER_INVALID","Unchanged V106 tail does not match the authored stop")
    r.ready_contracts.alignment = true
    return _required(r,q)

func register_depot_binding(depot_id: String, binding: Dictionary) -> Dictionary:
    var r := _result(binding)
    if not _load() or not _data.get("depots",{}).has(depot_id): return _fail(r,"STATION_NOT_FOUND","Unknown depot ID")
    var b := binding.duplicate(true)
    b.station_id = depot_id
    if b.get("coordinate_space") != "station_local": return _fail(r,"UNKNOWN_COORDINATE_SPACE","Depot binding must declare station_local space")
    if not _selector(b) or not _source(b.get("source_marker")) or not _pose(b.get("local_pose")) or not _pose(b.get("native_train_anchor")):
        return _fail(r,"DEPOT_BINDING_UNCONFIRMED","Depot needs actual source-backed stop and native train anchor transforms")
    _depot_stops[_key(b)] = b
    r.ready = true
    return r

func register_spawn_binding(location_id: String, binding: Dictionary) -> Dictionary:
    var r := _result(binding)
    if not _load() or not (_data.get("stations",{}).has(location_id) or _data.get("depots",{}).has(location_id)):
        return _fail(r,"STATION_NOT_FOUND","Unknown spawn location")
    var b := binding.duplicate(true)
    b.station_id = location_id
    if b.get("coordinate_space") != "station_local": return _fail(r,"UNKNOWN_COORDINATE_SPACE","Spawn binding must declare station_local space")
    if not _selector(b) or not _pose(b.get("local_pose")) or not _source(b.get("source_marker")) or (b.get("safe") != true and b.get("validation_status") != "PENDING_VALIDATION"):
        return _fail(r,"SPAWN_SOURCE_UNCONFIRMED","An exact source-backed native-root candidate is required")
    if b.get("safe") == true and (not b.get("safe_evidence_id") is String or str(b.safe_evidence_id).is_empty()):
        return _fail(r,"SAFE_SPAWN_UNCONFIRMED","A source-backed exact train-root spawn and explicit safety evidence are required")
    if b.get("reference") != "native_train_root": return _fail(r,"UNKNOWN_COORDINATE_SPACE","Spawn must describe the unchanged native train root")
    _spawns[_key(b)] = b
    r.ready = true
    return r

func resolve_spawn_pose(q: Dictionary) -> Dictionary:
    return _resolve_spawn(q, true)

func resolve_spawn_candidate(q: Dictionary) -> Dictionary:
    # Coordinates are not collision evidence. Only initial construction may
    # request this result; gameplay relocation still requires resolve_spawn_pose.
    return _resolve_spawn(q, false)

func _resolve_spawn(q: Dictionary, require_safety: bool) -> Dictionary:
    var r := _result(q)
    if not _load(): return _fail(r,"BINDING_DATA_INVALID",_load_error)
    if not (_data.stations.has(str(q.get("station_id",""))) or _data.depots.has(str(q.get("station_id","")))):
        return _fail(r,"STATION_NOT_FOUND","Unknown spawn location")
    if not _selector(q): return _fail(r,"CAB_UNDEFINED","Spawn requires an exact direction/cab tuple")
    var b: Dictionary = _spawns.get(_key(q),{})
    if b.is_empty(): return _fail(r,"SPAWN_SOURCE_UNCONFIRMED","No exact native-root spawn; a stop/rail marker is not a root")
    if require_safety and b.get("safe") != true:
        return _fail(r,"SPAWN_PENDING_VALIDATION","Coordinates exist; runtime clearance has not been validated")
    if not _pose(q.get("station_to_world")): return _fail(r,"TRANSFORM_MISSING","Spawn location world transform is required")
    if typeof(q.get("train_basis_world")) != TYPE_BASIS or not _basis(q.train_basis_world): return _fail(r,"TRANSFORM_MISSING","Unchanged native train basis is required")
    r.local_pose = b.local_pose
    r.world_pose = q.station_to_world*b.local_pose
    if not r.world_pose.basis.is_equal_approx(q.train_basis_world): return _fail(r,"TRANSFORM_INVALID","Spawn would rotate the assigned consist")
    var context := q.duplicate()
    context.trip_positive_in_station = q.station_to_world.basis.inverse()*_vector(q.get("trip_positive_world")) if _vector(q.get("trip_positive_world")) != null else null
    context.train_basis_station = q.station_to_world.basis.inverse()*q.train_basis_world
    # Reuse the same domain/cab validation; no stop coordinates are substituted.
    var check := _directions(context,r)
    if not check.ready: return _fail(r,str(check.error.code),str(check.error.message))
    r.train_alignment = r.world_pose
    r.arrival_direction_world = q.station_to_world.basis * Vector3(0, 0, float(q.physical_direction))
    r.source_marker = b.source_marker.duplicate(true)
    r.coordinate_space = "world"
    r.safe_evidence_id = b.get("safe_evidence_id", "")
    r.validation_status = "VALIDATED" if b.get("safe") == true else "PENDING_VALIDATION"
    r.ready_contracts.SpawnPose = b.get("safe") == true
    r.ready_contracts.world = true
    r.ready_contracts.alignment = true
    r.ready = true
    return _required(r,q)

func resolve_station_placement(q: Dictionary) -> Dictionary:
    # Coordinate reconciliation only. Preserve an EXISTING authored projected
    # span and its zero-offset/zero-tangent endpoint convention (TZ67 line_path).
    # This neither generates a tunnel nor converts section length into a route.
    var result := {"station_id": q.get("station_id", ""), "coordinate_space": "world",
        "station_transform": null, "ready": false, "error": null}
    if not _pose(q.get("from_station_to_world")) or not _source(q.get("span_source")):
        return _fail(result, "PLACEMENT_SOURCE_UNCONFIRMED", "Source-backed station frame and authored span are required")
    if q.get("span_kind") != "authored_route_projection" or not _number(q.get("projected_span_m")) or float(q.projected_span_m) <= 0:
        return _fail(result, "SPAN_UNCONFIRMED", "A module section, timetable or guessed length is not a route span")
    var pairs: Variant = q.get("socket_pairs")
    if not pairs is Array or pairs.size() != 2:
        return _fail(result, "SOCKET_PAIR_UNCONFIRMED", "Both physical tracks must constrain the same station frame")
    var solved: Variant = null
    var tracks: Dictionary = {}
    for pair in pairs:
        if not pair is Dictionary or not _integer(pair.get("track_id")) or not int(pair.track_id) in [1, 2] or tracks.has(int(pair.track_id)):
            return _fail(result, "SOCKET_PAIR_INVALID", "Duplicate or invalid physical track")
        if not _pose(pair.get("from_local_pose")) or not _pose(pair.get("to_local_pose")) or not _source(pair.get("from_source")) or not _source(pair.get("to_source")):
            return _fail(result, "SOCKET_SOURCE_UNCONFIRMED", "Actual local sockets with provenance are required")
        tracks[int(pair.track_id)] = true
        var start: Transform3D = q.from_station_to_world * pair.from_local_pose
        var endpoint := Transform3D(start.basis * Basis(Vector3.UP, PI), start.origin + start.basis.z * float(q.projected_span_m))
        var candidate: Transform3D = endpoint * pair.to_local_pose.affine_inverse()
        if not _pose(candidate): return _fail(result, "TRANSFORM_INVALID", "Placement must preserve metres and handedness")
        if solved != null and not solved.is_equal_approx(candidate):
            return _fail(result, "TRACK_PLACEMENT_CONFLICT", "The two real tracks disagree on station placement")
        solved = candidate
    result.station_transform = solved
    result.source_marker = q.span_source.duplicate(true)
    result.socket_pairs = pairs.duplicate(true)
    result.ready = true
    return result
