extends Node3D
## Uruchye-only private structure; shared architecture/depot scripts are unchanged.
const CX := -5.37
const FY := 1.1805
const ROOM_FLOOR := -1.41
var _station: Node3D
var _stone: Material
var _metal: Material
var _white: Material
var _work: RefCounted

func apply() -> void:
    _station=get_parent() as Node3D
    var ancestor: Node=self
    while ancestor!=null:
        if ancestor.has_meta("metro_line_work"):
            _work=ancestor.get_meta("metro_line_work");break
        ancestor=ancestor.get_parent()
    if _work!=null:
        # Budget.release_sources reads this metadata for every registered source.
        set_meta("metro_line_work",_work)
        _work.begin(self)
    var architecture:=_station.get_node("UruchyeArchitecture") as Node3D
    _stone=architecture.get("stone");_metal=architecture.get("steel");_white=architecture.get("white")
    await _cut_entrance_floor()
    if not is_inside_tree() or (_work!=null and _work.cancelled): return
    await _replace_upper_inner_rails(architecture)
    if not is_inside_tree() or (_work!=null and _work.cancelled): return
    _platform_and_room()
    _upper_guards_and_lift()
    _portal_clocks()
    set_meta("units","metres")
    set_meta("room_clear_bounds_m",AABB(Vector3(CX-.60,ROOM_FLOOR,16.2),Vector3(3.2,.9805-ROOM_FLOOR,3.6)))
    if _work!=null: _work.finish(self)

func _material(tint: Color,metallic: float=0.0) -> StandardMaterial3D:
    var mat:=StandardMaterial3D.new();mat.albedo_color=tint;mat.metallic=metallic;mat.roughness=.42
    return mat

func _box(label: String,size: Vector3,p: Vector3,mat: Material,collide: bool=true) -> void:
    var mesh:=BoxMesh.new();mesh.size=size;mesh.material=mat
    var visual:=MeshInstance3D.new();visual.name=label;visual.mesh=mesh;visual.position=p;add_child(visual)
    if collide:
        var body:=StaticBody3D.new();body.name=label+"Collision";body.position=p
        var shape:=BoxShape3D.new();shape.size=size
        var collider:=CollisionShape3D.new();collider.shape=shape;body.add_child(collider);add_child(body)
        body.set_meta("portable_collision",{"size_m":size,"position_m":p})

func _subtract(box: AABB,cut: AABB) -> Array[AABB]:
    if not box.intersects(cut): return [box]
    var overlap:=box.intersection(cut)
    var lo:=box.position;var hi:=box.end;var a:=overlap.position;var b:=overlap.end
    var parts: Array[AABB]=[
        AABB(lo,Vector3(a.x-lo.x,hi.y-lo.y,hi.z-lo.z)),
        AABB(Vector3(b.x,lo.y,lo.z),Vector3(hi.x-b.x,hi.y-lo.y,hi.z-lo.z)),
        AABB(Vector3(a.x,lo.y,lo.z),Vector3(b.x-a.x,a.y-lo.y,hi.z-lo.z)),
        AABB(Vector3(a.x,b.y,lo.z),Vector3(b.x-a.x,hi.y-b.y,hi.z-lo.z)),
        AABB(Vector3(a.x,a.y,lo.z),Vector3(b.x-a.x,b.y-a.y,a.z-lo.z)),
        AABB(Vector3(a.x,a.y,b.z),Vector3(b.x-a.x,b.y-a.y,hi.z-b.z))]
    var kept: Array[AABB]=[]
    for part in parts:
        if part.size.x>.0001 and part.size.y>.0001 and part.size.z>.0001: kept.append(part)
    return kept

func _aligned(pose: Transform3D) -> bool:
    return absf(pose.basis.x.normalized().dot(Vector3.RIGHT))>.99999 and absf(pose.basis.y.normalized().dot(Vector3.UP))>.99999 and absf(pose.basis.z.normalized().dot(Vector3.BACK))>.99999

func _copy_mm(source: MultiMeshInstance3D,poses: Array[Transform3D]) -> void:
    var original:=source.multimesh
    var private_mm:=original.duplicate() as MultiMesh
    private_mm.instance_count=poses.size()
    for i in range(poses.size()): private_mm.set_instance_transform(i,poses[i])
    var node:=MultiMeshInstance3D.new();node.name="PrivateUruchyeStructureInstances"
    node.multimesh=private_mm;node.transform=source.transform
    node.material_override=source.material_override;node.layers=source.layers;node.cast_shadow=source.cast_shadow
    source.get_parent().add_child(node);source.hide()

