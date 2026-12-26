extends SceneTree
## Resource compiler only. No project main scene, train, player or gameplay.
const VERSION := "1.0.0"
const Compiler = preload("res://tools/station_converter/mesh_compiler.gd")
const Portable = preload("res://tools/station_converter/portable_data.gd")
const Prepared = preload("res://integration/prepared_station.gd")
var output_dir: String
var module_id: String
var source: Node3D

func _initialize() -> void:
    call_deferred("_compile")

func _compile() -> void:
    if OS.get_environment("GITHUB_ACTIONS")!="true":
        push_error("STATION_CONVERTER_CI_ONLY")
        quit(1)
        return
    var request: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://station_conversion.json"))
    var config: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(request.config))
    module_id = str(config.module_id)
    output_dir = "res://generated/stations/"+module_id+"/"
    var key: String = str(request.source_key)
    if _cached(key):
        print("STATION_PREPARED_CACHE: "+module_id+" "+key)
        quit(0)
        return
    if config.get("patch_prepared",false):
        await _patch_existing(config,key)
        return
    # Invalidate first; no partial or stale scene can enter the module registry.
    if FileAccess.file_exists(output_dir+"receipt.json"):
        DirAccess.remove_absolute(ProjectSettings.globalize_path(output_dir+"receipt.json"))
    var packed := load(str(config.source_scene)) as PackedScene
    if packed==null:
        _fallback("SOURCE_SCENE_MISSING")
        return
    source = packed.instantiate() as Node3D
    if source==null:
        _fallback("SOURCE_NOT_NODE3D")
        return
    var root_script: Script = source.get_script()
    if root_script!=null and root_script.resource_path not in config.get("construction_scripts",[]):
        _fallback("ROOT_BEHAVIOUR_REQUIRES_EXPLICIT_ADAPTER")
        return
    source.process_mode = Node.PROCESS_MODE_DISABLED
    var adapter_script := load(str(config.adapter)) as Script
    if adapter_script==null:
        _fallback("ADAPTER_MISSING")
        return
    var adapter = adapter_script.new()
    if not await adapter.initialize(source,config,self):
        _fallback("SOURCE_INITIALIZATION_INCOMPLETE")
        return
    var physics: Dictionary = await adapter.prepare_collisions(source,config)
    if not physics.get("ready",false):
        _fallback(str(physics.get("error","COLLISIONS_NOT_READY")))
        return
    adapter.finalize_fresh_collisions(source,config)
    var captured: Dictionary = adapter.capture(source,config)
    if not captured.get("ready",false):
        _fallback(str(captured.get("error","STATE_NOT_CAPTURED")))
        return
    var portable := Portable.new()
    var metadata: Dictionary = portable.describe(source,config,key,physics.stairs)
    adapter.freeze(source,config)
    source.set_script(Prepared)
    source.set("station_id",str(config.module_id))
    source.set_meta("prepared_runtime_state",captured.state)
    source.set_meta("station_prepared",{"schema":1,"module_id":config.module_id,"converter_version":VERSION,
        "source_key":key,"loader_contract":"native_callback_with_prepared_walk_data_v1"})
    # This full unmerged representation is excluded from the APK. It and the
    # source hierarchy remain available in the CI cache/artifact for a future
    # glTF/GLB exporter, independently of Android batching.
    if not _pack(output_dir+"portable_source.scn"):
        _fallback("SOURCE_SNAPSHOT_SAVE_FAILED")
        return
    var compiler := Compiler.new()
    var result: Dictionary = compiler.compile(source,config)
    metadata["android"] = result
    if int(result.chunks)==0:
        _fallback("NO_COMPATIBLE_STATIC_GEOMETRY")
        return
    # All saved descendants own their live scripts/markers/lights/collisions.
    # No construction script remains active in the generated Android scene.
    if not _pack(output_dir+"android.scn"):
        _fallback("ANDROID_SCENE_SAVE_FAILED")
        return
    if not _json(output_dir+"portable.json",metadata):
        _fallback("PORTABLE_DATA_SAVE_FAILED")
        return
    var receipt: Dictionary = {"schema":1,"module_id":config.module_id,"version":VERSION,
        "source_key":key,"source_commit":config.source_commit,"scene":output_dir+"android.scn",
        "loader_contract":"native_callback_with_prepared_walk_data_v1","files":{}}
    for file in ["android.scn","portable_source.scn","portable.json"]:
        receipt.files[file] = FileAccess.get_sha256(output_dir+file)
    if not _json(output_dir+"receipt.json",receipt):
        _fallback("RECEIPT_SAVE_FAILED")
        return
    print("STATION_PREPARED: "+module_id+" chunks="+str(result.chunks)+" source="+key)
    source.free()
    quit(0)

