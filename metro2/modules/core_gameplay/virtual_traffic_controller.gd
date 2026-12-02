extends "res://modules/core_gameplay/component.gd"
## Global slot parity never depends on player position. No train scenes are allocated.
var records: Dictionary = {}
var reserved: Dictionary = {}
var epoch: float = 0.0
var last_physical_direction: int = -1
func direction_for(slot: int) -> int:
    return 1 if posmod(slot, 2) == 0 else -1
func offset_for(station: String, direction: int) -> float:
    var index: int = session.rules.stations.find(station)
    var offset: float = 0.0
    var spans: Array = session.rules.virtual_segment_seconds
    if direction == 1:
        for i in range(index): offset += float(spans[i]) + float(session.rules.dwell_seconds)
    else:
        for i in range(index, spans.size()): offset += float(spans[i]) + float(session.rules.dwell_seconds)
    return offset
func make_call(station: String, slot: int) -> Dictionary:
    var direction: int = direction_for(slot)
    # Both directions share the same local arrival grid. The phase offset is
    # station-specific but identical for both tracks, ensuring strict 1/2 alternation.
    var phase: float = fposmod(offset_for(station, 1), float(session.rules.interval_seconds))
    var arrival: float = epoch + phase + slot * float(session.rules.interval_seconds)
    var i: int = session.rules.stations.find(station) + direction
    return {"id":"virtual:%s:%d" % [station, slot],"slot":slot,"direction":direction,
        "track":int(session.rules.directions[str(direction)].track),"station":station,
        "arrival_at":arrival,"departure_at":arrival + float(session.rules.dwell_seconds),
        "tail_at":arrival + float(session.rules.dwell_seconds) + float(session.rules.tail_clear_seconds),
        "next_station":str(session.rules.stations[i]) if i >= 0 and i < session.rules.stations.size() else "",
        "state":"scheduled"}
func update() -> void:
    var interval: float = session.rules.interval_seconds
    for station in session.rules.stations:
        var phase: float = fposmod(offset_for(station, 1), interval)
        var current: int = floori((session.now - epoch - phase) / interval)
        for slot in range(maxi(0, current - 2), maxi(0, current) + 3):
            var call: Dictionary = make_call(station, slot)
            if not records.has(call.id): records[call.id] = call
            call = records[call.id]
            if reserved.has(call.id): continue
            var claimed: bool = session.station_claimed(station)
            if session.now >= float(call.tail_at) and call.state not in ["departed", "suppressed", "physical"]:
                call.state = "suppressed" if claimed else "departed"
                if not claimed: session.clocks.tail_cleared(station, int(call.direction), call.id, float(call.tail_at))
            elif call.state not in ["departed", "suppressed", "physical", "missed"]:
                if session.now >= float(call.departure_at): call.state = "departing"
                elif session.now >= float(call.arrival_at): call.state = "arrived"
        # Bounded history, independent of station loading and session duration.
    for id in records.keys():
        if session.now - float(records[id].tail_at) > interval * 4.0:
            records.erase(id)
            reserved.erase(id)
func next_call(station: String) -> Dictionary:
    var result: Dictionary = {}
    for call in records.values():
        if call.station != station or call.state != "scheduled" or reserved.has(call.id): continue
        if int(call.direction) == last_physical_direction: continue
        # An unavailable consist misses a call; never swap arrival parity to compensate.
        if session.now > float(call.arrival_at):
            call.state = "missed"
            continue
        if result.is_empty() or float(call.arrival_at) < float(result.arrival_at): result = call
    return result.duplicate(true)
func reserve(call: Dictionary) -> void:
    last_physical_direction = int(call.direction)
    reserved[call.id] = true
    if records.has(call.id): records[call.id].state = "physical"
func release(id: String) -> void:
    reserved.erase(id)
    if records.has(id): records[id].state = "departed"
