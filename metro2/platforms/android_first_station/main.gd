extends Node3D
## A station-only host for native PlayerController; no train, NPC or route owner.
const Player = preload("res://modules/gameplay/player_controller.gd")
const Walking = preload("res://modules/gameplay/walk_lite.gd")
const Navigation = preload("res://scripts/passengers/passenger_navigation.gd")
const Validator = preload("res://integration/safe_spawn_validator.gd")
const Joystick = preload("res://viewers/flight_joystick.gd")
const Startup = preload("res://platforms/android_first_station/startup.gd")
const Feeds = preload("res://integration/render_feed_budget.gd")
const MENU := "res://modules/startup_main_menu/startup_main_menu.tscn"
var active_route: Node3D
var selected_start_index := 0
var agents: Array:
    get: return active_route.crowd.agents if is_instance_valid(active_route) and is_instance_valid(active_route.crowd) else []
var connected_stations: Array = []
var route_role := "passenger"
var route_status: Label
var route_hud: VBoxContainer
var route_speed: Label
var route_location: Label
var config: Dictionary
var menu: Node3D
var world: Node3D
var station: Node3D
var selected_station_id := "malinovka"
var native_connections: Dictionary = {}
var player: CharacterBody3D
var camera: Camera3D
var route_environment: Environment
var walking: RefCounted = Walking.new()
var navigation: RefCounted = Navigation.new()
var validator: RefCounted = Validator.new()
var rules: Dictionary
var controls: CanvasLayer
var joystick: Control
var return_button: Button
var pause_menu: CanvasLayer
var camera_touch_id := -1
var playing := false
var loading := false
var region_busy := false
var recovering := false
var cancelled := false
var _discarding := false
var application_backgrounded := false
var _application_owns_pause := false
var _menu_render_paused := false
var _world_render_suspended := false
var _prior_disable_3d := false
var diagnostic := ""
# Existing walking interfaces scoped to one stationary, real consist.
var consist: Node3D
var train: Node:
    get: return consist if is_instance_valid(consist) else self
var passengers: Node:
    get: return self
var layout: RefCounted:
    get: return consist.layout if is_instance_valid(consist) else null
var timetable:
    get: return active_route.gameplay.timetable if is_instance_valid(active_route) and is_instance_valid(active_route.gameplay) else self
var line: Node:
    get: return active_route if is_instance_valid(active_route) else self
var path:
    get: return active_route.path if is_instance_valid(active_route) else self
var interaction: Node:
    get: return active_route.gameplay.interaction if is_instance_valid(active_route) and is_instance_valid(active_route.gameplay) else self
var driver_seated := false
var camera_mode := "walk"

var metro_diag: CanvasLayer = MetroTrace

func _ready() -> void:
    metro_diag.host = self
    get_viewport().set_meta(Feeds.MIRROR_VIEW,_station_mirror_view)
    get_tree().quit_on_go_back = false
    if OS.has_feature("android") and not OS.has_feature("web"): Engine.max_fps = 60
    get_window().content_scale_aspect = Window.CONTENT_SCALE_ASPECT_EXPAND
    get_window().content_scale_mode = Window.CONTENT_SCALE_MODE_CANVAS_ITEMS
    config = JSON.parse_string(FileAccess.get_file_as_string("res://platforms/android_first_station/contract.json"))
    rules = JSON.parse_string(FileAccess.get_file_as_string("res://modules/gameplay/gameplay_rules.json"))
    connected_stations = JSON.parse_string(FileAccess.get_file_as_string("res://modules/line/route_layout.json")).station_module_ids
    var startup: CanvasLayer = Startup.new()
    add_child(startup)
    if ResourceLoader.load_threaded_request(MENU) != OK:
        startup.report(0,"Не удалось начать загрузку меню")
        return
    var progress: Array = []
    while true:
        var status: int = ResourceLoader.load_threaded_get_status(MENU,progress)
        if status == ResourceLoader.THREAD_LOAD_LOADED: break
        if status != ResourceLoader.THREAD_LOAD_IN_PROGRESS:
            startup.report(0,"Ошибка ресурсов главного меню")
            return
        startup.report(33.0*(float(progress[0]) if not progress.is_empty() else 0.0),"Подготовка ресурсов меню · этап 1/3")
        await get_tree().process_frame
    var packed := ResourceLoader.load_threaded_get(MENU) as PackedScene
    menu = packed.instantiate() as Node3D
    menu.hold_startup = true
    var prepared := [false]
    menu.module_prepared.connect(func():prepared[0]=true,CONNECT_ONE_SHOT)
    menu.set_launch_handler(_launch)
    add_child(menu)
    startup.report(66,"Подготовка оформления, музыки и фотографий · этап 2/3")
    while not prepared[0]: await get_tree().process_frame
    await startup.finish(float(config.minimum_splash_seconds))
    menu.finish_startup()
    startup.queue_free()

