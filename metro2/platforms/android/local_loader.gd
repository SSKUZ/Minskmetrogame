extends Node
## Resources are inside the native APK; no HTTP, WebView or Web PCK download.
signal progress(message: String)
signal measured_progress(completed: float, total: float, message: String)
var error_message := ""

func ensure_module(id: String, _consumer: Node = null) -> bool:
    var config: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://platforms/android/source-lock.json"))
    if id != "full_line" or not config.get("world_scene") is String:
        error_message = "Не подключён совместимый Android-адаптер ТЗ №67"
        return false
    var path: String = str(config.world_scene)
    if not ResourceLoader.exists(path):
        error_message = "Отсутствует локальная сцена: " + path
        return false
    progress.emit("Чтение локальных ресурсов APK…")
    # Actual threaded scene progress is reported by the shared WorldLauncher.
    return true
