extends RefCounted
## Serializable contract independent of scene paths, loaders and Godot nodes.
var mode := ""
var place_id := ""
var place_kind := ""
var line_id := ""

func clear(player_mode: String) -> void:
    mode = player_mode
    place_id = ""
    place_kind = ""
    line_id = ""

func choose(id: String, line: String, kind: String) -> void:
    place_id = id
    line_id = line
    place_kind = kind

func is_complete() -> bool:
    return mode in ["driver", "passenger"] and not place_id.is_empty() and place_kind in ["depot", "station"]

func to_dictionary() -> Dictionary:
    return {"schema_version": 1, "mode": mode, "place_id": place_id, "place_kind": place_kind, "line_id": line_id}
