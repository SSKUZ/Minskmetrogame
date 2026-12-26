extends RefCounted
## PassengerAnimator / PassengerBalance: original named clips, blended transitions.
var player: AnimationPlayer
var visual: Node3D
var current := ""
var forward := 0.0
var lateral := 0.0
var vf := 0.0
var vl := 0.0
var phase := 0.0
var _missing := false
var _pace := 1.0

func setup(model: Node3D, id: int) -> void:
    visual = model
    phase = id * 0.731
    _pace=0.94+float(id%5)*0.025
    for node in model.find_children("*", "AnimationPlayer", true, false):
        player = node
        break

func play(clip: String, loop: bool = true, blend: float = .45, restart: bool = false) -> void:
    if player==null: _missing=true;return
    if current==clip and not _missing and not restart: return
    _missing=true
    for name in player.get_animation_list():
        if str(name).get_slice("/", str(name).get_slice_count("/")-1) == clip:
            var animation := player.get_animation(name)
            animation.loop_mode = Animation.LOOP_LINEAR if loop else Animation.LOOP_NONE
            _missing=false
            player.speed_scale = _pace
            player.play(name, blend)
            if clip in ["Idle","Sit idle (chair)"]:
                # Original idle clips stay alive; each passenger starts at a
                # different phase. Agent pelvis compensation retains the seat.
                player.seek(fposmod(phase,maxf(animation.length,0.01)),true)
            current = clip
            return

func hold_pose(seated: bool) -> void:
    if player==null: return
    play("Sit idle (chair)" if seated else "Idle",true,0.0,true)
    var sample:=0.0
    if seated and _missing:
        play("Sit down (chair)",false,0.0,true)
        sample=maxf(0.0,player.current_animation_length-.001)
    if not _missing:
        player.seek(sample,true)
        player.pause()

func finished() -> bool:
    return _missing or player == null or not player.is_playing()

func balance(_dt: float, _time: float, _speed: float, _acceleration: float, _seated: bool, _riding: bool) -> void:
    # Keep skeletal actions; never add train-induced whole-body rocking.
    forward=0.0
    lateral=0.0
    vf=0.0
    vl=0.0
    visual.rotation.x=0.0
    visual.rotation.z=0.0
