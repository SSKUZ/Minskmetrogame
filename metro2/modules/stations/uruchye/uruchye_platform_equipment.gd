extends "res://scripts/station/uruchye_platform_equipment.gd"
## Uruchye-only equipment refinement. Coordinates are metres in Station Base.
## The static compiler retains this small mirror/marker runtime attachment.
@export var prepared_equipment := false
const PLATFORM_MID_Z := 39.612
const V106_NOSE_LOCAL_Z := -10.055000305175781
const V106_FULL_LENGTH := 80.72875107237697
const HEAD_STOP_Z := 9.603+V106_NOSE_LOCAL_Z
const TRACK_CENTRES := [0.992,-11.732]
const WALL_HALF_WIDTH := 8.85
const WALL_MARK_INSET := 0.275

func _ready() -> void:
    var work: RefCounted=_line_work()
    if work!=null: work.begin(self)
    # Prepared fragments arrive separately; a missing sibling is not a request
    # to rerun the source generator against the still-loading static station.
    var build_structure: bool=not prepared_equipment
    if build_structure:
        # Scene children enter before Station Base's _ready. Wait only for the
        # original architecture/equipment jobs, never for our own pending job.
        var architecture: Node
        var original: Node
        while true:
            architecture=get_parent().get_node_or_null("UruchyeArchitecture")
            original=architecture.get_node_or_null("UruchyePlatformEquipment") if architecture!=null else null
            var complete: bool=original!=null and get_parent().is_node_ready()
            if complete and work!=null:
                complete=not work.pending.has(architecture.get_instance_id()) and not work.pending.has(original.get_instance_id())
            if complete: break
            if work!=null and work.cancelled: return
            await get_tree().process_frame
        original.get_parent().remove_child(original)
        original.free()
        # Keep clock indices intact for the shared departure runtime, but hide
        # the two tail assemblies. Opposite tracks have opposite head ends.
        for clock_path in ["StationInfrastructure/Track1Portal2Clock","StationInfrastructure/Track2Portal1Clock"]:
            var clock:=get_parent().get_node_or_null(clock_path) as Node3D
            if clock!=null: clock.hide()
        var near_clock:=get_parent().get_node("StationInfrastructure/Track1Portal1Clock") as Node3D
        var far_clock:=get_parent().get_node("StationInfrastructure/Track2Portal2Clock") as Node3D
        near_clock.position.z=-19.888+0.50
        far_clock.position.z=92.112-0.50
        prepared_equipment=true
    await super._ready()
    for equipment in _mirrors:
        var mirror: Node3D=equipment["mirror"]
        var opposite: bool=mirror.name=="DriverPlatformMirrorOpposite"
        var stop: float=2.0*PLATFORM_MID_Z-HEAD_STOP_Z if opposite else HEAD_STOP_Z
        mirror.position.z=stop+(1.10 if opposite else -1.10)
        mirror.rotation.y=(PI if opposite else 0.0)+deg_to_rad(15.0)
        # Aim toward the near boarding area; a wide horizontal field includes
        # the far end even in a portrait mirror viewport. Main camera unchanged.
        equipment["target_z"]=2.0*PLATFORM_MID_Z-7.0 if opposite else 7.0
        var camera: Camera3D=equipment["camera"]
        camera.keep_aspect=Camera3D.KEEP_WIDTH
        camera.fov=110.0
    _creator_graffiti()
    if build_structure and not get_parent().has_node("OwnerStructureRefinement"):
        var structure:=preload("res://modules/stations/uruchye/structure_refinement.gd").new()
        structure.name="OwnerStructureRefinement";get_parent().add_child(structure)
        await structure.apply()
    if work!=null: work.finish(self)

func _stop_marks() -> void:
    var white:=_material(Color("#e9e7de"))
    var black:=_material(Color("#15191b"))
    for track in range(2):
        var side: float=1.0 if track==0 else -1.0
        var stop_z: float=HEAD_STOP_Z if track==0 else 2.0*PLATFORM_MID_Z-HEAD_STOP_Z
        var datum:=Marker3D.new()
        datum.name="Track%dHeadStop" % (track+1)
        datum.position=Vector3(float(TRACK_CENTRES[track]),0.0,stop_z)
        datum.set_meta("travel_direction_z",-side)
        datum.set_meta("train_length_m",V106_FULL_LENGTH)
        datum.set_meta("tail_z",stop_z+side*V106_FULL_LENGTH)
        add_child(datum)
        for i in range(10):
            if not await _line_checkpoint(): return
            var x: float=float(TRACK_CENTRES[track])-0.71+(float(i)+0.5)*0.142
            _box(self,"Track%dStopStripe%02d" % [track+1,i],Vector3(0.142,0.025,0.18),Vector3(x,-0.158,stop_z),white if i%2==0 else black)
        # All stripe faces sit in front of the most projecting wall cladding,
        # including the marble and blue bands; no embedded or coplanar faces.
        var wall_x: float=PLATFORM_X+side*(WALL_HALF_WIDTH-WALL_MARK_INSET)
        for i in range(16):
            if not await _line_checkpoint(): return
            _box(self,"Track%dWallStopStripe%02d" % [track+1,i],Vector3(0.04,0.12,0.20),Vector3(wall_x,0.45+(float(i)+0.5)*0.12,stop_z),white if i%2==0 else black)

func _creator_graffiti() -> void:
    # Hidden low on the service-door face between the south stair flights.
    # Reuse the owner's exact artwork 4; retain the source PNG for portability.
    var paint:=_material(Color.WHITE)
    paint.albedo_texture=preload("res://modules/stations/uruchye/art/zvkadre_graffiti_04.png")
    paint.texture_filter=BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
    var quad:=QuadMesh.new()
    quad.size=Vector2(0.38,0.38*512.0/768.0)
    var node:=MeshInstance3D.new()
    node.name="CreatorGraffiti04"
    node.mesh=quad
    node.material_override=paint
    node.position=Vector3(PLATFORM_X-0.25,FLOOR+0.28,81.112-0.052)
    node.rotation.y=PI
    node.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
    add_child(node)
