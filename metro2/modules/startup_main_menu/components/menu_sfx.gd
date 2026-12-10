extends Node
## UI audio reconstructed from the approved seven-effect synthesis recipe.
## Each effect is noise-based, not the former pitched oscillator.
const RATE := 22050
var _players: Array[AudioStreamPlayer] = []
var _sounds: Dictionary = {}
var _cursor := 0

func _ready() -> void:
    var specs := {
        "reveal": [0.23,12,0.0,0.0],
        "station_reveal": [0.18,13,0.0,0.0],
        "button": [0.105,21,145.0,0.24],
        "select": [0.14,22,185.0,0.32],
        "back": [0.115,23,115.0,0.20],
        "forward": [0.12,24,195.0,0.27],
        "launch": [0.21,25,130.0,0.33]
    }
    for kind in specs:
        var spec: Array = specs[kind]
        _sounds[kind] = _make_sound(float(spec[0]),int(spec[1]),float(spec[2]),float(spec[3]),kind)
    for i in 8:
        var player := AudioStreamPlayer.new()
        player.bus = "Master"
        add_child(player)
        _players.append(player)

func play(kind: String) -> void:
    if not _sounds.has(kind): return
    var player := _players[_cursor]
    _cursor = (_cursor + 1) % _players.size()
    player.stop()
    player.stream = _sounds[kind]
    player.volume_db = -20.0 if kind == "station_reveal" else -16.0 if kind == "reveal" else -12.0
    player.play()

func _moving_average(values: PackedFloat32Array, width: int) -> PackedFloat32Array:
    var result := PackedFloat32Array()
    result.resize(values.size())
    var sum := 0.0
    var half := width / 2
    for i in values.size():
        var entering := i + width - half - 1
        var leaving := i - half - 1
        if entering < values.size(): sum += values[entering]
        if leaving >= 0: sum -= values[leaving]
        result[i] = sum / float(width)
    return result

func _make_sound(duration: float, seed: int, body: float, bright: float, kind: String) -> AudioStreamWAV:
    var rng := RandomNumberGenerator.new()
    rng.seed = seed
    var count := int(duration * RATE)
    var noise := PackedFloat32Array()
    noise.resize(count)
    for i in count:
        noise[i] = (rng.randfn() + rng.randfn()) * 0.70710678
    var short := _moving_average(noise, 5 if body == 0.0 else 13)
    var medium := _moving_average(noise, 9 if body == 0.0 else 85)
    var long := _moving_average(noise, 90)
    var silk := _moving_average(noise,31) if body == 0.0 else PackedFloat32Array()
    var samples := PackedFloat32Array()
    samples.resize(count)
    var peak := 0.00001
    for i in count:
        var t := float(i) / RATE
        var value := 0.0
        if body == 0.0:
            var env := pow(maxf(0.0,sin(PI * t / duration)),1.25)
            var flutter := 0.82 + 0.18 * sin(TAU * (11.0 * t + 16.0 * t * t))
            value = (0.78 * (medium[i]-long[i]) + 0.45 * silk[i]) * env * flutter * 0.7
            value += 0.06 * (noise[i]-short[i]) * exp(-pow((t-0.05)/0.018,2.0))
        else:
            var transient := (noise[i]-short[i]) * exp(-t/0.0045)
            var low := medium[i] * exp(-t/0.014)
            var resonance := sin(TAU * (body*t+25.0*t*t)) * exp(-t/0.018)
            value = 0.22 * transient * bright + 0.9 * low + 0.13 * resonance
            if kind in ["select","launch"] and t >= 0.032:
                var earlier := i-int(0.032*RATE)
                value += 0.22 * (noise[earlier]-short[earlier])*exp(-(t-0.032)/0.0045) + 0.25*medium[earlier]*exp(-(t-0.032)/0.014)
        value *= minf(1.0,t/0.001)
        samples[i] = tanh(value*1.35)
        peak = maxf(peak,absf(samples[i]))
    var data := PackedByteArray()
    data.resize(count*2)
    for i in count:
        data.encode_s16(i*2,clampi(roundi(samples[i]/peak*0.72*32767.0),-32768,32767))
    var wav := AudioStreamWAV.new()
    wav.format = AudioStreamWAV.FORMAT_16_BITS
    wav.mix_rate = RATE
    wav.stereo = false
    wav.data = data
    return wav
