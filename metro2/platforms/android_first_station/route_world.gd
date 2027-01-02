extends Node3D
## Composition of existing loader, LinePath, LineTrain, StationStreamer and
## LineTunnel. This host integrates their interfaces; it does not integrate speed.
const Loader = preload("res://integration/unified_module_loader.gd")
const RoutePath = preload("res://platforms/android_first_station/route_path.gd")
const Streamer = preload("res://platforms/android_first_station/route_streamer.gd")
const Connector = preload("res://modules/tunnel_connector/metro_tunnel_connector.gd")
const Portal = preload("res://modules/tunnel_connector/portal_geometry.gd")
const Navigation = preload("res://scripts/passengers/passenger_navigation.gd")
const Walking = preload("res://modules/gameplay/walk_lite.gd")
const Automatic = preload("res://platforms/android_first_station/route_automatic.gd")
var host: Node3D
var loader: Node
var path: RefCounted = RoutePath.new()
var layout: Dictionary
var stations: Array[Dictionary] = []
var train: Node3D
var streamer: Node
var tunnels: Array[Node3D] = []
var gameplay: Node # Existing TZ67 service bound to the Android host.
var passengers: Node # Existing host facade shares the native train layout.
var crowd: Node3D
var duty: Node
var automatic: Node
var gangways: Node3D
var station_sound_origin: Marker3D
var _stream_status: Label
var platform_data: Dictionary = {}
var tokens: Dictionary = {}
var ready_for_service := false
var _depot_releasing := false
var _depot_loading := false
var _malinovka_aperture_state: Array=[]
var _edge_updates: Dictionary={}
var _edge_flush_queued:=false

func initialize(owner_host: Node3D) -> Dictionary:
    host = owner_host
    # Walking preparation runs before the TZ67 session is created. Bind the
    # existing host/layout facade now; it owns the same four V106 cars.
    passengers = host
    layout = JSON.parse_string(FileAccess.get_file_as_string("res://modules/line/route_layout.json"))
    if not path.configure_route(layout,{"station_ids":layout.station_module_ids}):
        return {"ready":false,"error":"LINE_PATH_CONFIGURATION_FAILED"}
    stations = path.stations
    for i in range(stations.size()): stations[i]["title"] = ["МАЛИНОВКА","ПЕТРОВЩИНА","МИХАЛОВО","ГРУШЕВКА","ИНСТИТУТ КУЛЬТУРЫ","ПЛОЩАДЬ ЛЕНИНА","ОКТЯБРЬСКАЯ","ПЛОЩАДЬ ПОБЕДЫ"][i]
    station_sound_origin = Marker3D.new()
    add_child(station_sound_origin)
    _stream_status = Label.new()
    _stream_status.hide()
    add_child(_stream_status)
    loader = Loader.new()
    add_child(loader)
    loader.set_suspended(host.application_backgrounded)
    var receipt: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://integration/route_assembly.json"))
    var result: Dictionary = loader.configure(receipt)
    if not result.ready: return result
    for id in (layout.station_module_ids+["depot_malinovka","v106","tunnels","tunnel_connector","tunnel_16m"]):
        if not loader.bind_initializer(id,_factory,_initialize_module,_release_module_instance):
            return {"ready":false,"error":"MODULE_INITIALIZER_UNBOUND: "+id}
    streamer = Streamer.new()
    add_child(streamer)
    streamer.station_loaded.connect(_station_loaded)
    streamer.station_unloading.connect(_station_unloading)
    streamer.loading_changed.connect(func(message: String): host.notice(message))
    streamer.configure(self,null)
    # Retain the native pump after initial selection even without TZ67 dispatch.
    streamer._startup_target = -1
    return {"ready":true}

