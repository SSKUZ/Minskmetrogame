extends Node
## Host usage (not an autoload): add_child(loader), configure(assembly_receipt),
## bind_initializer(id, factory, initialize, release), await load_module(id,parent).
## The assembler receipt describes ACTUAL exported sources/packages, not the desired
## pins. TZ90.2 pins are read-only; missing receipts fail rather than use old files.
## initialize(instance, descriptor, context) may await procedural work and returns
## {ready, readiness:{scene,services,gameplay}, interfaces, error}. context.report
## accepts {completed,total,unit}; null total is explicitly indeterminate.
## factory(resource, descriptor, context) is optional; initialize is mandatory for
## procedural/mixed modules. Cleanup callback(instance) is awaited before release.
const Registry = preload("res://integration/unified_module_registry.gd")
const PackageSource = preload("res://integration/unified_package_source.gd")
const STATES := ["UNREGISTERED", "REGISTERED", "RESOLVING", "PREPARING", "LOADING", "INITIALIZING", "READY", "FAILED", "UNLOADING"]
static var _resource_identities: Dictionary = {}
signal state_changed(module_id: String, state: String)
signal module_progress(sample: Dictionary)
signal overall_progress(sample: Dictionary)
signal module_ready(result: Dictionary)
signal module_failed(result: Dictionary)
# Compatible presentation signals; percentages describe completed graph operations.
signal progress(message: String)
signal measured_progress(completed: float, total: float, message: String)

var _registry: Dictionary = {}
var _records: Dictionary = {}
var _receipt: Dictionary = {}
var _pins: Dictionary = {}
var _initializers: Dictionary = {}
var _bindings: Dictionary = {}
var _leases: Dictionary = {}
var _serial := 0
var _busy := false
var _source: Node
var _current_id := ""
var _operation_done := 0
var _operation_total := 0
var _prepared_dependencies := 0
var _dependency_total := 0
var _last_error: Dictionary = {}
var _source_commits: Dictionary = {}
var _web_base_url := ""

var _closing := false
var _suspended := false
var _waiters := 0
var _foreground_path := ""
var _prefetch_id := ""
var _prefetch_demand := ""
var _warm_path := ""
var _warm_id := ""
var _warm_resource: Resource
var _warm_until := 0
var _stream_counts: Dictionary={}

func set_suspended(value: bool) -> void:
    _suspended=value

func _stream_count(key: String,amount: int=1) -> void:
    _stream_counts[key]=int(_stream_counts.get(key,0))+amount

func streaming_metrics() -> Dictionary:
    var resident:=0
    var active:=0
    for row in _records.values():
        if row.resource!=null: resident+=1
        if row.refs>0: active+=1
    return {"foreground":_current_id,"waiters":_waiters,"active_leases":_leases.size(),
        "resident_templates":resident,"retained_modules":active,"warm_module":_warm_id,
        "warm_decoded":_warm_resource!=null,"suspended":_suspended,"counts":_stream_counts.duplicate()}

func _required(guard: Callable) -> bool:
    return is_inside_tree() and not _closing and (not guard.is_valid() or bool(guard.call()))

func _cancelled_result(id: String) -> Dictionary:
    _stream_count("cancelled")
    return {"ready":false,"state":"CANCELLED","error":{"code":"MODULE_REQUEST_CANCELLED","module_id":id}}

func prefetch_local(id: String) -> void:
    if OS.has_feature("web") or _closing or id==_prefetch_demand: return
    _prefetch_demand=id
    _prefetch_id=id
    if not id.is_empty() or not _warm_path.is_empty(): set_process(true)

func _clear_warm() -> void:
    _warm_resource=null
    _warm_path=""
    _warm_id=""
    _warm_until=0

func _process(_delta: float) -> void:
    if _closing or _suspended: return
    if _warm_until>0 and Time.get_ticks_msec()>=_warm_until and _prefetch_id==_warm_id:
        _prefetch_id=""
    if not _warm_path.is_empty() and _warm_path!=_foreground_path and _warm_resource==null:
        var status:=ResourceLoader.load_threaded_get_status(_warm_path)
        if status==ResourceLoader.THREAD_LOAD_IN_PROGRESS: return
        if status==ResourceLoader.THREAD_LOAD_LOADED:
            var loaded:=ResourceLoader.load_threaded_get(_warm_path)
            if _warm_id==_prefetch_id:
                _warm_resource=loaded
                _warm_until=Time.get_ticks_msec()+12000
            else:
                _stream_count("prefetch_discarded")
        elif _warm_id==_prefetch_id:
            _prefetch_id=""
            _stream_count("prefetch_failed")
    if _warm_id==_prefetch_id and _warm_resource!=null: return
    if _warm_path==_foreground_path and not _warm_path.is_empty(): return
    _clear_warm()
    # A foreground phase may yield for several frames. Retain the single latest
    # speculative demand until that phase releases the loader.
    if _busy and not _prefetch_id.is_empty(): return
    if _registry.has(_prefetch_id) and not _records[_prefetch_id].prepared:
        var entry: Dictionary=_registry[_prefetch_id]
        if _matches(entry,_receipt.get("modules",{}).get(_prefetch_id,{})) and _recipe_matches(_receipt):
            var path: String=str(entry.get("scene_path",""))
            if path.begins_with("res://") and _path_exists(path):
                var identity:=_resource_identity(entry)
                if _resource_identities.has(path) and _resource_identities[path]!=identity:
                    _prefetch_id=""
                    return
                var started:=ResourceLoader.load_threaded_request(path,"PackedScene",false,ResourceLoader.CACHE_MODE_REUSE)
                if started==OK:
                    _resource_identities[path]=identity
                    _warm_path=path
                    _warm_id=_prefetch_id
                    _stream_count("prefetch_requested")
                    return
        _prefetch_id=""
    if _prefetch_id.is_empty(): set_process(false)

