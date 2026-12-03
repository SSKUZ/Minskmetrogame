extends Node3D
## STATION–TUNNEL CONNECTOR V1. Local metres; +Z points out of the station.
## Source envelope: TZ69 0c0d817, including its Catmull-Rom mouth tessellation.
const SOURCE = preload("res://scripts/tunnel_lightweight_straight.gd")
const ROUTE = preload("res://scripts/depot/route_profile.gd")
const LINING = preload("res://modules/tunnels/materials/lining.gdshader")
const BED = preload("res://modules/tunnels/materials/bed.gdshader")
const ID := "station_tunnel_connector_v1"
const PROFILE_ID := "tz69_native_mouth"
const BLEND_LENGTH := 8.0
static var _meshes: Dictionary = {}
static var _bounds: Dictionary = {}
static var _lining: ShaderMaterial
static var _bed: ShaderMaterial
static var _metal: StandardMaterial3D
static var _cover: StandardMaterial3D
static var _cable: StandardMaterial3D

static func rectangle(half_width: float, top: float) -> PackedVector2Array:
    return PackedVector2Array([Vector2(-half_width,-0.29),Vector2(-half_width,top),Vector2(half_width,top),Vector2(half_width,-0.29)])

static func arch(half_width: float, spring: float, rise: float) -> PackedVector2Array:
    var result := PackedVector2Array([Vector2(-half_width,-0.29)])
    for i in range(25):
        var angle: float = PI-float(i)*PI/24.0
        result.append(Vector2(cos(angle)*half_width,spring+sin(angle)*rise))
    result.append(Vector2(half_width,-0.29))
    return result

static func attach(station: Node3D, station_id: String, track_id: int, x: float,
        portal_z: float, direction: float, mouth: PackedVector2Array,
        track_boundary_z: float, contact_boundary_z: float = INF) -> Node3D:
    var label := "ConnectorTrack%d%s" % [track_id,"North" if direction<0 else "South"]
    if station.has_node(label): return station.get_node(label) as Node3D
    var root := Node3D.new()
    root.name = label
    root.position = Vector3(x,0,portal_z)
    root.rotation.y = PI if direction<0 else 0.0
    station.add_child(root)
    var coverage: float = maxf(0,(track_boundary_z-portal_z)*direction)
    var contact_coverage: float = coverage if is_inf(contact_boundary_z) else maxf(0,(contact_boundary_z-portal_z)*direction)
    # Retain the native narrow throat up to its existing track boundary. The
    # widening lies beyond it, away from station-facing lintels and stair cheeks.
    var length: float = coverage+BLEND_LENGTH
    var side: float = (1.0 if track_id==1 else -1.0)*direction
    _materials()
    var key := str([mouth,coverage,contact_coverage,side])
    if not _meshes.has(key): _meshes[key] = _build(mouth,coverage,contact_coverage,length,side)
    var records: Array = _meshes[key]
    for item in records:
        var mesh := MeshInstance3D.new()
        mesh.name = item.name
        mesh.mesh = item.mesh
        mesh.material_override = item.material
        root.add_child(mesh)
    var connections := Node3D.new()
    connections.name = "Connections"
    root.add_child(connections)
    var data := {"station_id":station_id,"track_id":track_id,"connector_id":ID,
        "profile":PROFILE_ID,"rail_head_y_m":0.0,"clear_gauge_m":ROUTE.GAUGE,
        "rail_centres_relative_x_m":[-ROUTE.RAIL_CENTER,ROUTE.RAIL_CENTER],
        "contact_relative_x_m":side*1.48,"contact_underside_y_m":0.1325,
        "axis_station_local":Vector3(0,0,direction),"tunnel_anchor":"Exit" if side>0 else "Entry",
        "length_m":length,"source_commit":"0c0d817ecd3a3d4c854ad9a7d18df498bb8e5821"}
    root.set_meta("connection",data)
    for name in ["Station","Tunnel"]:
        var point := Marker3D.new()
        point.name = name
        point.position.z = length if name=="Tunnel" else 0.0
        if name=="Tunnel" and side<0: point.rotation.y = PI
        point.set_meta("connection",data.duplicate(true))
        point.set_meta("axis_local",point.basis.z)
        point.set_meta("profile",PROFILE_ID if name=="Tunnel" else "station_native")
        connections.add_child(point)
    # Preserve the old station Entry/Exit transforms and expose new sockets
    # through the EXISTING Connections hierarchy for future line assembly.
    var existing: Node = station.get_node_or_null("Connections")
    if existing != null:
        var socket := Marker3D.new()
        socket.name = label+"Tunnel"
        socket.transform = root.transform*(connections.get_node("Tunnel") as Node3D).transform
        socket.set_meta("connection",data.duplicate(true))
        socket.set_meta("axis_local",socket.basis.z)
        socket.set_meta("profile",PROFILE_ID)
        existing.add_child(socket)
    if not _bounds.has(key):
        var faces := PackedVector3Array()
        for item in records:
            if item.name in ["Lining","Foundation"]: faces.append_array((item.mesh as ArrayMesh).get_faces())
        var shape := ConcavePolygonShape3D.new()
        shape.backface_collision = true
        shape.set_faces(faces)
        _bounds[key] = shape
    var body := StaticBody3D.new()
    body.name = "ConnectorWalkBounds";body.collision_layer = 1<<16;body.collision_mask = 0
    var collider := CollisionShape3D.new();collider.shape = _bounds[key]
    body.add_child(collider);root.add_child(body)
    return root