func _factory(resource: Resource, descriptor: Dictionary, context: Dictionary) -> Node:
    var node := (resource as PackedScene).instantiate() as Node3D
    if node==null: return null
    var id: String = str(descriptor.module_id)
    if id=="v106":
        node.line = self
        var start: float = float(layout.depot_train_root_z) if host.route_role=="driver" else float(stations[host.selected_start_index].stop_z)
        node.set_meta("android_start_z",start)
        node.process_priority = -10
    elif id=="depot_malinovka":
        node.set_script(preload("res://platforms/android_first_station/route_depot.gd"))
    elif id=="tunnels":
        node.path = path
        node.line = self
    elif id in layout.station_module_ids:
        if not node.has_meta("station_render") and id in ["ploshchad_lenina","oktyabrskaya","ploshchad_pobedy"]:
            var budget = preload("res://modules/line/build_budget.gd").new(self,2000)
            node.set_meta("metro_line_work",budget)
            node.set_meta("android_build_budget",budget)
        var index: int = layout.station_module_ids.find(id)
        node.set_meta("route_station_index",index)
        var datum: Dictionary = layout.station_datums[id]
        var offset: Array = datum.placement_origin_local
        node.transform = Transform3D(Basis(Vector3.UP,deg_to_rad(float(datum.placement_yaw_degrees))),
            Vector3(float(offset[0]),float(offset[1]),float(stations[index].root_z)+float(offset[2])))
    return node

