extends SceneTree
## Recover existing bytes/pixels only. Never instantiate or export a game scene.
func _initialize() -> void:
    var request: Variant = JSON.parse_string(FileAccess.get_file_as_string(OS.get_environment("METRO_SOURCE_RECOVERY")))
    if not request is Dictionary:
        _fail("Recovery control is invalid")
        return
    var evidence: Array = []
    for entry in request.entries:
        var path: String = entry.resource
        var destination: String = entry.output
        DirAccess.make_dir_recursive_absolute(destination.get_base_dir())
        var image := Image.load_from_file(str(entry.input))
        if image == null or image.is_empty():
            _fail("Approved navigation image cannot be decoded: " + path)
            return
        if image.get_width() != int(entry.width) or image.get_height() != int(entry.height):
            _fail("Navigation image dimensions differ from the approved texture: " + path)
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
