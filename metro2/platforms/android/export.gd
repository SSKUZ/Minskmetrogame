@tool
extends EditorExportPlugin
var registrations: PackedByteArray
func _get_name() -> String:
    return "Metro2NativeClassRegistrations"
func _export_begin(features: PackedStringArray, _debug: bool, _path: String, _flags: int) -> void:
    if not "android" in features: return
    var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://addons/metro2_native_export/script-classes.json"))
    var cache := ConfigFile.new()
    cache.set_value("", "list", data.classes)
    registrations = cache.encode_to_text().to_utf8_buffer()
    add_file("res://.godot/global_script_class_cache.cfg",registrations,false)
func _export_file(path: String, _type: String, _features: PackedStringArray) -> void:
    if path == "res://.godot/global_script_class_cache.cfg" and not registrations.is_empty():
        skip()
