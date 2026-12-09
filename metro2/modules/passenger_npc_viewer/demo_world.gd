extends "res://scripts/passengers/passenger_manager.gd"
signal load_progress(message: String)
## Preview host only; the original Agent, Behaviour, Boarding and Layout do the work.
const Officer = preload("res://scripts/passengers/station_duty_officer.gd")
const Duty = preload("res://scripts/passengers/station_duty_service.gd")
const Core = preload("res://modules/core_gameplay/game_session_manager.gd")
const Doors = preload("res://scripts/v33_door_controller.gd")
var duty = Duty.new()
var core: Node
var hud: CanvasLayer
var dummy: Node3D
var train_root: Node3D
var station_root: Node3D
var environment_root: Node3D
var zone: String = "Площадка"
var selected: Dictionary = {}
var occupied: bool = false
var clip_mode: bool = false
var scenario: String = "Ожидание"
var load_token: int = 0
var error_message: String = ""
var looping: bool = true
var _original_animation_loops: Dictionary = {}
var _path_leg: int = 0
var _walk_route: Array[Vector3] = []
var _hold: float = 0
var _duty_cycle: bool = false
var _duty_departed: bool = false
var _departure_started: bool = false
var _demo_bounds: AABB
var _debug_clock: float = 0
var _debug_node: MeshInstance3D
var marker_root: Node3D
var diagnostic_markers: bool = false
var diagnostic_skeleton: bool = false
var preview_pack_loader: Node
var environment_ready: bool = false

func _ready() -> void:
    initialize_preview()

func initialize_preview() -> void:
    if is_instance_valid(environment_root): return
    set_physics_process(false)
    duty.configure(self)
    environment_root = Node3D.new()
    add_child(environment_root)
    marker_root = Node3D.new()
    add_child(marker_root)
    navigation.platform = Rect2(-8,-9,16,18)
    navigation.platform_area = navigation.platform
    navigation.height = 0

func _local_animations(actor: Node3D) -> void:
    var player: AnimationPlayer = actor.animation.player
    if player==null: return
    # Agent.setup has already connected the imported player's libraries and
    # evaluated Idle. Keep that working playback graph intact: no duplication,
    # remove/add-library cycle, cache rebuild, replay or second seek on startup.
    for library in player.get_animation_library_list():
        var source: AnimationLibrary = player.get_animation_library(library)
        for clip in source.get_animation_list():
            var animation: Animation = source.get_animation(clip)
            var key: int = animation.get_instance_id()
            if not _original_animation_loops.has(key):
                _original_animation_loops[key] = {"animation":animation,"mode":animation.loop_mode}
    player.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
    player.speed_scale = 1.0
    actor.set_process(false)
    for child in actor.get_children():
        if child.has_method("_arm"): child.set_process(false)

func _spawn_checkpoint(message: String, token: int) -> bool:
    if token!=load_token or not is_inside_tree(): return false
    load_progress.emit(message)
    # Both the status and the new scene must reach the renderer between stages.
    # This is deliberately the single-thread WEB path, without a threaded-loader
    # dependency wait or a second actor/controller implementation.
    await get_tree().process_frame
    if token!=load_token or not is_inside_tree(): return false
    await get_tree().process_frame
    return token==load_token and is_inside_tree()