func _cut_entrance_floor() -> void:
    # Rail-side access stays below the existing solid platform slab.
    # Preserve the original floor, granite edge and continuous tactile strip.
    var ceiling: float=FY-.20
    var cut:=AABB(Vector3(CX+2.60,-.55,17.40),Vector3(2.40,ceiling+.55,1.20))
    var nodes:=_station.find_children("*","GeometryInstance3D",true,false)
    var counter:=0
    for found in nodes:
        var item:=found as GeometryInstance3D
        if item==null or is_ancestor_of(item) or not item.is_visible_in_tree(): continue
        var frame: Transform3D=_station.global_transform.affine_inverse()*item.global_transform
        if item is MeshInstance3D and (item as MeshInstance3D).mesh is BoxMesh:
            var node:=item as MeshInstance3D
            if not _aligned(frame): continue
            var bounds: AABB=frame*node.mesh.get_aabb()
            if bounds.position.y>=ceiling-.0001 or not bounds.intersects(cut): continue
            var mat: Material=node.material_override if node.material_override!=null else (node.mesh as BoxMesh).material
            for part in _subtract(bounds,cut): _box("PrivateFloorPart",part.size,part.get_center(),mat)
            node.hide()
        elif item is MultiMeshInstance3D and (item as MultiMeshInstance3D).multimesh.mesh is BoxMesh:
            var node:=item as MultiMeshInstance3D
            var mm:=node.multimesh
            var poses: Array[Transform3D]=[]
            var changed:=false
            var mat: Material=node.material_override if node.material_override!=null else (mm.mesh as BoxMesh).material
            for i in range(mm.instance_count):
                var local_pose:=mm.get_instance_transform(i)
                var pose: Transform3D=frame*local_pose
                var bounds: AABB=pose*mm.mesh.get_aabb()
                if _aligned(pose) and bounds.position.y<ceiling-.0001 and bounds.intersects(cut):
                    changed=true
                    for part in _subtract(bounds,cut): _box("PrivateFloorPart",part.size,part.get_center(),mat)
                else: poses.append(local_pose)
                counter+=1
                if counter%512==0: await get_tree().process_frame
            if changed: _copy_mm(node,poses)

func _replace_upper_inner_rails(architecture: Node3D) -> void:
    # Clip only the inner southern rails ABOVE the glass-deck level.
    # Lower stair handrails and both outer stair railings retain their source geometry.
    var cutoff: float=FY+3.40+.025
    for item in architecture.get_children():
        if not item is MultiMeshInstance3D: continue
        var node:=item as MultiMeshInstance3D;var mm:=node.multimesh
        if not mm.mesh is CylinderMesh: continue
        var frame: Transform3D=_station.global_transform.affine_inverse()*node.global_transform
        var poses: Array[Transform3D]=[]
        var changed:=false
        for i in range(mm.instance_count):
            var local_pose:=mm.get_instance_transform(i)
            var pose: Transform3D=frame*local_pose
            if absf(absf(pose.origin.x-CX)-1.07)>.035 or pose.origin.z<81.10 or pose.origin.z>88.90:
                poses.append(local_pose);continue
            var half_axis: Vector3=pose.basis.y*(mm.mesh as CylinderMesh).height*.5
            var a: Vector3=pose.origin-half_axis;var b: Vector3=pose.origin+half_axis
            if maxf(a.y,b.y)<=cutoff:
                poses.append(local_pose);continue
            changed=true
            if minf(a.y,b.y)>=cutoff: continue
            var t: float=(cutoff-a.y)/(b.y-a.y)
            var point: Vector3=a.lerp(b,t)
            var low: Vector3=a if a.y<cutoff else b
            var clipped:=pose
            clipped.origin=(point+low)*.5
            clipped.basis.y*=point.distance_to(low)/a.distance_to(b)
            poses.append(frame.affine_inverse()*clipped)
        if changed: _copy_mm(node,poses)
        await get_tree().process_frame

