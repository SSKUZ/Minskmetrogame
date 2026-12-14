extends "res://scripts/tunnel_lightweight_straight.gd"
## Android route adapter: reuse the existing 16 m geometry without changing it.
## Never place a tunnel section inside either authored station.
var first_slot := 0
var last_slot := -1

func set_route_limits(from_z: float, to_z: float) -> void:
    first_slot = ceili(from_z / MODULE_LENGTH)
    last_slot = floori(to_z / MODULE_LENGTH) - 1

func _include_slots(required: Dictionary, z0: float, z1: float) -> void:
    var slots: Dictionary = {}
    super._include_slots(slots, z0, z1)
    for slot in slots:
        if int(slot) >= first_slot and int(slot) <= last_slot:
            required[slot] = true