func spawn_actor(entry: Dictionary, point: Vector3, number: int = 0) -> Node3D:
    var token: int = load_token
    var path: String = str(entry.get("resource",""))
    var title: String = str(entry.get("name",path))
    if not await _spawn_checkpoint("Чтение ресурса: "+title,token): return null
    if not ResourceLoader.exists(path):
        error_message = "Ресурс отсутствует: "+path
        return null
    var actor: Node3D
    var scene: PackedScene = spawner.cache.get(path) as PackedScene
    if scene==null:
        if not is_instance_valid(preview_pack_loader):
            error_message="Загрузчик ресурсов NPC не подключён"
            return null
        scene=await preview_pack_loader.prepare_model_resource(path,self,func(): return token==load_token)
        if token!=load_token or not is_inside_tree(): return null
        if scene==null:
            error_message=preview_pack_loader.error_message
            return null
        spawner.cache[path]=scene
    if str(entry.get("role",""))=="officer":
        if not await _spawn_checkpoint("Создание служебного NPC: "+title,token): return null
        actor = Officer.new()
        add_child(actor)
        actor.initialize_duty("uruchye")
        preload("res://modules/passenger_npc_viewer/pilotka.gd").apply(actor.visual)
    else:
        # Keep the actual imported PackedScene and reuse it for a group instead
        # of repeatedly resolving the same model and dependencies.
        if scene==null or not scene.can_instantiate():
            error_message = "Не удалось загрузить модель: "+path
            return null
        if not await _spawn_checkpoint("Создание модели: "+title,token): return null
        actor = Spawner.Agent.new()
        add_child(actor)
        actor.set_process(false)
        # Reuse the game's complete setup: skeleton, animator and behaviour.
        actor.set_meta("passenger_model",path.get_file())
        actor.set_meta("passenger_child",path.get_file().begins_with("boy-") or path.get_file().begins_with("girl-"))
        actor.setup(scene,number)
        actor.group_id=int(number/2) if number%6<2 else -1
    if not is_instance_valid(actor.visual):
        actor.queue_free()
        error_message = "Модель не создала визуальный узел: "+path
        return null
    actor.navigation = navigation
    actor.position = point
    actor.wants_board = false
    actor.set_process(false)
    for child in actor.get_children():
        if child.has_method("_arm"): child.set_process(false)
    if not await _spawn_checkpoint("Подключение анимаций: "+title,token): return null
    _local_animations(actor)
    if not await _spawn_checkpoint("Подготовка отображения: "+title,token): return null
    agents.append(actor)
    return actor

func _box(size: Vector3, point: Vector3, color: Color) -> MeshInstance3D:
    var material: StandardMaterial3D = StandardMaterial3D.new()
    material.albedo_color = color
    material.roughness = .85
    var mesh: BoxMesh = BoxMesh.new()
    mesh.size = size
    var node: MeshInstance3D = MeshInstance3D.new()
    node.mesh = mesh
    node.material_override = material
    node.position = point
    environment_root.add_child(node)
    return node

func clear_actors() -> void:
    # Reusing the environment must not retain every previously inspected
    # actor's animation resources through this temporary loop-state map.
    for entry in _original_animation_loops.values():
        var animation: Animation=entry.animation
        if is_instance_valid(animation): animation.loop_mode=entry.mode
    _original_animation_loops.clear()
    for actor in agents:
        if is_instance_valid(actor): actor.queue_free()
    agents.clear()
    if is_instance_valid(dummy): dummy.queue_free()
    dummy = null

func clips(actor: Node3D) -> Dictionary:
    var result: Dictionary = {}
    if actor==null or actor.animation.player==null: return result
    for name in actor.animation.player.get_animation_list(): result[str(name).get_slice("/",str(name).get_slice_count("/")-1)] = str(name)
    return result

func preview_actors() -> Array:
    return [primary()] if zone=="Дежурная" and primary()!=null else agents

func set_clip(clip: String) -> bool:
    if preview_actors().is_empty(): error_message="Персонаж не подключён";return false
    for actor in preview_actors():
        if not clips(actor).has(clip): error_message = "Анимация отсутствует: "+clip;return false
    clip_mode = true
    scenario = clip
    for actor in preview_actors():
        if actor.skeleton!=null: actor.skeleton.clear_bones_global_pose_override()
        actor.animation.current = ""
        var behaviour: Node = actor.get_node_or_null("CalmPassengerActivities")
        if behaviour!=null:
            if is_instance_valid(behaviour.phone): behaviour.phone.hide()
            if is_instance_valid(behaviour.leaflet): behaviour.leaflet.hide()
        actor.path.clear()
        actor.state = "preview_clip"
        actor.animation.play(clip,looping)
        actor.animation.player.speed_scale = 1.0
        actor.animation.player.seek(0,true)
    return true

func seek(seconds: float) -> void:
    if not clip_mode: error_message = "Перемотка доступна для клипов. Живая навигация и проверка используют паузу и скорость.";return
    for actor in preview_actors():
        var player: AnimationPlayer = actor.animation.player
        if player==null or player.current_animation.is_empty(): continue
        var length: float = player.get_animation(player.current_animation).length
        player.seek(clampf(seconds,0,length),true)
        actor._process(0)

