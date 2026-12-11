extends Node
## Compatibility surface consumed by the EXISTING StationStreamer. All versions,
## local PCK mounting and WEB HTTPS transport remain owned by the unified loader.
signal progress(message: String)
signal measured_progress(completed: float, total: float, message: String)
var error_message := ""
var coordinator: RefCounted
var leases: Dictionary = {}
var pending: Dictionary = {}

func configure(existing_bindings: RefCounted) -> void:
    coordinator = existing_bindings

func ensure_module(id: String, _consumer: Node = null) -> bool:
    if id == "full_line":
        error_message = "Маршрут использует актуальные исходники, архивный full_line PCK не подключается"
        return false
    if coordinator == null:
        error_message = "Единый загрузчик не подключён"
        return false
    while pending.has(id): await get_tree().process_frame
    if leases.has(id): return true
    pending[id] = true
    progress.emit("Подготовка ресурсов: " + id)
    var result: Dictionary = await coordinator.acquire_resources(id)
    pending.erase(id)
    if not result.get("ready", false):
        error_message = str(result.get("error"))
        return false
    leases[id] = str(result.release.owner_token)
    error_message = ""
    return true

func release_module_resources(id: String) -> void:
    # StationStreamer releases temporary source references after construction;
    # instances/static chunk leases still own those resources. Release only this
    # adapter's catalog lease. A mounted PCK is never claimed to be unmounted.
    if not leases.has(id) or coordinator == null: return
    var token: String = leases[id]
    leases.erase(id)
    var result: Dictionary = await coordinator.release_module(token)
    if not result.get("ready", false):
        leases[id] = token
        error_message = str(result.get("error"))

func shutdown() -> Dictionary:
    if not pending.is_empty(): return {"ready": false, "error": {"code": "RESOURCE_PREPARATION_BUSY"}}
    for id in leases.keys(): await release_module_resources(str(id))
    return {"ready": leases.is_empty(), "error": null if leases.is_empty() else {"code": "RESOURCE_RELEASE_FAILED", "message": error_message}}