func _initialize_module(node: Node, descriptor: Dictionary, context: Dictionary) -> Dictionary:
    if host.cancelled: return {"ready":false,"error":{"code":"ROUTE_LOAD_CANCELLED"}}
    var id: String = str(descriptor.module_id)
    if id in layout.station_module_ids:
        var budget: RefCounted = node.get_meta("android_build_budget",null)
        if budget!=null:
            var deadline: int = Time.get_ticks_msec()+180000
            while budget.pending.has(node.get_instance_id()):
                if host.cancelled or Time.get_ticks_msec()>deadline:
                    budget.cancel()
                    return {"ready":false,"error":{"code":"STATION_NATIVE_BUILD_INCOMPLETE","message":id}}
                await get_tree().process_frame
            budget.release_sources()
            node.remove_meta("android_build_budget")
        var index: int = layout.station_module_ids.find(id)
        var binding: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://modules/stations/"+id+"/tunnel_connections.json"))
        # Petrovshchina names its original scene markers Entry/Exit. The native
        # connector contract already owns all four named sockets and positions.
        # Materialize absent socket markers from that contract before using the
        # rotated route frame; never dereference an absent Track2North node.
        var connections := node.get_node_or_null("Connections") as Node3D
        if connections==null:
            return {"ready":false,"error":{"code":"STATION_CONNECTION_ROOT_MISSING","message":id}}
        for socket in binding.sockets:
            var marker := connections.get_node_or_null(str(socket.id)) as Node3D
            var values: Array = socket.position
            var position := Vector3(float(values[0]),float(values[1]),float(values[2]))
            if marker==null:
                marker = Marker3D.new()
                marker.name = str(socket.id)
                marker.position = position
                connections.add_child(marker)
            elif marker.position.distance_to(position)>0.001:
                return {"ready":false,"error":{"code":"STATION_SOCKET_FRAME_CONFLICT","message":id+"/"+str(socket.id)}}
        var render: Dictionary=node.get_meta("station_render",{})
        var portals: Dictionary=node.get_meta("station_portals_baked",{})
        var portals_baked: bool=(not render.is_empty() and portals.get("contract")==Connector.PORTAL_BAKE
            and portals.get("source_key")==render.get("source_key"))
        if not portals.is_empty() and not portals_baked:
            return {"ready":false,"error":{"code":"STATION_CONNECTOR_RECEIPT_MISMATCH","message":id}}
        var connector_started:=Time.get_ticks_usec()
        var connector := Connector.new()
        node.add_child(connector)
        var native_scene := load("res://modules/tunnels/tunnel_section_16m.tscn") as PackedScene
        var budget_us: int=streamer.connector_slice_us(index)
        if not await connector.prepare(node,binding,native_scene,{"baked":portals_baked,"slice_us":budget_us}):
            return {"ready":false,"error":{"code":"STATION_CONNECTOR_FAILED","message":connector.error_message}}
        var physical_started:=Time.get_ticks_usec()
        var connector_wall_us:=physical_started-connector_started
        var required: Callable=context.parameters.get("required",Callable())
        if host.cancelled or not is_instance_valid(node) or (required.is_valid() and not required.call()):
            return {"ready":false,"error":{"code":"ROUTE_LOAD_CANCELLED","message":id}}
        if not await _enable_native_passenger_collisions(node):
            return {"ready":false,"error":{"code":"ROUTE_LOAD_CANCELLED"}}
        if id=="malinovka": _stabilize_malinovka_lighting(node)
        var data: Dictionary
        if node.has_meta("station_prepared"):
            # The converter already verified the physical slab/sections and kept
            # their collision shapes. Use its local navigation table directly.
            data = node.get_meta("metro_walk_lite_data",{})
            if id=="malinovka" or (id=="mihalovo" and render.is_empty()): data=data.duplicate(true)
            var prepared: Dictionary = node.get_meta("station_prepared")
            if not render.is_empty() and (render.get("physics_contract")!=Walking.PHYSICS_CONTRACT or data.get("streaming_contract")!=Walking.PHYSICS_CONTRACT):
                return {"ready":false,"error":{"code":"PREPARED_WALK_CONTRACT_MISMATCH","module_id":id}}
            if str(prepared.get("module_id",""))!=id or not Walking.verify_floor(data):
                return {"ready":false,"error":{"code":"PREPARED_PLATFORM_FLOOR_UNCONFIRMED","message":id}}
        else:
            var saved_station: Node3D = host.station
            var saved_id: String = host.selected_station_id
            host.station = node
            host.selected_station_id = id
            var nav: Dictionary = host._native_platform_navigation()
            host.station = saved_station
            host.selected_station_id = saved_id
            if nav.is_empty(): return {"ready":false,"error":{"code":"NATIVE_PLATFORM_SLAB_MISSING","message":id}}
            data = await host.walking.describe_station(node,nav)
            if not Walking.verify_floor(data):
                var records: Array = data.get("records",[])
                records.append(nav.native_slab_record)
                data = {"schema":1,"units":"metres","records":records,"navigation":nav,"floor_verified":false,"bench_seats":data.get("bench_seats",[])}
            if not Walking.verify_floor(data):
                return {"ready":false,"error":{"code":"PLATFORM_FLOOR_UNCONFIRMED","message":id}}
        if id=="mihalovo":
            var prepared: Dictionary=node.get_meta("passenger_physics",{})
            if not render.is_empty():
                if (not prepared.get("ready",false) or prepared.get("contract")!=Walking.PHYSICS_CONTRACT
                        or prepared.get("source_key")!=render.get("source_key")):
                    return {"ready":false,"error":{"code":"MIHALOVO_PASSENGER_PHYSICS_MISMATCH","module_id":id}}
            else:
                var physics: Dictionary=preload("res://modules/stations/mihalovo/passenger_physics.gd").apply(node,data)
                if not physics.ready: return {"ready":false,"error":{"code":str(physics.error),"module_id":id}}
                physics["removed_proxy_records"]+=int(prepared.get("removed_proxy_records",0))
                physics["contract"]=Walking.PHYSICS_CONTRACT
                physics["source_key"]=node.get_meta("station_prepared",{}).get("source_key","native")
                node.set_meta("passenger_physics",physics)
        if id=="malinovka": _separate_platform_edge_navigation(node,data)
        node.set_meta("metro_walk_lite_data",data)
        var nav_started:=Time.get_ticks_usec()
        var navigation = Navigation.new()
        if not navigation.read_prepared(data.navigation,node.global_transform):
            return {"ready":false,"error":{"code":"PLATFORM_NAVIGATION_INVALID","message":id}}
        # Active trip now uses native track 2 in the rotated station. Store
        # the train REFERENCE stop with the same full transform as its sockets.
        # Do not reuse the old native track-1 marker after rotating architecture.
        var datum: Dictionary = layout.station_datums[id]
        var route_stop := Marker3D.new()
        route_stop.name = "AndroidRouteReferenceStop"
        route_stop.position = Vector3((node.get_node("Connections/"+str(datum.entry_socket)) as Node3D).position.x,0,float(datum.native_train_root_stop_z))
        route_stop.set_meta("native_track",int(datum.active_native_track))
        route_stop.set_meta("native_direction_z",int(datum.active_native_direction_z))
        node.get_node("Connections").add_child(route_stop)
        stations[index].stop_z = reference_stop(stations[index],int(train.trip_direction) if is_instance_valid(train) else 1)
        var route_entry := node.get_node("Connections/"+str(datum.entry_socket)) as Node3D
        var route_exit := node.get_node("Connections/"+str(datum.exit_socket)) as Node3D
        if route_entry.global_position.z<=route_exit.global_position.z or absf(route_stop.global_position.x-0.992)>0.001:
            return {"ready":false,"error":{"code":"ROTATED_STATION_ROUTE_FRAME_CONFLICT","message":id}}
        var nav_us:=Time.get_ticks_usec()-nav_started
        var region_started:=Time.get_ticks_usec()
        if not await host.walking.prepare_region(node,node.get_node("PassengerAnchors/PlatformCentre").global_position,18.0):
            return {"ready":false,"error":{"code":"WALKING_REGION_FAILED","message":id}}
        # Await scene/physics synchronization before authorizing service or NPCs.
        await get_tree().physics_frame
        if host.cancelled or not is_instance_valid(node) or (required.is_valid() and not required.call()):
            return {"ready":false,"error":{"code":"ROUTE_LOAD_CANCELLED","message":id}}
        node.set_meta("station_physics_live",{"contract":Walking.PHYSICS_CONTRACT,"wall_us":Time.get_ticks_usec()-physical_started,
            "connector_wall_us":connector_wall_us,"connector_baked":portals_baked,"connector_slice_us":budget_us,"walk_region_wall_us":Time.get_ticks_usec()-region_started,"navigation_and_datums_us":nav_us,
            "source_key":node.get_meta("station_render",{}).get("source_key","native")})
        platform_data[index] = {"navigation":navigation,"node":node,"agents":[]}
    elif id=="depot_malinovka":
        var socket := node.get_node_or_null("Connections/TunnelEntry") as Node3D
        if socket==null: return {"ready":false,"error":{"code":"DEPOT_EXIT_MARKER_MISSING"}}
        var scene := load("res://modules/tunnels/tunnel_section_16m.tscn") as PackedScene
        var provider := scene.instantiate() as Node3D
        provider.call("_prepare_bank")
        var samples: Array[Vector2] = []
        var width := 0.0
        var top := -INF
        for i in range(41):
            var point: Vector2 = provider.call("_smooth_profile",float(i)/4.0)
            samples.append(point)
            width = maxf(width,absf(point.x))
            top = maxf(top,point.y)
        var branch := Node3D.new()
        branch.name = "NativeDepotExitConnector"
        branch.transform = socket.transform*Transform3D(Basis(Vector3.UP,PI),Vector3.ZERO)
        node.add_child(branch)
        var binding: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://platforms/android_first_station/depot_connection.json"))
        var geometry := Portal.new()
        geometry.build_connector(branch,provider,binding,samples,width,top)
        # Native sections use +X on first track. The -Z exit basis reverses X;
        # use the same authored mirroring operation as the station connectors.
        geometry.mirror_children(branch)
        provider.free()
    elif id=="v106":
        var started: int = Time.get_ticks_msec()
        while not node.assembled and node.failure.is_empty():
            if host.cancelled or Time.get_ticks_msec()-started>120000:
                return {"ready":false,"error":{"code":"V106_ASSEMBLY_CANCELLED_OR_TIMED_OUT"}}
            await get_tree().process_frame
        if not node.failure.is_empty(): return {"ready":false,"error":{"code":"V106_ASSEMBLY_FAILED","message":node.failure}}
    elif id=="tunnels":
        node.configure(train.train,train._train_bounds,host.camera)
        tunnels.append(node)
    return {"ready":true,"readiness":{"scene":true,"services":true,"gameplay":false},"interfaces":{}}

