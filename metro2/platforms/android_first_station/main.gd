extends Node3D
## A station-only host for native PlayerController; no train, NPC or route owner.
const Player = preload("res://modules/gameplay/player_controller.gd")
const Walking = preload("res://modules/gameplay/walk_lite.gd")
const Navigation = preload("res://scripts/passengers/passenger_navigation.gd")
const Validator = preload("res://integration/safe_spawn_validator.gd")
const Joystick = preload("res://viewers/flight_joystick.gd")
const Startup = preload("res://platforms/android_first_station/startup.gd")
const RouteTunnel = preload("res://platforms/android_first_station/route_tunnel.gd")
const MENU := "res://modules/startup_main_menu/startup_main_menu.tscn"
var config: Dictionary
var menu: Node3D
var world: Node3D
var station: Node3D
var selected_station_id := "malinovka"
var next_station: Node3D
var interstation_tunnel: Node3D
var player: CharacterBody3D
var camera: Camera3D
var walking: RefCounted = Walking.new()
var navigation: RefCounted = Navigation.new()
var validator: RefCounted = Validator.new()
var rules: Dictionary
var controls: CanvasLayer
var joystick: Control
var return_button: Button
var camera_touch_id := -1
var playing := false
var loading := false
var region_busy := false
var recovering := false
var cancelled := false
var diagnostic := ""
# Existing walking interfaces scoped to one stationary, real consist.
var consist: Node3D
var train: Node:
    get: return consist if is_instance_valid(consist) else self
var passengers: Node:
    get: return self
var layout: RefCounted:
    get: return consist.layout if is_instance_valid(consist) else null
var timetable: Node:
    get: return self
var line: Node:
    get: return self
var path: Node:
    get: return self
var interaction: Node:
    get: return self
var driver_seated := false
var camera_mode := "walk"

func _ready() -> void:
    get_tree().quit_on_go_back = false
    get_window().content_scale_aspect = Window.CONTENT_SCALE_ASPECT_EXPAND
    get_window().content_scale_mode = Window.CONTENT_SCALE_MODE_CANVAS_ITEMS
    config = JSON.parse_string(FileAccess.get_file_as_string("res://platforms/android_first_station/contract.json"))
    rules = JSON.parse_string(FileAccess.get_file_as_string("res://modules/gameplay/gameplay_rules.json"))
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
        # Route assembly uses real authored station sockets. The next station
        # is placed beyond the first station rather than on top of it.
        var next_scene := load("res://modules/stations/petrovshchina/petrovshchina.tscn") as PackedScene
        if next_scene == null:
            _fail("PETROVSHCHINA_ROUTE_RESOURCE_UNAVAILABLE")
            return
        next_station = next_scene.instantiate() as Node3D
        world.add_child(next_station)
        var departure := station.get_node_or_null("Connections/Entry") as Marker3D
        var arrival := next_station.get_node_or_null("Connections/Exit") as Marker3D
        if departure == null or arrival == null:
            _fail("ROUTE_AUTHORED_TRACK_SOCKETS_MISSING")
            return
        # Train travels toward increasing Z from Malinovka to Petrovshchina.
        # 800 m between socket centres; actual distance is kept in metadata.
        var spacing := 800.0
        next_station.position = departure.global_position + Vector3(0,0,spacing) - arrival.position
        var from_z := departure.global_position.z
        var to_z := arrival.global_position.z
        if absf(to_z - from_z - spacing) > 0.01:
            _fail("ROUTE_STATION_SOCKET_ALIGNMENT_FAILED")
            return
        next_station.set_meta("metro_route_from", "malinovka")
        next_station.set_meta("metro_route_distance_m", spacing)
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
    player = Player.new()
    world.add_child(player)
    player.initialize(self,rules.walking)
    camera = Camera3D.new()
    player.eye.add_child(camera)
    if selected_station_id == "malinovka" and is_instance_valid(next_station) and is_instance_valid(consist):
        var from_socket := station.get_node_or_null("Connections/Entry") as Marker3D
        var to_socket := next_station.get_node_or_null("Connections/Exit") as Marker3D
        if from_socket == null or to_socket == null:
            _fail("ROUTE_TUNNEL_SOCKETS_MISSING")
            return
        interstation_tunnel = RouteTunnel.new()
        interstation_tunnel.name = "MalinovkaPetrovshchinaTunnel"
        interstation_tunnel.center_x = from_socket.global_position.x
        world.add_child(interstation_tunnel)
        interstation_tunnel.set_route_limits(from_socket.global_position.z + 16.0, to_socket.global_position.z - 16.0)
        interstation_tunnel.configure(consist, AABB(Vector3(-2,-2,-85), Vector3(4,5,170)), camera)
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

