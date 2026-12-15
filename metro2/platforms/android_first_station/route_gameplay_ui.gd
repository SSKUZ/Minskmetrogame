extends "res://modules/gameplay/gameplay_ui.gd"
## Use the existing role/access controls alongside the already approved Android HUD.
func initialize(owner_service: Node) -> void:
    super.initialize(owner_service)
    set_process_input(false)
    set_process_unhandled_input(false)
    for child in root.get_children():
        if child is HFlowContainer: child.position.y = 110
    message.offset_top = 170
    message.offset_bottom = 222
    menu.hide()
    station_panel.hide()
    load_panel.hide()
    activate_play()

func _process(delta: float) -> void:
    super._process(delta)
    # The Android host already owns the joystick, camera gestures and trip HUD.
    stick.hide()
    view_menu.hide()
    status.hide()
