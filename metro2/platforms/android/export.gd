@tool
extends EditorExportPlugin
## Godot 4.3 forcibly exports this file after plugin callbacks. Update that one
## file instead of add_file(), which produces a duplicate APK ZIP member.
const CACHE := "res://.godot/global_script_class_cache.cfg"
var original: PackedByteArray
var existed := false
var changed := false

func _get_name() -> String:
    return "Metro2NativeClassRegistrations"

func _export_begin(features: PackedStringArray, _debug: bool, _path: String, _flags: int) -> void:
    if not "android" in features: return
    existed = FileAccess.file_exists(CACHE)
    original = FileAccess.get_file_as_bytes(CACHE) if existed else PackedByteArray()
    var prepared: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://addons/metro2_native_export/script-classes.json"))
    var cache := ConfigFile.new()
    if existed and cache.load(CACHE) != OK:
        push_error("NATIVE_CLASS_CACHE_READ_FAILED")
        return
    var entries: Dictionary = {}
    for item in cache.get_value("", "list", []): entries[str(item["class"])] = item
    for item in prepared.classes:
        var name: String = str(item["class"])
        if entries.has(name) and entries[name] != item:
            push_error("NATIVE_CLASS_CACHE_VERSION_CONFLICT: " + name)
            return
        entries[name] = item
    var names: Array = entries.keys()
    names.sort()
    var registrations: Array = []
    for name in names: registrations.append(entries[name])
    cache.set_value("", "list", registrations)
    if cache.save(CACHE) != OK:
        push_error("NATIVE_CLASS_CACHE_WRITE_FAILED")
        return
    changed = true

func _export_file(path: String, _type: String, _features: PackedStringArray) -> void:
    if path == CACHE:
        skip() # Only the engine's mandatory final copy owns this path.

func _export_end() -> void:
    if not changed: return
    if existed:
        var file := FileAccess.open(CACHE, FileAccess.WRITE)
        if file == null:
            push_error("NATIVE_CLASS_CACHE_RESTORE_FAILED")
        else:
            file.store_buffer(original)
            file.close()
    else:
        DirAccess.remove_absolute(ProjectSettings.globalize_path(CACHE))
    changed = false
