extends RefCounted
## Host API: install(existing_loader, actual_receipt, host_bindings, web_url),
## then await load_module(id,parent,parameters,level). No scene/autoload/world.
## host_bindings[id] may supply prepare(instance,context), readiness_probe(instance,context),
## initialize(instance,context)->{ready,readiness,interfaces,error}, release(instance).
## host_bindings.services maps binding IDs to actual provider() Callables.
## An empty receipt registers sources; resource/version checks still fail closed.
const Registry = preload("res://integration/unified_module_registry.gd")
const Stops = preload("res://integration/station_stop_adapter.gd")
var _loader: Node
var _hosts: Dictionary = {}
var _catalog: Dictionary = {}
var _stops: RefCounted = Stops.new()
var _callback_depth := 0

func install(loader: Node, actual_receipt: Dictionary = {}, host_bindings: Dictionary = {}, web_base_url: String = "") -> Dictionary:
    if is_instance_valid(_loader): return _error("BINDINGS_ALREADY_INSTALLED", "Release this binding coordinator before reusing it")
    if not is_instance_valid(loader) or not loader.has_method("bind_initializer") or not loader.has_method("configure"):
        return _error("UNIFIED_LOADER_REQUIRED", "Use the existing TZ90.3.1 loader")
    if loader.has_meta("metro2_module_bindings"): return _error("BINDINGS_ALREADY_INSTALLED", "Shut down the existing coordinator first")
    _catalog = Registry.read_pins()
    if not str(_catalog.get("error", "")).is_empty(): return _error(str(_catalog.error), Registry.BINDINGS_PATH)
    if not host_bindings.get("services", {}) is Dictionary: return _error("SERVICE_PROVIDER_INVALID", "services must be a Dictionary")
    for id in host_bindings:
        if id == "services": continue
        if not _catalog.bindings.modules.has(id) or not host_bindings[id] is Dictionary:
            return _error("HOST_BINDING_INVALID", str(id))
        for callback in ["factory", "prepare", "initialize", "readiness_probe", "release"]:
            if host_bindings[id].has(callback):
                var value: Variant = host_bindings[id][callback]
                if not value is Callable or not value.is_valid(): return _error("HOST_CALLBACK_INVALID", str(id) + ":" + callback)
    for id in host_bindings.get("services", {}):
        var entry: Dictionary = _catalog.modules.get(id, {})
        var provider: Variant = host_bindings.services[id]
        if entry.get("source_kind") != "binding" or not provider is Callable or not provider.is_valid():
            return _error("SERVICE_PROVIDER_INVALID", str(id))
    var configured: Dictionary = loader.configure(actual_receipt, Registry.DEFAULT_PINS, web_base_url)
    if not configured.ready: return configured
    _loader = loader
    _hosts = host_bindings.duplicate(true)
    for id in _catalog.bindings.modules:
        var entry: Dictionary = _catalog.bindings.modules[id]
        if not bool(entry.loadable): continue
        if not _loader.bind_initializer(str(id), create_instance.bind(str(id)), initialize_instance.bind(str(id)), release_instance.bind(str(id))):
            _loader = null
            return _error("INITIALIZER_REGISTRATION_FAILED", str(id))
    for id in _hosts.get("services", {}):
        var provider: Variant = _hosts.services[id]
        if not provider is Callable or not provider.is_valid() or not _loader.bind_service(str(id), provider):
            _loader = null
            return _error("SERVICE_PROVIDER_INVALID", str(id))
    # Retain this coordinator for the lifetime of its callbacks, not a second loader.
    _loader.set_meta("metro2_module_bindings", self)
    return {"ready": true, "registration_ready": true, "resources_ready": false,
        "modules_registered": _catalog.bindings.counts.catalog_modules,
        "active_modules": _catalog.bindings.counts.active_module_sources_confirmed,
        "component_bindings": _catalog.bindings.counts.component_bindings,
        "missing_resource_sets": _catalog.bindings.missing_resource_sets.duplicate(),
        "registration_only": configured.registration_only, "error": null}

func load_module(id: String, parent: Node, parameters: Dictionary = {}, requested_readiness: String = "scene") -> Dictionary:
    if not is_instance_valid(_loader): return _error("BINDINGS_NOT_INSTALLED", id)
    if _callback_depth > 0: return _error("NESTED_LOAD_REQUIRES_HOST_CONTINUATION", "Acquire dependent scene leases before initialization or after its result; the loader is serialized")
    return await _loader.load_module(id, parent, requested_readiness, parameters)

func acquire_resources(id: String) -> Dictionary:
    if not is_instance_valid(_loader): return _error("BINDINGS_NOT_INSTALLED", id)
    if _callback_depth > 0: return _error("NESTED_LOAD_REQUIRES_HOST_CONTINUATION", id)
    return await _loader.acquire_resources(id)