func _separate_platform_edge_navigation(root: Node3D,data: Dictionary) -> void:
    # Edge guards are temporary doorway topology. Keep their native collision
    # and remove only the matching stale flat navigation footprint.
    var guards: Array[Rect2]=[]
    for shape in root.find_children("*","CollisionShape3D",true,false):
        if not shape.has_meta("metro_platform_edge_guard"): continue
        var info: Dictionary=shape.get_meta("metro_platform_edge_guard")
        var position:=Walking.v(info.position)
        var size:=Walking.v(info.size)
        guards.append(Rect2(position.x,position.z,size.x,size.z))
    if guards.is_empty(): return
    var obstacles: Array=data.navigation.get("obstacles",[])
    data.navigation.obstacles=obstacles.filter(func(values):
        var rect:=Rect2(float(values[0]),float(values[1]),float(values[2]),float(values[3]))
        return not guards.any(func(guard: Rect2):return rect.is_equal_approx(guard)))

func station_instance(index: int) -> Node3D:
    return streamer.station(index) if is_instance_valid(streamer) else null

func _station_loaded(index: int, station: Node3D) -> void:
    if is_instance_valid(duty): duty.register_platform(index,station)
    for tunnel in tunnels: tunnel.station_track_changed(index,true)

func _release_module_instance(node: Node) -> void:
    var index: int=int(node.get_meta("route_station_index",-1))
    if platform_data.has(index) and platform_data[index].node==node:
        _station_unloading(index,node as Node3D)