static func _materials() -> void:
    if _lining != null: return
    _lining = ShaderMaterial.new();_lining.shader = LINING
    _bed = ShaderMaterial.new();_bed.shader = BED
    _metal = StandardMaterial3D.new()
    _metal.albedo_color = Color("#555b5a");_metal.metallic = 0.78;_metal.roughness = 0.42
    _cover = StandardMaterial3D.new()
    _cover.albedo_color = Color("#594d39");_cover.roughness = 0.95
    _cable = StandardMaterial3D.new()
    _cable.albedo_color = Color("#191c1d");_cable.roughness = 0.82

static func _target(t: float) -> Vector2:
    # The tunnel mouth is piecewise linear between forty sampled vertices,
    # not the unsampled cubic. Extra station-corner vertices stay on those edges.
    var count: int = (SOURCE.PROFILE.size()-1)*4
    var index: float = t*count
    var a: float = floorf(index)/count
    var b: float = minf(1,a+1.0/count)
    return _native(a).lerp(_native(b),index-floorf(index))

static func _native(t: float) -> Vector2:
    var p: Array = SOURCE.PROFILE
    var value: float = t*float(p.size()-1)
    var i: int = mini(int(floor(value)),p.size()-2)
    var f: float = clampf(value-float(i),0,1)
    var a: Vector2 = p[maxi(i-1,0)];var b: Vector2 = p[i]
    var c: Vector2 = p[i+1];var d: Vector2 = p[mini(i+2,p.size()-1)]
    return 0.5*((2*b)+(-a+c)*f+(2*a-5*b+4*c-d)*f*f+(-a+3*b-3*c+d)*f*f*f)

static func _mouth(p: PackedVector2Array, t: float) -> Vector2:
    var distance: float = 0
    for i in range(1,p.size()): distance += p[i-1].distance_to(p[i])
    var remaining: float = t*distance
    for i in range(1,p.size()):
        var segment: float = p[i-1].distance_to(p[i])
        if remaining<=segment: return p[i-1].lerp(p[i],remaining/maxf(segment,0.00001))
        remaining -= segment
    return p[p.size()-1]

static func _point(p: PackedVector2Array, t: float, z: float, start: float, length: float) -> Vector3:
    var v: Vector2 = _mouth(p,t).lerp(_target(t),smoothstep(start,length,z))
    return Vector3(v.x,v.y,z)

static func _surface() -> SurfaceTool:
    var st := SurfaceTool.new();st.begin(Mesh.PRIMITIVE_TRIANGLES)
    return st

static func _quad(st: SurfaceTool, a: Vector3,b: Vector3,c: Vector3,d: Vector3) -> void:
    for v in [a,b,c,a,c,d]:
        st.set_uv(Vector2(v.z,v.y+absf(v.x)))
        st.add_vertex(v)

static func _finish(st: SurfaceTool) -> ArrayMesh:
    st.generate_normals();st.generate_tangents()
    return st.commit()

static func _box(st: SurfaceTool, size: Vector3, center: Vector3) -> void:
    var p: Array[Vector3] = []
    for x in [-1,1]:
        for y in [-1,1]:
            for z in [-1,1]: p.append(center+size*Vector3(x,y,z)*0.5)
    for q in [[0,1,3,2],[4,6,7,5],[0,4,5,1],[2,3,7,6],[0,2,6,4],[1,5,7,3]]:
        _quad(st,p[q[0]],p[q[1]],p[q[2]],p[q[3]])