func _resource_identity(entry: Dictionary) -> Dictionary:
    return {"version":entry.version,"source_commit":entry.source_commit,"file_pins":entry.get("file_pins",{})}

func configure(assembly_receipt: Dictionary = {}, pins_path: String = Registry.DEFAULT_PINS, web_base_url: String = "") -> Dictionary:
    if _busy or not _leases.is_empty(): return _failure("", "REGISTERED", "LOADER_IN_USE", "Release leases before reconfiguration")
    if not is_inside_tree(): return _failure("", "UNREGISTERED", "LOADER_NOT_IN_TREE", "Add loader to the SceneTree first")
    var normalized: Dictionary = Registry.read_pins(pins_path)
    if not str(normalized.get("error", "")).is_empty(): return _failure("", "UNREGISTERED", str(normalized.error), pins_path)
    var registration_only: bool = assembly_receipt.is_empty()
    if registration_only:
        # Empty evidence registers desired pins only. It cannot satisfy _matches
        # or _recipe_matches and therefore cannot authorize loading stale files.
        assembly_receipt = {"format": "metro2.module-assembly/1", "modules": {}, "packages": {}, "module_packages": {}, "directory_files": {}, "shared_sources": {}, "source_commits": {}, "file_pins": {}}
    if assembly_receipt.get("format", "") != "metro2.module-assembly/1":
        return _failure("", "UNREGISTERED", "ASSEMBLY_RECEIPT_REQUIRED", "Actual local/package source provenance is required")
    var receipt_check: Dictionary = _validate_receipt(assembly_receipt)
    if not receipt_check.ready: return receipt_check
    _registry.clear()
    _records.clear()
    _initializers.clear()
    _bindings.clear()
    _pins = normalized.pins
    _source_commits.clear()
    for source_id in normalized.sources: _source_commits[source_id] = normalized.sources[source_id].commit
    # The receipt is immutable provenance data. Deep-copying every resource hash
    # on Android duplicates a very large nested manifest on the main thread.
    _receipt = assembly_receipt
    for id in normalized.modules:
        var registered: Dictionary = register_module(normalized.modules[id])
        if not registered.ready:
            _registry.clear()
            _records.clear()
            return registered
    # New composite packages receive content-addressed IDs; they never replace
    # the historical package pin with a different hash under the same ID.
    for pack_id in _receipt.get("packages", {}):
        if _registry.has("package:" + str(pack_id)): continue
        var pack: Dictionary = _receipt.packages[pack_id]
        if not _recipe_matches(pack) or pack.get("provides", {}).is_empty():
            return _failure(str(pack_id), "REGISTERED", "PACKAGE_PROVENANCE_INVALID", str(pack_id))
        for provided_id in pack.provides:
            if not _registry.has(provided_id) or not _matches(_registry[provided_id], pack.provides[provided_id]):
                return _failure(str(pack_id), "REGISTERED", "PACKAGE_SOURCE_VERSION_CONFLICT", str(provided_id))
        var descriptor: Dictionary = Registry._entry("package:" + str(pack_id), "package", "")
        descriptor.source_kind = "package"
        descriptor.package_id = str(pack_id)
        descriptor.version = str(pack.get("sha256", ""))
        descriptor.expected_sha256 = descriptor.version
        descriptor.platform_support = pack.get("platform_support", []).duplicate()
        var registration: Dictionary = register_module(descriptor)
        if not registration.ready: return registration
    _web_base_url = web_base_url
    set_process(false)
    # Root-owned service survives a particular loader/scene; PCK state is global.
    _source = get_tree().root.get_node_or_null("MetroUnifiedPackageSource")
    if _source == null:
        _source = PackageSource.new()
        _source.name = "MetroUnifiedPackageSource"
        get_tree().root.add_child(_source)
    if not _source.source_progress.is_connected(_source_sample): _source.source_progress.connect(_source_sample)
    return {"ready": true, "registration_ready": true, "resources_ready": false, "registration_only": registration_only, "registered": _registry.size(), "error": null}

