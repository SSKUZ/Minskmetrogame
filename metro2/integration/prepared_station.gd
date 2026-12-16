extends Node3D
## Shared runtime for prebuilt modules. Kept outside excluded offline tools.
## Restore retained behaviour state; never build geometry.
@export var station_id: String = ""
func _enter_tree() -> void:
    var states: Dictionary = get_meta("prepared_runtime_state",{})
    for path in states:
        var target: Node = get_node_or_null(NodePath(path))
        if target==null: continue
        for property in states[path]:
            target.set(property,states[path][property])