func _launch(selected: Dictionary) -> void:
    if config.get("first_route_enabled",false):
        await _launch_route(selected)
        return
    if loading or playing:
        menu.world_load_failed("Предыдущая загрузка ещё завершается. Вернитесь к выбору и повторите запуск.")
        return
    if selected.get("mode") != "passenger" or not str(selected.get("place_id", "")) in ["malinovka", "petrovshchina"]:
        menu.world_load_failed("В этой APK доступны Малиновка и Петровщина в режиме пассажира")
        return
    selected_station_id = str(selected.get("place_id"))
    loading = true
    cancelled = false
    diagnostic = ""
    menu._presentation.return_requested.connect(_cancel_load,CONNECT_ONE_SHOT)
    menu.world_load_progress(0,0,"Чтение ресурсов станции «Малиновка»")
    var source: String = str(config.station_scene) if selected_station_id == "malinovka" else "res://modules/stations/petrovshchina/petrovshchina.tscn"
    if ResourceLoader.load_threaded_request(source) != OK:
        _fail("STATION_RESOURCE_UNAVAILABLE: "+source)
        return
    var progress: Array = []
    while true:
        var status: int = ResourceLoader.load_threaded_get_status(source,progress)
        if status == ResourceLoader.THREAD_LOAD_LOADED: break
        if status != ResourceLoader.THREAD_LOAD_IN_PROGRESS:
            _fail("STATION_RESOURCE_LOAD_FAILED: "+source)
            return
        menu.world_load_progress(float(progress[0]) if not progress.is_empty() else 0,6,"Ресурсы станции")
        await get_tree().process_frame
    var packed := ResourceLoader.load_threaded_get(source) as PackedScene
    if cancelled:
        loading = false
        return
    world = Node3D.new()
    world.name = "PassengerWorld_" + selected_station_id
    world.hide()
    add_child(world)
    station = packed.instantiate() as Node3D
    world.add_child(station)
    if not _read_native_station_connections():
        _fail("STATION_BASE_NATIVE_CONNECTIONS_INVALID")
        return
    _environment()
    menu.world_load_progress(1,6,"Исходная станция создана; подготовка коллизий")
    await get_tree().process_frame
    # Malinovka builds its real platform procedurally as an ArchitectureCollision
    # BoxShape3D (10 x 0.20 x 105 m). The generic scanner only auto-detects
    # a mesh named IslandPlatform, which this station does not contain.
    # Derive the walk bounds from the actual physical slab, never from a
    # guessed rectangle or a replacement floor mesh.
    var platform_nav: Dictionary = _native_platform_navigation()
    if platform_nav.is_empty():
        _fail("PLATFORM_NATIVE_SLAB_NOT_FOUND")
        return
    var data: Dictionary = await walking.describe_station(station, platform_nav)
    if cancelled:
        await _discard()
        return
    # The native slab was already verified by its real CollisionShape3D.
    # The generic walker expects an IslandPlatform mesh or a full scan and can
    # reject this procedural station even though the actual slab is present.
    # Preserve scanned obstacles when available; otherwise seed the physical
    # slab record directly (no visual or collision geometry is fabricated).
    if not Walking.verify_floor(data):
        var slab_record: Dictionary = platform_nav.get("native_slab_record", {})
        if slab_record.is_empty():
            _fail("PLATFORM_NATIVE_SLAB_RECORD_MISSING")
            return
        var records: Array = data.get("records", [])
        records.append(slab_record)
        data = {"schema": 1, "units": "metres", "records": records,
            "navigation": platform_nav.duplicate(), "floor_verified": false,
            "bench_seats": data.get("bench_seats", [])}
        if not Walking.verify_floor(data):
            _fail("PLATFORM_NATIVE_SLAB_VERIFICATION_FAILED")
            return
    if not navigation.read_prepared(data.get("navigation",{}),station.global_transform):
        _fail("PLATFORM_NAVIGATION_INVALID")
        return
    station.set_meta("metro_walk_lite_data",data)
    if selected_station_id == "malinovka":
        menu.world_load_progress(2,6,"Подготовка четырёх вагонов V106")
        var train_source: String = str(config.train_scene)
        if ResourceLoader.load_threaded_request(train_source) != OK:
            _fail("V106_RESOURCE_UNAVAILABLE: "+train_source)
            return
        var train_progress: Array = []
        while true:
            var train_status: int = ResourceLoader.load_threaded_get_status(train_source,train_progress)
            if train_status == ResourceLoader.THREAD_LOAD_LOADED: break
            if train_status != ResourceLoader.THREAD_LOAD_IN_PROGRESS:
                _fail("V106_RESOURCE_LOAD_FAILED: "+train_source)
                return
            menu.world_load_progress(2.0+(float(train_progress[0]) if not train_progress.is_empty() else 0.0),6,"Ресурсы полного состава V106")
            await get_tree().process_frame
        var train_packed := ResourceLoader.load_threaded_get(train_source) as PackedScene
        if cancelled:
            await _discard()
            return
        # TZ93 Android-only stop: read the actual staged station marker, so the
        # four-car train and its platform stop paint cannot diverge.
        var stop_marker := station.get_node_or_null("Connections/Track1NoseStop") as Marker3D
        if stop_marker == null or not stop_marker.has_meta("train_root_stop_z"):
            _fail("MALINOVKA_TRACK1_OPERATIONAL_STOP_MISSING")
            return
        consist = train_packed.instantiate() as Node3D
        consist.spawn_z = float(stop_marker.get_meta("train_root_stop_z"))
        station.add_child(consist)
        menu.world_load_progress(3,6,"Состав, открытые двери и пассажирские проходы")
        var consist_ready: bool = await consist.prepare(self,platform_nav)
        if cancelled:
            await _discard()
            return
        if not consist_ready:
            _fail(str(consist.failure))
            return
    metro_diag.event("player_create")
    player = Player.new()
    world.add_child(player)
    player.initialize(self,rules.walking,true)
    camera = _make_passenger_camera()
    menu.world_load_progress(4,6,"Проверка безопасного появления на платформе")
    var spawn: Dictionary = await _safe_spawn()
    if cancelled:
        await _discard()
        return
    if not spawn.ready:
        _fail(str(spawn.get("error",{})))
        return
    player.spawn_at(spawn.native_spawn_anchor)
    player.yaw = spawn.transform.basis.get_euler().y
    player.pitch = spawn.transform.basis.get_euler().x
    player._eye_pose()
    player.active = false
    _build_controls()
    menu.world_load_progress(5,6,"Управление пассажиром подготовлено")
    await menu.world_load_finished()
    if cancelled:
        await _discard()
        return
    if menu._presentation.return_requested.is_connected(_cancel_load): menu._presentation.return_requested.disconnect(_cancel_load)
    menu.process_mode = Node.PROCESS_MODE_DISABLED
    menu._canvas.hide()
    world.show()
    controls.show()
    camera.make_current()
    playing = true
    loading = false
    player.active = true

func _station_spawn_marker() -> Node3D:
    if selected_station_id == "petrovshchina":
        return station.get_node_or_null("PassengerAnchors/PlatformCentre") as Node3D
    return station.get_node_or_null(str(config.spawn_marker)) as Node3D

func _read_native_station_connections() -> bool:
    var source := "res://native_station_connections.json"
    if not FileAccess.file_exists(source): return false
    var document: Variant = JSON.parse_string(FileAccess.get_file_as_string(source))
    if not document is Dictionary or int(document.get("schema",0)) != 1: return false
    var stations: Dictionary = document.get("stations",{})
    if not stations.has(selected_station_id): return false
    native_connections = stations[selected_station_id]
    for socket in ["Entry","Exit","Track2Entry","Track2Exit"]:
        var node := station.get_node_or_null("Connections/" + socket) as Marker3D
        var coordinates: Array = native_connections.get(socket,[])
        if node == null or coordinates.size() != 3: return false
        var expected := Vector3(float(coordinates[0]),float(coordinates[1]),float(coordinates[2]))
        if node.position.distance_to(expected) > 0.001: return false
    return true

