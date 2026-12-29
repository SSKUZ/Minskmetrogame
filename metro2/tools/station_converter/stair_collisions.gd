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
        var shape: Shape3D
        var dimensions := Vector3(float(flight.width),thickness,vector.length())
        if flight.has("profile"):
            # Curved escalator transitions remain ONE continuous collider per lane.
            var faces := PackedVector3Array()
            var across := right*float(flight.width)*.5
            var points: Array=flight.profile
            for i in range(points.size()-1):
                var p0: Vector3=Walk.v(points[i]);var p1: Vector3=Walk.v(points[i+1])
                var vertices: Array[Vector3]=[p0-across,p0+across,p1-across,p1+across]
                for index in [0,2,1,1,2,3]: faces.append(vertices[index])
            var surface := ConcavePolygonShape3D.new()
            surface.set_faces(faces)
            surface.backface_collision=true
            shape=surface
            pose=Transform3D.IDENTITY
        else:
            var plane := BoxShape3D.new()
            plane.size=dimensions
            shape=plane
        var body := StaticBody3D.new()
        body.name = "PreparedStairRamp"
        body.collision_layer = Walk.WORLD
        body.collision_mask = 0
        body.transform = pose
        body.set_meta("prepared_stair_flight",flight)
        var collider := CollisionShape3D.new()
        collider.shape = shape
        body.add_child(collider)
        # Older packed stations may already contain the default serial name.
        # The readable naming path probes sibling names until it finds a free one.
        root.add_child(body,true)
        var disabled: Array = []
        var solid_bottom: float=INF
        var flat := Transform3D(Basis(Vector3.UP.cross(horizontal.normalized()),Vector3.UP,horizontal.normalized()).inverse(),Vector3.ZERO)
        # Disable only authored full-width tread boxes; never landings, posts,
        # side walls or a bounding volume over the stairwell.
        for item in root.find_children("*","StaticBody3D",true,false):
            if item==body: continue
            for hit in item.get_children():
                if not hit is CollisionShape3D or hit.disabled: continue
                var source_info: Dictionary=item.get_meta("portable_collision",{})
                if hit.shape is ConcavePolygonShape3D and source_info.get("type","")=="closed_static_trimesh" and absf(float(source_info.get("width_m",0))-float(flight.width))<.03:
                    var frame: Transform3D=inverse*hit.global_transform
                    if _inside(frame.origin,a,b,float(flight.width),.35):
                        # Replace the stepped CLOSED foundation with the same
                        # closed volume under a smooth top, not an empty ramp.
                        for vertex in (hit.shape as ConcavePolygonShape3D).get_faces():
                            solid_bottom=minf(solid_bottom,(frame*vertex).y)
                        hit.disabled=true
                        disabled.append(str(root.get_path_to(hit)))
                    continue
                if not hit.shape is BoxShape3D: continue
                var size: Vector3 = hit.shape.size
                var t: Transform3D = inverse*hit.global_transform
                var footprint: AABB = flat*t*AABB(-size*0.5,size)
                if absf(footprint.size.x-float(flight.width))>0.04: continue
                var tread: bool=absf(footprint.size.z-float(flight.get("tread_run",0)))<.03
                var old_slope: bool=absf(t.basis.z.normalized().y)>.10 and absf(size.z-vector.length())<.25
                if not tread and not old_slope: continue
                if not _inside(t.origin,a,b,float(flight.width),0.03): continue
                if tread and size.y>.35 and absf(t.basis.y.normalized().y)>.99:
                    solid_bottom=minf(solid_bottom,(t*AABB(-size*.5,size)).position.y)
                disabled.append(str(root.get_path_to(hit)))
                hit.disabled = true
        var kept: Array = []
        for record in records:
            var bounds := AABB(Walk.v(record.bounds[0]),Walk.v(record.bounds[1]))
            # Native tread boxes were deactivated above; don't retain a cached
            # proof that claims those particular colliders are still active.
            var tread_bounds: AABB = flat*Walk.decode(record.pose)*AABB(-Walk.v(record.size)*0.5,Walk.v(record.size))
            var tread_box: bool = record.kind=="box" and absf(tread_bounds.size.x-float(flight.width))<0.03 and absf(tread_bounds.size.z-float(flight.get("tread_run",0)))<0.03
            if tread_box and _inside(bounds.get_center(),a,b,float(flight.width),0.04): continue
            kept.append(record)
        if is_finite(solid_bottom) and not flight.has("profile"):
            var points:=PackedVector3Array()
            for side in [-1.0,1.0]:
                for top in [a+right*float(flight.width)*.5*side,b+right*float(flight.width)*.5*side]:
                    points.append(top)
                    points.append(Vector3(top.x,solid_bottom,top.z))
            var foundation:=ConvexPolygonShape3D.new();foundation.points=points
            shape=foundation;collider.shape=shape
            pose=Transform3D.IDENTITY;body.transform=pose
        var box: AABB
        var record: Dictionary
        if shape is BoxShape3D:
            box=pose*AABB(-dimensions*.5,dimensions)
            record=Walk.box_record(AABB(-dimensions*.5,dimensions),pose,"existing_physical_box")
        else:
            var vertices: PackedVector3Array=shape.points if shape is ConvexPolygonShape3D else (shape as ConcavePolygonShape3D).get_faces()
            box=AABB(vertices[0],Vector3.ZERO)
            for vertex in vertices: box=box.expand(vertex)
            dimensions=box.size
            record={"kind":"native_static","label":"existing_physical_trimesh","size":Walk.array3(box.size),"pose":Walk.encode(pose),"convex":shape is ConvexPolygonShape3D}
        record["bounds"] = [Walk.array3(box.position),Walk.array3(box.size)]
        record["native_active"] = true
        record["prepared_stair_flight"] = true
        kept.append(record)
        records = kept
        portable.append({"lower_m":Walk.array3(a),"upper_m":Walk.array3(b),"width_m":flight.width,
            "slope_degrees":angle,"shape":"convex_ramp" if shape is ConvexPolygonShape3D else ("profile_surface" if shape is ConcavePolygonShape3D else "box"),"dimensions_m":Walk.array3(dimensions),
            "transform":Walk.encode(pose),"disabled_tread_shapes":disabled})
    data["records"] = records
    return {"ready":true,"flights":portable}

static func _inside(point: Vector3,a: Vector3,b: Vector3,width: float,margin: float) -> bool:
    var horizontal := Vector3(b.x-a.x,0,b.z-a.z)
    var along: float = Vector3(point.x-a.x,0,point.z-a.z).dot(horizontal.normalized())
    var cross_axis := Vector3.UP.cross(horizontal.normalized())
    var across: float = absf((point-a).dot(cross_axis))
    return along>=-margin and along<=horizontal.length()+margin and across<width*0.5+margin and point.y<=b.y+0.12