func _station_unloading(index: int, station: Node3D) -> void:
    if not platform_data.has(index) or platform_data[index].node!=station: return
    for tunnel in tunnels: tunnel.station_track_changed(index,false)
    if is_instance_valid(duty): duty.duty.remove_platform(index)
    if is_instance_valid(crowd): crowd.remove_platform(index)
    platform_data.erase(index)
    host.release_walk_station(station)
    if is_instance_valid(train): train.release_station(station)

func select_platform(index: int) -> bool:
    if not platform_data.has(index) or not is_instance_valid(train): return false
    var nav: RefCounted = platform_data[index].navigation
    var count: int=train.layout.select_platform(nav.platform_area,nav.height,nav)
    train.layout.platform_selected=count>0
    return count>0

func selected_platform_owner(door_layout: RefCounted) -> Node3D:
    for entry in platform_data.values():
        if door_layout.is_selected_navigation(entry.navigation) and is_instance_valid(entry.node):
            return entry.node
    return null

func station_at_point(point: Vector3) -> Node3D:
    for index in platform_data:
        var node: Node3D = platform_data[index].node
        var nav: RefCounted = platform_data[index].navigation
        if absf(point.y-float(nav.height))<.8 and nav.platform_area.grow(3.0).has_point(Vector2(point.x,point.z)): return node
        # The same station retains its authored stairs and upper landings.
        if host.walking.covers(node,point,0.5): return node
    # Prefer the last resident station while crossing the boundary of a
    # prepared region, e.g. the upper Petrovshchina landing.
    var current: Node3D=host.station
    if is_instance_valid(current) and is_instance_valid(host.player) and host.walking.covers(current,host.player.global_position,0.0):
        return current
    return null

func navigation_for(node: Node3D) -> RefCounted:
    for entry in platform_data.values():
        if entry.node==node: return entry.navigation
    return null

func prepare_gangways() -> bool:
    gangways = preload("res://platforms/android_first_station/route_gangways.gd").new()
    add_child(gangways)
    return await gangways.prepare(self)

func transfer_between_cars(_previous: Vector3) -> bool:
    return is_instance_valid(gangways) and gangways.transfer()

func doorways_clear() -> bool:
    return not is_instance_valid(gameplay) or not is_instance_valid(gameplay.interaction) or gameplay.interaction.doorway_clear()

func _physics_process(_delta: float) -> void:
    if not ready_for_service or not is_instance_valid(train): return
    train.layout.platform_selected = false
    if absf(train.speed)<0.05:
        # Actual open-door overlap, including a slightly early/late manual stop.
        for record in stations:
            if train.distance+train._train_bounds.end.z<float(record.low) or train.distance+train._train_bounds.position.z>float(record.high): continue
            if select_platform(int(record.index)): break
    if train.layout.platform_selected:
        var side: int = 0
        for door in train.layout.doors:
            if door.available:
                side = int(door.side)
                break
        if side!=0 and bool(train.door_system.side_targets[-side]): train.door_system.side_targets[-side]=false
    elif absf(train.speed)>0.05 and (bool(train.door_system.target_open)
            or bool(train.door_system.side_targets[-1]) or bool(train.door_system.side_targets[1])):
        train.door_system.request_close()
    host.walking.update_doors(host)
    _update_malinovka_edge_access()

func _process(_delta: float) -> void:
    if not ready_for_service or not is_instance_valid(train): return
    var viewer := get_viewport().get_camera_3d()
    var depot_hidden: bool = viewer!=null and viewer.global_position.z+viewer.far< -32.0
    var player_clear: bool = not is_instance_valid(host.player) or not host.player.active or host.player.global_position.z< -32.0
    var depot_needed: bool=is_instance_valid(gameplay) and int(train.trip_direction)<0 and ((gameplay.automatic.target<=0 and train.distance>=float(stations[0].low)-float(layout.streaming.prefetch_min_m)) or train.distance>float(stations[0].stop_z))
    if depot_needed and not tokens.has("depot_malinovka") and not _depot_loading:
        ensure_depot()
    if not depot_needed and depot_hidden and player_clear and not _depot_releasing and tokens.has("depot_malinovka") and train.distance+train._train_bounds.end.z<float(layout.depot_tunnel_upper_z):
        _depot_releasing = true
        var token: String = tokens.depot_malinovka
        tokens.erase("depot_malinovka")
        await loader.release_module(token)
        _depot_releasing=false

