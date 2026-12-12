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

func _ready() -> void:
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
        var prepared: Dictionary = await verifier.prepare_package("native-integration-boot", boot)
        if not prepared.ready:
            _fail(str(prepared.error.code), str(prepared.error.message))
            return
    var scene: PackedScene = load(ENTRY_SCENE) as PackedScene
    if scene == null:
        _fail("WORLD_ENTRY_RESOURCE_MISSING", ENTRY_SCENE)
        return
    entry = scene.instantiate()
    add_child(entry)
    var configured: Dictionary = entry.configure(receipt)
    if not configured.ready:
        diagnostic = configured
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
            diagnostic = bound
            return
        for id in bound.host_bindings:
            var installed: Dictionary = entry.bindings.bind_host(str(id), bound.host_bindings[id])
            if not installed.ready:
                diagnostic = installed
                return
        var wired: Dictionary = entry.bind_world(bound.world_bindings)
        if not wired.ready:
            diagnostic = wired
            return
    # The approved menu owns splash, ten photos, music, percentages and choices.
    var started: Dictionary = await entry.start_menu()
    if not started.ready: diagnostic = started

func _fail(code: String, message: String) -> void:
    diagnostic = {"ready": false, "error": {"code": code, "message": message}}
    push_error("Android route startup: " + code + ": " + message)
