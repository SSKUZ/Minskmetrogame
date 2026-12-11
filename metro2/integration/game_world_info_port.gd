extends Node
## Routes native cab INFO to the existing TZ67 announcer. Owns no audio players.
var original: Node
var core: Node
var audio: Node:
    get: return original.get("audio") as Node if is_instance_valid(original) else null
var passenger_mode: bool:
    get: return bool(original.get("passenger_mode")) if is_instance_valid(original) else false
    set(value):
        if is_instance_valid(original): original.set("passenger_mode", value)
var applying_auto_input: bool:
    get: return bool(original.get("applying_auto_input")) if is_instance_valid(original) else false
    set(value):
        if is_instance_valid(original): original.set("applying_auto_input", value)

func press_info() -> String:
    if not is_instance_valid(core) or core.state != "running": return "Информатор: рейс не запущен"
    if is_instance_valid(audio): audio.cab_audio.press_button("info")
    return str(core.announcer.press_info())

func passenger_information() -> Dictionary:
    # This original method only reads the shared INFO state and station names.
    return original.passenger_information() if is_instance_valid(original) else {}

func select_passenger_mode(enabled: bool) -> void:
    if is_instance_valid(core): core.modes.request("passenger" if enabled else "driver")

func _get(property: StringName) -> Variant:
    return original.get(property) if is_instance_valid(original) else null
