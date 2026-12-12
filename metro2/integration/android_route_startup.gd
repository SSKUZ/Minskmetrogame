extends Node3D
## Native shell over the SAME world entry/menu/loader. No WebView, browser API,
## secondary gameplay, restriction to two stations, or retired full_line PCK.
const ENTRY_SCENE := "res://integration/game_world_entry.tscn"
const WEB_ROUTE := "res://integration/web_route_binding.gd"
@export_file("*.json") var receipt_path := ""
@export var native_line_path: NodePath
@export var service_provider_path: NodePath
var entry: Node3D
var route_binding: RefCounted
var diagnostic: Dictionary = {}
var _startup_layer: CanvasLayer
var _startup_label: Label

func _show_startup(message: String, failed: bool = false) -> void:
    if not is_instance_valid(_startup_layer):
        _startup_layer = CanvasLayer.new()
        _startup_layer.layer = 100
        add_child(_startup_layer)
        var panel := ColorRect.new()
        panel.color = Color(0.035, 0.055, 0.085, 1.0)
        panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
        _startup_layer.add_child(panel)
        _startup_label = Label.new()
        _startup_label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
        _startup_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
        _startup_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
        _startup_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
        _startup_layer.add_child(_startup_label)
    _startup_label.text = message
    if failed:
        push_error(message)

func _startup_failed(result: Dictionary, stage: String) -> void:
    var error: Dictionary = result.get("error", {})
    _fail(str(error.get("code", "STARTUP_FAILED")), stage + ": " + str(error.get("message", "No details")))

func _ready() -> void:
    _show_startup("Минское метро 2.0\nПодготовка игрового меню…")
    if receipt_path.is_empty(): receipt_path = "res://integration/assembly-receipt-" + ("android" if OS.has_feature("android") else "web") + ".json"
    var receipt: Variant = JSON.parse_string(FileAccess.get_file_as_string(receipt_path))
    if not receipt is Dictionary or receipt.get("format") != "metro2.module-assembly/1":
        _fail("ANDROID_ASSEMBLY_RECEIPT_REQUIRED", receipt_path)
        return
    if OS.has_feature("android"):
        var boot: Dictionary = receipt.get("boot_package", {})
        if boot.get("platform_support", []) != ["android"] or not str(boot.get("package_path", "")).begins_with("res://resource-kits/"):
            _fail("NATIVE_BOOT_PACKAGE_REQUIRED", receipt_path)
            return
        var verifier: Node = load("res://integration/unified_package_source.gd").new()
        add_child(verifier)
        verifier.source_progress.connect(func(sample: Dictionary) -> void:
            var completed: int = int(sample.get("completed", 0))
            var total: int = int(sample.get("total", 0))
            var progress := "" if total <= 0 else " (" + str(int(100.0 * float(completed) / float(total))) + "%)"
            _show_startup("Минское метро 2.0\nПроверка стартовых ресурсов" + progress)
        )
        _show_startup("Минское метро 2.0\nПодключение стартового пакета…")
        var prepared: Dictionary = await verifier.prepare_package("native-integration-boot", boot)
        if not prepared.ready:
            _fail(str(prepared.error.code), str(prepared.error.message))
            return
    _show_startup("Минское метро 2.0\nСоздание игрового меню…")
    var scene: PackedScene = load(ENTRY_SCENE) as PackedScene
    if scene == null:
        _fail("WORLD_ENTRY_RESOURCE_MISSING", ENTRY_SCENE)
        return
    entry = scene.instantiate()
    add_child(entry)
    _show_startup("Минское метро 2.0\nНастройка загрузчика…")
    # A deferred stage allows the startup canvas to render before synchronous
    # registration. It also distinguishes a script error from a slow loader.
    await get_tree().process_frame
    var configured: Dictionary = entry.configure(receipt)
    if not configured.ready:
        _startup_failed(configured, "World configuration")
        return
    # Normal native application: one entry composes the pinned 15-station host.
    # Explicit adoption remains available for an already assembled WEB host.
    if not native_line_path.is_empty() or not service_provider_path.is_empty():
        var line: Node3D = get_node_or_null(native_line_path) as Node3D
        var provider: Node = get_node_or_null(service_provider_path)
        if line == null or provider == null or not provider.has_method("world_bindings"):
            _fail("NATIVE_WORLD_HOST_REQUIRED", "Explicit host paths must resolve together")
            return
        var supplied: Variant = provider.call("world_bindings")
        if not supplied is Dictionary:
            _fail("WORLD_SERVICE_BINDINGS_INVALID", "world_bindings must return actual objects/Callables")
            return
        route_binding = load(WEB_ROUTE).new()
        var bound: Dictionary = route_binding.bind_existing(line, entry.bindings, supplied)
        if not bound.ready:
            _startup_failed(bound, "Route binding")
            return
        for id in bound.host_bindings:
            var installed: Dictionary = entry.bindings.bind_host(str(id), bound.host_bindings[id])
            if not installed.ready:
                _startup_failed(installed, "Host binding")
                return
        var wired: Dictionary = entry.bind_world(bound.world_bindings)
        if not wired.ready:
            _startup_failed(wired, "World services")
            return
    # The approved menu owns splash, ten photos, music, percentages and choices.
    _show_startup("Минское метро 2.0\nЗагрузка главного меню…")
    var started: Dictionary = await entry.start_menu()
    if not started.ready:
        _startup_failed(started, "Main menu")
        return
    if is_instance_valid(_startup_layer):
        _startup_layer.queue_free()

func _fail(code: String, message: String) -> void:
    diagnostic = {"ready": false, "error": {"code": code, "message": message}}
    _show_startup("Минское метро 2.0\nОшибка запуска: " + code + "\n" + message, true)
