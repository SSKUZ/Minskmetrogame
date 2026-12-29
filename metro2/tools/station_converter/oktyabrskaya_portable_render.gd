extends "res://tools/station_converter/prebuild.gd"
## Repair the pinned TZ115 portable scene before Godot creates any bodies.
## The two root children share a name, so Godot 4.3 loses the first one
## from the parent's name map when it attaches the second one.

const CLASH := "@StaticBody3D@34"
const COLUMN_NAME := "PortableColumnCollision99"
# Godot 4.3 SceneState v3 stores child-order bits above the 18-bit name index.
const NAME_MASK := (1 << 18) - 1

func _render_portable(path: String) -> void:
    var request: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
    module_id = str(request.module_id)
    var portable_path := "res://generated/stations/oktyabrskaya/portable_source.scn"
    if module_id!="oktyabrskaya" or FileAccess.get_sha256(portable_path)!=request.baseline.files["portable_source.scn"]:
        _render_error("PORTABLE_COLLISION_SOURCE_CONFLICT")
        return
    var packed := load(portable_path) as PackedScene
    if packed==null or not _restore_column_name(packed):
        _render_error("PORTABLE_COLLISION_LAYOUT_CONFLICT")
        return
    # Keep the corrected PackedScene live for the standard renderer's cached
    # load of the same path. The portable input file remains byte-identical.
    print("STATION_PORTABLE_COLLISION_REPAIRED: ", module_id, "/", CLASH, " -> ", COLUMN_NAME)
    await super._render_portable(path)

func _restore_column_name(packed: PackedScene) -> bool:
    var bundle: Dictionary = packed.get("_bundled")
    if bundle.version!=3 or bundle.has("base_scene") or bundle.conn_count!=0 or not bundle.node_paths.is_empty():
        return false
    var names: PackedStringArray = bundle.names
    var rows: PackedInt32Array = bundle.nodes
    if names.has(COLUMN_NAME) or names.size()>NAME_MASK:
        return false
    var state := packed.get_state()
    var cursor := 0
    var column_slot := -1
    var column_index := -1
    var stair_index := -1
    var has_column_hull := false
    var has_stair_hull := false
    for index in state.get_node_count():
        var parent := rows[cursor]
        var name_slot := cursor+3
        var property_count := rows[cursor+5]
        cursor += 6+property_count*2
        cursor += 1+rows[cursor]
        if parent==0 and names[rows[name_slot]&NAME_MASK]==CLASH:
            if state.get_node_type(index)!=&"StaticBody3D":
                return false
            if column_index<0 and _metadata(state,index,&"metadata/portable_collision").get("source","")=="_column_profile":
                column_slot=name_slot
                column_index=index
            elif column_index>=0 and stair_index<0 and not _metadata(state,index,&"metadata/prepared_stair_flight").is_empty():
                stair_index=index
            else:
                return false
        elif (parent==column_index or parent==stair_index) and state.get_node_type(index)==&"CollisionShape3D":
            var shape: Variant = _property(state,index,&"shape")
            if parent==column_index and shape is ConvexPolygonShape3D:
                has_column_hull=shape.resource_path.ends_with("::ConvexPolygonShape3D_qh072")
            elif parent==stair_index and shape is ConcavePolygonShape3D:
                has_stair_hull=true
    if cursor!=rows.size() or column_slot<0 or not has_column_hull or not has_stair_hull:
        return false
    rows[column_slot]=(rows[column_slot]&~NAME_MASK)|names.size()
    names.append(COLUMN_NAME)
    bundle.nodes=rows
    bundle.names=names
    packed.set("_bundled",bundle)
    return packed.get_state().get_node_name(column_index)==StringName(COLUMN_NAME)

func _metadata(state: SceneState,index: int,property_name: StringName) -> Dictionary:
    var value: Variant = _property(state,index,property_name)
    return value if value is Dictionary else {}

func _property(state: SceneState,index: int,property_name: StringName) -> Variant:
    for property_index in state.get_node_property_count(index):
        if state.get_node_property_name(index,property_index)==property_name:
            return state.get_node_property_value(index,property_index)
    return null
