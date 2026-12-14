extends "res://modules/depots/depot_malinovka/depot_malinovka.gd"
## Preserve the authored depot's parked consists on neighbouring tracks.
## The playable V106 remains the separately instantiated route train.
func _parked_train(data: Dictionary) -> void:
    super._parked_train(data)
