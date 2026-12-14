extends Node
## State interface for the native cab. No audio, dispatch or timetable service.
var owner_route: Node
var passenger_mode := false
var applying_auto_input := false

func passenger_information() -> Dictionary:
    if not is_instance_valid(owner_route): return {}
    var closest: Dictionary = owner_route.path.nearest_station(owner_route.train.distance)
    var stopped: bool = not closest.is_empty() and absf(owner_route.train.distance-float(closest.stop_z))<1.0 and absf(owner_route.train.speed)<0.05
    return {"current_station":str(closest.get("title","")),"next_station":"ПЕТРОВЩИНА","at_station":stopped}

func press_info() -> String:
    return "Информатор не подключён на этом этапе маршрута"