func _native_platform_navigation() -> Dictionary:
    if selected_station_id in ["ploshchad_lenina","oktyabrskaya","ploshchad_pobedy"]:
        return _native_profiled_platform_navigation()
    var marker: Node3D = _station_spawn_marker()
    if marker == null:
        return {}
    var center: Vector3 = station.to_local(marker.global_position)
    var best: Dictionary = {}
    var best_area := 0.0
    # Mihalovo's native _platform() creates its real slab via _collision_box(),
    # whose StaticBody3D is unnamed. Validate the same physical box dimensions,
    # height and marker containment instead of requiring a cosmetic node name.
    var body_pattern: String = "*" if selected_station_id=="mihalovo" else ("StationStructure*" if selected_station_id in ["grushevka","institut_kultury"] else "ArchitectureCollision")
    for node in station.find_children(body_pattern, "StaticBody3D", true, false):
        var body := node as StaticBody3D
        for child in body.get_children():
            if not child is CollisionShape3D or child.disabled or not child.shape is BoxShape3D:
                continue
            var shape := child.shape as BoxShape3D
            var box: AABB = station.global_transform.affine_inverse() * child.global_transform * AABB(-shape.size * 0.5, shape.size)
            var top := box.end.y
            if box.size.y > 0.40 or box.size.x < 4.0 or box.size.z < 20.0:
                continue
            if absf(top - center.y) > 0.15:
                continue
            if not Rect2(box.position.x, box.position.z, box.size.x, box.size.z).has_point(Vector2(center.x, center.z)):
                continue
            var area := box.size.x * box.size.z
            if area <= best_area:
                continue
            best_area = area
            var margin := 0.35
            var local_pose: Transform3D = station.global_transform.affine_inverse() * child.global_transform
            var slab_record: Dictionary = Walking.box_record(
                AABB(-shape.size * 0.5, shape.size), local_pose, "existing_physical_box")
            slab_record["bounds"] = [Walking.array3(box.position), Walking.array3(box.size)]
            slab_record["native_active"] = (body.collision_layer & Walking.WORLD)!=0
            best = {"height": top,
                "area": [box.position.x, box.position.z, box.size.x, box.size.z],
                "walk": [box.position.x + margin, box.position.z + margin,
                    box.size.x - 2.0 * margin, box.size.z - 2.0 * margin],
                "obstacles": [], "native_slab_record": slab_record}
    return best

func _safe_spawn() -> Dictionary:
    if not is_instance_valid(station): return {"ready":false,"error":{"code":"SAFE_PLATFORM_NOT_RESIDENT"}}
    var authored: Node3D = _station_spawn_marker()
    if authored == null: return {"ready":false,"error":{"code":"SPAWN_SOURCE_MARKER_MISSING"}}
    var nav: Dictionary = station.get_meta("metro_walk_lite_data").navigation
    var preferred: Vector3 = authored.global_position
    if selected_station_id=="institut_kultury":
        preferred += station.global_basis.x.normalized()*2.5
    var candidates: Array[Vector3] = [navigation.free_point(preferred)]
    # A Station Base centre marker may coincide with real furniture/columns.
    # Only the affected/new stations use bounded alternatives, derived from
    # their existing horizontal slab. Every point retains native physics proof.
    if is_instance_valid(navigation):
        var walk: Array = nav.walk
        for along in [0.5,0.3,0.7]:
            for across in [0.22,0.78]:
                var local := Vector3(float(walk[0])+float(walk[2])*across,float(nav.height),float(walk[1])+float(walk[3])*along)
                candidates.append(station.to_global(local))
    var checked: Dictionary = {}
    for point in candidates:
        if cancelled: return {"ready":false,"error":{"code":"SPAWN_LOAD_CANCELLED"}}
        checked = await _validate_spawn_point(point,authored,nav)
        if checked.get("ready",false): return checked
        if not is_instance_valid(station): break
    return checked

func _validate_spawn_point(point: Vector3,authored: Node3D,nav: Dictionary) -> Dictionary:
    if not point.is_finite() or not await walking.prepare_region(station,point,18.0):
        return {"ready":false,"error":{"code":"SPAWN_WALKING_AREA_UNAVAILABLE"}}
    var candidate := Marker3D.new()
    station.add_child(candidate)
    candidate.global_transform = Transform3D(Basis(Vector3.UP,authored.global_rotation.y),point)
    var bounds: Array = nav.walk
    var obstacles: Array = []
    for box in nav.obstacles: obstacles.append(Rect2(float(box[0]),float(box[1]),float(box[2]),float(box[3])))
    var checked: Dictionary = await validator.validate_player({"module_id":selected_station_id,"spawn_type":"player_passenger",
        "owner":station,"marker":candidate,"player":player,"look_basis":candidate.global_basis,
        "local_bounds":AABB(Vector3(float(bounds[0]),float(nav.height),float(bounds[1])),Vector3(float(bounds[2]),0,float(bounds[3]))),
        "obstacles":obstacles,"source_marker":{"commit":str(config.get("station_sources",{}).get(selected_station_id,config.station_commit)),"path":"metro2/modules/stations/" + selected_station_id + "/" + selected_station_id + ".tscn","anchor":"/PassengerAnchors/PlatformCentre" if selected_station_id == "petrovshchina" else "/"+str(config.spawn_marker),"derivation":"native navigation free_point, then real capsule and floor queries"}})
    candidate.queue_free()
    return checked

func _environment() -> void:
    var data: Dictionary = config.environment
    var environment := Environment.new()
    environment.background_mode = Environment.BG_COLOR
    environment.background_color = Color(float(data.background[0]),float(data.background[1]),float(data.background[2]))
    environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
    environment.ambient_light_color = Color(float(data.ambient_color[0]),float(data.ambient_color[1]),float(data.ambient_color[2]))
    environment.ambient_light_energy = float(data.ambient_energy)
    route_environment = environment
    environment.fog_enabled = true
    environment.fog_density = 0.0
    environment.fog_light_color = Color(0.002,0.003,0.004)
    environment.fog_light_energy = 0.05
    environment.fog_sun_scatter = 0.0
    environment.fog_sky_affect = 1.0
    var node := WorldEnvironment.new()
    node.environment = environment
    world.add_child(node)
    var sun := DirectionalLight3D.new()
    sun.rotation_degrees = Vector3(float(data.sun_degrees[0]),float(data.sun_degrees[1]),float(data.sun_degrees[2]))
    sun.light_energy = float(data.sun_energy)
    sun.light_cull_mask |= preload("res://integration/render_feed_budget.gd").STATION_LIGHT_LAYER
    world.add_child(sun)

