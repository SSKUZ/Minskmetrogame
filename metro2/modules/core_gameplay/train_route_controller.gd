extends "res://modules/core_gameplay/component.gd"
var trip: Dictionary = {}
var serial: int = 0
func create_trip(direction: int, station: String, id: String = "") -> bool:
    if direction not in [-1, 1] or station not in session.rules.stations: return false
    serial += 1
    var index: int = session.rules.stations.find(station)
    var following: int = index + direction
    trip = {"id": id if id != "" else "core:%d" % serial, "direction": direction,
        "track": int(session.rules.directions[str(direction)].track), "station": station,
        "next_station": str(session.rules.stations[following]) if following >= 0 and following < session.rules.stations.size() else "",
        "destination": str(session.rules.directions[str(direction)].destination), "state": "preparing", "visit": 0}
    session.announcer.reset()
    event("trip_changed", trip)
    return true
func terminal() -> bool:
    return not trip.is_empty() and trip.station == trip.destination
func arrive(station: String) -> bool:
    if trip.is_empty() or station != trip.station: return false
    trip.state = "at_station"
    return true
func advance() -> bool:
    if trip.is_empty() or terminal() or str(trip.next_station) == "": return false
    var station: String = trip.next_station
    var index: int = session.rules.stations.find(station) + int(trip.direction)
    trip.station = station
    trip.next_station = str(session.rules.stations[index]) if index >= 0 and index < session.rules.stations.size() else ""
    trip.visit = int(trip.visit) + 1
    trip.state = "running"
    event("trip_changed", trip)
    return true
func visit_id() -> String:
    return "%s:%d" % [trip.get("id", ""), trip.get("visit", 0)]
