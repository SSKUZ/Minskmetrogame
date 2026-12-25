extends RefCounted
## Optional host-owned resource loading; no scene instantiation, global node or
## background copy of the train. Poll from the EXISTING loading presentation.
var scene_path := ""
var failure := ""
var consumed := false

func begin(path: String) -> bool:
    if not scene_path.is_empty() or not path.begins_with("res://generated/trains/") or not path.ends_with("/prepared_train.tscn"):
        failure = "TRAIN_PREPARED_LOAD_REQUEST_CONFLICT"
        return false
    var error := ResourceLoader.load_threaded_request(path, "PackedScene", false, ResourceLoader.CACHE_MODE_REUSE)
    if error != OK:
        failure = "TRAIN_PREPARED_LOAD_FAILED: " + str(error)
        return false
    scene_path = path
    return true

func state() -> Dictionary:
    if scene_path.is_empty() or consumed:
        return {"ready": false, "error": failure, "consumed": consumed}
    var progress: Array = []
    var status := ResourceLoader.load_threaded_get_status(scene_path, progress)
    if status in [ResourceLoader.THREAD_LOAD_FAILED, ResourceLoader.THREAD_LOAD_INVALID_RESOURCE]:
        failure = "TRAIN_PREPARED_RESOURCE_UNAVAILABLE"
    return {"ready": status == ResourceLoader.THREAD_LOAD_LOADED, "error": failure,
        "progress": float(progress[0]) if not progress.is_empty() else 0.0}

func take() -> PackedScene:
    if not state().get("ready", false):
        return null
    consumed = true
    return ResourceLoader.load_threaded_get(scene_path) as PackedScene
