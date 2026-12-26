extends "res://tools/train_converter/v106_adapter.gd"
## CI-only data context for the actual route-train constructor; no game world.
class CompilationHost extends Node3D:
    var route_role: String="driver"
    var playing: bool=false
    var player: Node
class CompilationLine extends Node3D:
    var path: RefCounted
    var layout: Dictionary
    var host: Node3D
    var stations: Array[Dictionary]=[]
    var train: Node3D
    var gameplay: Node
    var automatic: Node
    var streamer: Node
    var tunnels: Array[Node3D]=[]
var context: CompilationLine

func initialize(source: Node3D,settings: Dictionary,tree: SceneTree) -> Dictionary:
    context=CompilationLine.new()
    context.name="NativeTrainCompilationContext"
    context.process_mode=Node.PROCESS_MODE_DISABLED
    context.layout=JSON.parse_string(FileAccess.get_file_as_string("res://modules/line/route_layout.json"))
    context.path=preload("res://platforms/android_first_station/route_path.gd").new()
    if not context.path.configure_route(context.layout,{"station_ids":context.layout.station_module_ids}):
        return {"ready":false,"error":"TRAIN_NATIVE_ROUTE_DATA_INVALID"}
    context.stations=context.path.stations
    context.host=CompilationHost.new()
    context.host.name="NativeTrainCompilationHost"
    context.add_child(context.host)
    context.train=source
    tree.root.add_child(context)
    source.set("line",context)
    source.set_meta("android_start_z",float(context.layout.depot_train_root_z))
    return await super.initialize(source,settings,tree)

func runtime_script(parent: String,plan_path: String) -> String:
    var text: String="extends "+JSON.stringify(parent)+"\n"
    text+="## One authoritative native consist with a prepared render plan.\n"
    text+="const TrainPreparedRuntime=preload(\"res://tools/train_converter/runtime.gd\")\n"
    text+="const TrainPreparedPlan=preload("+JSON.stringify(plan_path)+")\n\n"
    text+="func _attach_fourth_car(third_car: Node3D,third_bounds: AABB) -> void:\n"
    text+="    super._attach_fourth_car(third_car,third_bounds)\n"
    text+="    if not failure.is_empty() or not assembled: return\n"
    text+="    var result: Dictionary=TrainPreparedRuntime.install(self,TrainPreparedPlan)\n"
    text+="    set_meta(\"train_prepared_installation\",result)\n"
    text+="    if not result.get(\"ready\",false):\n"
    text+="        push_warning(\"V106_OPTIMIZED_INSTALL_FAILED: \"+str(result))\n"
    text+="        set_meta(\"train_variant\",\"original_fallback\")\n"
    text+="        return\n"
    text+="    var retained: int=int(result.get(\"retained_chunks\",0))\n"
    text+="    if retained>0: push_warning(\"V106_OPTIMIZED_RETAINED_CHUNKS: \"+str(result))\n"
    text+="    set_meta(\"train_variant\",\"optimized_partial\" if retained>0 else \"optimized\")\n\n"
    text+="func _physics_process(delta: float) -> void:\n"
    text+="    if is_instance_valid(door_system): door_system.wake_from_targets()\n"
    text+="    super._physics_process(delta)\n"
    return text