func _build_controls() -> void:
    controls = CanvasLayer.new()
    controls.layer = 50
    world.add_child(controls)
    controls.hide()
    joystick = Joystick.new()
    controls.add_child(joystick)
    joystick.axis_changed.connect(func(axis:Vector2):player.stick=axis if playing else Vector2.ZERO)
    return_button = Button.new()
    return_button.text = "В главное меню"
    return_button.custom_minimum_size = Vector2(190,54)
    controls.add_child(return_button)
    return_button.pressed.connect(return_to_menu)
    get_viewport().size_changed.connect(_control_layout)
    pause_menu = preload("res://platforms/android_first_station/pause_menu.gd").new()
    world.add_child(pause_menu)
    pause_menu.initialize(self)
    _control_layout()

func _control_layout() -> void:
    _configure_passenger_fov()
    if not is_instance_valid(joystick): return
    var viewport := get_viewport().get_visible_rect().size
    var safe := DisplayServer.get_display_safe_area()
    var physical := Vector2(DisplayServer.window_get_size())
    var inset := Vector4.ZERO
    if physical.x > 0 and physical.y > 0 and safe.size.x > 0 and safe.size.y > 0:
        var ratio := viewport/physical
        var start := Vector2(safe.position-DisplayServer.window_get_position()).clamp(Vector2.ZERO,physical)
        var end := Vector2(safe.end-DisplayServer.window_get_position()).clamp(Vector2.ZERO,physical)
        inset = Vector4(start.x*ratio.x,start.y*ratio.y,(physical.x-end.x)*ratio.x,(physical.y-end.y)*ratio.y)
    var side: float = clampf((viewport.y-inset.y-inset.w)*0.25,145,220)
    joystick.position = Vector2(inset.x+24,viewport.y-side-inset.w-24)
    joystick.size = Vector2(side,side)
    return_button.position = Vector2(viewport.x-inset.z-214,inset.y+24)
    if is_instance_valid(pause_menu): pause_menu.place_button(Vector2(inset.x+14,inset.y+14))
    if is_instance_valid(route_status):
        route_status.position = Vector2(inset.x+20,viewport.y-inset.w-72)
        route_status.size.x = maxf(120,viewport.x-inset.x-inset.z-40)
    if is_instance_valid(route_hud):
        route_hud.position = Vector2(inset.x+86,inset.y+14)
        route_hud.size.x = maxf(120,viewport.x-inset.x-inset.z-320)

func _unhandled_input(event: InputEvent) -> void:
    if not playing: return
    if route_role=="driver" and is_instance_valid(active_route):
        if event.is_action_pressed("ui_cancel"):
            pause_menu.open()
            get_viewport().set_input_as_handled()
        return
    if event.is_action_pressed("ui_cancel"):
        pause_menu.open()
        get_viewport().set_input_as_handled()
    elif event is InputEventScreenTouch:
        if event.pressed and camera_touch_id == -1 and not joystick.contains_screen_point(event.position): camera_touch_id=event.index
        elif not event.pressed and event.index == camera_touch_id: camera_touch_id=-1
    elif event is InputEventScreenDrag and event.index == camera_touch_id:
        player.look(event.relative)
        get_viewport().set_input_as_handled()
    elif event is InputEventMouseMotion and Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT): player.look(event.relative)

var walk_gate_reason := ""
var _walk_requested_at := Vector3.INF
var _walk_requested_station: WeakRef
var _walk_requested_cell := Vector3i.ZERO
var _walk_requested_urgent := false
var _walk_request_version := 0
var _walk_worker_epoch := 0
var _walk_retry_at := 0

func walking_area_ready(point: Vector3) -> bool:
    walk_gate_reason=""
    if is_instance_valid(active_route) and is_instance_valid(active_route.gangways) and active_route.gangways.covers(point): return true
    if is_instance_valid(consist) and consist.assembled:
        for car in layout.cars:
            var state: Dictionary=car.get_meta("metro_walk_lite_train",{})
            if state.is_empty(): continue
            var local: Vector3 = car.to_local(point)
            if absf(local.x)>=1.10 and absf(local.x)<2.9:
                for portal in state.portals:
                    var door: Dictionary=portal.door
                    if not layout.usable(door) or not Walking.approaches_portal(door,player.global_position,point,float(player.rules.radius)): continue
                    walk_gate_reason=door_crossing_reason(door)
                    return walk_gate_reason.is_empty()
            if (state.bounds as AABB).grow(.20).has_point(local): return true
    var owner:=_walking_station(point)
    if is_instance_valid(owner) and owner!=station and is_instance_valid(active_route) and walking.covers(owner,player.global_position,.0):
        station=owner
        navigation=active_route.navigation_for(owner)
        selected_station_id=str(owner.get("station_id"))
    walk_gate_reason=walking.region_reason(owner,point)
    return walk_gate_reason.is_empty()

func _walking_station(point: Vector3) -> Node3D:
    if is_instance_valid(active_route):
        var actual: Node3D=active_route.station_at_point(point)
        if is_instance_valid(actual): return actual
    return station if is_instance_valid(station) else null

func door_crossing_reason(door: Dictionary) -> String:
    if absf(float(train.speed))>=.05: return "train_not_stopped"
    var reason:=Walking.portal_reason(layout,door)
    if not reason.is_empty() and reason!="door_physics_pending": return reason
    var landing: Vector3=layout.landing(door,.80)
    var owner: Node3D=active_route.selected_platform_owner(layout) if is_instance_valid(active_route) else station
    var area_reason: String=walking.region_reason(owner,landing)
    if area_reason in ["walk_region_building","walk_region_outside_coverage"]:
        request_walk_area(landing,owner)
    if not reason.is_empty(): return reason
    return "" if area_reason.is_empty() else "door_"+area_reason

