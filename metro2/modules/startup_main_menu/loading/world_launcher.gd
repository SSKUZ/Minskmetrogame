extends Node
## Bridges the existing loader and world entry points. Never builds a substitute
## line, relocates a train or assigns a fallback station for an unsupported choice.
var host: Node3D
var menu: Node3D
var loader: Node
var world: Node3D
var _service: Node
var _busy := false
var _message := ""
var _last_service_stage := ""
var _settings: Dictionary
var _scenes: Dictionary

func configure(viewer: Node3D, source_menu: Node3D, pack_loader: Node, scenes: Dictionary) -> void:
    host = viewer
    menu = source_menu
    loader = pack_loader
    _scenes = scenes
    _settings = JSON.parse_string(FileAccess.get_file_as_string("res://modules/startup_main_menu/loading/presentation.json"))

func launch(selection: Dictionary) -> void:
    if _busy or not is_instance_valid(menu): return
    _busy = true
    host.set("busy", true)
    _message = ""
    loader.progress.connect(_status)
    loader.measured_progress.connect(_progress)
    var module_id: String = str(_settings.world_module)
    if not await loader.ensure_module(module_id, menu):
        await _fail("Игровой мир недоступен: " + str(loader.error_message))
        return
    # Catalog is owned by the boot; resolving a path does not preload the line
    # into the menu's PCK or republish the retired full_line package.
    if not _scenes.has(module_id):
        await _fail("Игровой мир не зарегистрирован в каталоге.")
        return
    var path: String = str(_scenes[module_id])
    var scene := await _scene(path)
    if scene == null:
        await _fail("Не удалось подготовить сцену игрового мира.")
        return
    _status("Создание выбранного игрового мира…")
    await get_tree().process_frame
    world = scene.instantiate() as Node3D
    if world == null:
        await _fail("Не удалось создать игровой мир.")
        return
    world.set("pack_loader", loader)
    host.add_child(world)
    # Existing worlds can supply their own complete selection adapter. The
    # legacy service is supported only for its actual authored locations.
    if world.has_method("apply_start_selection") and world.has_method("startup_ready"):
        if not bool(await world.call("apply_start_selection", selection.duplicate(true))):
            await _fail("Игровой мир не принял выбранный режим и место начала.")
            return
        var deadline := Time.get_ticks_msec() + int(float(_settings.initialization_timeout_seconds) * 1000.0)
        while not bool(world.call("startup_ready")):
            if Time.get_ticks_msec() >= deadline:
                await _fail("Игровой мир не подтвердил готовность. Вернитесь к выбору и повторите попытку.")
                return
            await get_tree().process_frame
    else:
        if not await _start_legacy(selection): return
    _disconnect_loader()
    # Hide the menu beneath the final fade; release it only after readiness.
    await menu.world_load_finished()
    host.call("accept_startup_world", menu, world)
    world = null
    _service = null
    queue_free()

func _scene(path: String) -> PackedScene:
    _status("Подготовка сцены игрового мира…")
    var error := ResourceLoader.load_threaded_request(path, "PackedScene", false)
    if error != OK: return null
    var deadline := Time.get_ticks_msec() + int(float(_settings.initialization_timeout_seconds) * 1000.0)
    while true:
        var measured: Array = []
        var state := ResourceLoader.load_threaded_get_status(path, measured)
        if state == ResourceLoader.THREAD_LOAD_LOADED:
            return ResourceLoader.load_threaded_get(path) as PackedScene
        if state in [ResourceLoader.THREAD_LOAD_FAILED, ResourceLoader.THREAD_LOAD_INVALID_RESOURCE]: return null
        if Time.get_ticks_msec() >= deadline: return null
        if not measured.is_empty(): _progress(float(measured[0]), 1.0, "Чтение ресурсов сцены…")
        await get_tree().process_frame
    return null

func _start_legacy(selection: Dictionary) -> bool:
    var mode: String = str(selection.get("mode", ""))
    var place: String = str(selection.get("place_id", ""))
    if mode == "driver" and place != "depot":
        await _fail("Эта версия игрового мира не поддерживает запуск из депо «Малиновка». Выбор сохранён.")
        return false
    var deadline := Time.get_ticks_msec() + int(float(_settings.initialization_timeout_seconds) * 1000.0)
    _status("Инициализация существующих игровых систем…")
    while not is_instance_valid(world.get("gameplay")):
        if Time.get_ticks_msec() >= deadline:
            await _fail("Не завершена подготовка игровых систем. Вернитесь к выбору и повторите попытку.")
            return false
        await get_tree().process_frame
    _service = world.get("gameplay") as Node
    var index := -1
    var stations: Array = world.get("stations")
    if mode == "passenger":
        for i in stations.size():
            if str(stations[i].get("module_id", "")) == place: index = i
        if index < 0:
            await _fail("Выбранная станция ещё не подключена к этой версии игрового мира. Выбор сохранён.")
            return false
    elif mode == "driver":
        index = 0
    else:
        await _fail("Неизвестный игровой режим.")
        return false
    if not _service.has_method("start_role"):
        await _fail("В игровом мире отсутствует совместимый запуск выбранного режима.")
        return false
    await _service.call("start_role", mode, index)
    if str(_service.get("startup_state")) != "READY" or not bool(_service.get("running")) or not bool(_service.get("prepared")):
        await _fail("Запуск не завершён: " + str(_service.get("startup_component")))
        return false
    if mode == "driver":
        _status("Подготовка пути отправления…")
        deadline = Time.get_ticks_msec() + int(float(_settings.initialization_timeout_seconds) * 1000.0)
        while not bool(world.get("ready_for_service")):
            if Time.get_ticks_msec() >= deadline:
                await _fail("Путь отправления не подтвердил готовность.")
                return false
            await get_tree().process_frame
    return true

func _process(_delta: float) -> void:
    if not _busy or not is_instance_valid(_service): return
    var stage := str(_service.get("startup_component"))
    if not stage.is_empty() and stage != _last_service_stage:
        _last_service_stage = stage
        _status(stage)

func _status(message: String) -> void:
    _message = message
    if is_instance_valid(menu): menu.world_load_progress(0.0, 0.0, message)

func _progress(completed: float, total: float, message: String) -> void:
    if is_instance_valid(menu): menu.world_load_progress(completed, total, message)

func _disconnect_loader() -> void:
    if loader.progress.is_connected(_status): loader.progress.disconnect(_status)
    if loader.measured_progress.is_connected(_progress): loader.measured_progress.disconnect(_progress)

func _fail(reason: String) -> void:
    _disconnect_loader()
    _service = null
    if is_instance_valid(world):
        world.queue_free()
        world = null
        await get_tree().process_frame
    host.set("busy", false)
    _busy = false
    if is_instance_valid(menu): menu.world_load_failed(reason)

func _exit_tree() -> void:
    if is_instance_valid(loader): _disconnect_loader()