func register_module(entry: Dictionary) -> Dictionary:
    if _busy or not _leases.is_empty(): return _failure("", "REGISTERED", "REGISTRY_IN_USE", "Registration is immutable during loading/leases")
    var id: String = str(entry.get("module_id", ""))
    for key in ["module_id", "module_type", "source_kind", "source_path", "scene_path", "package_path", "dependencies", "version", "source_commit", "platform_support", "loading_state"]:
        if not entry.has(key): return _failure(id, "UNREGISTERED", "REGISTRY_FIELD_MISSING", key)
    if id.is_empty() or not entry.dependencies is Array or not entry.platform_support is Array:
        return _failure(id, "UNREGISTERED", "REGISTRY_ENTRY_INVALID", id)
    if _registry.has(id):
        if _registry[id] != entry: return _failure(id, "REGISTERED", "VERSION_CONFLICT", "Existing descriptor is pinned")
        return {"ready": true, "error": null}
    var kind: String = str(entry.get("kind", entry.module_type))
    if not kind in ["source", "package", "alias", "retired"]: return _failure(id, "UNREGISTERED", "CLASSIFICATION_INVALID", kind)
    if not str(entry.get("initialization", "resource")) in ["resource", "node_ready", "callback"]:
        return _failure(id, "UNREGISTERED", "INITIALIZATION_POLICY_INVALID", id)
    for dependency in entry.dependencies:
        if not dependency is String and not dependency is Dictionary:
            return _failure(id, "UNREGISTERED", "DEPENDENCY_DESCRIPTOR_INVALID", id)
    if not entry.source_kind in ["resource", "procedural", "mixed", "package", "resource_group", "binding"]:
        return _failure(id, "UNREGISTERED", "SOURCE_KIND_INVALID", str(entry.source_kind))
    _registry[id] = entry.duplicate(true)
    _registry[id].kind = kind
    if not _registry[id].has("initialization"): _registry[id].initialization = "resource"
    _records[id] = {"state": "REGISTERED", "refs": 0, "resource": null, "prepared": false}
    return {"ready": true, "error": null}

func bind_initializer(id: String, factory: Callable, initialize: Callable, release: Callable = Callable()) -> bool:
    if _busy or not _leases.is_empty() or not _registry.has(id): return false
    _initializers[id] = {"factory": factory, "initialize": initialize, "release": release}
    return true

func bind_service(id: String, provider: Callable) -> bool:
    if _busy or not _leases.is_empty() or not _registry.has(id) or _registry[id].source_kind != "binding": return false
    # provider() must return {ready:true,interfaces:...}; no inferred world ports.
    _bindings[id] = provider
    return true

func describe_module(id: String) -> Dictionary:
    if not _registry.has(id): return {"module_id": id, "loading_state": "UNREGISTERED"}
    var result: Dictionary = _registry[id].duplicate(true)
    result.loading_state = _records[id].state
    return result

func load_module(id: String, parent: Node = null, requested_readiness: String = "scene", parameters: Dictionary = {}) -> Dictionary:
    if not is_inside_tree(): return _failure(id, "UNREGISTERED", "LOADER_NOT_IN_TREE", "No SceneTree")
    var guard: Callable=parameters.get("required",Callable())
    if not _required(guard): return _cancelled_result(id)
    _waiters+=1
    while (_busy or _suspended) and _required(guard): await get_tree().process_frame
    _waiters-=1
    if not _required(guard): return _cancelled_result(id)
    _busy = true
    _last_error = {}
    var result: Dictionary = await _load(id, parent, requested_readiness, parameters)
    _busy = false
    _current_id = ""
    if result.ready: module_ready.emit(result)
    elif result.get("state","")!="CANCELLED": module_failed.emit(result)
    return result

func acquire_resources(id: String) -> Dictionary:
    # A catalog/model lease does not instantiate its inspection scene or claim
    # scene/services/gameplay readiness. Uses the same versioned dependency graph.
    return await load_module(id, null, "scene", {"resource_lease_only": true})

