extends "res://modules/gameplay/player_interaction.gd"
## Keep the existing Android inter-car passages ahead of the native doorway logic.
func update_car_membership(previous: Vector3) -> void:
    if service.line.transfer_between_cars(previous): return
    super.update_car_membership(previous)
