@tool
extends EditorExportPlugin

# Godot 4.3 exports its global script-class cache automatically.
# Adding that same asset through add_file() creates duplicate ZIP entries
# and makes Android apksigner reject the APK.
# Keep the plugin registered for compatibility, but do not inject the cache.
func _get_name() -> String:
    return "Metro2NativeClassRegistrations"