func _load(requested_id: String, parent: Node, level: String, parameters: Dictionary) -> Dictionary:
    if not level in ["scene", "services", "gameplay"]: return _failure(requested_id, "RESOLVING", "READINESS_LEVEL_INVALID", level)
    var canonical: Dictionary = _canonical(requested_id)
    if not canonical.ready: return canonical
    var id: String = canonical.module_id
    var guard: Callable=parameters.get("required",Callable())
    var root: Dictionary = _registry[id]
    if root.get("loadable", true) == false: return _failure(id, "RESOLVING", "SOURCE_REFERENCE_ONLY", id)
    if root.source_kind in ["binding", "resource_group", "package"]:
        return _failure(id, "RESOLVING", "NO_MODULE_ENTRY_POINT", "Load these through a source dependency")
    var resources_only: bool = bool(parameters.get("resource_lease_only", false))
    if resources_only and level != "scene": return _failure(id, "RESOLVING", "RESOURCE_LEASE_LEVEL_INVALID", level)
    var resource_only: bool = resources_only or (root.initialization == "resource" and root.scene_path.is_empty())
    if not resource_only:
        if not is_instance_valid(parent) or not parent.is_inside_tree(): return _failure(id, "RESOLVING", "PARENT_REQUIRED", "Instance initialization needs a live parent")
        if root.initialization == "callback" and not _initializers.get(id, {}).get("initialize", Callable()).is_valid():
            return _failure(id, "RESOLVING", "INITIALIZER_UNBOUND", "Bind the module's actual asynchronous readiness adapter")
    var graph: Array = []
    var marks: Dictionary = {}
    var unresolved: Array = []
    var resolution: Dictionary = _visit(id, marks, graph, unresolved, level)
    if not resolution.ready: return resolution
    _operation_done = 0
    _operation_total = graph.size() * 2 + 1
    _prepared_dependencies = 0
    _dependency_total = graph.size() - 1
    # Acquire the WHOLE closure before the first await. Roll back on any error.
    for dependency in graph: _records[dependency].refs += 1
    for dependency in graph:
        if not _required(guard):
            _release_refs(graph)
            return _cancelled_result(id)
        _current_id = dependency
        _set_state(dependency, "PREPARING")
        var preparation: Dictionary = await _prepare(dependency)
        if not preparation.ready:
            _release_refs(graph)
            return _failure(id, "PREPARING", preparation.error.code, preparation.error.message, dependency)
        _complete_operation(dependency, "PREPARING")
        _set_state(dependency, "LOADING")
        if not _records[dependency].prepared:
            var loaded: Dictionary = await _load_resource(dependency)
            if not loaded.ready:
                _release_refs(graph)
                return _failure(id, "LOADING", loaded.error.code, loaded.error.message, dependency)
            _records[dependency].resource = loaded.get("resource")
            _records[dependency].prepared = true
        else: _stream_count("resource_reuse")
        _complete_operation(dependency, "LOADING")
        if dependency != id: _prepared_dependencies += 1
    while _suspended and _required(guard): await get_tree().process_frame
    if not _required(guard):
        _release_refs(graph)
        return _cancelled_result(id)
    _current_id = id
    _set_state(id, "INITIALIZING")
    _sample(id, "INITIALIZING", 0, null, "unknown")
    var resource: Resource = _records[id].resource
    var instance: Node = null
    var hooks: Dictionary = _initializers.get(id, {})
    var context := {"parent": parent, "parameters": parameters.duplicate(true), "module_id": id, "requested_readiness": level, "selector": canonical.selector,
        "report": _initialization_sample.bind(id), "dependency_interfaces": _binding_interfaces(graph),
        "unresolved_bindings": unresolved.duplicate(), "coordinates_adapter": "res://integration/station_stop_adapter.gd"}
    var initialization := {"ready": resource_only, "readiness": {"scene": resource_only and not resources_only, "services": false, "gameplay": false}, "interfaces": {}}
    if not resource_only:
        # Keep a process-frame boundary between resource decode and scene
        # materialization. Instantiation and add_child remain on the main thread.
        await get_tree().process_frame
        while _suspended and _required(guard): await get_tree().process_frame
        if not _required(guard):
            _release_refs(graph)
            return _cancelled_result(id)
        var materialize_started:=Time.get_ticks_usec()
        if hooks.get("factory", Callable()).is_valid():
            var created: Variant = await hooks.factory.call(resource, root.duplicate(true), context)
            instance = created as Node
        elif resource is PackedScene:
            instance = resource.instantiate()
        elif resource is Script and resource.can_instantiate():
            instance = resource.new() as Node
        _stream_count("instantiate_us",Time.get_ticks_usec()-materialize_started)
        _stream_count("instantiate_calls")
        if instance == null:
            _release_refs(graph)
            return _failure(id, "INITIALIZING", "INSTANCE_CREATION_FAILED", str(root.source_path))
        if not is_instance_valid(parent) or not parent.is_inside_tree():
            instance.free()
            _release_refs(graph)
            return _failure(id, "INITIALIZING", "PARENT_LOST", "Parent exited during resource preparation")
        if instance.get_parent() != null:
            instance.free()
            _release_refs(graph)
            return _failure(id, "INITIALIZING", "FACTORY_OWNERSHIP_INVALID", "Factory must return an unparented instance")
        if bool(parameters.get("separate_scene_attach",false)):
            await get_tree().process_frame
            while _suspended and _required(guard): await get_tree().process_frame
            if not _required(guard) or not is_instance_valid(parent) or not parent.is_inside_tree():
                instance.free()
                _release_refs(graph)
                return _cancelled_result(id)
        var attach_started:=Time.get_ticks_usec()
        parent.add_child(instance)
        _stream_count("attach_us",Time.get_ticks_usec()-attach_started)
        _stream_count("attach_calls")
        if bool(parameters.get("separate_scene_attach",false)):
            await get_tree().process_frame
            while _suspended and _required(guard): await get_tree().process_frame
            if not _required(guard) or not is_instance_valid(instance) or not instance.is_inside_tree():
                await _dispose(instance,hooks)
                _release_refs(graph)
                return _cancelled_result(id)
        if hooks.get("initialize", Callable()).is_valid():
            var report: Variant = await hooks.initialize.call(instance, root.duplicate(true), context)
            if report is Dictionary: initialization = report
        elif root.initialization == "node_ready" and instance.is_node_ready():
            initialization = {"ready": true, "readiness": {"scene": true, "services": false, "gameplay": false}, "interfaces": {}}
    if not _required(guard):
        await _dispose(instance,hooks)
        _release_refs(graph)
        return _cancelled_result(id)
    if not resource_only and not bool(parameters.get("keep_scene_template",true)):
        # Node instances hold the underlying resources they actually reference.
        # The catalog lease records ownership without pinning a full template.
        _records[id].resource=null
        _records[id].prepared=false
        resource=null
        _stream_count("templates_released")
    var evidence: Variant = initialization.get("readiness", {})
    var readiness := {"resources": true, "scene": false, "services": false, "gameplay": false}
    if evidence is Dictionary:
        for field in ["scene", "services", "gameplay"]: readiness[field] = bool(evidence.get(field, false))
    if not unresolved.is_empty():
        readiness.services = false
        readiness.gameplay = false
    var satisfied: bool = bool(initialization.get("ready", false)) and initialization.get("error") == null and (resources_only or bool(readiness.get("scene", false)))
    if level in ["services", "gameplay"]: satisfied = satisfied and bool(readiness.get("services", false)) and unresolved.is_empty()
    if level == "gameplay": satisfied = satisfied and bool(readiness.get("gameplay", false))
    satisfied = satisfied and initialization.get("interfaces", {}) is Dictionary
    if not resource_only: satisfied = satisfied and is_instance_valid(instance) and instance.is_inside_tree()
    if not satisfied:
        await _dispose(instance, hooks)
        _release_refs(graph)
        var reason: Dictionary = initialization.get("error", {}) if initialization.get("error") is Dictionary else {}
        return _failure(id, "INITIALIZING", str(reason.get("code", "READINESS_NOT_CONFIRMED")), str(reason.get("message", "Required initialization stages are incomplete")))
    _complete_operation(id, "INITIALIZING")
    _serial += 1
    var token := str(get_instance_id()) + ":" + str(_serial)
    _leases[token] = {"ids": graph, "instance": instance, "hooks": hooks}
    if instance != null: instance.tree_exiting.connect(_instance_exiting.bind(token), CONNECT_ONE_SHOT)
    _set_state(id, "READY")
    var result := {"module_id": id, "requested_id": requested_id, "selector": canonical.selector,
        "instance": instance, "resource": resource, "ready": true, "state": "READY", "stage": "READY",
        "resources_only": resources_only, "requested_readiness": level, "readiness": readiness, "interfaces": initialization.get("interfaces", {}),
        "dependencies": graph, "unresolved_bindings": unresolved, "error": null,
        "progress": {"completed": _operation_done, "total": _operation_total, "unit": "operations"},
        "release": {"owner_token": token, "scene_refs": "none" if resources_only else "held", "leases": "held", "mounted_storage": "persistent_accounted" if not PackageSource.mounted_packages.is_empty() else "none"}}
    _sample(id, "READY", 1, 1, "operations")
    return result

