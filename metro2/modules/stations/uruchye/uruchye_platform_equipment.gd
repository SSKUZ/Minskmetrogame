extends "res://scripts/station/uruchye_platform_equipment.gd"
## Uruchye-only equipment refinement. Coordinates are metres in Station Base.
## The static compiler retains this small mirror/marker runtime attachment.
@export var prepared_equipment := false
const PLATFORM_MID_Z := 39.612
const HEAD_STOP_Z := -1.25
const TRACK_CENTRES := [0.992,-11.732]
const WALL_HALF_WIDTH := 8.85
const WALL_MARK_INSET := 0.275

func _ready() -> void:
    var work: RefCounted=_line_work()
    if work!=null: work.begin(self)
    if not prepared_equipment:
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
        prepared_equipment=true
    await super._ready()
    for equipment in _mirrors:
        var mirror: Node3D=equipment["mirror"]
        var opposite: bool=mirror.name=="DriverPlatformMirrorOpposite"
        mirror.rotation.y=(PI if opposite else 0.0)+deg_to_rad(25.0)
        # Aim toward the near boarding area; a wide horizontal field includes
        # the far end even in a portrait mirror viewport. Main camera unchanged.
        equipment["target_z"]=2.0*PLATFORM_MID_Z-7.0 if opposite else 7.0
        var camera: Camera3D=equipment["camera"]
        camera.keep_aspect=Camera3D.KEEP_WIDTH
        camera.fov=110.0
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
        add_child(datum)
        for i in range(10):
            if not await _line_checkpoint(): return
            var x: float=float(TRACK_CENTRES[track])-0.71+(float(i)+0.5)*0.142
            _box(self,"Track%dStopStripe%02d" % [track+1,i],Vector3(0.142,0.09,0.13),Vector3(x,0.035,stop_z),white if i%2==0 else black)
        # All stripe faces sit in front of the most projecting wall cladding,
        # including the marble and blue bands; no embedded or coplanar faces.
        var wall_x: float=PLATFORM_X+side*(WALL_HALF_WIDTH-WALL_MARK_INSET)
        for i in range(16):
            if not await _line_checkpoint(): return
            _box(self,"Track%dWallStopStripe%02d" % [track+1,i],Vector3(0.04,0.12,0.20),Vector3(wall_x,0.45+(float(i)+0.5)*0.12,stop_z),white if i%2==0 else black)