func _platform_and_room() -> void:
    var core:=AABB(Vector3(CX-5,-.55,-12.888),Vector3(10,FY-.20+.55,105))
    var room:=AABB(Vector3(CX-.76,ROOM_FLOOR-.16,16.04),Vector3(3.52,3.0,3.92))
    var stair:=AABB(Vector3(CX+2.44,ROOM_FLOOR-.16,17.24),Vector3(2.61,3.0,1.52))
    var pieces: Array[AABB]=[core]
    for cut in [room,stair]:
        var next: Array[AABB]=[]
        for piece in pieces: next.append_array(_subtract(piece,cut))
        pieces=next
    for piece in pieces: _box("PlatformFoundation",piece.size,piece.get_center(),_stone)
    _box("NorthLandingFoundation",Vector3(9.30,FY+.55,7.0),Vector3(CX,(FY-.55)*.5,-16.388),_stone)
    var height: float=.9805-ROOM_FLOOR
    _box("RoomFloor",Vector3(3.52,.16,3.92),Vector3(CX+1.0,ROOM_FLOOR-.08,18),_stone)
    _box("RoomFarWall",Vector3(.16,height,3.92),Vector3(CX-.68,(ROOM_FLOOR+.9805)*.5,18),_white)
    for z in [16.12,19.88]:
        _box("RoomSideWall",Vector3(3.52,height,.16),Vector3(CX+1.0,(ROOM_FLOOR+.9805)*.5,float(z)),_white)
    for interval in [Vector2(16.12,17.40),Vector2(18.60,19.88)]:
        _box("RoomEntryReturn",Vector3(.16,height,interval.y-interval.x),Vector3(CX+2.68,(ROOM_FLOOR+.9805)*.5,(interval.x+interval.y)*.5),_white)
    _box("RoomEntryHeader",Vector3(.16,.29,1.20),Vector3(CX+2.68,.8355,18),_white)
    for z in [17.32,18.68]:
        _box("EntryStairSide",Vector3(2.40,height,.16),Vector3(CX+3.80,(ROOM_FLOOR+.9805)*.5,float(z)),_stone)
    for i in range(6):
        var top: float=-.33-float(i+1)*.18
        var run: float=.24 if i==5 else .40
        var centre_x: float=CX+2.88 if i==5 else CX+5.0-(float(i)+.5)*.40
        _box("RoomEntryStep",Vector3(run,top-(ROOM_FLOOR-.16),1.20),Vector3(centre_x,(top+ROOM_FLOOR-.16)*.5,18),_stone)
    var approach:=StaticBody3D.new();approach.name="RoomRailSideApproach";approach.position=Vector3(CX+5.20,-.44,18)
    var approach_shape:=BoxShape3D.new();approach_shape.size=Vector3(.40,.22,1.20)
    var approach_collider:=CollisionShape3D.new();approach_collider.shape=approach_shape;approach.add_child(approach_collider);add_child(approach)
    # The uncut original platform slab roofs the entire room access.
    # No platform opening or room glass: only the low rail-side mouth remains.
    var light:=OmniLight3D.new();light.name="HiddenRoomLight";light.position=Vector3(CX+1,.65,18)
    light.light_color=Color(1.0,.95,.84);light.light_energy=.45;light.omni_range=4.5;light.shadow_enabled=false;add_child(light)
    for label in ["RoomEntry","RoomInterior","FutureEasterEggWall"]:
        var marker:=Marker3D.new();marker.name=label
        marker.position=Vector3(CX+5.10,-.33,18) if label=="RoomEntry" else Vector3(CX+1.0,ROOM_FLOOR,18)
        if label=="FutureEasterEggWall": marker.position=Vector3(CX-.59,ROOM_FLOOR+1.1,18)
        add_child(marker)

func _glass() -> Material:
    var mat:=_material(Color(.47,.67,.72,.28),.08)
    mat.transparency=BaseMaterial3D.TRANSPARENCY_ALPHA;mat.cull_mode=BaseMaterial3D.CULL_DISABLED
    return mat