func _visit(id: String, marks: Dictionary, graph: Array, unresolved: Array, level: String) -> Dictionary:
    var resolved: Dictionary = _canonical(id)
    if not resolved.ready: return resolved
    id = resolved.module_id
    if int(marks.get(id, 0)) == 1: return _failure(id, "RESOLVING", "DEPENDENCY_CYCLE", id, id)
    if int(marks.get(id, 0)) == 2: return {"ready": true}
    var entry: Dictionary = _registry[id]
    _set_state(id, "RESOLVING")
    var platform := _platform()
    if not platform in entry.platform_support: return _failure(id, "RESOLVING", "PLATFORM_UNSUPPORTED", platform)
    if entry.source_kind == "binding" and not _bindings.get(id, Callable()).is_valid():
        if not id in unresolved: unresolved.append(id)
        if level != "scene": return _failure(id, "RESOLVING", "SERVICE_BINDING_MISSING", id, id)
        marks[id] = 2
        return {"ready": true}
    marks[id] = 1
    var requirements: Array = entry.dependencies.duplicate()
    if level in ["services", "gameplay"]:
        for service in entry.get("service_dependencies", []):
            if not service in requirements: requirements.append(service)
    for requirement in requirements:
        var dependency: String = str(requirement.get("module_id", "")) if requirement is Dictionary else str(requirement)
        var target: Dictionary = _canonical(dependency)
        if not target.ready: return _failure(id, "RESOLVING", "DEPENDENCY_UNAVAILABLE", dependency + ": " + str(target.error.code), dependency)
        if requirement is Dictionary:
            for field in ["version", "source_commit"]:
                if requirement.has(field) and requirement[field] != _registry[target.module_id][field]:
                    return _failure(id, "RESOLVING", "DEPENDENCY_VERSION_CONFLICT", dependency + ":" + field, dependency)
        var checked: Dictionary = _visit(dependency, marks, graph, unresolved, level)
        if not checked.ready: return checked
    marks[id] = 2
    graph.append(id)
    return {"ready": true}

func _canonical(id: String) -> Dictionary:
    var seen: Dictionary = {}
    var selector: Dictionary = {}
    while true:
        if not _registry.has(id): return _failure(id, "UNREGISTERED", "MODULE_NOT_FOUND", id)
        if seen.has(id): return _failure(id, "RESOLVING", "ALIAS_CYCLE", id)
        seen[id] = true
        var entry: Dictionary = _registry[id]
        if entry.kind == "retired": return _failure(id, "RESOLVING", "MODULE_RETIRED", id)
        if entry.kind != "alias": return {"ready": true, "module_id": id, "selector": selector}
        var next_selector: Dictionary = entry.get("selector", {})
        for key in next_selector:
            if selector.has(key) and selector[key] != next_selector[key]: return _failure(id, "RESOLVING", "ALIAS_SELECTOR_CONFLICT", key)
            selector[key] = next_selector[key]
        id = str(entry.get("target", ""))
    return _failure(id, "RESOLVING", "ALIAS_RESOLUTION_FAILED", id)