func shutdown() -> void:
    if is_instance_valid(gameplay):
        gameplay.running = false
        gameplay.timetable.cancel()
        gameplay.set_process(false)
        gameplay.set_physics_process(false)
        if is_instance_valid(gameplay.ui):
            gameplay.ui.set_process(false)
            gameplay.ui.hide()
    ready_for_service = false
    if is_instance_valid(train): train.service_ready = false
    if is_instance_valid(automatic): automatic.set_physics_process(false)
    if is_instance_valid(streamer):
        streamer.stop_streaming()
    if is_instance_valid(loader): await loader.shutdown()
    platform_data.clear()
    tokens.clear()

func _stabilize_malinovka_lighting(station: Node3D) -> void:
    # Separate station fixtures from V106 saloon lighting and mirror screens.
    # Compatibility selects a limited light list per object. Keep the existing
    # stationary station lights separate from moving train beams/shadow maps.
    # This removes headlight shadow acne on the fascia/cabinet without changing
    # their materials, colours, texture resources or the stationary light output.
    const STATION_LIGHT_LAYER := preload("res://integration/render_feed_budget.gd").STATION_LIGHT_LAYER
    if not station.has_meta("station_render"): _localize_repeated_station_geometry(station,STATION_LIGHT_LAYER)
    for node in station.find_children("*","Node3D",true,false):
        if node is GeometryInstance3D and (node.layers & 1)!=0:
            node.layers = (node.layers & ~1) | STATION_LIGHT_LAYER
        elif node is Light3D:
            node.light_cull_mask = STATION_LIGHT_LAYER

func _localize_repeated_station_geometry(station: Node3D,light_layer: int) -> void:
    # Split only widely spread repeated-instance banks. Native meshes, instance
    # transforms, per-instance colours/custom data and materials are reused.
    for original in station.find_children("*","MultiMeshInstance3D",true,false):
        # Only the station builder's static render banks; clocks, mirrors,
        # animated equipment and native connector instances retain ownership.
        if original.get_parent()!=station: continue
        if not (str(original.name).begins_with("Repeated") or str(original.name) in ["CreamCurvedSlats","GreenTrackRibs"]): continue
        var source: MultiMesh = original.multimesh
        if source==null or source.instance_count<2: continue
        var cells: Dictionary = {}
        var count: int = source.visible_instance_count if source.visible_instance_count>=0 else source.instance_count
        for index in range(count):
            var centre: Vector3 = station.to_local(original.to_global(source.get_instance_transform(index).origin))
            var key: String = "%d:%d" % [floori(centre.x/6.0),floori(centre.z/12.0)]
            if not cells.has(key): cells[key]=[]
            cells[key].append(index)
        if cells.size()<2: continue
        for key in cells:
            var multi := MultiMesh.new()
            multi.transform_format = source.transform_format
            multi.use_colors = source.use_colors
            multi.use_custom_data = source.use_custom_data
            multi.mesh = source.mesh
            multi.instance_count = cells[key].size()
            for item in range(cells[key].size()):
                var source_index: int = int(cells[key][item])
                multi.set_instance_transform(item,source.get_instance_transform(source_index))
                if source.use_colors: multi.set_instance_color(item,source.get_instance_color(source_index))
                if source.use_custom_data: multi.set_instance_custom_data(item,source.get_instance_custom_data(source_index))
            var node := MultiMeshInstance3D.new()
            node.name = str(original.name)+"_LocalLights_"+str(key).replace(":","_")
            node.transform = original.transform
            node.multimesh = multi
            node.material_override = original.material_override
            node.material_overlay = original.material_overlay
            node.cast_shadow = original.cast_shadow
            node.layers = (original.layers & ~1) | light_layer
            node.visible = original.visible
            original.get_parent().add_child(node)
        original.hide()
        original.queue_free()

