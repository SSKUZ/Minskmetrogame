extends SceneTree
## Explicit CI resource compiler. Never invoked by an editor import/autoload.
const VERSION := "1.0.0"
const Compiler = preload("res://tools/train_converter/compiler.gd")
const PackedBuilder = preload("res://tools/train_converter/packed_builder.gd")
const Portable = preload("res://tools/train_converter/portable_data.gd")
var source: Node3D
var output := "res://generated/trains/"
var request: Dictionary

func _initialize() -> void:
    call_deferred("_compile")

func _compile() -> void:
    if OS.get_environment("GITHUB_ACTIONS") != "true":
        _fail("TRAIN_CONVERTER_CI_ONLY")
        return
    var document: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://train_conversion.json"))
    if not document is Dictionary or int(document.get("schema", 0)) != 1:
        _fail("TRAIN_REQUEST_INVALID")
        return
    request = document
    var settings: Variant = JSON.parse_string(FileAccess.get_file_as_string(str(request.config)))
    if not settings is Dictionary or str(settings.get("module_id", "")) != str(request.module_id):
        _fail("TRAIN_PROFILE_CONFLICT")
        return
    settings["source_scene"] = str(request.source_scene)
    settings["source_commit"] = str(request.source_commit)
    output += str(request.module_id) + "/"
    for path in request.inputs:
        var absolute := "res://" + str(path)
        if not FileAccess.file_exists(absolute) or FileAccess.get_sha256(absolute) != str(request.inputs[path]):
            _fail("TRAIN_INPUT_CHANGED: " + str(path))
            return
    if _cached():
        print("TRAIN_PREPARED_CACHE: " + str(request.source_key))
        quit(0)
        return
    DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(output))
    _invalidate()
    var packed := load(str(request.source_scene)) as PackedScene
    if packed == null:
        _fail("TRAIN_SOURCE_SCENE_MISSING")
        return
    source = packed.instantiate() as Node3D
    if source == null or source.get_script() == null:
        _fail("TRAIN_SOURCE_REQUIRES_SCRIPTED_NODE3D")
        return
    var source_script: String = source.get_script().resource_path
    var adapter_script := load(str(settings.adapter)) as Script
    if adapter_script == null:
        _fail("TRAIN_ADAPTER_MISSING")
        return
    var adapter: Variant = adapter_script.new()
    var initialized: Dictionary = await adapter.initialize(source, settings, self)
    if not initialized.get("ready", false):
        _fail(str(initialized.get("error", "TRAIN_ADAPTER_FAILED")))
        return
    if request.get("loader_contract","") == "packed_native_consist_v2":
        _compile_packed(adapter,settings)
        return
    var compiler := Compiler.new()
    var plan: Variant = compiler.compile(source, adapter, settings, str(request.source_key))
    var portable := Portable.new()
    var metadata: Dictionary = portable.describe(source, adapter, settings, str(request.source_key), plan.summary)
    if not _snapshot():
        _fail("TRAIN_PORTABLE_SNAPSHOT_FAILED")
        return
    if ResourceSaver.save(plan, output + "plan.res", ResourceSaver.FLAG_COMPRESS) != OK:
        _fail("TRAIN_PLAN_SAVE_FAILED")
        return
    var runtime: String = adapter.runtime_script(source_script, output + "plan.res")
    if not _text(output + "prepared_train.gd", runtime):
        _fail("TRAIN_WRAPPER_SAVE_FAILED")
        return
    var scene := "[gd_scene load_steps=3 format=3]\n\n"
    scene += "[ext_resource type=\"PackedScene\" path=" + JSON.stringify(str(request.source_scene)) + " id=\"1\"]\n"
    scene += "[ext_resource type=\"Script\" path=" + JSON.stringify(output + "prepared_train.gd") + " id=\"2\"]\n\n"
    scene += "[node name=" + JSON.stringify(str(source.name)) + " instance=ExtResource(\"1\")]\nscript = ExtResource(\"2\")\n"
    if not _text(output + "prepared_train.tscn", scene) or not _json(output + "portable_module.json", metadata):
        _fail("TRAIN_MODULE_SAVE_FAILED")
        return
    if not _json(output + "summary.json", plan.summary):
        _fail("TRAIN_SUMMARY_SAVE_FAILED")
        return
    var receipt := {"schema": 1, "version": VERSION, "module_id": request.module_id,
        "source_key": request.source_key, "source_commit": request.source_commit,
        "source_scene": request.source_scene, "scene": output + "prepared_train.tscn",
        "loader_contract": "native_construction_then_precompiled_render_plan_v1", "files": {}}
    for name in ["plan.res", "prepared_train.gd", "prepared_train.tscn", "portable_source.scn", "portable_module.json", "summary.json"]:
        receipt.files[name] = FileAccess.get_sha256(output + name)
    # Receipt is always written last; a partial result is never usable.
    if not _json(output + "receipt.json", receipt):
        _fail("TRAIN_RECEIPT_SAVE_FAILED")
        return
    print("TRAIN_PREPARED: " + str(request.module_id) + " chunks=" + str(plan.chunks.size()) + " source=" + str(request.source_key))
    source.free()
    quit(0)