func _cached(key: String) -> bool:
    if not FileAccess.file_exists(output_dir+"receipt.json"): return false
    var receipt = JSON.parse_string(FileAccess.get_file_as_string(output_dir+"receipt.json"))
    if not receipt is Dictionary or receipt.get("source_key","")!=key or receipt.get("version","")!=VERSION: return false
    for name in receipt.get("files",{}):
        if not FileAccess.file_exists(output_dir+str(name)): return false
        if FileAccess.get_sha256(output_dir+str(name))!=receipt.files[name]: return false
    return receipt.get("files",{}).size()==3

func _pack(path: String) -> bool:
    DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(output_dir))
    source.scene_file_path = ""
    var nodes: Array[Node] = source.find_children("*","",true,false)
    for node in nodes:
        node.scene_file_path = ""
        node.owner = source
    var mode: int = source.process_mode
    source.process_mode = Node.PROCESS_MODE_INHERIT
    var scene := PackedScene.new()
    var error: int = scene.pack(source)
    source.process_mode = mode
    if error!=OK: return false
    return ResourceSaver.save(scene,path,ResourceSaver.FLAG_COMPRESS)==OK

func _json(path: String,document: Dictionary) -> bool:
    var file := FileAccess.open(path,FileAccess.WRITE)
    if file==null: return false
    file.store_string(JSON.stringify(document,"  ")+"\n")
    file.close()
    return true

func _fallback(message: String) -> void:
    if FileAccess.file_exists(output_dir+"receipt.json"):
        DirAccess.remove_absolute(ProjectSettings.globalize_path(output_dir+"receipt.json"))
    print("STATION_CONVERSION_UNAVAILABLE: "+module_id+" "+message+"; original native module retained")
    if is_instance_valid(source): source.free()
    quit(0)


func _patch_existing(config: Dictionary,key: String) -> void:
    var old_receipt: Dictionary=JSON.parse_string(FileAccess.get_file_as_string(output_dir+"receipt.json"))
    if old_receipt.is_empty() or str(old_receipt.get("module_id",""))!=module_id:
        push_error("PREPARED_PATCH_SOURCE_MISSING: "+module_id)
        quit(1)
        return
    var original_metadata: Dictionary=JSON.parse_string(FileAccess.get_file_as_string(output_dir+"portable.json"))
    var metadata: Dictionary={}
    var adapter_script: Script=load(str(config.adapter)) as Script
    var adapter=adapter_script.new()
    # Both representations receive the same collision/function edits. Render
    # meshes, material surfaces, UVs and original geometry hierarchy are reused.
    for filename in ["portable_source.scn","android.scn"]:
        var packed: PackedScene=load(output_dir+filename) as PackedScene
        if packed==null:
            push_error("PREPARED_PATCH_SCENE_MISSING: "+module_id+"/"+filename)
            quit(1)
            return
        source=packed.instantiate() as Node3D
        source.process_mode=Node.PROCESS_MODE_DISABLED
        root.add_child(source)
        await process_frame
        var physics: Dictionary=adapter.patch_prepared(source,config)
        if not physics.get("ready",false):
            push_error("PREPARED_PATCH_FAILED: "+str(physics.get("error","")))
            quit(1)
            return
        var prepared: Dictionary=(source.get_meta("station_prepared",{}) as Dictionary).duplicate(true)
        prepared["source_key"]=key
        prepared["integration_revision"]="TZ115"
        source.set_meta("station_prepared",prepared)
        if filename=="portable_source.scn":
            metadata=Portable.new().describe(source,config,key,physics.stairs)
            metadata["android"]=original_metadata.get("android",{})
            metadata["prepared_patch"]={"revision":"TZ115","geometry_recompiled":false,"parent_source_key":old_receipt.get("source_key","")}
        if not _pack(output_dir+filename):
            push_error("PREPARED_PATCH_SAVE_FAILED: "+module_id)
            quit(1)
            return
        source.free()
    if not _json(output_dir+"portable.json",metadata):
        push_error("PREPARED_PATCH_METADATA_SAVE_FAILED: "+module_id)
        quit(1)
        return
    var receipt: Dictionary=old_receipt.duplicate(true)
    receipt["source_key"]=key
    receipt["source_commit"]=config.source_commit
    receipt["integration_revision"]="TZ115"
    for filename in ["android.scn","portable_source.scn","portable.json"]:
        receipt.files[filename]=FileAccess.get_sha256(output_dir+filename)
    if not _json(output_dir+"receipt.json",receipt):
        push_error("PREPARED_PATCH_RECEIPT_SAVE_FAILED: "+module_id)
        quit(1)
        return
    print("STATION_PREPARED_PATCH: "+module_id+" geometry retained source="+key)
    quit(0)