func _prepare(id: String) -> Dictionary:
    var entry: Dictionary = _registry[id]
    if entry.source_kind == "binding":
        var provided: Variant = await _bindings[id].call()
        if not provided is Dictionary or not bool(provided.get("ready", false)): return _failure(id, "PREPARING", "SERVICE_NOT_READY", id)
        _records[id].interfaces = provided.get("interfaces", {})
        return {"ready": true}
    if entry.source_kind == "package":
        return await _prepare_pack(str(entry.get("package_id", "")), [])
    var local: Dictionary = _receipt.get("modules", {}).get(id, {})
    if _matches(entry, local) and _recipe_matches(_receipt): return _check_paths(entry)
    var packages: Array = entry.get("packages", []).duplicate()
    # Support groups do not require individual PCKs. An actual assembly receipt
    # identifies packages containing each group; never derive paths from IDs.
    for pack_id in _receipt.get("module_packages", {}).get(id, []):
        if not pack_id in packages: packages.append(pack_id)
    if packages.is_empty(): return _failure(id, "PREPARING", "SOURCE_VERSION_UNCONFIRMED", id)
    # Check provenance of the COMPLETE package set before mounting its first PCK.
    var provided := false
    for pack_id in packages:
        var pack: Dictionary = _receipt.get("packages", {}).get(pack_id, {})
        if not _recipe_matches(pack): return _failure(id, "PREPARING", "ASSEMBLY_RECIPE_CONFLICT", str(pack_id))
        if _matches(entry, pack.get("provides", {}).get(id, {})): provided = true
        var verified: Dictionary = _check_package_pin(str(pack_id), pack)
        if not verified.ready: return verified
    if not provided: return _failure(id, "PREPARING", "PACKAGE_SOURCE_VERSION_CONFLICT", id)
    for pack_id in packages:
        var prepared: Dictionary = await _prepare_pack(str(pack_id), [])
        if not prepared.ready: return prepared
    return _check_paths(entry)

func _matches(entry: Dictionary, actual: Dictionary) -> bool:
    return not actual.is_empty() and actual.get("version") == entry.version and actual.get("source_commit") == entry.source_commit and actual.get("path_versions", {}) == entry.get("path_versions", {})

func _recipe_matches(actual: Dictionary) -> bool:
    return actual.get("shared_sources", {}) == _pins.get("shared_file_owners", {}) and actual.get("file_pins", {}) == _registry.get("v106", {}).get("file_pins", {}) and actual.get("source_commits", {}) == _source_commits

func _check_package_pin(id: String, pack: Dictionary) -> Dictionary:
    if pack.is_empty(): return _failure(_current_id, "PREPARING", "PACKAGE_DESCRIPTOR_MISSING", id)
    var registered: Dictionary = _registry.get("package:" + id, {})
    if registered.is_empty(): return _failure(_current_id, "PREPARING", "PACKAGE_UNREGISTERED", id)
    if not _platform() in registered.platform_support or not _platform() in pack.get("platform_support", []):
        return _failure(_current_id, "PREPARING", "PACKAGE_PLATFORM_UNSUPPORTED", id + ":" + _platform())
    var expected: String = str(registered.get("expected_sha256", ""))
    if expected.is_empty(): return _failure(_current_id, "PREPARING", "PACKAGE_HASH_PIN_MISSING", id)
    if not expected.is_empty() and expected != str(pack.get("sha256", "")):
        # A rebuilt composite is allowed only with an explicit pinned runtime
        # package descriptor; historical publication hashes never prove a rebuild.
        return _failure(_current_id, "PREPARING", "PACKAGE_HASH_PIN_CONFLICT", id)
    return {"ready": true}

func _prepare_pack(id: String, required_modules: Array) -> Dictionary:
    var pack: Dictionary = _receipt.get("packages", {}).get(id, {})
    var checked: Dictionary = _check_package_pin(id, pack)
    if not checked.ready: return checked
    if not _recipe_matches(pack): return _failure(_current_id, "PREPARING", "ASSEMBLY_RECIPE_CONFLICT", id)
    for module_id in required_modules:
        if not _matches(_registry[module_id], pack.get("provides", {}).get(module_id, {})):
            return _failure(_current_id, "PREPARING", "PACKAGE_SOURCE_VERSION_CONFLICT", str(module_id))
    var transport: Dictionary = pack.duplicate(true)
    transport.web_base_url = _web_base_url
    transport.owner_id = get_instance_id()
    var result: Dictionary = await _source.prepare_package(id, transport)
    if not result.ready: return _failure(_current_id, "PREPARING", result.error.code, result.error.message)
    return {"ready": true}

func _check_paths(entry: Dictionary) -> Dictionary:
    for path in entry.get("required_paths", []):
        if str(path).ends_with("/"):
            # Exported resource folders can be virtual. Exact file closure must
            # be supplied by the assembler; directory existence proves nothing.
            var files: Array = _receipt.get("directory_files", {}).get(path, [])
            if files.is_empty(): return _failure(entry.module_id, "PREPARING", "RESOURCE_CLOSURE_UNCONFIRMED", str(path))
            for file in files:
                if not str(file).begins_with(str(path)) or not _path_exists(str(file)): return _failure(entry.module_id, "PREPARING", "RESOURCE_MISSING", str(file))
        elif not _path_exists(str(path)):
            return _failure(entry.module_id, "PREPARING", "RESOURCE_MISSING", str(path))
    return {"ready": true}

func _path_exists(path: String) -> bool:
    return FileAccess.file_exists(path) or ResourceLoader.exists(path)