func _guard_run(a: Vector3,b: Vector3,glass: bool) -> void:
    var length: float=a.distance_to(b)
    if glass:
        var p: Vector3=(a+b)*.5
        var along_x: bool=absf(a.x-b.x)>absf(a.z-b.z)
        _box("UpperGlassGuard",Vector3(length if along_x else .035,1.05,.035 if along_x else length),p+Vector3(0,.625,0),_glass())
        _box("GlassBaseChannel",Vector3(length if along_x else .07,.10,.07 if along_x else length),p+Vector3(0,.05,0),_metal)
    else:
        var count: int=ceili(length/.12)
        var mesh:=BoxMesh.new();mesh.size=Vector3.ONE;mesh.material=_metal
        var multi:=MultiMesh.new();multi.transform_format=MultiMesh.TRANSFORM_3D;multi.mesh=mesh
        multi.instance_count=count+3
        for i in range(count+1):
            multi.set_instance_transform(i,Transform3D(Basis.from_scale(Vector3(.022,1.12,.022)),a.lerp(b,float(i)/float(count))+Vector3(0,.56,0)))
        for i in range(2):
            var height: float=.60 if i==0 else 1.12
            var size:=Vector3(length if absf(a.x-b.x)>.01 else .04,.035,.04 if absf(a.x-b.x)>.01 else length)
            multi.set_instance_transform(count+1+i,Transform3D(Basis.from_scale(size),(a+b)*.5+Vector3(0,height,0)))
        var visual:=MultiMeshInstance3D.new();visual.name="TechnicalRoofGuard";visual.multimesh=multi;add_child(visual)
        # One invisible simple guard collider, with open access routes outside the roof.
        var body:=StaticBody3D.new();body.name="TechnicalRoofGuardCollision";body.position=(a+b)*.5+Vector3(0,.56,0)
        var shape:=BoxShape3D.new();shape.size=Vector3(length if absf(a.x-b.x)>.01 else .04,1.12,.04 if absf(a.x-b.x)>.01 else length)
        var collider:=CollisionShape3D.new();collider.shape=shape;body.add_child(collider);add_child(body)

func _upper_guards_and_lift() -> void:
    var top: float=FY+3.40+.025
    var roof_level: float=FY+3.40
    var corners: Array[Vector3]=[Vector3(CX-.80,roof_level,-8.40),Vector3(CX+.80,roof_level,-8.40),Vector3(CX+.80,roof_level,-1.98),Vector3(CX-.80,roof_level,-1.98)]
    for i in range(1,4): _guard_run(corners[i],corners[(i+1)%4],false)
    _guard_run(Vector3(CX-1.07,roof_level,-8.40),Vector3(CX+1.07,roof_level,-8.40),false)
    _box("UpperLiftAccessDeck",Vector3(2.24,.08,5.65),Vector3(CX,top-.04,84.825),_metal)
    for side in [-1.0,1.0]: _guard_run(Vector3(CX+side*1.07,top,82.0),Vector3(CX+side*1.07,top,88.86),true)
    var dark:=_material(Color("#29333c"))
    var yellow:=_material(Color("#d9a939"),.25)
    _box("UpperLiftDoorFrame",Vector3(1.66,2.50,.075),Vector3(CX,top+1.25,82.005),yellow)
    for side in [-1.0,1.0]:
        _box("UpperLiftDoorLeaf",Vector3(.64,2.27,.035),Vector3(CX+side*.325,top+1.18,82.065),_metal)
    _box("UpperLiftDoorJoint",Vector3(.012,2.28,.010),Vector3(CX,top+1.18,82.088),dark,false)
    _box("UpperLiftThreshold",Vector3(1.42,.025,.18),Vector3(CX,top+.0125,82.09),_metal)
    _box("UpperLiftCallPanel",Vector3(.11,.25,.04),Vector3(CX+.94,top+1.05,82.065),dark)
    var point:=Marker3D.new();point.name="UpperLiftDoor";point.position=Vector3(CX,top,82.13)
    point.set_meta("operation","static model; future lift control connection");add_child(point)

func _portal_clocks() -> void:
    var infra:=_station.get_node_or_null("StationInfrastructure")
    if infra==null: return
    for item in infra.get_children():
        if not item is Node3D or not "Portal" in str(item.name): continue
        var clock:=item as Node3D
        var north: bool="Portal1" in str(clock.name)
        var direction: float=-1.0 if north else 1.0
        var end: float=-19.888 if north else 92.112
        clock.visible=str(clock.name) in ["Track1Portal1Clock","Track2Portal2Clock"]
        clock.position.y=4.98;clock.position.z=end-direction*.09;clock.set_meta("mount","ExistingPortalWall")
        if not clock.visible: continue
        for dx in [-.82,.82]:
            _box("ClockWallStandoff",Vector3(.055,.085,.020),Vector3(clock.position.x+float(dx),4.98,end-direction*.0075),_metal,false)