func setup_zone(name: String, entry: Dictionary, count: int, pack_loader: Node) -> bool:
    var token: int = load_token
    initialize_preview()
    load_progress.emit("Создание площадки…")
    zone = name
    preview_pack_loader=pack_loader
    selected = entry
    if zone=="Дежурная":
        var path: String=str(entry.get("resource",""))
        var model: PackedScene=await pack_loader.prepare_model_resource(path,self,func(): return token==load_token)
        if token!=load_token or not is_inside_tree(): return false
        if model==null:
            error_message=pack_loader.error_message
            return false
        spawner.cache[path]=model
    _box(Vector3(18,.12,22),Vector3(0,-.06,0),Color("72777b"))
    if zone in ["Салон","Платформа","Дежурная"]:
        error_message = "Загрузка исходных ресурсов V106…"
        load_progress.emit(error_message)
        if not await pack_loader.ensure_module("v106",self): error_message = "Пакет V106 недоступен";return false
        if not is_inside_tree() or token!=load_token: return false
        train_root = Node3D.new()
        train_root.name = "OriginalDemoConsist"
        environment_root.add_child(train_root)
        var numbers: Array = [1,2,3,4] if zone=="Дежурная" else [2]
        # Runtime optional assets come from the EXISTING V106 pack; no train/cab
        # controller or complete line is instantiated for a character preview.
        for number in numbers:
            var path: String = "res:/"+"/assets/v106_lod1/v106_car01_lod1_mesh289_normals_fixed.glb" if int(number)==1 else "res:/"+"/assets/v106_original/car%02d/v106_car_%02d.glb" % [number,number]
            if not ResourceLoader.exists(path): error_message = "Отсутствует исходный вагон: "+path;return false
            # Match the existing single-thread WEB loader: yield before each
            # original model, without waiting on a threaded dependency graph.
            await get_tree().process_frame
            await get_tree().process_frame
            if not is_inside_tree() or token!=load_token: return false
            var resource: PackedScene = ResourceLoader.load(path,"PackedScene") as PackedScene
            if resource==null: error_message = "Ресурс вагона не загружен";return false
            var car: Node3D = resource.instantiate() as Node3D
            car.name = "OriginalV106Car%02d" % number
            train_root.add_child(car)
            car.position = Vector3(0,0,float(numbers.find(number))*20.1)
            # Keep each GLB's authored basis; only scene placement is changed.
            await get_tree().process_frame
        var doors: Node = Doors.new()
        train_root.add_child(doors)
        doors.setup(train_root)
        doors.set_process(false)
        if not doors.validated: error_message = "Не найдены исходные дверные проёмы V106";return false
        layout.configure(train_root,doors)
        var low: float = INF
        var high: float = -INF
        var left: float = INF
        for door in layout.doors:
            low = minf(low,door.marker.global_position.z-2.0)
            high = maxf(high,door.marker.global_position.z+2.0)
            left = minf(left,door.marker.global_position.x)
        if not is_finite(low): error_message = "Нет координат дверей";return false
        var edge: float = left-.025
        navigation.platform_area = Rect2(edge-3.4,low,3.4,high-low)
        navigation.platform = navigation.platform_area.grow(-.3)
        navigation.height = 1.1805 # Existing Station Base platform datum.
        var slab: MeshInstance3D = _box(Vector3(3.4,.22,high-low),Vector3(edge-1.7,1.0705,(low+high)*.5),Color("a8a397"))
        slab.set_meta("preview_platform",true)
        var floor_material: StandardMaterial3D = slab.material_override as StandardMaterial3D
        floor_material.albedo_texture = load("res://modules/stations/malinovka/art/floor_clean.png") as Texture2D
        floor_material.uv1_scale = Vector3(3.4,high-low,1)
        layout.select_platform(navigation.platform_area,navigation.height,navigation)
        boarding.layout = layout
        boarding.navigation = navigation
        boarding.platform_root = self
        if zone=="Дежурная":
            environment_ready=true
            return _setup_duty()
    if zone=="Ходьба":
        navigation.obstacles = [Rect2(.35,-1.2,1.2,2.4)]
        _box(Vector3(1.2,1,2.4),Vector3(.95,.5,0),Color("54616a"))
    environment_ready=true
    return await replace_actors(entry,count)