func prefetch_walk_area(target: Vector3) -> void:
    if not is_instance_valid(player) or not player.active: return
    var aboard: Node3D=player.aboard
    if not is_instance_valid(consist) or not consist.assembled:
        _prefetch_platform(target)
        return
    var active_layout: RefCounted=layout
    if not active_layout.platform_selected:
        if not is_instance_valid(aboard): _prefetch_platform(target)
        return
    var cars: Array=active_layout.cars if not is_instance_valid(aboard) else [aboard]
    var inside_car:=false
    for car in cars:
        var state: Dictionary=car.get_meta("metro_walk_lite_train",{})
        if state.is_empty(): continue
        var local: Vector3=car.to_local(target)
        if absf(local.x)>3.10: continue
        var box: AABB=state.bounds
        if local.z<box.position.z or local.z>box.end.z or absf(local.y-float(state.floor))>.75: continue
        inside_car=inside_car or box.has_point(local)
        for portal in state.portals:
            var door: Dictionary=portal.door
            if not active_layout.usable(door) or not Walking.approaches_portal(door,player.global_position,target,float(player.rules.radius)): continue
            var owner: Node3D=active_route.selected_platform_owner(active_layout) if is_instance_valid(active_route) else station
            if not is_instance_valid(owner): return
            var landing: Vector3=active_layout.landing(door,.80)
            if is_instance_valid(aboard):
                var outward: Vector3=active_layout.outward(door)
                var lead: float=maxf(0.0,(target-landing).dot(outward))
                request_walk_area(landing+outward*lead,owner,false)
            elif not walking.covers(owner,landing,Walking.STEP_MARGIN):
                request_walk_area(landing,owner,false)
            return
    if not is_instance_valid(aboard) and not inside_car: _prefetch_platform(target)

func _prefetch_platform(target: Vector3) -> void:
    if walking.covers(station,target,Walking.PREFETCH_MARGIN): return
    var owner:=_walking_station(target)
    if is_instance_valid(owner): request_walk_area(target,owner,false)

func request_walk_area(target: Vector3=Vector3.INF,owner: Node3D=null,urgent: bool=true) -> void:
    if not is_instance_valid(player): return
    if not target.is_finite(): target=player.global_position+player.velocity*.5
    if not is_instance_valid(owner): owner=_walking_station(target)
    if not is_instance_valid(owner) or not owner.is_inside_tree(): return
    var margin := Walking.STEP_MARGIN if urgent else Walking.PREFETCH_MARGIN
    var reason: String=walking.region_reason(owner,target,margin)
    if reason in ["","station_physics_missing"] or Time.get_ticks_msec()<_walk_retry_at: return
    var cell := Walking.region_cell(owner,target)
    if _walk_requested_station!=null:
        if _walk_requested_urgent and not urgent: return
        if _walk_requested_station.get_ref()==owner and _walk_requested_cell==cell:
            _walk_requested_urgent=_walk_requested_urgent or urgent
            return
    _walk_requested_station=weakref(owner)
    _walk_requested_at=target
    _walk_requested_cell=cell
    _walk_requested_urgent=urgent
    _walk_request_version+=1
    if region_busy: return
    region_busy=true
    call_deferred("_prepare_requested_walk_area",_walk_worker_epoch)

func _prepare_requested_walk_area(epoch: int) -> void:
    while epoch==_walk_worker_epoch and not cancelled and _walk_requested_station!=null:
        var version:=_walk_request_version
        var owner:=_walk_requested_station.get_ref() as Node3D
        var target:=_walk_requested_at
        if not is_instance_valid(owner) or not owner.is_inside_tree(): break
        var margin := Walking.STEP_MARGIN if _walk_requested_urgent else Walking.PREFETCH_MARGIN
        if not walking.covers(owner,target,margin):
            var started:=Time.get_ticks_usec()
            var ready: bool=await walking.prepare_region(owner,target,18.0)
            if epoch!=_walk_worker_epoch: return
            metro_diag.transition_region_work(Time.get_ticks_usec()-started,ready)
            if not ready: _walk_retry_at=Time.get_ticks_msec()+250
        if version==_walk_request_version: break
    if epoch!=_walk_worker_epoch: return
    _walk_requested_at=Vector3.INF
    _walk_requested_station=null
    _walk_requested_urgent=false
    region_busy=false

func walk_block_context(from: Vector3,to: Vector3) -> Dictionary:
    return {"current":walking.region_snapshot(_walking_station(from),from),
        "target":walking.region_snapshot(_walking_station(to),to)}

func release_walk_station(owner: Node3D) -> void:
    if _walk_requested_station!=null and _walk_requested_station.get_ref()==owner:
        _walk_requested_station=null
        _walk_requested_at=Vector3.INF
        _walk_requested_urgent=false
        _walk_request_version+=1
    if station==owner:
        station=null
        navigation=null

func adopt(car: Node3D) -> bool:
    # Native player attachment contract, no timetable or dispatch is activated.
    return is_instance_valid(consist) and layout.cars.has(car)

func _passage(car: Node3D,previous: Vector3,point: Vector3) -> bool:
    for door in layout.doors:
        if door.car!=car or not Walking.matches_portal(door,previous,point,float(player.rules.radius)): continue
        var reason:=door_crossing_reason(door)
        if reason.is_empty():
            player.movement_door_id=int(door.id)
            return true
        player.movement_passage_reason=reason
    return false

func update_car_membership(previous: Vector3) -> void:
    if is_instance_valid(active_route) and active_route.has_method("transfer_between_cars"):
        if active_route.transfer_between_cars(previous): return
    # Same native threshold, carrier and doorway contract as player_interaction;
    # only the optional line dispatcher is absent for this stationary APK.
    if not is_instance_valid(consist): return
    if is_instance_valid(player.aboard):
        var car: Node3D = player.aboard
        var local: Vector3 = car.to_local(player.global_position)
        if absf(local.x)>1.50 and _passage(car,previous,player.global_position):
            player.attach_car(null)
    else:
        for car in layout.cars:
            var state: Dictionary = car.get_meta("metro_walk_lite_train",{})
            if state.is_empty(): continue
            var local: Vector3 = car.to_local(player.global_position)
            var box: AABB = state.bounds
            if absf(local.x)>1.10 or local.z<box.position.z or local.z>box.end.z or absf(local.y-float(state.floor))>0.60: continue
            if _passage(car,previous,player.global_position):
                player.attach_car(car)
            else:
                if player.movement_passage_reason.is_empty(): player.movement_passage_reason="door_threshold_mismatch"
                player.global_position = previous
                player.velocity = Vector3.ZERO
            return

func position_at(z: float) -> Vector3:
    return Vector3(0,navigation.height if is_instance_valid(navigation) else 0.0,z)

