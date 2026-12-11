extends SceneTree
## Recover existing bytes/pixels only. Never instantiate or export a game scene.
func _initialize() -> void:
    var request: Variant = JSON.parse_string(FileAccess.get_file_as_string(OS.get_environment("METRO_SOURCE_RECOVERY")))
    if not request is Dictionary:
        _fail("Recovery control is invalid")
        return
    for pack in request.packs:
        if not ProjectSettings.load_resource_pack(str(pack), false):
            _fail("Cannot mount verified recovery source")
            return
    var evidence: Array = []
    for entry in request.entries:
        var path: String = entry.resource
        var destination: String = entry.output
        DirAccess.make_dir_recursive_absolute(destination.get_base_dir())
        if entry.kind == "bytes":
            if not FileAccess.file_exists(path):
                _fail("Archived recipe is missing: " + path)
                return
            var output := FileAccess.open(destination, FileAccess.WRITE)
            if output == null:
                _fail("Cannot write recovered recipe")
                return
            output.store_buffer(FileAccess.get_file_as_bytes(path))
            output.close()
            continue
        var texture := ResourceLoader.load(path, "Texture2D") as Texture2D
        if texture == null:
            _fail("Approved navigation texture is missing: " + path)
            return
        var image := texture.get_image()
        if image == null or image.is_empty():
            _fail("Navigation texture cannot be read: " + path)
            return
        if image.is_compressed() and image.decompress() != OK:
            _fail("Navigation texture decompression is unavailable")
            return
        image.convert(Image.FORMAT_RGBA8)
        var original := image.get_data()
        if image.save_png(destination) != OK:
            _fail("Cannot restore navigation PNG")
            return
        var restored := Image.load_from_file(destination)
        if restored == null:
            _fail("Recovered PNG is unreadable")
            return
        restored.convert(Image.FORMAT_RGBA8)
        if restored.get_size() != image.get_size() or restored.get_data() != original:
            _fail("Recovered navigation pixels differ from the approved texture")
            return
        var hash := HashingContext.new()
        hash.start(HashingContext.HASH_SHA256)
        hash.update(original)
        evidence.append({"resource": path, "kind": "approved_runtime_pixels", "rgba_sha256": hash.finish().hex_encode(),
            "width": image.get_width(), "height": image.get_height(), "restored_png_sha256": FileAccess.get_sha256(destination)})
    var result := FileAccess.open(str(request.result), FileAccess.WRITE)
    if result == null:
        _fail("Cannot retain recovery provenance")
        return
    result.store_string(JSON.stringify(evidence))
    result.close()
    quit(0)

func _fail(reason: String) -> void:
    push_error(reason)
    quit(1)
