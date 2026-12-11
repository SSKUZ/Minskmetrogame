extends "res://tools/automated_deploy/pack_module.gd"
## Same PCK architecture/helpers as module publication; fresh source imports only.
## Never instantiate PackedScenes, run main scenes or generate procedural meshes.
var request: Dictionary
var source_owners: Dictionary = {}
var artifact_owners: Dictionary = {}

func _initialize() -> void:
    request = JSON.parse_string(FileAccess.get_file_as_string(OS.get_environment("METRO_RESOURCE_CONTROL")))
    source_owners = request.sources.duplicate()
    var paths: Array[String] = []
    _walk("res://", paths)
    # Standard GLTF importer may emit embedded image sources next to its GLB.
    # Their owner is the actual originating model, not an arbitrary module ID.
    for path in paths:
        if source_owners.has(path) or path.begins_with("res://.godot/"): continue
        if path.get_extension() not in ["png", "jpg", "jpeg", "webp"]: continue
        var owners: Dictionary = {}
        for model in request.sources:
            if str(model).get_extension() in ["glb", "gltf"] and str(model).get_base_dir() == path.get_base_dir():
                if path.get_file().begins_with(str(model).get_file().get_basename() + "_"):
                    owners[request.sources[model]] = true
        if owners.size() == 1: source_owners[path] = owners.keys()[0]
        elif owners.size() > 1:
            _fail("Generated image ownership conflict: " + path)
            return
    for path in paths:
        if not path.ends_with(".import"): continue
        var original := path.trim_suffix(".import")
        if not source_owners.has(original):
            _fail("Imported source ownership is unconfirmed: " + original)
            return
        source_owners[path] = source_owners[original]
        var mapping := ConfigFile.new()
        if mapping.load(path) != OK:
            _fail("Cannot read platform import metadata: " + path)
            return
        if mapping.has_section("remap"):
            for key in mapping.get_section_keys("remap"):
                if key == "path" or key.begins_with("path."):
                    if not _own_artifact(str(mapping.get_value("remap", key)), str(source_owners[original])): return
        # All imported variants are retained; runtime feature tags select the
        # matching WEB/mobile texture. No fixed WEB remap is copied to Android.
        for target in mapping.get_value("deps", "dest_files", PackedStringArray()):
            if not _own_artifact(str(target), str(source_owners[original])): return
    var packer := PCKPacker.new()
    if packer.pck_start(str(request.output)) != OK:
        _fail("Cannot open resource kit output")
        return
    var hashes: Dictionary = {}
    var dependencies: Dictionary = {}
    paths.sort()
    for path in paths:
        if path == "res://project.godot" or path.begins_with("res://tools/automated_deploy/"): continue
        if "/parts/" in path: continue # Restored original GLB is retained instead.
        if path in request.excluded: continue
        var owner: String = str(artifact_owners.get(path, source_owners.get(path, "")))
        if path.begins_with("res://.godot/"):
            if path.get_extension() == "md5" or not path.begins_with("res://.godot/imported/"): continue
            if owner.is_empty():
                _fail("Imported artifact owner is unconfirmed: " + path)
                return
        elif owner.is_empty():
            _fail("Staged runtime file owner is unconfirmed: " + path)
            return
        if owner != str(request.unit): continue
        if packer.add_file(path, path) != OK:
            _fail("Cannot package resource: " + path)
            return
        var checksum := FileAccess.get_sha256(path)
        if checksum.is_empty():
            _fail("Cannot hash actual packed resource: " + path)
            return
        hashes[path] = checksum
        if path.get_extension() in ["tscn", "scn", "tres", "res"]:
            var required: Array[String] = []
            for dependency in ResourceLoader.get_dependencies(path):
                var target: String = str(dependency).split("::")[-1]
                if not target.begins_with("res://"):
                    _fail("External resource dependency is unbound: " + target)
                    return
                if not FileAccess.file_exists(target) and not FileAccess.file_exists(target + ".import") and not FileAccess.file_exists(target + ".remap"):
                    _fail("Imported resource dependency is absent: " + target)
                    return
                required.append(target)
            dependencies[path] = required
    if hashes.is_empty() or packer.flush() != OK:
        _fail("Cannot finish nonempty resource kit")
        return
    var classes: Array = []
    var registrations := ConfigFile.new()
    if registrations.load("res://.godot/global_script_class_cache.cfg") == OK:
        for entry in registrations.get_value("", "list", []):
            if str(source_owners.get(str(entry.get("path", "")), "")) == str(request.unit):
                classes.append(entry)
    _write(str(request.metadata), JSON.stringify({"resource_hashes": hashes, "resource_dependencies": dependencies, "script_classes": classes}))
    quit(0)

func _own_artifact(path: String, owner: String) -> bool:
    if not path.begins_with("res://.godot/imported/") or not FileAccess.file_exists(path):
        return _fail("Imported platform target is absent: " + path)
    if artifact_owners.has(path) and artifact_owners[path] != owner:
        return _fail("Imported resource ownership conflict: " + path)
    artifact_owners[path] = owner
    return true