func describe_module(id: String) -> Dictionary:
    if not is_instance_valid(_loader): return _error("BINDINGS_NOT_INSTALLED", id)
    return _loader.describe_module(id)

func describe_component(id: String) -> Dictionary:
    var component: Dictionary = _catalog.get("bindings", {}).get("components", {}).get(id, {})
    if component.is_empty(): return _error("COMPONENT_NOT_FOUND", id)
    # Components are owned scripts/resources, not fabricated standalone scenes.
    return {"component_id": id, "source": component.duplicate(true), "ready": false,
        "error": null, "loader_dependencies": component.loader_dependencies.duplicate()}

func module_access() -> Dictionary:
    # TZ67 receives accessors and actual load results; it owns all control/traffic.
    return {"load_module": load_module, "acquire_resources": acquire_resources, "describe_module": describe_module,
        "describe_component": describe_component, "release_module": release_module,
        "resolve_stop_pose": Callable(_stops, "resolve_stop_pose"), "resolve_world_pose": Callable(_stops, "resolve_world_pose"),
        "resolve_train_alignment": Callable(_stops, "resolve_train_alignment"), "resolve_spawn_pose": Callable(_stops, "resolve_spawn_pose")}

func release_module(owner_token: String) -> Dictionary:
    if not is_instance_valid(_loader): return _error("BINDINGS_NOT_INSTALLED", owner_token)
    if _callback_depth > 0: return _error("NESTED_RELEASE_REQUIRES_HOST_CONTINUATION", owner_token)
    return await _loader.release_module(owner_token)

func shutdown() -> void:
    if not is_instance_valid(_loader): return
    if _callback_depth > 0:
        push_error("Shutdown must be requested after the initialization/cleanup callback returns")
        return
    await _loader.shutdown()
    _loader.remove_meta("metro2_module_bindings")
    _loader = null
    _hosts.clear()

func create_instance(resource: Resource, descriptor: Dictionary, context: Dictionary, id: String) -> Node:
    var factory: Callable = _hosts.get(id, {}).get("factory", Callable())
    var instance: Node
    if factory.is_valid():
        # The verified resource lease is acquired before a host adopts an
        # existing native actor. No second V106 preview is instantiated.
        var created: Variant = await factory.call(resource, descriptor, context)
        instance = created as Node
    elif resource is PackedScene:
        instance = (resource as PackedScene).instantiate()
    else:
        return null
    if instance == null: return null
    var parameters: Dictionary = context.get("parameters", {})
    instance.set_meta("metro2_integration_parameters", parameters.duplicate(true))
    instance.set_meta("metro2_module_id", id)
    var already_built := false
    if factory.is_valid() and instance.has_method("diagnostic_state"):
        var observed: Dictionary = instance.call("diagnostic_state")
        already_built = int(observed.get("cars", 0)) == 4 and bool(observed.get("cab_loaded", false)) and bool(observed.get("door_system_ready", false))
    instance.set_meta("metro2_initialization_complete", already_built)
    # Observe before add_child: synchronous signals must not be missed.
    for event in ["module_prepared", "consist_ready"]:
        if instance.has_signal(event):
            instance.connect(event, func(): instance.set_meta("metro2_initialization_complete", true), CONNECT_ONE_SHOT)
    if id == "core_gameplay": instance.set_meta("embedded", true)
    if id == "startup_main_menu" and _has_property(instance, "hold_startup"):
        instance.set("hold_startup", true)
    # No transforms, procedural algorithms, camera or control defaults are changed.
    return instance

func initialize_instance(instance: Node, descriptor: Dictionary, context: Dictionary, id: String) -> Dictionary:
    _callback_depth += 1
    var result: Dictionary = await _initialize_instance(instance, descriptor, context, id)
    _callback_depth -= 1
    return result