static func _build(p: PackedVector2Array, coverage: float, contact_coverage: float, length: float, side: float) -> Array:
    var shell := _surface()
    # Union of source-mouth corners and the exact 40 TZ69 profile intervals.
    var samples: Array[float] = []
    for i in range((SOURCE.PROFILE.size()-1)*4+1): samples.append(float(i)/float((SOURCE.PROFILE.size()-1)*4))
    var perimeter: float = 0
    for i in range(1,p.size()): perimeter += p[i-1].distance_to(p[i])
    var distance: float = 0
    for i in range(1,p.size()-1):
        distance += p[i-1].distance_to(p[i]);samples.append(distance/perimeter)
    samples.sort()
    var z: float = 0
    while z<length-0.00001:
        var end: float = minf(length,z+0.5)
        for i in range(1,samples.size()):
            var a: float = samples[i-1];var b: float = samples[i]
            if b-a<0.000001: continue
            _quad(shell,_point(p,a,z,coverage,length),_point(p,b,z,coverage,length),_point(p,b,end,coverage,length),_point(p,a,end,coverage,length))
        z = end
    var floor_mesh := _surface()
    z = 0
    while z<length-0.00001:
        var end: float = minf(length,z+0.5)
        if z<coverage: end = minf(end,coverage)
        var a: Vector3 = _point(p,0,z,coverage,length)
        var b: Vector3 = _point(p,1,z,coverage,length)
        var c: Vector3 = _point(p,1,end,coverage,length)
        var d: Vector3 = _point(p,0,end,coverage,length)
        # Shoulder strips only where the station already owns the track bed.
        if z<coverage:
            _quad(floor_mesh,a,d,Vector3(-1.59,-0.29,end),Vector3(-1.59,-0.29,z))
            _quad(floor_mesh,Vector3(1.59,-0.29,z),Vector3(1.59,-0.29,end),c,b)
        else: _quad(floor_mesh,a,d,c,b)
        z = end
    var rails := _surface();var covers := _surface();var cables := _surface();var ties := _surface()
    var outline := PackedVector2Array([Vector2(-.0475,0),Vector2(.0475,0),Vector2(.0475,-.045),Vector2(.015,-.06),Vector2(.015,-.13),Vector2(.075,-.145),Vector2(.075,-.16),Vector2(-.075,-.16),Vector2(-.075,-.145),Vector2(-.015,-.13),Vector2(-.015,-.06),Vector2(-.0475,-.045)])
    for rail_side in [-1,1]:
        var x: float = rail_side*ROUTE.RAIL_CENTER
        for i in outline.size():
            var a: Vector2 = outline[i];var b: Vector2 = outline[(i+1)%outline.size()]
            _quad(rails,Vector3(x+a.x,a.y,coverage),Vector3(x+a.x,a.y,length),Vector3(x+b.x,b.y,length),Vector3(x+b.x,b.y,coverage))
    var conductor_start: float = minf(contact_coverage,length)
    if conductor_start<length:
        var span: float = length-conductor_start;var mid: float = (length+conductor_start)*0.5
        _box(rails,Vector3(.085,.12,span),Vector3(side*1.48,.225,mid))
        _box(rails,Vector3(.13,.035,span),Vector3(side*1.48,.15,mid))
        _box(covers,Vector3(.27,.055,span),Vector3(side*1.48,.325,mid))
        _box(covers,Vector3(.025,.16,span),Vector3(side*1.625,.245,mid))
    # Native conductor supports at two-metre spacing, only in the new extension.
    z = conductor_start+1.0
    while z<length:
        _box(rails,Vector3(.55,.05,.13),Vector3(side*1.28,-.12,z))
        _box(rails,Vector3(.21,.04,.20),Vector3(side*1.48,-.075,z))
        _box(covers,Vector3(.10,.16,.10),Vector3(side*1.48,.025,z))
        z += 2.0
    z = coverage+0.32
    while z<length:
        _box(ties,Vector3(2.3,.12,.23),Vector3(0,-.22,z))
        for rail_side in [-1,1]:
            _box(rails,Vector3(.30,.025,.21),Vector3(rail_side*ROUTE.RAIL_CENTER,-.165,z))
        z += .64
    for wall_side in [-1,1]:
        for line in range(6):
            var radius: float = .022+float(line%3)*.009
            z = 0
            while z<length-.00001:
                var end: float = minf(length,z+.5)
                var a: Vector3 = _point(p,0,z,coverage,length)
                var b: Vector3 = _point(p,0,end,coverage,length)
                var xa: float = wall_side*(absf(a.x)-.145)
                var xb: float = wall_side*(absf(b.x)-.145)
                var ya: float = 1.1+line*.30-.025*(1-cos((z-length)*TAU/4))
                var yb: float = 1.1+line*.30-.025*(1-cos((end-length)*TAU/4))
                for edge in range(6):
                    var angle: float = edge*TAU/6
                    var next: float = (edge+1)*TAU/6
                    _quad(cables,Vector3(xa+cos(angle)*radius,ya+sin(angle)*radius,z),Vector3(xa+cos(next)*radius,ya+sin(next)*radius,z),Vector3(xb+cos(next)*radius,yb+sin(next)*radius,end),Vector3(xb+cos(angle)*radius,yb+sin(angle)*radius,end))
                z = end
    return [{"name":"Lining","mesh":_finish(shell),"material":_lining},
        {"name":"Foundation","mesh":_finish(floor_mesh),"material":_bed},
        {"name":"TrackExtension","mesh":_finish(rails),"material":_metal},
        {"name":"ContactCover","mesh":_finish(covers),"material":_cover},
        {"name":"Sleepers","mesh":_finish(ties),"material":_cover},
        {"name":"Cables","mesh":_finish(cables),"material":_cable}]
