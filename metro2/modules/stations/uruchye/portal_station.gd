extends "res://scripts/station_base_static.gd"
## Station-only adaptation. The shared Station Base and existing line are untouched.
func _ready() -> void:
    var enabled: bool = uruchye_architecture
    uruchye_architecture = false
    super._ready()
    uruchye_architecture = enabled
    if enabled:
        var architecture := preload("res://modules/stations/uruchye/portal_architecture.gd").new()
        architecture.name = "UruchyeArchitecture"
        add_child(architecture)