func replace_actors(entry: Dictionary, count: int) -> bool:
    var token: int=load_token
    selected=entry
    clip_mode=false
    scenario="Ожидание"
    _path_leg=0
    _hold=0
    error_message=""
    _walk_route.clear()
    for actor in agents:
        if is_instance_valid(actor) and not actor.slot.is_empty(): layout.release(actor.slot)
    clear_actors()
    for path in spawner.cache.keys():
        if str(path)!=str(entry.get("resource","")): spawner.cache.erase(path)
    await get_tree().process_frame
    if token!=load_token or not is_inside_tree(): return false
    for i in count:
        load_progress.emit("Подготовка NPC %d/%d…" % [i+1,count])
        await get_tree().process_frame
        if not is_inside_tree() or token!=load_token: return false
        var point: Vector3 = navigation.free_point(Vector3(-2-float(i%4)*.6,navigation.height,-4+float(i/4)*1.0))
        var actor: Node3D = await spawn_actor(entry,point,i)
        if not is_inside_tree() or token!=load_token: return false
        if actor==null: return false
        if zone=="Салон":
            var car: Node3D = layout.cars[0]
            actor.reparent(car,true)
            actor.car = car
            actor.space = "train"
            actor.aisle = layout.aisle_bounds(car)
            actor.position = Vector3(0,1.033,actor.aisle.position.y+.8+float(i)*.65)
            actor.state = "riding"
    spawner.finish_groups(agents)
    error_message = ""
    return true

func _setup_duty() -> bool:
    core = Core.new()
    core.set_meta("embedded",true)
    add_child(core)
    core.set_physics_process(false)
    core.route.create_trip(-1,"malinovka","npc-viewer")
    core.modes.mode = "passenger"
    core.facts = {}
    core.now = 0
    hud = core.attach_hud()
    core.ports = {"inspection":duty.present,"fade":hud.fade,"evict":_evict}
    core.set_meta("station_duty_player",null)
    duty.bind_session(core)
    station_root = Node3D.new()
    environment_root.add_child(station_root)
    for child in environment_root.get_children():
        if child is Node3D and child.has_meta("preview_platform"): child.reparent(station_root,true)
    _demo_bounds = _bounds(train_root)
    var point: Marker3D = Marker3D.new()
    point.name = "StationDutyWaiting"
    point.position = navigation.free_point(Vector3(navigation.platform.get_center().x,navigation.height,navigation.platform.end.y-1))
    station_root.add_child(point)
    # Compact stand with a waiting marker; never load/replace a whole terminal.
    duty.add_platform({"module_id":"malinovka","index":0},station_root,navigation)
    if duty.terminals.has("malinovka"):
        preload("res://modules/passenger_npc_viewer/pilotka.gd").apply(primary().visual)
        _local_animations(primary())
    error_message = "Стенд дежурной · исходный скелет и ТЗ67/68. Озвучка предупреждения отсутствует."
    return duty.terminals.has("malinovka")

func primary() -> Node3D:
    if zone=="Дежурная" and duty.terminals.has("malinovka"): return duty.terminals.malinovka.actor
    return agents[0] if not agents.is_empty() else null

