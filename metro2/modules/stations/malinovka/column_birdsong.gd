extends Node3D
## One quiet mono loop follows only the nearest carved column.
## Camera/driver/passenger ears share the current viewport listener position.
@export var columns: Array[Vector3]=[]
var _player: AudioStreamPlayer3D
var _selected := -1
var _tick := 0.0
# Preserve the existing walking-side activation distances and spatial fade.
const ENTER_M := 1.60
const EXIT_M := 2.10
const LEVEL_DB := -25.0

func _ready() -> void:
    # Prepared scenes retain the spatial node, but restore the original stream
    # here rather than relying on the converter's transient duplicated player.
    _player=get_node_or_null("QuietRobinAtNearestCarvedColumn") as AudioStreamPlayer3D
    if _player==null:
        _player=AudioStreamPlayer3D.new()
        _player.name="QuietRobinAtNearestCarvedColumn"
        add_child(_player)
    process_mode=Node.PROCESS_MODE_PAUSABLE
    if columns.is_empty():
        var layout: Dictionary=JSON.parse_string(FileAccess.get_file_as_string("res://modules/stations/malinovka/art/station_layout.json"))
        for row in layout.column_rows_relative_x_m:
            for z in layout.carved_column_z_m:
                columns.append(Vector3(-5.37+float(row),1.1805+1.50,float(z)))
    var stream=preload("res://modules/stations/malinovka/audio/robin-near-column.ogg").duplicate() as AudioStreamOggVorbis
    stream.loop=true
    _player.stream=stream
    _player.volume_db=-65.0
    _player.unit_size=0.8
    _player.max_distance=3.0
    _player.max_polyphony=1

func _distance(eye: Vector3,index: int) -> float:
    var p=columns[index]
    if absf(eye.y-p.y)>0.85:return INF
    return Vector2(eye.x-p.x,eye.z-p.z).length()

func _process(delta: float) -> void:
    if not is_instance_valid(_player): return
    _tick+=delta
    if _tick<0.10:return
    var step=_tick
    _tick=0.0
    var camera=get_viewport().get_camera_3d()
    var active=false
    if camera!=null and is_visible_in_tree():
        var eye=to_local(camera.global_position)
        if _selected>=0 and _distance(eye,_selected)<=EXIT_M:
            active=true
        else:
            _selected=-1
            var nearest=ENTER_M
            for i in range(columns.size()):
                var distance=_distance(eye,i)
                if distance<nearest:nearest=distance;_selected=i
            active=_selected>=0
    if active:
        _player.position=columns[_selected]
        if not _player.playing:
            _player.volume_db=-65.0
            _player.play()
    var target=LEVEL_DB if active else -65.0
    _player.volume_db=move_toward(_player.volume_db,target,step*90.0)
    if not active and _player.volume_db<=-64.0 and _player.playing:_player.stop()

