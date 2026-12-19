extends RefCounted
## Adapt authored functional seat points; never construct or alter a bench.
const Native = preload("res://modules/gameplay/station_seating.gd")

static func runtime_places(station: Node3D) -> Array:
    var places: Array=Native.runtime_places(station)
    if not places.is_empty(): return places
    var data: Dictionary=station.get_meta("metro_walk_lite_data",{})
    var floor_y: float=float(data.get("navigation",{}).get("height",1.1805))
    var records: Array=[]
    var inverse: Transform3D=station.global_transform.affine_inverse()
    # Malinovka/Petrovshchina already author every individual place.
    for marker in station.find_children("Seat_*","Marker3D",true,false):
        if str(marker.get_meta("portable_role",""))!="seat": continue
        var position: Vector3=station.to_local(marker.global_position)
        var surface: float=position.y
        position.y=floor_y
        var forward: Vector3=(inverse.basis*marker.global_basis.z).normalized()
        records.append({"position":Native.a(position),"forward":Native.a(forward),
            "surface_height":surface,"eye_height":1.20})
    # Mihalovo's five curved timber sections are explicitly dimensioned in its
    # native _bench constructor. Use the same layout/pivot/rotation, not a mesh
    # bounding volume or a new seating model.
    if records.is_empty() and str(station.get("station_id"))=="mihalovo":
        var layout: Dictionary=JSON.parse_string(FileAccess.get_file_as_string("res://modules/stations/mihalovo/art/station_layout.json"))
        var center: Node3D=station.get_node_or_null("PassengerAnchors/PlatformCentre")
        if center==null: return places
        var cx: float=station.to_local(center.global_position).x
        var rotation:=Basis(Vector3.UP,float(layout.bench_geometry.yaw_radians))
        for z in layout.benches_z_m:
            var pivot:=Vector3(cx,floor_y,float(z))
            for section in range(5):
                for side in [-1.0,1.0]:
                    var position: Vector3=pivot+rotation*Vector3(-1.08+float(section)*.54,0,.20*side)
                    var forward: Vector3=rotation*Vector3(0,0,side)
                    var surface: float=floor_y+.44+.065*sqrt(1.0-pow(.20/.43,2.0))
                    records.append({"position":Native.a(position),"forward":Native.a(forward),
                        "surface_height":surface,"eye_height":1.20})
    if records.is_empty(): return places
    data["bench_seats"]=records
    station.set_meta("metro_walk_lite_data",data)
    station.remove_meta(Native.CACHE)
    return Native.runtime_places(station)
