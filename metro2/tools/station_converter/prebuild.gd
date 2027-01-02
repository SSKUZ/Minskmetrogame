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
    var render_request := OS.get_environment("METRO_STATION_RENDER_REQUEST")
    if not render_request.is_empty():
        _render_portable(render_request)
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
    if not result.physics_and_markers_preserved:
        _fallback("GRAPHICS_COMPILER_TOUCHED_FUNCTIONAL_NODES")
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

func _render_portable(path: String) -> void:
    var request: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
    module_id = str(request.module_id)
    output_dir = "res://generated/stations/"+module_id+"/"
    var config: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(request.config))
    var portable_path := output_dir+"portable_source.scn"
    if FileAccess.get_sha256(portable_path)!=request.baseline.files["portable_source.scn"]:
        _render_error("PORTABLE_BASE_HASH_CONFLICT")
        return
    var packed := load(portable_path) as PackedScene
    if packed==null:
        _render_error("PORTABLE_BASE_MISSING")
        return
    source = packed.instantiate() as Node3D
    if source==null or source.get("station_id")!=module_id:
        _render_error("PORTABLE_BASE_STATION_ID")
        return
    var native: Dictionary=source.get_meta("station_prepared",{})
    if native.get("source_key")!=request.baseline.source_key or not source.has_meta("metro_walk_lite_data"):
        _render_error("PORTABLE_BASE_RUNTIME_CONTRACT")
        return
    var data: Dictionary=(source.get_meta("metro_walk_lite_data") as Dictionary).duplicate()
    data["streaming_contract"]=request.physics_contract
    var physics := {}
    if config.has("passenger_physics"):
        var adapter:=load(str(config.passenger_physics)) as Script
        if adapter==null:
            _render_error("PASSENGER_PHYSICS_ADAPTER_MISSING")
            return
        physics=adapter.apply(source,data)
        if not physics.get("ready",false):
            _render_error(str(physics.get("error","PASSENGER_PHYSICS_UNCONFIRMED")))
            return
    if module_id=="ploshchad_lenina":
        var stairs: Dictionary=preload("res://tools/station_converter/station_adapter.gd").remove_lower_escalator_proxies(data)
        if not stairs.ready:
            _render_error(str(stairs.error)+"/"+str(stairs.lane))
            return
        physics=stairs
    if not physics.is_empty():
        physics["contract"]=request.physics_contract
        physics["source_key"]=request.source_key
        source.set_meta("passenger_physics",physics)
    source.set_meta("metro_walk_lite_data",data)
    # Compile off-tree. No retained process, lighting controller, reflection,
    # construction callback or collision preparation is started.
    var result: Dictionary=Compiler.new().compile(source,config)
    if not result.physics_and_markers_preserved:
        _render_error("GRAPHICS_COMPILER_TOUCHED_FUNCTIONAL_NODES")
        return
    var portals: Dictionary={}
    if request.has("connector_portals"):
        var binding_path: String="res://modules/stations/"+module_id+"/tunnel_connections.json"
        var binding: Variant=JSON.parse_string(FileAccess.get_file_as_string(binding_path))
        var connector_script:=load("res://modules/tunnel_connector/metro_tunnel_connector.gd") as Script
        if not binding is Dictionary or connector_script==null or not connector_script.can_instantiate():
            _render_error("PORTAL_BAKE_INPUT_MISSING")
            return
        var connector: Node3D=connector_script.new()
        var portal_started:=Time.get_ticks_usec()
        portals=await connector.bake_portals(source,binding)
        connector.free()
        if portals.get("contract")!=request.connector_portals:
            _render_error("PORTAL_BAKE_CONTRACT_MISMATCH")
            return
        portals["source_key"]=request.source_key
        source.set_meta("station_portals_baked",portals.duplicate())
        portals["bake_wall_us"]=Time.get_ticks_usec()-portal_started
    source.set_meta("station_render",{"version":request.version,"module_id":module_id,
        "source_commit":request.baseline.source_commit,"source_key":request.source_key,
        "base_source_key":request.baseline.source_key,"geometry":result,"physics_contract":request.physics_contract})
    var scene := output_dir+"render.scn"
    if not _pack(scene):
        _render_error("RENDER_SCENE_SAVE_FAILED")
        return
    var receipt := {"schema":1,"module_id":module_id,"version":request.version,"source_key":request.source_key,
        "source_commit":request.baseline.source_commit,"base_source_key":request.baseline.source_key,
        "scene":scene,"files":{"render.scn":FileAccess.get_sha256(scene)},"geometry":result,
        "physics_contract":request.physics_contract,"passenger_physics":physics,"connector_portals":portals}
    if not _json(output_dir+"render_receipt.json",receipt):
        _render_error("RENDER_RECEIPT_SAVE_FAILED")
        return
    print("STATION_RENDER_PREPARED "+module_id+" "+str(result))
    # Serialized scene is complete. Retire only the offline instance's
    # physics shape owners before destroying the detached hierarchy.
    for body in source.find_children("*","CollisionObject3D",true,false):
        for owner_id in body.get_shape_owners():
            body.shape_owner_clear_shapes(owner_id)
    source.free()
    source=null
    packed=null
    await physics_frame
    await process_frame
    call_deferred("quit",0)

func _render_error(message: String) -> void:
    push_error("STATION_RENDER_FAILED: "+module_id+"/"+message)
    if is_instance_valid(source): source.free()
    quit(1)
