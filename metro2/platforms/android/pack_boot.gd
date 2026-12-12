extends SceneTree
## CI resource packaging only. No scenes or procedural constructors are run.
func _initialize() -> void:
    if OS.get_environment("GITHUB_ACTIONS") != "true":
        _fail("CI_ONLY")
        return
    var spec: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(OS.get_environment("METRO_ANDROID_INPUT")))
    var target: String = spec.target
    var packer := PCKPacker.new()
    var output: String = target.path_join("resource-kits/native-integration.pck")
    if packer.pck_start(output) != OK:
        _fail("BOOT_PACK_OPEN_FAILED")
        return
    var hashes: Dictionary = {}
    for item in spec.runtime:
        if FileAccess.get_sha256(str(item.file)) != str(item.sha256) or packer.add_file(str(item.path),str(item.file)) != OK:
            _fail("BOOT_SOURCE_HASH_OR_PACK_ERROR: " + str(item.path))
            return
        hashes[item.path] = item.sha256
    if hashes.is_empty() or packer.flush() != OK:
        _fail("BOOT_PACK_FINISH_FAILED")
        return
    for kit in spec.kits:
        if FileAccess.get_sha256(str(kit.absolute_file)) != str(kit.content_hash) or not ProjectSettings.load_resource_pack(str(kit.absolute_file),false):
            _fail("PREPARED_KIT_MOUNT_FAILED: " + str(kit.module_id))
            return
    for path in spec.branding:
        var expected := ""
        for kit in spec.kits:
            if kit.resource_hashes.has(path):
                var value: String = str(kit.resource_hashes[path])
                if not expected.is_empty() and expected != value:
                    _fail("BRANDING_RESOURCE_CONFLICT: " + str(path))
                    return
                expected = value
        if expected.is_empty() or FileAccess.get_sha256(str(path)) != expected:
            _fail("APPROVED_BRANDING_MISSING_OR_CHANGED: " + str(path))
            return
        var destination: String = target.path_join(str(path).trim_prefix("res://"))
        DirAccess.make_dir_recursive_absolute(destination.get_base_dir())
        var file := FileAccess.open(destination,FileAccess.WRITE)
        if file == null:
            _fail("BRANDING_COPY_FAILED: " + destination)
            return
        file.store_buffer(FileAccess.get_file_as_bytes(str(path)))
        file.close()
    # Boot logo loading precedes normal resource import/remaps in Godot 4.3
    # and explicitly expects PNG. Rasterize the exact approved SVG in CI only.
    var splash_source: String = target.path_join("branding/android/launch_splash.svg")
    var splash_target: String = target.path_join("branding/android/launch_splash.png")
    var image := Image.new()
    if image.load_svg_from_string(FileAccess.get_file_as_string(splash_source)) != OK or image.is_empty():
        _fail("APPROVED_SPLASH_SVG_DECODE_FAILED: " + splash_source)
        return
    if image.save_png(splash_target) != OK:
        _fail("APPROVED_SPLASH_PNG_WRITE_FAILED: " + splash_target)
        return
    var descriptor := {"sha256":FileAccess.get_sha256(output),"package_path":"res://resource-kits/native-integration.pck",
        "resource_hashes":hashes,"platform_support":["android"],"integration_commit":spec.integration_commit,
        "boot_splash":{"source":"res://branding/android/launch_splash.svg","source_sha256":FileAccess.get_sha256(splash_source),
            "file":"res://branding/android/launch_splash.png","sha256":FileAccess.get_sha256(splash_target),"conversion":"Godot 4.3 SVG rasterization; original dimensions and design"}}
    var metadata := FileAccess.open(OS.get_environment("METRO_ANDROID_BOOT_METADATA"),FileAccess.WRITE)
    if metadata == null:
        _fail("BOOT_METADATA_WRITE_FAILED")
        return
    metadata.store_string(JSON.stringify(descriptor))
    metadata.close()
    quit(0)

func _fail(reason: String) -> void:
    push_error("ANDROID_BOOT_PACK_ERROR: " + reason)
    quit(1)