func action(name: String) -> bool:
    error_message = ""
    clip_mode = false
    scenario = name
    var actor: Node3D = primary()
    if actor==null: error_message = "Персонаж не подключён";return false
    if name in ["Открыть двери","Закрыть двери"]:
        if not is_instance_valid(layout.controller): error_message="Требуется вагон";return false
        if name=="Открыть двери": layout.controller.request_side(-1,0)
        elif doors_clear() and not duty.doorway_occupied(): layout.controller.request_close()
        else: error_message="Дверной проём занят: закрытие заблокировано";return false
        return true
    if zone=="Дежурная": return _duty_action(name)
    if name in ["Ходьба","Прямо","Налево","Направо","Разворот","Обход","К точке","Вернуться"]:
        if str(selected.get("role",""))=="officer": error_message = "Для маршрутов дежурной выберите служебную среду";return false
        _walk_route = [Vector3(-2,navigation.height,-5),Vector3(-2,navigation.height,4),Vector3(3,navigation.height,4),Vector3(3,navigation.height,-4)]
        if name=="Прямо": _walk_route = [Vector3(-2,navigation.height,4)]
        elif name=="Налево": _walk_route = [actor.position+Vector3(-3,0,2)]
        elif name=="Направо": _walk_route = [actor.position+Vector3(3,0,2)]
        elif name=="Разворот": _walk_route = [actor.position+Vector3(0,0,-3),actor.position]
        elif name=="К точке": _walk_route = [Vector3(0,navigation.height,3)]
        elif name=="Вернуться": _walk_route = [Vector3(-2,navigation.height,-4)]
        _path_leg = 0
        return _walk_next()
    if name=="Стоп":
        for person in agents: person.path.clear();person.state="waiting";person.animation.play("Idle")
        _walk_route.clear()
        return true
    if name in ["Сидеть","Встать","Поручень"] and layout.cars.is_empty(): error_message = "Требуется исходный салон: выберите среду «Салон»";return false
    for person in agents:
        var behaviour: Node = person.get_node_or_null("CalmPassengerActivities")
        if name=="Телефон":
            if behaviour==null: error_message = "Контроллер телефона NPC отсутствует";return false
            person.path.clear()
            if person.state!="seated": person.state = "waiting" if person.space=="platform" else "riding"
            if behaviour.has_method("request_activity") and behaviour.has_method("release_activity"):
                if int(behaviour.get("_forced_activity"))==1:
                    behaviour.activity=0
                    behaviour.release_activity()
                else: behaviour.request_activity(1)
            else:
                # The currently published common controller exposes activity,
                # age and _next_activity, not the TZ73 request/release methods.
                behaviour.activity=0 if int(behaviour.activity)==1 else 1
                behaviour._next_activity=INF if int(behaviour.activity)==1 else float(behaviour.age)+7.0
        elif name in ["Сидеть","Поручень"]:
            var car: Node3D = layout.cars[0]
            if not person.slot.is_empty(): layout.release(person.slot)
            var slot: Dictionary = layout.reserve(car,0,name=="Сидеть")
            if slot.is_empty() or bool(slot.seated)!=(name=="Сидеть"):
                layout.release(slot)
                error_message = "Нет свободной исходной точки взаимодействия"
                return false
            if person.get_parent()!=car: person.reparent(car,true)
            person.car = car
            person.space = "train"
            person.slot = slot
            person.aisle = layout.aisle_bounds(car)
            # Existing seating flow approaches through the real central aisle.
            person.follow([Vector3(0,1.033,slot.position.z),Vector3(slot.position.x,1.033,slot.position.z)],"settling")
        elif name=="Встать":
            if person.state!="seated": error_message = "Персонаж ещё не сидит";return false
            layout.release(person.slot)
            person.state = "standingUp"
            person.animation.play("Stand up (chair)",false)
        elif name in ["Посадка","Высадка"]:
            if zone!="Платформа": error_message = "Для прохода через двери выберите «Платформа»";return false
            if name=="Посадка":
                person.wants_board = true
            else: boarding.request_alight(agents)
    if name in ["Посадка","Высадка"]:
        layout.controller.request_side(-1,0)
        exchange_enabled = true
        if name=="Посадка": boarding.assign(agents,0)
    return true

func _walk_next() -> bool:
    if _walk_route.is_empty(): return false
    for actor in agents:
        var point: Vector3 = navigation.free_point(_walk_route[_path_leg]+Vector3(float(actor.id%3)*.65,0,0))
        var path: Array[Vector3]
        if actor.space=="train":
            point = Vector3(0,1.033,lerpf(actor.aisle.position.y+.6,actor.aisle.end.y-.6,float(_path_leg%2)))
            path = navigation.route(actor.position,point,[],actor.aisle,false)
        else: path = navigation.route(actor.position,point)
        if path.is_empty(): error_message = "Навигация не нашла путь";return false
        actor.follow(path,"previewWalking")
    return true

