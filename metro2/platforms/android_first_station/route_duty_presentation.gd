extends "res://scripts/passengers/station_duty_service.gd"
## Reuse the prepared native floor and already verified V106 walking surfaces.
## Never run a second collision/geometry builder over a converted station.
func _prepare_geometry(id: String,root: Node3D) -> void:
    if not terminals.has(id): return
    var data: Dictionary=root.get_meta("metro_walk_lite_data",{})
    terminals[id].geometry_ready=preload("res://modules/gameplay/walk_lite.gd").verify_floor(data)
