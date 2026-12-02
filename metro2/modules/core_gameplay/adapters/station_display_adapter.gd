extends RefCounted
## Register/unregister display nodes as stations stream; timestamps stay in core.
var core: Node
var displays: Dictionary = {}
func configure(session: Node) -> void:
    core = session
    if not core.event.is_connected(_event): core.event.connect(_event)
func bind_labels(station: String, direction: int, wall: Node, interval: Node) -> void:
    displays["%s:%d" % [station,direction]] = {"station":station,"direction":direction,"wall":weakref(wall),"interval":weakref(interval)}
    _refresh()
func unbind_station(station: String) -> void:
    for key in displays.keys():
        if displays[key].station == station: displays.erase(key)
func _event(kind: String, _data: Dictionary) -> void:
    if kind in ["station_clocks", "clock_departure"]: _refresh()
func _refresh() -> void:
    for key in displays.keys():
        var d: Dictionary = displays[key]
        var wall: Node = d.wall.get_ref()
        var interval: Node = d.interval.get_ref()
        if not is_instance_valid(wall) or not is_instance_valid(interval):
            displays.erase(key)
            continue
        var value: Dictionary = core.clocks.read(str(d.station), int(d.direction))
        wall.set("text", str(value.time))
        interval.set("text", str(value.elapsed))