func respawn(_message: String) -> void:
    if recovering or not playing: return
    recovering = true
    player.active = false
    joystick.reset()
    var proof: Dictionary = await _safe_spawn()
    if proof.ready and playing:
        player.spawn_at(proof.native_spawn_anchor)
        if player.get_parent()!=world: player.reparent(world,true)
    else:
        diagnostic = "Не удалось подтвердить безопасное восстановление"
        await return_to_menu()
    recovering = false

func _cancel_load() -> void:
    cancelled = true

func _fail(reason: String) -> void:
    metro_diag.event("failure", {"reason":reason})
    diagnostic = reason
    menu.world_load_failed(reason)
    _discard()

func _discard() -> void:
    if _discarding: return
    _discarding = true
    cancelled = true
    _walk_requested_station=null
    _walk_requested_at=Vector3.INF
    _walk_requested_urgent=false
    _walk_request_version+=1
    _walk_worker_epoch+=1
    _walk_retry_at=0
    if is_instance_valid(menu) and menu._presentation.return_requested.is_connected(_cancel_load):
        menu._presentation.return_requested.disconnect(_cancel_load)
    if is_instance_valid(active_route): await active_route.shutdown()
    active_route = null
    if is_instance_valid(world):
        world.get_parent().remove_child(world)
        world.queue_free()
    consist = null
    world = null
    station = null
    player = null
    controls = null
    pause_menu = null
    camera = null
    route_environment = null
    native_connections.clear()
    walking = Walking.new()
    navigation = Navigation.new()
    region_busy = false
    await get_tree().process_frame
    loading = false
    _discarding = false
    metro_diag.route_released()

func return_to_menu() -> void:
    if not playing: return
    playing = false
    if is_instance_valid(pause_menu): pause_menu.resume()
    player.active = false
    joystick.reset()
    camera_touch_id = -1
    await _discard()
    menu.process_mode = Node.PROCESS_MODE_INHERIT
    menu._canvas.show()
    menu._return_from_loading()
    await menu._show_screen("mode")

func _station_mirror_view(viewer: Camera3D) -> String:
    if not playing or application_backgrounded: return ""
    if route_role=="driver":
        return "driver" if is_instance_valid(consist) and consist._uses_driver_mirror(viewer) else ""
    if not is_instance_valid(player) or not player.active: return ""
    if is_instance_valid(consist):
        return "passenger" if viewer==consist.camera and consist.camera_mode=="walk" else ""
    return "passenger" if viewer.get_parent()==player.eye else ""

func set_menu_render_paused(paused: bool) -> void:
    _menu_render_paused=paused
    _sync_world_render_pause()

func _sync_world_render_pause() -> void:
    var suspended := _menu_render_paused or application_backgrounded
    if suspended==_world_render_suspended or not is_inside_tree(): return
    var view := get_viewport()
    if suspended: _prior_disable_3d=view.disable_3d
    view.disable_3d=suspended or _prior_disable_3d
    Feeds.set_suspended(view,suspended)
    _world_render_suspended=suspended

func _notification(what: int) -> void:
    if OS.has_feature("android") and (what==NOTIFICATION_APPLICATION_PAUSED or what==NOTIFICATION_APPLICATION_RESUMED):
        var background := what==NOTIFICATION_APPLICATION_PAUSED
        if application_backgrounded==background: return
        application_backgrounded=background
        var tree := get_tree()
        if tree==null: return
        _sync_world_render_pause()
        if is_instance_valid(active_route) and is_instance_valid(active_route.loader):
            active_route.loader.set_suspended(background)
        if background:
            _application_owns_pause=not tree.paused
            if _application_owns_pause: tree.paused=true
        elif _application_owns_pause:
            tree.paused=false
            _application_owns_pause=false
    elif what == NOTIFICATION_WM_GO_BACK_REQUEST:
        if playing and is_instance_valid(pause_menu): pause_menu.toggle()
        elif loading:
            cancelled = true
            menu._return_from_loading()



func notice(message: String) -> void:
    if is_instance_valid(route_status): route_status.text = message