func _duty_action(name: String) -> bool:
    var actor: Node3D = primary()
    if name in ["Полный цикл","Поезд прибыл"]:
        if _departure_started:
            error_message = "Для повторного цикла нажмите «Сброс»: состав уже ушёл со стенда"
            return false
        layout.controller.request_side(-1,0)
        core.inspection.reset()
        core.terminal.revoke()
        core.event.emit("terminal_arrived",core.route.trip)
        _duty_cycle = true
        _duty_departed = false
        _departure_started = false
    elif name=="Пассажир остался":
        if not is_instance_valid(dummy):
            dummy = Spawner.Agent.new()
            add_child(dummy)
            var scene: PackedScene = load("res://assets/passengers/man-casual-low.glb") as PackedScene
            dummy.setup(scene,999)
            _local_animations(dummy)
            var car: Node3D = layout.cars[0]
            dummy.global_position = car.to_global(Vector3(0,1.033,layout.doors[0].marker.position.z))
        core.set_meta("station_duty_player",dummy)
        occupied = true
    elif name=="Пассажир вышел":
        _evict({})
    elif name=="Ожидание":
        actor.set_duty_state("IDLE")
        _duty_cycle = false
    elif name=="Осмотр":
        actor.set_duty_state("INSPECT_CAR")
        _duty_cycle = false
    elif name=="Подготовить сигнал":
        actor.set_duty_state("RAISE_SIGNAL")
        _duty_cycle = false
    elif name=="Подать сигнал":
        actor.set_duty_state("HOLD_SIGNAL")
        _duty_cycle = false
    elif name=="Вернуть диск":
        actor.set_duty_state("LOWER_SIGNAL")
        _duty_cycle = false
    else: actor.set_duty_state("IDLE");_duty_cycle = false
    return true

func _evict(_data: Dictionary) -> bool:
    if not is_instance_valid(dummy): occupied=false;return true
    dummy.global_position = navigation.free_point(Vector3(navigation.platform.get_center().x,navigation.height,navigation.platform.get_center().y))
    occupied = false
    return true

func advance(dt: float) -> void:
    if dt<=0: return
    if is_instance_valid(layout.controller): layout.controller._process(dt)
    if zone=="Дежурная" and clip_mode:
        var actor: Node3D = primary()
        actor.animation.player.advance(dt)
        actor._process(dt)
        if diagnostic_markers or diagnostic_skeleton: refresh_markers(dt)
        return
    if zone=="Дежурная":
        duty.guard_doors(layout.controller)
        var evidence: Dictionary = duty.evidence()
        core.now += dt
        core.facts = {"speed_mps":speed,"doors_open":layout.controller.side_open[-1]>=.99,"alighting_complete":true,"player_in_saloon":occupied,"player_aboard":occupied,"safe_platform_ready":true,"player_on_safe_platform":not occupied,"inspector_observed":true}
        core.facts.merge(evidence,true)
        core.facts.merge(hud.evidence(),true)
        core._update_transfer()
        if _duty_cycle:
            if core.inspection.stage=="waiting" and bool(core.facts.doors_open): core.inspection.begin()
            core.inspection.update(dt)
            duty.update(dt)
            if not duty._train_geometry_ready: error_message="Подготовка исходных коллизий V106; проверка ожидает готовности геометрии"
            elif not duty.terminals.malinovka.routes.valid and core.inspection.active(): error_message="Контроллер не получил совместимые точки маршрута проверки"
            else: error_message="Озвучка предупреждения отсутствует"
            if core.inspection.cleared and not occupied and not _departure_started:
                core.terminal.permission = true
                core.event.emit("depot_permission",{"allowed":true,"text":"РАЗРЕШЕНО СЛЕДОВАНИЕ В ДЕПО"})
                layout.controller.request_close()
                if layout.controller.can_move():
                    core.event.emit("depot_departing",core.route.trip)
                    _departure_started = true
            if _departure_started and not _duty_departed:
                # Demonstration prop trajectory, not another train controller.
                # Emit the existing departure event only after the actual tail
                # has physically cleared the platform control plane.
                speed = move_toward(speed,5.0,dt*1.1)
                train_root.position.z -= speed*dt
                var tail: AABB = train_root.global_transform*_demo_bounds
                if tail.end.z<navigation.platform_area.position.y-1:
                    core.event.emit("tail_cleared",{"station":"malinovka"})
                    _duty_departed = true
                    error_message = "Хвост действительно освободил платформу; дежурная возвращается. Маршрут депо не загружен."
            if _duty_departed and duty.terminals.has("malinovka") and not bool(duty.terminals.malinovka.returning):
                _duty_cycle = false
                error_message = "Цикл завершён исходными ТЗ67/68. Озвучка предупреждения отсутствует."
        else:
            primary().animate(dt)
        if diagnostic_markers or diagnostic_skeleton: refresh_markers(dt)
        return
    for actor in agents:
        if actor.animation.player!=null: actor.animation.player.advance(dt)
    if not clip_mode:
        super._physics_process(dt)
        for person in agents:
            if person.state=="previewWalking" and person.path.is_empty(): person.animation.play("Idle")
        if not _walk_route.is_empty() and agents.all(func(a):return a.path.is_empty()):
            _hold += dt
            if _hold>.5:
                _hold=0
                _path_leg += 1
                if _path_leg>=_walk_route.size():
                    if looping: _path_leg=0
                    else: _walk_route.clear();return
                _walk_next()
    for actor in agents:
        actor._process(dt)
        var behaviour: Node = actor.get_node_or_null("CalmPassengerActivities")
        if behaviour!=null and not clip_mode: behaviour._process(dt)
    if diagnostic_markers or diagnostic_skeleton: refresh_markers(dt)

