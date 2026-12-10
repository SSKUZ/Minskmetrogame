extends Node
## Lightweight synthesized UI sounds. No external files, network or audio generation at runtime.
const RATE := 22050
var _players: Array[AudioStreamPlayer] = []
var _sounds: Dictionary = {}
var _cursor := 0

func _ready() -> void:
    for kind in ["reveal", "select", "launch", "back"]:
        _sounds[kind] = _make_sound(kind)
    for i in 4:
        var player := AudioStreamPlayer.new()
        player.bus = "Master"
        player.volume_db = -10.0
        add_child(player)
        _players.append(player)

func play(kind: String) -> void:
    if not _sounds.has(kind): return
    var player := _players[_cursor]
    _cursor = (_cursor + 1) % _players.size()
    player.stop()
    player.stream = _sounds[kind]
    player.volume_db = -18.0 if kind == "reveal" else -11.0
    player.play()

func _make_sound(kind: String) -> AudioStreamWAV:
    var duration := 0.052
    var start_hz := 1300.0
    var end_hz := 870.0
    match kind:
        "select":
            duration = 0.105
            start_hz = 970.0
            end_hz = 620.0
        "launch":
            duration = 0.32
            start_hz = 540.0
            end_hz = 880.0
        "back":
            duration = 0.115
            start_hz = 720.0
            end_hz = 370.0
    var count := int(duration * RATE)
    var data := PackedByteArray()
    data.resize(count * 2)
    var phase := 0.0
    for i in count:
        var t := float(i) / float(maxi(count - 1, 1))
        var hz := lerpf(start_hz, end_hz, t)
        phase += TAU * hz / RATE
        var attack := minf(1.0, float(i) / (RATE * 0.003))
        var envelope := attack * pow(1.0 - t, 2.4)
        var sample := (sin(phase) * 0.78 + sin(phase * 2.01) * 0.22) * envelope * 0.48
        var value := clampi(roundi(sample * 32767.0), -32768, 32767)
        data.encode_s16(i * 2, value)
    var wav := AudioStreamWAV.new()
    wav.format = AudioStreamWAV.FORMAT_16_BITS
    wav.mix_rate = RATE
    wav.stereo = false
    wav.data = data
    return wav