func bind_trip_direction(direction: int) -> void:
    if direction not in [-1,1]: return
    for record in stations:
        var datum: Dictionary = layout.station_datums[str(record.module_id)]
        path.set_station_stop(int(record.index),reference_stop(record,direction))
    if is_instance_valid(train): train.trip_direction = direction

func _start_service_if_ready() -> void:
    if is_instance_valid(gameplay) and gameplay.running and host.playing:
        ready_for_service = true
        train.service_ready = not gameplay.virtual_wait

func _enable_native_passenger_collisions(node: Node3D) -> bool:
    # Only the fallback scanner needs deduplication bounds. Prepared walk
    # records already identify their retained native shapes.
    var collect_bounds: bool=not node.has_meta("station_prepared")
    var native_bounds: Dictionary={}
    var inverse: Transform3D=node.global_transform.affine_inverse() if collect_bounds else Transform3D.IDENTITY
    var budget=preload("res://modules/line/build_budget.gd").new(node,1500)
    for body in node.find_children("*","StaticBody3D",true,false):
        if host.cancelled or (host.playing and not await budget.checkpoint()): return false
        if body.has_meta("metro_native_walk"): continue
        if body.collision_layer==0: continue
        if (body.collision_layer & Walking.WORLD)==0: body.collision_layer |= Walking.WORLD
        if body.disable_mode!=CollisionObject3D.DISABLE_MODE_KEEP_ACTIVE:
            body.disable_mode=CollisionObject3D.DISABLE_MODE_KEEP_ACTIVE
        if not collect_bounds: continue
        for child in body.get_children():
            if not child is CollisionShape3D or child.disabled: continue
            var dimensions := Vector3.ZERO
            if child.shape is BoxShape3D: dimensions=child.shape.size
            elif child.shape is CylinderShape3D: dimensions=Vector3(child.shape.radius*2.0,child.shape.height,child.shape.radius*2.0)
            if dimensions==Vector3.ZERO: continue
            var box: AABB = inverse*child.global_transform*AABB(-dimensions*0.5,dimensions)
            var key: String = str(box.position.snapped(Vector3.ONE*0.001))+str(box.size.snapped(Vector3.ONE*0.001))
            native_bounds[key] = true
    if collect_bounds: node.set_meta("android_native_collision_bounds",native_bounds)
    node.set_meta("android_native_collision_world",true)
    return true

func connect_passengers() -> bool:
    if is_instance_valid(crowd): return true
    crowd=preload("res://platforms/android_first_station/route_passengers.gd").new()
    crowd.name="NativeLinePassengers"
    add_child(crowd)
    crowd.initialize_line(self,train)
    for index in platform_data.keys():
        await crowd.add_platform(stations[int(index)],platform_data[index].node)
        if not crowd.platform_ready(int(index)): return false
    return true


func reference_stop(record: Dictionary,direction: int) -> float:
    var datum: Dictionary=layout.station_datums[str(record.module_id)]
    if is_instance_valid(train) and train.assembled and datum.has("forward_head_local_z"):
        var head: float=float(train._train_bounds.position.z) if direction>0 else float(train._train_bounds.end.z)
        return float(record.root_z)+float(datum.forward_head_local_z if direction>0 else datum.reverse_head_local_z)-head
    return float(record.root_z)+float(datum.stop_local_z if direction>0 else datum.reverse_stop_local_z)

func ensure_depot() -> void:
    if _depot_loading or tokens.has("depot_malinovka"): return
    _depot_loading=true
    var loaded: Dictionary=await loader.load_module("depot_malinovka",self,"scene")
    if loaded.get("ready",false): tokens.depot_malinovka=str(loaded.release.owner_token)
    else: host.notice("Не готово депо Малиновка: "+str(loaded.get("error","")))
    _depot_loading=false

func terminal_departure_ready() -> bool:
    return is_instance_valid(crowd) and crowd.terminal_clear() and tokens.has("depot_malinovka")