func _initialize_instance(instance: Node, descriptor: Dictionary, context: Dictionary, id: String) -> Dictionary:
    var parameters: Dictionary = context.get("parameters", {})
    var family: String = str(descriptor.get("initialization_contract", {}).get("family", ""))
    var local_context: Dictionary = context.duplicate(true)
    local_context.module_access = module_access()
    local_context.component_bindings = _catalog.bindings.components
    local_context.station_id = id if family == "station" else parameters.get("station_id", "")
    local_context.coordinate_adapter = _stops
    for selector in ["track_id", "platform_id", "physical_direction", "trip_direction"]:
        local_context[selector] = parameters.get(selector)
    if not str(local_context.station_id).is_empty():
        var station: Dictionary = _catalog.bindings.modules.get(str(local_context.station_id), {})
        if station.get("initialization_contract", {}).get("family") != "station":
            return _error("STATION_CONTEXT_UNKNOWN", str(local_context.station_id))
    if family == "npc_catalog" and context.requested_readiness in ["services", "gameplay"]:
        for selector in ["station_id", "platform_id", "physical_direction"]:
            if not parameters.has(selector): return _error("NPC_PLATFORM_CONTEXT_REQUIRED", selector)
    local_context.passenger_policy = {"path": "res://modules/line/platform_passenger_policy.json",
        "source_commit": _catalog.pins.sources.platform_policy.commit,
        "source_behavior_commit": _catalog.pins.sources.passenger_npc_viewer.commit}
    if family == "station" and parameters.has("station_id") and str(parameters.station_id) != id:
        return _error("STATION_ID_MISMATCH", id)
    var preparation: Callable = _hosts.get(id, {}).get("prepare", Callable())
    if preparation.is_valid():
        var prepared: Variant = await preparation.call(instance, local_context)
        if not prepared is Dictionary or not bool(prepared.get("ready", false)) or prepared.get("error") != null:
            return prepared if prepared is Dictionary else _error("HOST_PREPARATION_INVALID", id)
    # A finite timeout is an error bound, never a source of loading percentages.
    var started: int = Time.get_ticks_msec()
    var timeout_ms: int = int(parameters.get("initialization_timeout_ms", 120000))
    if timeout_ms <= 0: return _error("INITIALIZATION_TIMEOUT_INVALID", id)
    var evidence: Dictionary = {}
    while is_instance_valid(instance) and instance.is_inside_tree():
        var observed: Dictionary = await _observe(instance, id, family, local_context)
        if observed.get("error") != null: return observed
        if bool(observed.get("ready", false)):
            evidence = observed
            break
        if Time.get_ticks_msec() - started >= timeout_ms: return _error("INITIALIZATION_TIMEOUT", id)
        var report: Callable = context.report
        var measured: Dictionary = observed.get("progress", {"completed": 0, "total": null, "unit": "unknown"})
        report.call(measured)
        await instance.get_tree().process_frame
    if evidence.is_empty(): return _error("INSTANCE_LOST", id)
    var interfaces: Dictionary = evidence.get("interfaces", {}).duplicate()
    interfaces.module_id = id
    interfaces.module_access = module_access()
    interfaces.parameters = parameters.duplicate(true)
    if family == "station":
        interfaces.station_id = id
        interfaces.coordinate_query = parameters.get("coordinate_query", {}).duplicate(true)
        interfaces.resolve_stop_pose = _station_stop.bind(id, parameters)
        interfaces.track_id = parameters.get("track_id")
        interfaces.physical_direction = parameters.get("physical_direction")
    if family == "train":
        var cab: Node = instance.get("cab_runtime") as Node
        if not is_instance_valid(cab) or not cab.has_method("bind_trip_direction"):
            return _error("V03_INTERFACE_MISSING", id)
        interfaces.bind_trip_direction = _bind_trip.bind(weakref(cab))
        interfaces.active_trip_direction = int(cab.get("active_trip_direction"))
        interfaces.control_contract = parameters.get("control_contract", {})
        # Expose existing control interfaces, never invent a second controller.
        interfaces.cab = cab
        interfaces.doors = instance.get("door_system")
        if parameters.has("coordinate_query"):
            var assigned: Dictionary = _bind_trip(parameters.coordinate_query, weakref(cab))
            if not assigned.ready: return assigned
            interfaces.active_trip_direction = assigned.active_trip_direction
    if family == "menu":
        interfaces.selection = Callable(instance, "get_selection")
        interfaces.set_launch_handler = Callable(instance, "set_launch_handler")
        interfaces.world_load_progress = Callable(instance, "world_load_progress")
        # This invokes the same startup continuation that hold_startup deferred.
        if not bool(parameters.get("defer_startup", false)): instance.finish_startup()
    if family == "gameplay":
        interfaces.configure_interfaces = Callable(instance, "configure_interfaces")
        # No start_session, movement, ownership claim or simulation is called.
    var readiness := {"scene": true, "services": false, "gameplay": false}
    var host: Dictionary = _hosts.get(id, {})
    var initialize: Callable = host.get("initialize", Callable())
    if initialize.is_valid():
        local_context.prepared_interfaces = interfaces
        var result: Variant = await initialize.call(instance, local_context)
        if not result is Dictionary or not bool(result.get("ready", false)) or result.get("error") != null:
            return result if result is Dictionary else _error("HOST_INITIALIZATION_INVALID", id)
        var confirmation: Dictionary = result.get("readiness", {})
        readiness.services = bool(confirmation.get("services", false))
        readiness.gameplay = bool(confirmation.get("gameplay", false))
        interfaces.merge(result.get("interfaces", {}), false)
    return {"ready": true, "readiness": readiness, "interfaces": interfaces, "error": null}

