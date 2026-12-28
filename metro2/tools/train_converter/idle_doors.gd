extends "res://scripts/v33_door_controller.gd"
## Identical authority, timing, safety checks, leaves and decals. No idle writes.

func setup(consist: Node3D) -> void:
    super.setup(consist)
    set_process(validated and not _settled())

func _settled() -> bool:
    for side in [-1, 1]:
        var target: float = 1.0 if bool(side_targets[side]) else 0.0
        if float(side_open[side]) != target:
            return false
    return true

func _process(delta: float) -> void:
    super._process(delta)
    if not validated or _settled():
        set_process(false)

func request_side(side: int, speed_mps: float) -> bool:
    if side not in [-1, 1]:
        return false
    var accepted: bool = super.request_side(side, speed_mps)
    if accepted:
        set_process(not _settled())
    return accepted

func request_close() -> void:
    super.request_close()
    set_process(validated and not _settled())

func wake_from_targets() -> void:
    # Obstruction reopening also writes these two authoritative targets directly.
    if not validated or is_processing(): return
    if not _settled():
        set_process(true)
    else:
        target_open=bool(side_targets[-1]) or bool(side_targets[1])