func _load_resource(id: String) -> Dictionary:
    var entry: Dictionary = _registry[id]
    if entry.source_kind in ["resource_group", "binding", "package"]: return {"ready": true, "resource": null}
    var path: String = str(entry.scene_path if not entry.scene_path.is_empty() else entry.source_path)
    if path.is_empty(): return _failure(id, "LOADING", "SOURCE_PATH_MISSING", id)
    if not (path.begins_with("res://") or path.begins_with("user://") or path.is_absolute_path()):
        return _failure(id, "LOADING", "RESOURCE_SOURCE_UNSUPPORTED", path)
    var identity := _resource_identity(entry)
    if _resource_identities.has(path) and _resource_identities[path] != identity:
        return _failure(id, "LOADING", "RESOURCE_VERSION_CONFLICT_RESTART_REQUIRED", path)
    _resource_identities[path] = identity
    if _warm_path==path and _warm_resource!=null:
        var prefetched:=_warm_resource
        _clear_warm()
        if _prefetch_id==id: _prefetch_id=""
        _stream_count("prefetch_used")
        return {"ready":true,"resource":prefetched}
    if OS.has_feature("web"):
        var local:=ResourceLoader.load(path,"",ResourceLoader.CACHE_MODE_REUSE)
        if local==null: return _failure(id,"LOADING","RESOURCE_LOAD_FAILED",path)
        return {"ready":true,"resource":local}
    var existing_status: int = ResourceLoader.load_threaded_get_status(path)
    if not existing_status in [ResourceLoader.THREAD_LOAD_IN_PROGRESS, ResourceLoader.THREAD_LOAD_LOADED]:
        var code: int = ResourceLoader.load_threaded_request(path, "", false, ResourceLoader.CACHE_MODE_REUSE)
        if code != OK and code != ERR_BUSY: return _failure(id, "LOADING", "RESOURCE_REQUEST_FAILED", path + ":" + str(code))
    _foreground_path=path
    while true:
        var measured: Array = []
        var status: int = ResourceLoader.load_threaded_get_status(path, measured)
        if status == ResourceLoader.THREAD_LOAD_LOADED:
            var resource: Resource = ResourceLoader.load_threaded_get(path)
            _foreground_path=""
            if _warm_path==path:
                _clear_warm()
                if _prefetch_id==id: _prefetch_id=""
                _stream_count("prefetch_used")
            if resource == null: return _failure(id, "LOADING", "RESOURCE_LOAD_FAILED", path)
            _resource_identities[path] = identity
            return {"ready": true, "resource": resource}
        if status != ResourceLoader.THREAD_LOAD_IN_PROGRESS:
            _foreground_path=""
            if _warm_path==path: _clear_warm()
            return _failure(id, "LOADING", "RESOURCE_LOAD_FAILED", path)
        _sample(id, "LOADING", float(measured[0]) if not measured.is_empty() else 0.0, 1.0 if not measured.is_empty() else null, "resources")
        await get_tree().process_frame
    return _failure(id, "LOADING", "RESOURCE_LOAD_FAILED", path)

func release_module(owner_token: String) -> Dictionary:
    while _busy: await get_tree().process_frame
    if not _leases.has(owner_token): return {"ready": false, "error": {"code": "LEASE_NOT_FOUND", "message": owner_token, "retryable": false}}
    _busy = true
    var lease: Dictionary = _leases[owner_token]
    _leases.erase(owner_token)
    for id in lease.ids: _set_state(id, "UNLOADING")
    await _dispose(lease.instance, lease.hooks)
    _release_refs(lease.ids)
    _stream_count("unloaded")
    _busy = false
    return {"ready": true, "error": null, "mounted_storage": "persistent_accounted" if not PackageSource.mounted_packages.is_empty() else "none"}

func _dispose(instance: Node, hooks: Dictionary) -> void:
    if not is_instance_valid(instance): return
    if hooks.get("release", Callable()).is_valid(): await hooks.release.call(instance)
    if is_instance_valid(instance): instance.free()

func _instance_exiting(token: String) -> void:
    if not _leases.has(token): return
    var lease: Dictionary = _leases[token]
    _leases.erase(token)
    _release_refs(lease.ids)

func _release_refs(ids: Array) -> void:
    var reverse: Array = ids.duplicate()
    reverse.reverse()
    for id in reverse:
        _records[id].refs = maxi(0, int(_records[id].refs) - 1)
        if int(_records[id].refs) == 0:
            _records[id].resource = null
            _records[id].prepared = false
            _records[id].erase("interfaces")
            _set_state(id, "REGISTERED")

func _binding_interfaces(graph: Array) -> Dictionary:
    var result: Dictionary = {}
    for id in graph:
        if _records[id].has("interfaces"): result[id] = _records[id].interfaces
    return result

func _initialization_sample(sample: Dictionary, id: String) -> void:
    _sample(id, "INITIALIZING", float(sample.get("completed", 0)), sample.get("total"), str(sample.get("unit", "unknown")))

func _source_sample(sample: Dictionary) -> void:
    if _busy and not _current_id.is_empty() and int(sample.get("owner_id", 0)) == get_instance_id(): _sample(_current_id, str(sample.get("stage", "PREPARING")), float(sample.get("completed", 0)), sample.get("total"), str(sample.get("unit", "unknown")))

func _complete_operation(id: String, stage: String) -> void:
    _operation_done += 1
    _sample(id, stage, 1, 1, "operations")

func _sample(id: String, stage: String, completed: float, total: Variant, unit: String) -> void:
    var valid_total: Variant = total if (total is int or total is float) and float(total) > 0 else null
    var sample := {"module_id": id, "stage": stage, "completed": maxf(0, completed), "total": valid_total,
        "unit": unit, "indeterminate": valid_total == null, "ready": stage == "READY",
        "prepared_dependencies": _prepared_dependencies, "dependency_total": _dependency_total}
    module_progress.emit(sample)
    var overall := {"completed": _operation_done, "total": _operation_total, "unit": "operations", "current": sample,
        "indeterminate_stage": valid_total == null, "ready": stage == "READY"}
    overall_progress.emit(overall)
    progress.emit(id + ": " + stage)
    if _operation_total > 0 and valid_total != null: measured_progress.emit(float(_operation_done), float(_operation_total), id + ": " + stage)