func _native_platform_navigation() -> Dictionary:
    var marker: Node3D = station.get_node_or_null(str(config.spawn_marker)) as Node3D
    if marker == null:
        return {}
    var center: Vector3 = station.to_local(marker.global_position)
    var best: Dictionary = {}
    var best_area := 0.0
    for node in station.find_children("ArchitectureCollision", "StaticBody3D", true, false):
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
            best = {"height": top,
                "area": [box.position.x, box.position.z, box.size.x, box.size.z],
                "walk": [box.position.x + margin, box.position.z + margin,
                    box.size.x - 2.0 * margin, box.size.z - 2.0 * margin],
                "obstacles": [], "native_slab_record": slab_record}
    return best

func _safe_spawn() -> Dictionary:
    var authored: Node3D = station.get_node_or_null(str(config.spawn_marker)) as Node3D
    if authored == null: return {"ready":false,"error":{"code":"SPAWN_SOURCE_MARKER_MISSING"}}
    var point: Vector3 = navigation.free_point(authored.global_position)
    if not point.is_finite() or not await walking.prepare_region(station,point,18.0):
        return {"ready":false,"error":{"code":"SPAWN_WALKING_AREA_UNAVAILABLE"}}
    var candidate := Marker3D.new()
    station.add_child(candidate)
    candidate.global_transform = Transform3D(authored.global_basis,point)
    var nav: Dictionary = station.get_meta("metro_walk_lite_data").navigation
    var bounds: Array = nav.walk
    var obstacles: Array = []
    for box in nav.obstacles: obstacles.append(Rect2(float(box[0]),float(box[1]),float(box[2]),float(box[3])))
    var checked: Dictionary = await validator.validate_player({"module_id":selected_station_id,"spawn_type":"player_passenger",
        "owner":station,"marker":candidate,"player":player,"look_basis":candidate.global_basis,
        "local_bounds":AABB(Vector3(float(bounds[0]),float(nav.height),float(bounds[1])),Vector3(float(bounds[2]),0,float(bounds[3]))),
        "obstacles":obstacles,"source_marker":{"commit":str(config.station_commit) if selected_station_id == "malinovka" else "android-petrovshchina-source","path":"metro2/modules/stations/" + selected_station_id + "/" + selected_station_id + ".tscn","anchor":"/"+str(config.spawn_marker),"derivation":"native navigation free_point, then real capsule and floor queries"}})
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
    var node := WorldEnvironment.new()
    node.environment = environment
    world.add_child(node)
    var sun := DirectionalLight3D.new()
    sun.rotation_degrees = Vector3(float(data.sun_degrees[0]),float(data.sun_degrees[1]),float(data.sun_degrees[2]))
    sun.light_energy = float(data.sun_energy)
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
    _control_layout()

func _control_layout() -> void:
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

