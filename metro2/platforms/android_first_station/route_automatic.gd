extends "res://modules/gameplay/automatic_service.gd"
## Reuse TZ67's entire driving/doors/dwell/terminal state machine.
func enable(initial_master: float=NAN) -> void:
    service.line.bind_trip_direction(int(service.train.cab_runtime.direction))
    super.enable(initial_master)

func approach_station(index: int,travel_direction: int) -> void:
    service.line.bind_trip_direction(travel_direction)
    super.approach_station(index,travel_direction)

func _physics_process(delta: float) -> void:
    var previous: int = direction
    super._physics_process(delta)
    if direction!=previous and direction in [-1,1]:
        service.line.bind_trip_direction(direction)
        service.train.select_assigned_cab()
