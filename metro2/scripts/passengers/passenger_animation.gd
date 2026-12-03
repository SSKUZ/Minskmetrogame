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

func play(clip: String, loop: bool = true) -> void:
    if player==null: _missing=true;return
    if current==clip and not _missing: return
    _missing=true
    for name in player.get_animation_list():
        if str(name).get_slice("/", str(name).get_slice_count("/")-1) == clip:
            var animation := player.get_animation(name)
            animation.loop_mode = Animation.LOOP_LINEAR if loop else Animation.LOOP_NONE
            _missing=false
            player.speed_scale = _pace
            player.play(name, 0.45)
            if clip in ["Idle","Sit idle (chair)"]:
                # Original idle clips stay alive; each passenger starts at a
                # different phase. Agent pelvis compensation retains the seat.
                player.seek(fposmod(phase,maxf(animation.length,0.01)),true)
            current = clip
            return

func finished() -> bool:
    return _missing or player == null or not player.is_playing()

func balance(dt: float, _time: float, speed: float, acceleration: float, seated: bool, riding: bool) -> void:
    # The car transform already carries every passenger. Add only a restrained
    # reaction to real acceleration; a stopped or steadily moving train must
    # never make the whole saloon rock in a synthetic sine wave.
    var moving: bool = riding and speed > .08
    var response: float = .004 if seated else .010
    var target_forward: float = clampf(acceleration,-1.2,1.2)*response if moving else 0.0
    var remaining: float = minf(dt,.25)
    while remaining > .000001:
        var h: float = minf(remaining,1.0/90.0)
        remaining -= h
        vf += ((target_forward-forward)*34.0-vf*11.0)*h
        forward += vf*h
        vl += ((0.0-lateral)*34.0-vl*11.0)*h
        lateral += vl*h
    visual.rotation.x = clampf(forward,-.012,.012)
    visual.rotation.z = clampf(lateral,-.006,.006)
