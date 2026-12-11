extends RefCounted
## A runtime VIEW of TZ90.2 pins, not a second hand-maintained module catalogue.
## Build provenance is supplied by the actual resource assembler, never inferred
## from the presence of files or an old publication's date.
const BINDINGS_PATH := "res://integration/module_resource_bindings.json"
const DEFAULT_PINS := "res://integration/version_contracts_tz90_2_1.json"

static func read_pins(path: String = DEFAULT_PINS) -> Dictionary:
    var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
    if not parsed is Dictionary or not parsed.get("modules", {}) is Dictionary:
        return {"error": "PIN_REGISTRY_INVALID", "modules": {}}
    var normalized: Dictionary = normalize(parsed)
    var bindings: Variant = JSON.parse_string(FileAccess.get_file_as_string(BINDINGS_PATH))
    if not bindings is Dictionary or bindings.get("format") != "metro2.module-bindings/1":
        return {"error": "MODULE_BINDINGS_INVALID", "modules": {}}
    if str(bindings.get("pins_sha256", "")) != FileAccess.get_sha256(path):
        return {"error": "MODULE_BINDING_PIN_CONFLICT", "modules": {}}
    if not bindings.get("modules") is Dictionary or bindings.modules.size() != parsed.modules.size():
        return {"error": "MODULE_BINDINGS_INCOMPLETE", "modules": {}}
    for id in bindings.modules:
        if not normalized.modules.has(id): return {"error": "MODULE_BINDING_ID_UNKNOWN", "modules": {}}
        var entry: Dictionary = normalized.modules[id]
        var bound: Dictionary = bindings.modules[id]
        for field in ["source_commit", "source_path", "scene_path", "dependencies", "source_kind", "package_path", "platform_support"]:
            if entry[field] != bound.get(field): return {"error": "MODULE_BINDING_VERSION_CONFLICT", "modules": {}}
        for field in ["resource_status", "initialization_contract", "loadable", "source_tree_bindings", "service_dependencies"]:
            entry[field] = bound.get(field, [] if field in ["service_dependencies", "source_tree_bindings"] else {})
    normalized.bindings = bindings
    return normalized

static func resource_path(path: String) -> String:
    return "res://" + path.trim_prefix("metro2/") if path.begins_with("metro2/") else path

static func normalize(pins: Dictionary) -> Dictionary:
    var entries: Dictionary = {}
    var sources: Dictionary = pins.get("sources", {})
    var groups: Dictionary = pins.get("dependency_groups", {})
    var owners: Dictionary = pins.get("shared_file_owners", {})
    var overrides: Dictionary = {}
    for item in pins.get("pending_file_compositions", []):
        var result: Dictionary = item.get("result_source", {})
        if result.get("kind", "") == "git_blob":
            overrides[resource_path(str(item.path))] = str(result.sha)
    for id in pins.get("modules", {}):
        var source: Dictionary = pins.modules[id]
        var scene: String = str(source.get("scene", ""))
        var retired: bool = source.get("activation", "") == "deny_auto_restore"
        var descriptor := _entry(str(id), "retired" if retired else "source", sources.get(source.source, {}).get("commit", ""))
        descriptor.module_type = "station" if scene.begins_with("res://modules/stations/") else "module"
        descriptor.scene_path = scene
        descriptor.source_path = scene
        # Scenes can contain GDScript construction as well as native resources.
        # Do not assume that PackedScene.instantiate() completes asynchronous work.
        descriptor.source_kind = "mixed"
        descriptor.initialization = "callback"
        descriptor.dependencies = source.get("requires", []).duplicate()
        descriptor.required_paths = [scene]
        descriptor.source_paths = source.get("paths", []).duplicate()
        descriptor.published_packages = source.get("published_packages", []).duplicate()
        descriptor.source_branch = sources.get(source.source, {}).get("branch", "")
        descriptor.preservation = source.get("status", "")
        descriptor.file_pins = {}
        # Shared owners and resolved V03 blobs are part of the assembly recipe.
        # Each entry carries the SAME shared recipe: one loader cannot mix two
        # versions of a shared script merely because module IDs differ.
        descriptor.shared_sources = owners.duplicate()
        descriptor.file_pins = overrides.duplicate()
        entries[id] = descriptor
    for id in groups:
        var group: Dictionary = groups[id]
        var descriptor := _entry(str(id), "source", sources.get(group.get("source", ""), {}).get("commit", ""))
        descriptor.module_type = "binding" if group.get("status", "") == "requires_future_implementation" else "support"
        descriptor.source_kind = "binding" if descriptor.module_type == "binding" else "resource_group"
        descriptor.required_paths = []
        descriptor.path_versions = {}
        for path in group.get("paths", []):
            var runtime_path := resource_path(str(path))
            descriptor.required_paths.append(runtime_path)
            var owner: String = str(owners.get(path, group.get("source", "")))
            descriptor.path_versions[runtime_path] = sources.get(owner, {}).get("commit", "")
        descriptor.file_pins = overrides.duplicate()
        descriptor.version = JSON.stringify(descriptor.path_versions).sha256_text()
        descriptor.parameters = group.duplicate(true)
        entries[id] = descriptor
    # Boot is an infrastructure dependency, not an invitation to start its viewer.
    if not entries.has("integration_boot"):
        entries.integration_boot = _entry("integration_boot", "source", sources.get("integration_boot", {}).get("commit", ""))
        entries.integration_boot.module_type = "support"
        entries.integration_boot.source_kind = "resource_group"
    var registry: Dictionary = pins.get("registry", {})
    for id in registry.get("aliases", {}):
        var alias: Dictionary = registry.aliases[id]
        var descriptor := _entry(str(id), "alias", "")
        descriptor.target = alias.target
        descriptor.selector = alias.get("selector", {}).duplicate(true)
        entries[id] = descriptor
    for id in registry.get("packages", {}):
        var package: Dictionary = registry.packages[id]
        # Explicit namespace: a package and a source may have the same legacy ID.
        var descriptor := _entry("package:" + str(id), "package", "")
        descriptor.source_kind = "package"
        descriptor.package_id = str(id)
        descriptor.expected_sha256 = str(package.get("expected_sha256", package.get("sha256", "")))
        descriptor.platform_support = [str(package.get("target", "web"))]
        entries[descriptor.module_id] = descriptor
    for id in registry.get("retired", {}):
        entries[id] = _entry(str(id), "retired", "")
    return {"error": "", "modules": entries, "sources": sources, "pins": pins}

static func _entry(id: String, kind: String, commit: String) -> Dictionary:
    return {"module_id": id, "kind": kind, "module_type": kind, "source_kind": "resource",
        "source_path": "", "scene_path": "", "package_path": "", "packages": [],
        "dependencies": [], "version": commit, "source_commit": commit,
        "platform_support": ["web", "android", "desktop"], "loading_state": "REGISTERED",
        "required_paths": [], "initialization": "resource"}