func _compile_packed(adapter: Variant, settings: Dictionary) -> void:
    var packed_version: String = request.version
    settings["source_key"] = str(request.source_key)
    settings["version"] = packed_version
    var portable := Portable.new()
    var metadata: Dictionary = portable.describe(source,adapter,settings,settings.source_key,{})
    # The unmerged source is for future export work. Its geometry is never
    # loaded by the prepared route. The derivative retains standard meshes.
    var builder := PackedBuilder.new()
    var result: Dictionary = await builder.prepare(source,settings,_snapshot)
    if result.has("error"):
        _fail(str(result.error))
        return
    if ResourceSaver.save(result.scene,output+"prepared_consist.scn",ResourceSaver.FLAG_COMPRESS) != OK:
        _fail("V106_PACKED_CONSIST_SAVE_FAILED")
        return
    var scene := "[gd_scene load_steps=4 format=3]\n\n"
    scene += "[ext_resource type=\"PackedScene\" path="+JSON.stringify(str(request.source_scene))+" id=\"1\"]\n"
    scene += "[ext_resource type=\"Script\" path=\"res://tools/train_converter/packed_route.gd\" id=\"2\"]\n"
    scene += "[ext_resource type=\"PackedScene\" path="+JSON.stringify(output+"prepared_consist.scn")+" id=\"3\"]\n\n"
    scene += "[node name="+JSON.stringify(str(source.name))+" instance=ExtResource(\"1\")]\n"
    scene += "script = ExtResource(\"2\")\nprepared_consist = ExtResource(\"3\")\n"
    scene += "prepared_source_key = "+JSON.stringify(str(request.source_key))+"\n"
    var contract: Dictionary = metadata.extensions.train_converter
    contract["summary"] = result.summary
    contract["prepared_geometry"] = "prepared_consist.scn"
    metadata.limitations[1] = {"code":"native_bindings","detail":"Native door, cab and service state uses the prepared component bindings."}
    if not _text(output+"prepared_train.tscn",scene) or not _json(output+"portable_module.json",metadata) \
            or not _json(output+"summary.json",result.summary):
        _fail("V106_PACKED_METADATA_SAVE_FAILED")
        return
    var receipt := {"schema":2,"version":packed_version,"module_id":request.module_id,
        "source_key":request.source_key,"source_commit":request.source_commit,"source_scene":request.source_scene,
        "loader_contract":request.loader_contract,"scene":output+"prepared_train.tscn","files":{}}
    for path in _output_names():
        receipt.files[path] = FileAccess.get_sha256(output+path)
    if not _json(output+"receipt.json",receipt):
        _fail("V106_PACKED_RECEIPT_SAVE_FAILED")
        return
    print("V106_PACKED_PREPARED: "+str(result.summary))
    source.free()
    quit(0)

func _output_names() -> Array:
    var names := ["prepared_train.tscn","portable_source.scn","portable_module.json","summary.json"]
    if request.get("loader_contract","") == "packed_native_consist_v2":
        names.append("prepared_consist.scn")
    else:
        names.append_array(["plan.res","prepared_train.gd"])
    return names

func _snapshot() -> bool:
    # Standard resources remain shared, not copied into a second RAM model.
    var snapshot := source.duplicate(0) as Node3D
    if snapshot == null:
        return false
    var nodes: Array[Node] = [snapshot]
    nodes.append_array(snapshot.find_children("*", "", true, false))
    for node in nodes:
        node.set_script(null)
        node.scene_file_path = ""
        if node != snapshot:
            node.owner = snapshot
        for key in node.get_meta_list():
            node.remove_meta(key) # Exact semantic values are in portable JSON.
    snapshot.process_mode = Node.PROCESS_MODE_DISABLED
    var packed := PackedScene.new()
    var error := packed.pack(snapshot)
    if error == OK:
        error = ResourceSaver.save(packed, output + "portable_source.scn", ResourceSaver.FLAG_COMPRESS)
    snapshot.free()
    return error == OK

func _cached() -> bool:
    if not FileAccess.file_exists(output + "receipt.json"):
        return false
    var receipt: Variant = JSON.parse_string(FileAccess.get_file_as_string(output + "receipt.json"))
    if not receipt is Dictionary or receipt.get("source_key", "") != request.source_key or receipt.get("version", "") != request.get("version",VERSION):
        return false
    var names := _output_names()
    if receipt.get("files", {}).size() != names.size():
        return false
    for name in names:
        if not receipt.files.has(name) or not FileAccess.file_exists(output + name) or FileAccess.get_sha256(output + name) != str(receipt.files[name]):
            return false
    return true

func _invalidate() -> void:
    if FileAccess.file_exists(output + "receipt.json"):
        DirAccess.remove_absolute(ProjectSettings.globalize_path(output + "receipt.json"))

func _text(path: String, content: String) -> bool:
    var file := FileAccess.open(path, FileAccess.WRITE)
    if file == null:
        return false
    file.store_string(content)
    file.close()
    return true

func _json(path: String, content: Dictionary) -> bool:
    return _text(path, JSON.stringify(content, "  ") + "\n")

func _fail(message: String) -> void:
    _invalidate()
    push_error(message)
    if is_instance_valid(source):
        source.free()
    quit(1)