func refresh_markers(dt: float = .2) -> void:
    _debug_clock += dt
    if _debug_clock<.1: return
    _debug_clock = 0
    if _debug_node==null:
        _debug_node = MeshInstance3D.new()
        marker_root.add_child(_debug_node)
    if not diagnostic_markers and not diagnostic_skeleton: _debug_node.hide();return
    _debug_node.show()
    var points: PackedVector3Array = PackedVector3Array()
    var people: Array = preview_actors()
    for actor in people:
        if not is_instance_valid(actor): continue
        if diagnostic_skeleton and actor.skeleton!=null:
            for i in actor.skeleton.get_bone_count():
                var parent: int = actor.skeleton.get_bone_parent(i)
                if parent<0: continue
                for bone in [parent,i]: points.append(to_local(actor.skeleton.to_global(actor.skeleton.get_bone_global_pose(bone).origin)))
        if diagnostic_markers:
            var origin: Vector3 = to_local(actor.global_position)
            for point in [origin+actor.global_basis.z*.5,origin+Vector3.UP*.15]: points.append(origin);points.append(point)
            if not actor.path.is_empty(): points.append(origin);points.append(to_local(actor.get_parent().to_global(actor.path[0])))
            if actor.door_id>=0:
                var door: Dictionary = layout.door(actor.door_id)
                if not door.is_empty(): points.append(origin);points.append(to_local(door.marker.global_position))
            if actor.slot.has("position") and is_instance_valid(actor.car): points.append(origin);points.append(to_local(actor.car.to_global(actor.slot.position)))
            if actor.slot.has("grip") and is_instance_valid(actor.car): points.append(origin);points.append(to_local(actor.car.to_global(actor.slot.grip)))
    if points.is_empty(): _debug_node.hide();return
    var arrays: Array = []
    arrays.resize(Mesh.ARRAY_MAX)
    arrays[Mesh.ARRAY_VERTEX] = points
    var mesh: ArrayMesh = ArrayMesh.new()
    mesh.add_surface_from_arrays(Mesh.PRIMITIVE_LINES,arrays)
    _debug_node.mesh = mesh
    var material: StandardMaterial3D = StandardMaterial3D.new()
    material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
    material.albedo_color = Color("55ffad")
    material.no_depth_test = true
    _debug_node.material_override = material

func _bounds(root: Node3D) -> AABB:
    var result: AABB = AABB()
    var first: bool = true
    for node in root.find_children("*","MeshInstance3D",true,false):
        if node.mesh==null: continue
        var box: AABB = root.global_transform.affine_inverse()*node.global_transform*node.get_aabb()
        result = box if first else result.merge(box)
        first=false
    return result

func _exit_tree() -> void:
    load_token+=1
    # Loop flags are temporary preview settings on the actual imported clips.
    # Return them before another module reuses the cached resources.
    for actor in preview_actors():
        if is_instance_valid(actor) and actor.animation.player!=null:
            actor.animation.player.stop()
    for entry in _original_animation_loops.values():
        var animation: Animation = entry.animation
        if is_instance_valid(animation): animation.loop_mode = entry.mode
    _original_animation_loops.clear()