func _set_state(id: String, state: String) -> void:
    if _records.has(id):
        _records[id].state = state
        state_changed.emit(id, state)

func _failure(id: String, stage: String, code: String, reason: String, dependency: String = "") -> Dictionary:
    _set_state(id, "FAILED")
    var result := {"module_id": id, "ready": false, "state": "FAILED", "stage": stage,
        "error": {"module_id": id, "stage": stage, "code": code, "message": reason, "missing_dependency": dependency, "retryable": false}}
    _last_error = result
    return result

func shutdown() -> void:
    # Call before removing the loader: await custom cleanup, then drop references.
    _closing=true
    _suspended=false
    _prefetch_id=""
    set_process(false)
    while _busy: await get_tree().process_frame
    if not _warm_path.is_empty() and _warm_resource==null:
        while ResourceLoader.load_threaded_get_status(_warm_path)==ResourceLoader.THREAD_LOAD_IN_PROGRESS:
            await get_tree().process_frame
        if ResourceLoader.load_threaded_get_status(_warm_path)==ResourceLoader.THREAD_LOAD_LOADED:
            ResourceLoader.load_threaded_get(_warm_path)
    _clear_warm()
    for token in _leases.keys(): await release_module(str(token))
    if is_instance_valid(_source) and _source.source_progress.is_connected(_source_sample):
        _source.source_progress.disconnect(_source_sample)

func _exit_tree() -> void:
    if is_instance_valid(_source) and _source.source_progress.is_connected(_source_sample):
        _source.source_progress.disconnect(_source_sample)
    # Emergency tree teardown still frees instances; module _exit_tree cleanup
    # remains authoritative. Custom asynchronous cleanup uses shutdown() above.
    for lease in _leases.values():
        if is_instance_valid(lease.instance): lease.instance.queue_free()
    _leases.clear()

func adopt_existing_mounts(provider: Node) -> Dictionary:
    if _busy or not _leases.is_empty() or not is_instance_valid(_source):
        return _failure("", "PREPARING", "LOADER_IN_USE", "Adopt mounts before loading")
    if not is_instance_valid(provider): return _failure("", "PREPARING", "PACK_PROVIDER_INVALID", "No existing provider")
    var has_ledger := false
    for property in provider.get_property_list():
        if property.name == "_mounted": has_ledger = true
    if not has_ledger: return _failure("", "PREPARING", "PACK_PROVIDER_INVALID", "No existing mount ledger")
    var ledger: Variant = provider.get("_mounted")
    if not ledger is Dictionary: return _failure("", "PREPARING", "PACK_PROVIDER_INVALID", "Invalid ledger")
    _busy = true
    for id in ledger:
        var pack: Dictionary = _receipt.get("packages", {}).get(id, {})
        var pin: Dictionary = _check_package_pin(str(id), pack)
        if not pin.ready or not _recipe_matches(pack) or str(pack.get("sha256", "")) != str(ledger[id]):
            _busy = false
            return _failure(str(id), "PREPARING", "EXISTING_MOUNT_VERSION_CONFLICT", str(id))
        var adoption: Dictionary = await _source.adopt_verified_mount(str(id), pack)
        if not adoption.ready:
            _busy = false
            return _failure(str(id), "PREPARING", adoption.error.code, adoption.error.message)
    _busy = false
    return {"ready": true, "error": null}

func _validate_receipt(receipt: Dictionary) -> Dictionary:
    for field in ["modules", "packages", "module_packages", "directory_files", "shared_sources", "source_commits", "file_pins"]:
        if not receipt.get(field) is Dictionary: return _failure("", "REGISTERED", "ASSEMBLY_RECEIPT_INVALID", field)
    for id in receipt.modules:
        if not receipt.modules[id] is Dictionary: return _failure(str(id), "REGISTERED", "ASSEMBLY_RECEIPT_INVALID", "modules")
    for id in receipt.packages:
        var item: Variant = receipt.packages[id]
        if not item is Dictionary: return _failure(str(id), "REGISTERED", "ASSEMBLY_RECEIPT_INVALID", "packages")
        for field in ["provides", "resource_hashes", "shared_sources", "source_commits", "file_pins"]:
            if not item.get(field) is Dictionary: return _failure(str(id), "REGISTERED", "ASSEMBLY_RECEIPT_INVALID", field)
        for module_id in item.provides:
            if not item.provides[module_id] is Dictionary: return _failure(str(id), "REGISTERED", "ASSEMBLY_RECEIPT_INVALID", "provides")
        if not item.get("platform_support") is Array: return _failure(str(id), "REGISTERED", "ASSEMBLY_RECEIPT_INVALID", "platform_support")
        if not item.get("chunks", []) is Array: return _failure(str(id), "REGISTERED", "ASSEMBLY_RECEIPT_INVALID", "chunks")
    for id in receipt.module_packages:
        if not receipt.module_packages[id] is Array: return _failure(str(id), "REGISTERED", "ASSEMBLY_RECEIPT_INVALID", "module_packages")
    for path in receipt.directory_files:
        if not receipt.directory_files[path] is Array: return _failure(str(path), "REGISTERED", "ASSEMBLY_RECEIPT_INVALID", "directory_files")
    return {"ready": true}

func _platform() -> String:
    return "web" if OS.has_feature("web") else ("android" if OS.has_feature("android") else "desktop")