func _launch_route(selected: Dictionary) -> void:
    if loading or playing or _discarding: return
    metro_diag.session_start(selected)
    var mode: String = str(selected.get("mode",""))
    var place: String = str(selected.get("place_id",""))
    if not ((mode=="driver" and place in ["malinovka","depot_malinovka"]) or (mode=="passenger" and place in connected_stations)):
        menu.world_load_failed("Подключены: Машинист → Депо Малиновка; Пассажир → станции текущей конфигурации")
        return
    route_role = mode
    selected_start_index = connected_stations.find(place) if mode=="passenger" else 0
    driver_seated = mode=="driver"
    loading = true
    cancelled = false
    diagnostic = ""
    menu._presentation.return_requested.connect(_cancel_load,CONNECT_ONE_SHOT)
    menu.world_load_progress(0,8,"Проверка локальных ресурсов маршрута")
    active_route = preload("res://platforms/android_first_station/route_world.gd").new()
    world = active_route
    add_child(world)
    var result: Dictionary = await active_route.initialize(self)
    if not result.ready:
        _fail(str(result.get("error")))
        return
    _environment()
    if mode=="driver":
        menu.world_load_progress(1,8,"Электродепо Малиновка и штатный выезд")
        var depot: Dictionary = await active_route.loader.load_module("depot_malinovka",world,"scene")
        if not depot.ready:
            _fail(str(depot.get("error")))
            return
        active_route.tokens.depot_malinovka = str(depot.release.owner_token)
    var deadline: int = 0
    if mode=="passenger":
        selected_station_id = connected_stations[selected_start_index]
        menu.world_load_progress(2,8,"Станция "+selected_station_id+" и соединительные модули")
        active_route.streamer.set_startup_target(selected_start_index)
        deadline = Time.get_ticks_msec()+180000
        while not active_route.streamer.is_service_ready(selected_start_index):
            if cancelled:
                await _discard()
                return
            if active_route.streamer.state(selected_start_index)==active_route.streamer.State.FAILED or Time.get_ticks_msec()>deadline:
                _fail("STATION_LOAD_FAILED: "+selected_station_id+" "+active_route.streamer.station_error(selected_start_index))
                return
            await get_tree().process_frame
        station = active_route.station_instance(selected_start_index)
        navigation = active_route.navigation_for(station)
    menu.world_load_progress(3,8,"Полный V106 и штатная кабина")
    var loaded: Dictionary = await active_route.loader.load_module("v106",world,"scene")
    if not loaded.ready:
        _fail(str(loaded.get("error")))
        return
    metro_diag.event("train_loaded")
    consist = loaded.instance
    active_route.train = consist
    if not consist.info_binding.initialize_audio():
        _fail("ROUTE_ANNOUNCER_RESOURCES_NOT_READY")
        return
    metro_diag.event("passenger_connect_begin")
    if not await active_route.connect_passengers():
        _fail("NATIVE_LINE_PASSENGERS_NOT_READY")
        return
    player = Player.new()
    world.add_child(player)
    player.initialize(self,rules.walking,true)
    camera = _make_passenger_camera()
    consist.door_system.request_close()
    if mode=="passenger": consist.train.hide() # No appearance at the platform before the native hidden arrival.
    if not await walking.prepare_train(self):
        _fail("NATIVE_TRAIN_WALKING_FAILED")
        return
    if not await active_route.prepare_gangways():
        _fail(str(active_route.gangways.error_message))
        return
    menu.world_load_progress(4,8,"Потоковые секции тоннеля")
    var tunnel: Dictionary = await active_route.loader.load_module("tunnels",world,"scene")
    if not tunnel.ready:
        _fail(str(tunnel.get("error")))
        return
    deadline = Time.get_ticks_msec()+180000
    while not tunnel.instance.base_ready:
        if cancelled:
            await _discard()
            return
        if Time.get_ticks_msec()>deadline:
            _fail("TUNNEL_BASE_PREPARATION_TIMED_OUT")
            return
        await get_tree().process_frame
    menu.world_load_progress(5,8,"Безопасное размещение и управление")
    if mode=="passenger":
        var spawn: Dictionary = await _safe_spawn()
        if not spawn.ready:
            _fail(str(spawn.get("error")))
            return
        player.spawn_at(spawn.native_spawn_anchor)
        player.yaw = spawn.transform.basis.get_euler().y
        player.pitch = spawn.transform.basis.get_euler().x
        player._eye_pose()
        player.active = false
    else:
        player.active = false
        player.capsule.set_deferred("disabled",true)
        camera = consist.camera
        consist._set_camera_mode("cabin")
    _build_controls()
    route_status = Label.new()
    # Keep route messages below the native cab HUD; the top-left area belongs to speed and controls.
    route_status.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
    route_status.position = Vector2(20,-72)
    route_status.mouse_filter = Control.MOUSE_FILTER_IGNORE
    route_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    route_status.add_theme_font_size_override("font_size",16)
    controls.add_child(route_status)
    _build_route_hud()
    _control_layout()
    if mode=="driver": joystick.hide()
    active_route.streamer.register_player(player)
    menu.world_load_progress(6,8,"Подключение движения и смены ролей ТЗ67")
    active_route.streamer.refresh()
    var session := preload("res://platforms/android_first_station/route_session.gd").new()
    world.add_child(session)
    var session_ready: Dictionary = session.initialize_route(active_route)
    if not session_ready.ready:
        _fail(str(session_ready.get("error","TZ67_SESSION_NOT_READY")))
        return
    menu.world_load_progress(7,8,"Передача управления")
    await menu.world_load_finished()
    if cancelled:
        await _discard()
        return
    if menu._presentation.return_requested.is_connected(_cancel_load): menu._presentation.return_requested.disconnect(_cancel_load)
    menu.process_mode = Node.PROCESS_MODE_DISABLED
    menu._canvas.hide()
    controls.show()
    if mode=="driver": consist._ui_layer.show()
    camera.make_current()
    playing = true
    loading = false
    player.active = mode=="passenger"
    active_route.ready_for_service = true
    if not session.start_route():
        _fail(session.last_error)
        return
    consist.service_ready = not session.virtual_wait
    notice("Депо Малиновка → Малиновка ↔ Петровщина ↔ Михалово" if mode=="driver" else "Ожидайте состав на выбранной платформе · встречное прибытие через 30 с после ухода из видимости")

func _build_route_hud() -> void:
    route_hud = VBoxContainer.new()
    route_hud.mouse_filter = Control.MOUSE_FILTER_IGNORE
    route_hud.add_theme_constant_override("separation",4)
    controls.add_child(route_hud)
    route_speed = Label.new()
    route_speed.add_theme_font_size_override("font_size",22)
    route_hud.add_child(route_speed)
    route_location = Label.new()
    route_location.add_theme_font_size_override("font_size",16)
    route_location.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    route_hud.add_child(route_location)

func _process(_delta: float) -> void:
    if not playing or not is_instance_valid(active_route) or not is_instance_valid(route_hud): return
    _update_tunnel_fade(_delta)
    route_speed.text = "%.0f км/ч" % (absf(consist.speed)*3.6)
    var depot_complete: bool=route_role=="driver" and int(consist.trip_direction)<0 and absf(consist.speed)<.05 and float(consist.distance)>=float(active_route.layout.depot_train_root_z)-.8
    if is_instance_valid(return_button): return_button.text="Выход в главное меню" if depot_complete else "В главное меню"
    var info: Dictionary = consist.info_binding.passenger_information()
    route_location.text = "%s\n→ %s" % [str(info.get("current_station","")),str(info.get("next_station",""))]

func _make_passenger_camera() -> Camera3D:
    var view := Camera3D.new()
    view.name = "PassengerGameCamera"
    view.set_meta("tz98_native_fov",view.fov)
    view.set_meta("tz98_native_aspect",view.keep_aspect)
    player.eye.add_child(view)
    _configure_passenger_fov()
    return view

func _configure_passenger_fov() -> void:
    if not is_instance_valid(player) or not is_instance_valid(player.eye): return
    var view := player.eye.get_node_or_null("PassengerGameCamera") as Camera3D
    if view==null: return
    var bounds := get_viewport().get_visible_rect().size
    if bounds.y<=0: return
    var native_fov: float = float(view.get_meta("tz98_native_fov"))
    var horizontal: float = native_fov
    if int(view.get_meta("tz98_native_aspect"))==Camera3D.KEEP_HEIGHT:
        horizontal = rad_to_deg(2.0*atan(tan(deg_to_rad(native_fov)*0.5)*bounds.x/bounds.y))
    view.keep_aspect = Camera3D.KEEP_WIDTH
    view.fov = clampf(horizontal-6.0,1.0,179.0)