func _observe(instance: Node, id: String, family: String, context: Dictionary) -> Dictionary:
    var host: Dictionary = _hosts.get(id, {})
    var observer: Callable = host.get("readiness_probe", Callable())
    if _has_property(instance, "static_ready"):
        if bool(instance.get("static_failed")): return _error("STATIC_INITIALIZATION_FAILED", str(instance.get("static_error")))
        return {"ready": bool(instance.get("static_ready")), "error": null}
    if family == "menu":
        return {"ready": bool(instance.get_meta("metro2_initialization_complete", false)), "error": null}
    if family == "train":
        if not bool(instance.get_meta("metro2_initialization_complete", false)): return {"ready": false, "error": null}
        if not instance.has_method("diagnostic_state"): return _error("CONSIST_READINESS_INTERFACE_MISSING", id)
        var facts: Dictionary = instance.call("diagnostic_state")
        if int(facts.get("cars", 0)) != 4: return _error("CONSIST_READINESS_FAILED", id)
        if not bool(facts.get("cab_loaded", false)) or not bool(facts.get("door_system_ready", false)):
            return {"ready": false, "error": null}
        return {"ready": true, "error": null, "interfaces": {"consist_facts": facts}}
    if family == "gameplay":
        if not _has_property(instance, "_initialized"): return _error("TZ67_INITIALIZATION_INTERFACE_MISSING", id)
        return {"ready": bool(instance.get("_initialized")) and instance.get("rules") is Dictionary and not instance.get("rules").is_empty(), "error": null}
    if observer.is_valid():
        var result: Variant = await observer.call(instance, context)
        if not result is Dictionary: return _error("READINESS_OBSERVER_INVALID", id)
        return result
    # Node.ready alone is not proof of completed deferred procedural construction.
    return _error("READINESS_OBSERVER_REQUIRED", id + ": bind the existing constructor/provider completion evidence")

func _station_stop(query: Dictionary, station_id: String, parameters: Dictionary) -> Dictionary:
    if query.has("station_id") and str(query.station_id) != station_id: return _error("STATION_ID_MISMATCH", station_id)
    var request: Dictionary = parameters.get("coordinate_query", {}).duplicate(true)
    request.merge(query, true)
    request.station_id = station_id
    for selector in ["track_id", "physical_direction"]:
        if parameters.has(selector):
            if request.has(selector) and request[selector] != parameters[selector]: return _error("STATION_SELECTOR_MISMATCH", selector)
            request[selector] = parameters[selector]
    return _stops.call("resolve_stop_pose", request)

func _bind_trip(query: Dictionary, cab_reference: WeakRef) -> Dictionary:
    var binding: Dictionary = _stops.call("validate_stop_binding", query)
    if not binding.ready: return binding
    var cab: Node = cab_reference.get_ref() as Node
    if not is_instance_valid(cab) or not cab.has_method("bind_trip_direction"): return _error("V03_INTERFACE_MISSING", "cab")
    # V05 validates the explicit station/train axes. No universal sign negation.
    if not cab.call("bind_trip_direction", int(query.assigned_cab_direction), false):
        return _error("V03_ASSIGNMENT_REJECTED", "Cab assignment is unsafe or the consist is not ready")
    return {"ready": true, "active_trip_direction": int(cab.get("active_trip_direction")), "error": null}

func release_instance(instance: Node, id: String) -> void:
    _callback_depth += 1
    var cleanup: Callable = _hosts.get(id, {}).get("release", Callable())
    if cleanup.is_valid(): await cleanup.call(instance)
    if is_instance_valid(instance) and instance.has_method("release_static_resources"):
        instance.call("release_static_resources")
    _callback_depth -= 1
    # The loader frees the instance and decrements its dependency closure. PCKs stay.

func _has_property(object: Object, property: String) -> bool:
    for description in object.get_property_list():
        if str(description.name) == property: return true
    return false

func _error(code: String, reason: String) -> Dictionary:
    return {"ready": false, "readiness": {"scene": false, "services": false, "gameplay": false},
        "error": {"code": code, "message": reason, "retryable": false}}

func bind_host(id: String, host: Dictionary) -> Dictionary:
    if _loader == null or _callback_depth != 0: return _error("BINDINGS_BUSY", id)
    if not _catalog.bindings.modules.has(id) or _hosts.has(id): return _error("HOST_BINDING_CONFLICT", id)
    for key in host:
        if key not in ["factory", "prepare", "initialize", "readiness_probe", "release"]: return _error("HOST_CALLBACK_UNKNOWN", key)
        if not host[key] is Callable or not host[key].is_valid(): return _error("HOST_CALLBACK_INVALID", key)
    _hosts[id] = host.duplicate()
    return {"ready": true, "error": null}
