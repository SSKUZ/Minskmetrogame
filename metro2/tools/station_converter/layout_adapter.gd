extends "res://tools/station_converter/station_adapter.gd"
## Adapt the two existing flat Station Base stair layouts without touching
## their generators or the established Mihalovo adapter/flight geometry.
func prepare_collisions(root: Node3D, config: Dictionary) -> Dictionary:
    var adapted: Dictionary = config.duplicate(true)
    var layout: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(config.stair_layout))
    var datum: Dictionary = config.stair_datum
    var normalized := {"stair_geometry":{
        "steps":layout.stairs_per_end,"run_m":layout.stair_run_m,
        "rise_m":layout.stair_rise_m,"landing_m":layout.stair_landing_m,
        "width_m":layout.stair_width_m},"stairs":[]}
    var flights: Array = []
    for index in range(layout.stairs.size()):
        var stair: Dictionary = layout.stairs[index].duplicate(true)
        stair["id"] = str(index)
        normalized.stairs = [stair]
        var origin := Vector3(float(datum.x)+float(stair.get("centre_offset_x_m",0.0)),float(datum.y),0)
        flights.append_array(Stairs.from_layout(normalized,origin,str(config.tread_body_pattern)))
    adapted.erase("stair_layout")
    adapted["stair_flights"] = flights
    return await super.prepare_collisions(root,adapted)
