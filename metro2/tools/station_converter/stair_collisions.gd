extends RefCounted
## Explicit flight endpoints or a station's existing steps/run/rise layout.
## All points are module-local metres. Visual meshes and rails are untouched.
const Walk = preload("res://modules/gameplay/walk_lite.gd")

static func from_layout(layout: Dictionary, datum: Vector3, pattern: String) -> Array:
    var flights: Array = []
    var geometry: Dictionary = layout.stair_geometry
    var count: int = int(geometry.steps)
    var half: int = count/2
    var run: float = float(geometry.run_m)
    var rise: float = float(geometry.rise_m)
    var landing: float = float(geometry.landing_m)
    for stair in layout.stairs:
        var start: float = float(stair.start_z_m)
        var direction: float = float(stair.direction)
        var lower := Vector3(datum.x,datum.y,start-direction*run*0.5)
        var middle := Vector3(datum.x,datum.y+half*rise,start+direction*(half-0.5)*run)
        var upper_start := middle+Vector3(0,0,direction*landing)
        var upper := Vector3(datum.x,datum.y+count*rise,start+direction*((count-0.5)*run+landing))
        for pair in [[lower,middle],[upper_start,upper]]:
            flights.append({"lower":pair[0],"upper":pair[1],"width":float(geometry.width_m),
                "tread_run":run,"tread_rise":rise,"tread_body_pattern":pattern,"source":str(stair.id)})
    return flights

static func apply(root: Node3D, flights: Array, data: Dictionary, maximum_degrees: float) -> Dictionary:
    var records: Array = data.get("records",[])
    var portable: Array = []
    var inverse: Transform3D = root.global_transform.affine_inverse()
    for flight in flights:
        var a: Vector3 = flight.lower if flight.lower is Vector3 else Walk.v(flight.lower)
        var b: Vector3 = flight.upper if flight.upper is Vector3 else Walk.v(flight.upper)
        var vector := b-a
        var horizontal := Vector3(vector.x,0,vector.z)
        if horizontal.length()<0.1 or vector.y<=0.0:
            return {"ready":false,"error":"STAIR_ENDPOINTS_INVALID"}
        var angle: float = rad_to_deg(atan2(vector.y,horizontal.length()))
        if angle>maximum_degrees:
            return {"ready":false,"error":"STAIR_EXCEEDS_CONTROLLER_SLOPE","angle":angle}
        var axis := vector.normalized()
        var right := Vector3.UP.cross(axis).normalized()
        var normal := axis.cross(right).normalized()
        var thickness: float = 0.12
        var pose := Transform3D(Basis(right,normal,axis),(a+b)*0.5-normal*thickness*0.5)
        var shape := BoxShape3D.new()
        shape.size = Vector3(float(flight.width),thickness,vector.length())
        var body := StaticBody3D.new()
        body.name = "PreparedStairRamp"
        body.collision_layer = Walk.WORLD
        body.collision_mask = 0
        body.transform = pose
        body.set_meta("prepared_stair_flight",flight)
        var collider := CollisionShape3D.new()
        collider.shape = shape
        body.add_child(collider)
        root.add_child(body)
        var disabled: Array = []
        var flat := Transform3D(Basis(Vector3.UP.cross(horizontal.normalized()),Vector3.UP,horizontal.normalized()).inverse(),Vector3.ZERO)
        # Disable only authored full-width tread boxes; never landings, posts,
        # side walls or a bounding volume over the stairwell.
        for item in root.find_children(str(flight.get("tread_body_pattern","")),"StaticBody3D",true,false):
            if item==body: continue
            for hit in item.get_children():
                if not hit is CollisionShape3D or hit.disabled or not hit.shape is BoxShape3D: continue
                var size: Vector3 = hit.shape.size
                var t: Transform3D = inverse*hit.global_transform
                var footprint: AABB = flat*t*AABB(-size*0.5,size)
                if absf(footprint.size.x-float(flight.width))>0.02 or absf(footprint.size.z-float(flight.get("tread_run",0)))>0.02: continue
                if not _inside(t.origin,a,b,float(flight.width),0.03): continue
                disabled.append(str(root.get_path_to(hit)))
                hit.disabled = true
        var kept: Array = []
        for record in records:
            var bounds := AABB(Walk.v(record.bounds[0]),Walk.v(record.bounds[1]))
            var is_tread: bool = record.kind=="box" and bounds.size.y<float(flight.get("tread_rise",0.15))+0.04 and minf(bounds.size.x,bounds.size.z)>0.1
            if is_tread and _inside(bounds.get_center(),a,b,float(flight.width),0.04): continue
            # Native tread boxes were deactivated above; don't retain a cached
            # proof that claims those particular colliders are still active.
            var tread_bounds: AABB = flat*Walk.decode(record.pose)*AABB(-Walk.v(record.size)*0.5,Walk.v(record.size))
            var tread_box: bool = record.kind=="box" and absf(tread_bounds.size.x-float(flight.width))<0.03 and absf(tread_bounds.size.z-float(flight.get("tread_run",0)))<0.03
            if tread_box and _inside(bounds.get_center(),a,b,float(flight.width),0.04): continue
            kept.append(record)
        var record: Dictionary = Walk.box_record(AABB(-shape.size*0.5,shape.size),pose,"existing_physical_box")
        var box: AABB = pose*AABB(-shape.size*0.5,shape.size)
        record["bounds"] = [Walk.array3(box.position),Walk.array3(box.size)]
        record["native_active"] = true
        kept.append(record)
        records = kept
        portable.append({"lower_m":Walk.array3(a),"upper_m":Walk.array3(b),"width_m":flight.width,
            "slope_degrees":angle,"shape":"box","dimensions_m":Walk.array3(shape.size),
            "transform":Walk.encode(pose),"disabled_tread_shapes":disabled})
    data["records"] = records
    return {"ready":true,"flights":portable}

static func _inside(point: Vector3,a: Vector3,b: Vector3,width: float,margin: float) -> bool:
    var horizontal := Vector3(b.x-a.x,0,b.z-a.z)
    var along: float = Vector3(point.x-a.x,0,point.z-a.z).dot(horizontal.normalized())
    var cross_axis := Vector3.UP.cross(horizontal.normalized())
    var across: float = absf((point-a).dot(cross_axis))
    return along>=-margin and along<=horizontal.length()+margin and across<width*0.5+margin and point.y<=b.y+0.12
