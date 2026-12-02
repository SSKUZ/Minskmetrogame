extends "res://modules/core_gameplay/component.gd"
## Station unloading does not own these records. All values use one session clock.
var departures: Dictionary = {}
var seen: Dictionary = {}
func tail_cleared(station: String, direction: int, trip_id: String, at: float) -> void:
    if station not in session.rules.stations or direction not in [-1, 1]: return
    var token: String = "%s:%s:%d" % [trip_id, station, direction]
    if seen.has(token): return
    seen[token] = at
    var key: String = "%s:%d" % [station, direction]
    departures[key] = maxf(float(departures.get(key, -INF)), at)
    # Dedup only the bounded live horizon; timestamps remain indefinitely.
    for old in seen.keys():
        if float(seen[old]) < session.now - 600.0: seen.erase(old)
    event("clock_departure", {"station":station,"direction":direction,"at":at,"trip_id":trip_id})
func read(station: String, direction: int) -> Dictionary:
    var seconds: int = maxi(0, int(session.wall_epoch + session.now))
    var key: String = "%s:%d" % [station, direction]
    var age: int = maxi(0, int(session.now - float(departures[key]))) if departures.has(key) else -1
    return {"time":"%02d:%02d" % [(seconds / 3600) % 24, (seconds / 60) % 60],
        "elapsed":"%02d:%02d" % [age / 60, age % 60] if age >= 0 else "--:--",
        "elapsed_seconds":age,"station":station,"direction":direction}
func restore(data: Dictionary) -> void:
    departures = data.duplicate(true)
    seen.clear()