func _update_malinovka_edge_access() -> void:
    if not platform_data.has(0): return
    var root: Node3D=platform_data[0].node
    var open_mask: int=train.layout.open_side_mask() if absf(train.speed)<.05 and train.layout.platform_selected else 0
    var state: Array=[root.get_instance_id(),open_mask,train.layout.platform_revision if open_mask!=0 else -1]
    if state==_malinovka_aperture_state: return
    _malinovka_aperture_state=state
    var shapes: Array=root.get_meta("metro_edge_guard_shapes",[])
    if not root.has_meta("metro_edge_guard_shapes"):
        for hit in root.find_children("*","CollisionShape3D",true,false):
            if hit.has_meta("metro_platform_edge_guard"): shapes.append(hit)
        root.set_meta("metro_edge_guard_shapes",shapes)
    for hit in shapes:
        if not is_instance_valid(hit): continue
        var description: Dictionary=hit.get_meta("metro_platform_edge_guard")
        var bounds:=AABB(Walking.v(description.position),Walking.v(description.size))
        var gaps: Array[Vector2]=[]
        var key: String=""
        if open_mask!=0:
            for door in train.layout.doors:
                if not train.layout.usable(door) or not bool(Walking.portal_for(door).get("opened",false)): continue
                var point: Vector3=root.to_local(door.marker.global_position)
                if absf(point.x-bounds.get_center().x)>.80 or point.z<bounds.position.z or point.z>bounds.end.z: continue
                var half: float=.73*absf((root.global_basis.inverse()*door.car.global_basis.z).z)
                gaps.append(Vector2(point.z-half,point.z+half))
                key+=str(door.id)+":"+str(snappedf(point.z,.001))+":"+str(snappedf(half,.001))+";"
        if str(hit.get_meta("metro_edge_aperture_key","uninitialized"))==key: continue
        hit.set_meta("metro_edge_aperture_key",key)
        _edge_updates[hit.get_instance_id()]={"root":weakref(root),"hit":weakref(hit),"bounds":bounds,"gaps":gaps}
        if not _edge_flush_queued:
            _edge_flush_queued=true
            call_deferred("_flush_edge_apertures")

func _flush_edge_apertures() -> void:
    var updates:=_edge_updates
    _edge_updates={}
    _edge_flush_queued=false
    for update in updates.values():
        var root := update.root.get_ref() as Node3D
        var hit := update.hit.get_ref() as CollisionShape3D
        if not is_instance_valid(root) or not is_instance_valid(hit) or not root.is_inside_tree() or not root.is_ancestor_of(hit): continue
        _apply_edge_apertures(root,hit,update.bounds,update.gaps)

func _apply_edge_apertures(root: Node3D,hit: CollisionShape3D,bounds: AABB,gaps: Array[Vector2]) -> void:
    var body := hit.get_meta("metro_edge_aperture_body",null) as StaticBody3D
    if gaps.is_empty():
        if is_instance_valid(body) and body.collision_layer!=0: body.collision_layer=0
        if hit.disabled: hit.disabled=false
        return
    var ranges: Array[Vector2]=[Vector2(bounds.position.z,bounds.end.z)]
    for gap in gaps:
        var remaining: Array[Vector2]=[]
        for interval in ranges:
            if gap.y<=interval.x or gap.x>=interval.y: remaining.append(interval);continue
            if gap.x>interval.x: remaining.append(Vector2(interval.x,minf(gap.x,interval.y)))
            if gap.y<interval.y: remaining.append(Vector2(maxf(gap.y,interval.x),interval.y))
        ranges=remaining
    if not is_instance_valid(body):
        body=StaticBody3D.new()
        body.name="ExistingPlatformEdgeOutsideOpenDoors"
        body.collision_layer=0
        body.collision_mask=0
        root.add_child(body)
        hit.set_meta("metro_edge_aperture_body",body)
    var used := 0
    var center := bounds.get_center()
    for interval in ranges:
        if interval.y-interval.x<.01: continue
        var part: CollisionShape3D
        if used<body.get_child_count():
            part=body.get_child(used) as CollisionShape3D
        else:
            part=CollisionShape3D.new()
            part.shape=BoxShape3D.new()
            body.add_child(part)
        var size:=Vector3(bounds.size.x,bounds.size.y,interval.y-interval.x)
        var position:=Vector3(center.x,center.y,(interval.x+interval.y)*.5)
        if part.shape.size!=size: part.shape.size=size
        if part.position!=position: part.position=position
        if part.disabled: part.disabled=false
        used+=1
    for i in range(used,body.get_child_count()):
        var part := body.get_child(i) as CollisionShape3D
        if not part.disabled: part.disabled=true
    if body.collision_layer!=Walking.WORLD: body.collision_layer=Walking.WORLD
    if not hit.disabled: hit.disabled=true