func _unhandled_input(event: InputEvent) -> void:
    if not playing: return
    if event.is_action_pressed("ui_cancel"):
        return_to_menu()
        get_viewport().set_input_as_handled()
    elif event is InputEventScreenTouch:
        if event.pressed and camera_touch_id == -1 and not joystick.contains_screen_point(event.position): camera_touch_id=event.index
        elif not event.pressed and event.index == camera_touch_id: camera_touch_id=-1
    elif event is InputEventScreenDrag and event.index == camera_touch_id:
        player.look(event.relative)
        get_viewport().set_input_as_handled()
    elif event is InputEventMouseMotion and Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT): player.look(event.relative)

func walking_area_ready(point: Vector3) -> bool:
    if is_instance_valid(consist) and consist.assembled:
        for car in layout.cars:
            var state: Dictionary = car.get_meta("metro_walk_lite_train",{})
            if state.is_empty(): continue
            var local: Vector3 = car.to_local(point)
            var box: AABB = state.bounds
            if box.grow(0.20).has_point(local): return true
            for door in layout.doors:
                if door.car==car and layout.usable(door) and absf(local.z-door.marker.position.z)<0.70 and absf(local.y-door.marker.position.y)<0.65 and absf(local.x)<2.9:
                    if not walking.covers(station,layout.landing(door,0.80),0.5):
                        request_walk_area()
                        return false
                    return true
    return is_instance_valid(station) and walking.covers(station,point)

func request_walk_area() -> void:
    if region_busy or not is_instance_valid(player): return
    region_busy = true
    await walking.prepare_region(station,player.global_position+player.velocity*0.5,18.0)
    region_busy = false

func adopt(car: Node3D) -> bool:
    # Native player attachment contract, no timetable or dispatch is activated.
    return is_instance_valid(consist) and layout.cars.has(car)

func _passage(car: Node3D, previous: Vector3, point: Vector3) -> bool:
    var a: Vector3 = car.to_local(previous)
    var b: Vector3 = car.to_local(point)
    for door in layout.doors:
        if door.car!=car or not layout.platform_selected or not layout.usable(door): continue
        var p: Vector3 = door.marker.position
        if absf(b.z-p.z)>0.70 or absf(b.y-p.y)>0.60: continue
        if signf(b.x)!=float(door.side) or maxf(absf(a.x),absf(b.x))<1.10: continue
        var landing: Vector3 = layout.landing(door,0.80)
        if walking.covers(station,landing,0.5) and navigation.clear_segment(landing,layout.landing(door)):
            return true
    return false

func update_car_membership(previous: Vector3) -> void:
    # Same native threshold, carrier and doorway contract as player_interaction;
    # only the optional line dispatcher is absent for this stationary APK.
    if not is_instance_valid(consist): return
    if is_instance_valid(player.aboard):
        var car: Node3D = player.aboard
        var local: Vector3 = car.to_local(player.global_position)
        if absf(local.x)>1.50 and _passage(car,previous,player.global_position):
            player.attach_car(null)
            player.reparent(world,true)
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
                player.global_position = previous
                player.velocity = Vector3.ZERO
            return

func position_at(z: float) -> Vector3:
    return Vector3(0,navigation.height,z) # Actual platform floor, only for the native fall guard.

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
    diagnostic = reason
    menu.world_load_failed(reason)
    _discard()

func _discard() -> void:
    if is_instance_valid(world):
        world.get_parent().remove_child(world)
        world.queue_free()
    consist = null
    next_station = null
    interstation_tunnel = null
    world = null
    station = null
    player = null
    controls = null
    region_busy = false
    loading = false
    await get_tree().process_frame

func return_to_menu() -> void:
    if not playing: return
    playing = false
    player.active = false
    joystick.reset()
    camera_touch_id = -1
    await _discard()
    menu.process_mode = Node.PROCESS_MODE_INHERIT
    menu._canvas.show()
    menu._return_from_loading()
    await menu._show_screen("mode")

func _notification(what: int) -> void:
    if what == NOTIFICATION_WM_GO_BACK_REQUEST:
        if playing: return_to_menu()
        elif loading:
            cancelled = true
            menu._return_from_loading()