func _update_tunnel_fade(delta: float) -> void:
    if route_environment==null or not is_instance_valid(active_route): return
    var view := get_viewport().get_camera_3d()
    if view==null: return
    var z: float = view.global_position.z
    var in_tunnel: bool = z<=active_route.path.upper_z and z>=active_route.path.lower_z and not active_route.path.in_station(z)
    # Native non-volumetric Godot fog. Near geometry remains lit; the existing
    # stream's distant appearance boundary fades into black, without a cap mesh.
    var target: float = 0.035 if in_tunnel else 0.0
    route_environment.fog_density = move_toward(route_environment.fog_density,target,maxf(0.0,delta)*0.05)
    var background: Array = config.environment.background
    var original := Color(float(background[0]),float(background[1]),float(background[2]))
    route_environment.background_color = original.lerp(Color(0.002,0.003,0.004),route_environment.fog_density/0.035)

# Native TZ67 passenger/door facade over the existing Android layout and actual
# prepared navigation. No NPC controller, agents or virtual passenger queues.
var _platforms: Dictionary:
    get: return active_route.crowd._platforms if is_instance_valid(active_route) and is_instance_valid(active_route.crowd) else (active_route.platform_data if is_instance_valid(active_route) else {})

func platform_ready(index: int) -> bool:
    return is_instance_valid(active_route) and active_route.streamer.is_service_ready(index) and active_route.platform_data.has(index) and (not is_instance_valid(active_route.crowd) or active_route.crowd.platform_ready(index))

func platform_spawn_ready(index: int) -> bool:
    return platform_ready(index)

func doors_clear() -> bool:
    if not is_instance_valid(active_route): return false
    if is_instance_valid(active_route.crowd) and is_instance_valid(active_route.gameplay) and int(consist.trip_direction)<0 and absf(consist.speed)<.05 and active_route.gameplay.station_at_train()==0 and not active_route.crowd.terminal_clear(): return false
    return active_route.doorways_clear() and (not is_instance_valid(active_route.crowd) or active_route.crowd.doors_clear())

func complete() -> bool:
    return doors_clear() and (not is_instance_valid(active_route.crowd) or active_route.crowd.complete())

func can_unload_platform(index: int) -> bool:
    return not is_instance_valid(active_route) or (active_route.streamer.player_station_index()!=index and (not is_instance_valid(active_route.duty) or active_route.duty.duty.can_unload(index)) and (not is_instance_valid(active_route.crowd) or active_route.crowd.can_unload_platform(index)))

func open_boarding_window() -> void:
    metro_diag.event("boarding_open")
    if is_instance_valid(active_route.crowd): active_route.crowd.open_boarding_window()

func close_boarding_window() -> void:
    if not is_instance_valid(active_route) or not is_instance_valid(active_route.crowd): return
    if not active_route.crowd._dispatch_closing: metro_diag.event("boarding_close")
    active_route.crowd.close_boarding_window()

func exchange_block_reason() -> String:
    if is_instance_valid(active_route) and is_instance_valid(active_route.crowd):
        return active_route.crowd.exchange_block_reason()
    return ""

func has_exchange_fault() -> bool:
    return is_instance_valid(active_route) and is_instance_valid(active_route.crowd) and active_route.crowd.has_exchange_fault()

func retry_exchange_clearance() -> void:
    if is_instance_valid(active_route) and is_instance_valid(active_route.crowd):
        active_route.crowd.retry_exchange_clearance()

func departure_exchange_pending() -> bool:
    return is_instance_valid(active_route.crowd) and active_route.crowd.departure_exchange_pending()

func retire_virtual_service() -> void:
    if is_instance_valid(active_route.crowd): active_route.crowd.retire_virtual_service()
    if is_instance_valid(consist): consist.layout.platform_selected = false

func update_service(_record: Dictionary,_speed: float,_acceleration: float) -> void:
    if is_instance_valid(active_route.crowd):
        active_route.crowd.update_service(_record,_speed,_acceleration)

func _native_profiled_platform_navigation() -> Dictionary:
    var marker: Node3D = _station_spawn_marker()
    if marker==null: return {}
    var center: Vector3 = station.to_local(marker.global_position)
    var envelope := AABB()
    var found := false
    var proof: Dictionary = {}
    for child in station.find_children("*","CollisionShape3D",true,false):
        if child.disabled or child.shape==null or child.get_parent().has_meta("metro_native_walk"): continue
        var local_box := AABB()
        if child.shape is BoxShape3D:
            local_box = AABB(-child.shape.size*0.5,child.shape.size)
        elif child.shape is ConcavePolygonShape3D:
            var faces: PackedVector3Array = child.shape.get_faces()
            if faces.is_empty(): continue
            local_box = AABB(faces[0],Vector3.ZERO)
            for vertex in faces: local_box = local_box.expand(vertex)
        else: continue
        var pose: Transform3D = station.global_transform.affine_inverse()*child.global_transform
        var box: AABB = pose*local_box
        if box.size.x<0.7 or box.size.z<1.0 or box.size.y>0.4 or absf(box.end.y-center.y)>0.12: continue
        envelope = envelope.merge(box) if found else box
        found = true
        if proof.is_empty() or box.size.x*box.size.z>float(proof.get("area",0)):
            proof = {"kind":"native_static","label":"existing_physical_trimesh" if child.shape is ConcavePolygonShape3D else "existing_physical_box",
                "size":Walking.array3(box.size),"pose":Walking.encode(Transform3D(Basis.IDENTITY,box.get_center())),
                "bounds":[Walking.array3(box.position),Walking.array3(box.size)],
                "native_active":true,"area":box.size.x*box.size.z,"source_node":str(station.get_path_to(child))}
    if not found: return {}
    var margin := 0.35
    return {"height":center.y,"area":[envelope.position.x,envelope.position.z,envelope.size.x,envelope.size.z],
        "walk":[envelope.position.x+margin,envelope.position.z+margin,envelope.size.x-2.0*margin,envelope.size.z-2.0*margin],
        "obstacles":[],"native_slab_record":proof}

func platform_error(index: int) -> String:
    return active_route.crowd.platform_error(index) if is_instance_valid(active_route) and is_instance_valid(active_route.crowd) else ""

func platform_navigation_ready(index: int) -> bool:
    return is_instance_valid(active_route) and active_route.platform_data.has(index) and is_instance_valid(active_route.station_instance(index))

func retry_platform(index: int) -> void:
    if is_instance_valid(active_route) and is_instance_valid(active_route.crowd): active_route.crowd.retry_platform(index)

