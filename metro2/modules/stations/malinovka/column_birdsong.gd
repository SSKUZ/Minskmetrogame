extends Node3D
## One quiet mono loop follows only the nearest carved column.
## Camera/driver/passenger ears share the current viewport listener position.
var columns: Array[Vector3]=[]
var _player: AudioStreamPlayer3D
var _selected := -1
var _tick := 0.0
const ENTER_M := 0.92
const EXIT_M := 1.15
const LEVEL_DB := -25.0

func _ready() -> void:
    var stream=preload("res://modules/stations/malinovka/audio/robin-near-column.ogg").duplicate() as AudioStreamOggVorbis
    stream.loop=true
    _player=AudioStreamPlayer3D.new()
    _player.name="QuietRobinAtNearestCarvedColumn"
    _player.stream=stream
    _player.volume_db=-65.0
    _player.unit_size=0.8
    _player.max_distance=2.0
    _player.max_polyphony=1
    add_child(_player)

func _distance(eye: Vector3,index: int) -> float:
    var p=columns[index]
    if absf(eye.y-p.y)>0.85:return INF
    return Vector2(eye.x-p.x,eye.z-p.z).length()

func _process(delta: float) -> void:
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
