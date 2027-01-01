extends RefCounted
## Source-local contract for the open stair/lift bay in the pinned station.
const Walk=preload("res://modules/gameplay/walk_lite.gd")
const SLAB_SIZE:=Vector3(10.0,.2,105.0)
const SLAB_TOP:=1.1805
const SLAB_CENTRE:=Vector2(-5.37,39.612)
const INTERCHANGE_ENVELOPE:=Rect2(-8.67,19.71,6.6,41.98)
# The pinned oval-column joint mesh batches both rows of tiny cladding seams.
# Its render AABB covers both stair openings; its native convex piers do not.
const STAIR_PIER_SEAM_ENVELOPE:=Rect2(-8.632,19.748,6.524,41.904)

static func apply(root: Node3D,data: Dictionary) -> Dictionary:
    var navigation: Dictionary=data.get("navigation",{})
    if navigation.is_empty(): return {"ready":false,"error":"MIHALOVO_NAVIGATION_MISSING"}
    var slab:=_platform_slab(root)
    if not slab.is_finite() or slab.size==Vector3.ZERO: return {"ready":false,"error":"MIHALOVO_SOURCE_SLAB_NOT_FOUND"}
    var records: Array=[]
    var removed:=0
    var removed_stair_seams:=0
    for value in data.records:
        var record: Dictionary=value
        if _is_stair_seam_proxy(record):
            removed_stair_seams+=1
        elif _is_interchange_proxy(record):
            removed+=1
        else:
            records.append(record)
    data.records=records
    navigation.obstacles=navigation.get("obstacles",[]).filter(func(values):
        var footprint:=Rect2(float(values[0]),float(values[1]),float(values[2]),float(values[3]))
        return not footprint.is_equal_approx(INTERCHANGE_ENVELOPE) and not footprint.is_equal_approx(STAIR_PIER_SEAM_ENVELOPE))
    # The rail/door and crowd datums come from the retained native slab.
    navigation.height=slab.end.y
    navigation.area=[slab.position.x,slab.position.z,slab.size.x,slab.size.z]
    var walk:=Rect2(slab.position.x,slab.position.z,slab.size.x,slab.size.z).grow(-.35)
    navigation.walk=[walk.position.x,walk.position.y,walk.size.x,walk.size.y]
    return {"ready":true,"floor_y":slab.end.y,"removed_proxy_records":removed,
        "removed_stair_seam_proxies":removed_stair_seams}

static func _is_stair_seam_proxy(record: Dictionary) -> bool:
    if record.get("kind")!="box" or record.get("native_active",false): return false
    var origin:=Walk.v(record.bounds[0])
    var size:=Walk.v(record.bounds[1])
    if absf(origin.y-(SLAB_TOP+2.748))>.008 or absf(size.y-.004)>.004: return false
    return Rect2(origin.x,origin.z,size.x,size.z).is_equal_approx(STAIR_PIER_SEAM_ENVELOPE)

static func _is_interchange_proxy(record: Dictionary) -> bool:
    if record.get("kind")!="box" or bool(record.get("native_active",false)): return false
    var origin:=Walk.v(record.bounds[0])
    var size:=Walk.v(record.bounds[1])
    var rect:=Rect2(origin.x,origin.z,size.x,size.z)
    if not rect.is_equal_approx(INTERCHANGE_ENVELOPE): return false
    return (absf(origin.y-1.201)<.015 and absf(size.y-.24)<.015) or record.get("label")=="prepared_navigation_obstacle"

static func _platform_slab(root: Node3D) -> AABB:
    for body in root.find_children("*","StaticBody3D",true,false):
        if body.collision_layer==0: continue
        for hit in body.get_children():
            if not hit is CollisionShape3D or hit.disabled or not hit.shape is BoxShape3D: continue
            var size: Vector3=hit.shape.size
            var frame:=Transform3D.IDENTITY
            var current: Node=hit
            while current!=root:
                if current is Node3D: frame=current.transform*frame
                current=current.get_parent()
            var slab:=frame*AABB(-size*.5,size)
            if not slab.size.is_equal_approx(SLAB_SIZE): continue
            var centre:=slab.get_center()
            if absf(slab.end.y-SLAB_TOP)<.01 and Vector2(centre.x,centre.z).distance_to(SLAB_CENTRE)<.02: return slab
    return AABB()
