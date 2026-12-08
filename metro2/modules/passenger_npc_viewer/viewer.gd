extends Node3D
## UI/choreography around the real game actor controllers; no gameplay replacement.
## Registration retry accompanies the published Malinovka source reconciliation.
const Catalog = preload("res://modules/passenger_npc_viewer/npc_catalog.gd")
const World = preload("res://modules/passenger_npc_viewer/demo_world.gd")
var rig: Node3D
var packs: Node
var environment: Environment
var sun: DirectionalLight3D
var world: Node3D
var entries: Array[Dictionary] = []
var filtered: Array[Dictionary] = []
var selected: Dictionary = {}
var ui: CanvasLayer
var top: HFlowContainer
var bottom: PanelContainer
var left: PanelContainer
var right: PanelContainer
var actors: OptionButton
var comparison: OptionButton
var zones: OptionButton
var group_count: OptionButton
var genders: OptionButton
var categories: OptionButton
var clips: OptionButton
var speed: OptionButton
var timeline: HSlider
var information: Label
var information_button: Button
var status: Label
var raw_play: bool = true
var rate: float = 1.0
var loop: bool = true
var category: String = "Все NPC"
var busy: bool = false
var serial: int = 0
var _buttons: Dictionary = {}
var _clock: float = 0
var _background: Color
var _ambient: float
var _sun_energy: float
var _old_minimum: float
var _load_last_progress: int = 0
var _load_stage: String = ""
var _updating_display: bool = false
var _old_pan: bool
# Keep only the most recently used imported model between preview worlds.
# The entire NPC scene is never retained, preventing duplicate actor trees.
var _cached_model_path: String = ""
var _cached_model: PackedScene

func _button(parent: Node, title: String, callback: Callable) -> Button:
    var button: Button = Button.new()
    button.text = title
    button.custom_minimum_size = Vector2(62,40)
    button.focus_mode = Control.FOCUS_NONE
    button.pressed.connect(func():
        if is_instance_valid(rig): rig.clear_gestures()
        callback.call())
    parent.add_child(button)
    return button

func _select(parent: Node, labels: Array, callback: Callable) -> OptionButton:
    var option: OptionButton = OptionButton.new()
    option.custom_minimum_size.y = 40
    option.focus_mode = Control.FOCUS_NONE
    option.clip_text = true
    option.fit_to_longest_item = false
    option.custom_minimum_size.x = 110
    for label in labels: option.add_item(str(label))
    parent.add_child(option)
    option.item_selected.connect(func(index: int):
        if is_instance_valid(rig): rig.clear_gestures()
        callback.call(index))
    return option

func configure_viewer(camera_rig: Node3D, pack_loader: Node, scene_environment: Environment, light: DirectionalLight3D) -> void:
    rig = camera_rig
    packs = pack_loader
    environment = scene_environment
    sun = light
    _background = environment.background_color
    _ambient = environment.ambient_light_energy
    _sun_energy = sun.light_energy
    _old_minimum = rig.minimum_orbit_distance
    _old_pan = rig.two_finger_pan
    rig.minimum_orbit_distance = .16
    rig.two_finger_pan = true
    entries = Catalog.new().entries()
    packs.progress.connect(_pack_progress)
    _build_ui()
    get_viewport().size_changed.connect(_layout)
    _layout()
    call_deferred("_layout")
    _lighting(0)
    _filter()

func _build_ui() -> void:
    ui = CanvasLayer.new()
    ui.layer = 20
    add_child(ui)
    top = HFlowContainer.new()
    ui.add_child(top)
    top.mouse_filter = Control.MOUSE_FILTER_PASS
    categories = _select(top,["Все NPC","Пассажиры","Работники метро"],func(i): category=categories.get_item_text(i);_filter())
    _button(top,"Список",_toggle_list)
    information_button=_button(top,"Инфо",_toggle_information)
    _button(top,"Параметры",_toggle_settings)
    zones = _select(top,["Площадка","Ходьба","Салон","Телефон","Платформа","Дежурная"],func(_i): _reload())
    left = PanelContainer.new()
    ui.add_child(left)
    left.mouse_filter = Control.MOUSE_FILTER_PASS
    left.hide()
    var scroll: ScrollContainer = ScrollContainer.new()
    scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
    left.add_child(scroll)
    var list: VBoxContainer = VBoxContainer.new()
    scroll.add_child(list)
    genders = _select(list,["Все типы","Мужчины","Женщины","Дети","Служебные"],func(_i): _filter())
    actors = _select(list,[],func(i): selected=filtered[i];_reload())
    group_count = _select(list,["1 NPC","3 NPC","5 NPC","10 NPC","20 NPC"],func(_i): _reload())
    comparison = _select(list,["Без сравнения"],func(_i): _reload())
    information = Label.new()
    information.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    information.custom_minimum_size.x = 195
    information.add_theme_font_size_override("font_size",13)
    information.mouse_filter = Control.MOUSE_FILTER_IGNORE
    list.add_child(information)
    information.hide()
    right = PanelContainer.new()
    ui.add_child(right)
    right.mouse_filter = Control.MOUSE_FILTER_PASS
    var right_scroll: ScrollContainer = ScrollContainer.new()
    right_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
    right.add_child(right_scroll)
    var settings: VBoxContainer = VBoxContainer.new()
    right_scroll.add_child(settings)
    _select(settings,["НЕЙТРАЛЬНОЕ","ПЛАТФОРМА","ВАГОН","ПРИГЛУШЁННОЕ"],_lighting)
    for item in [["Спереди",0.0,0.12],["Сзади",PI,0.12],["Слева",-PI*.5,0.12],["Справа",PI*.5,0.12],["Сверху",0.0,1.4],["Снизу",0.0,-1.3],["Три четверти",.65,.18]]:
        var preset: Array = item
        _button(settings,str(preset[0]),func(): _view(float(preset[1]),float(preset[2])))
    _button(settings,"СБРОС КАМЕРЫ",_frame)
    _select(settings,["Весь персонаж","Лицо","Голова","Плечи","Руки","Кисти","Корпус","Таз","Колени","Стопы","Одежда"],_detail)
    _button(settings,"Скелет",_toggle_skeleton)
    _button(settings,"Точки",_toggle_markers)
    _button(settings,"Скрыть среду",_toggle_floor)
    right.hide()
    bottom = PanelContainer.new()
    ui.add_child(bottom)
    var rows: VBoxContainer = VBoxContainer.new()
    bottom.add_child(rows)
    var actions_scroll: ScrollContainer = ScrollContainer.new()
    actions_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
    rows.add_child(actions_scroll)
    var actions: HBoxContainer = HBoxContainer.new()
    actions_scroll.add_child(actions)
    for title in ["Стоит","Ходьба","Стоп","Сидеть","Встать","Телефон","Поручень","Посадка","Высадка","Открыть двери","Закрыть двери","Прямо","Налево","Направо","Разворот","Обход","К точке","Вернуться","Ожидание","Осмотр","Поезд прибыл","Пассажир остался","Пассажир вышел","Подготовить сигнал","Подать сигнал","Вернуть диск","Полный цикл"]:
        var name: String = title
        _buttons[name] = _button(actions,name,func(): _action(name))
    var playback_scroll: ScrollContainer = ScrollContainer.new()
    playback_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
    rows.add_child(playback_scroll)
    var playback: HBoxContainer = HBoxContainer.new()
    playback_scroll.add_child(playback)
    _button(playback,"Пуск",func(): raw_play=true)
    _button(playback,"Пауза",func(): raw_play=false)
    _button(playback,"Повтор",_toggle_loop)
    _button(playback,"Сброс",_reload)
    _button(playback,"− кадр",func(): _step(-1.0/30))
    _button(playback,"+ кадр",func(): _step(1.0/30))
    speed = _select(playback,["0,25×","0,5×","1×","1,5×","2×"],func(i): rate=[.25,.5,1.0,1.5,2.0][i])
    speed.select(2)
    clips = _select(playback,[],_clip_selected)
    timeline = HSlider.new()
    timeline.custom_minimum_size = Vector2(160,36)
    timeline.step = .001
    playback.add_child(timeline)
    timeline.value_changed.connect(_scrub)
    status = Label.new()
    status.add_theme_font_size_override("font_size",13)
    status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    status.mouse_filter = Control.MOUSE_FILTER_IGNORE
    rows.add_child(status)

func _layout() -> void:
    var size: Vector2 = get_viewport().get_visible_rect().size
    # The existing shell toolbar occupies y=90..146. Keep this section below it.
    top.position = Vector2(10,156)
    top.size = Vector2(maxf(140,size.x-20),0)
    var body_top: float = 156+maxf(44,top.get_combined_minimum_size().y)+8
    var footer_top: float = maxf(body_top+60,size.y-128)
    var width: float = minf(250,maxf(140,size.x-20))
    left.position = Vector2(10,body_top)
    var left_height: float=maxf(60,footer_top-body_top-8)
    if not information.visible: left_height=minf(left_height,212)
    left.size = Vector2(width,left_height)
    right.position = Vector2(maxf(10,size.x-width-10),body_top)
    right.size = Vector2(width,maxf(60,footer_top-body_top-8))
    bottom.position = Vector2(10,footer_top)
    bottom.size = Vector2(maxf(140,size.x-20),118)

func _toggle_list() -> void:
    left.visible=not left.visible
    if left.visible: right.hide()
    _layout()

func _toggle_settings() -> void:
    right.visible=not right.visible
    if right.visible: left.hide()
    _layout()

func _toggle_information() -> void:
    information.visible=not information.visible
    information_button.text="Скрыть инфо" if information.visible else "Инфо"
    if information.visible:
        left.show()
        right.hide()
    _layout()

func _progress(message: String) -> void:
    _load_stage=message
    _load_last_progress=Time.get_ticks_msec()
    status.text=message
    print("NPC_STAGE ",serial," ",selected.get("id","")," ",message)

func _pack_progress(message: String) -> void:
    if busy: _progress(message)

func _world_progress(message: String, token: int) -> void:
    if token==serial and busy: _progress(message)

func _load_failed(message: String, token: int) -> void:
    if token!=serial: return
    busy=false
    raw_play=false
    if is_instance_valid(world):
        world.load_token+=1
        world.queue_free()
    world=null
    status.text=message+" · Выберите NPC или нажмите «Сброс» для повторной загрузки."
    for button in _buttons.values(): button.disabled=true


func _filter() -> void:
    if actors==null: return
    var had_comparison: bool=comparison.selected>0
    filtered.clear()
    actors.clear()
    comparison.clear()
    comparison.add_item("Без сравнения")
    var kind: String = genders.get_item_text(genders.selected)
    for entry in entries:
        if category!="Все NPC" and str(entry.category)!=category: continue
        if kind!="Все типы" and str(entry.kind)!=kind: continue
        filtered.append(entry)
        actors.add_item(str(entry.name))
        comparison.add_item(str(entry.name))
    if filtered.is_empty():
        serial+=1
        selected={}
        busy=false
        raw_play=false
        if is_instance_valid(world): world.queue_free()
        world=null
        for button in _buttons.values(): button.disabled=true
        status.text="В этой категории нет зарегистрированных NPC"
        return
    var previous_id: String = str(selected.get("id",""))
    selected = filtered[0]
    for i in filtered.size():
        if str(filtered[i].get("id",""))==previous_id:
            actors.select(i)
            selected=filtered[i]
            break
    # Changing a list filter must not rebuild the same already displayed NPC.
    if is_instance_valid(world) and not busy and not had_comparison and previous_id==str(selected.get("id","")):
        _report()
    else:
        call_deferred("_reload")

func _reload() -> void:
    if selected.is_empty() or packs==null: return
    serial += 1
    var token: int = serial
    busy = true
    raw_play = false
    _progress("Подготовка выбранной среды…")
    for button in _buttons.values(): button.disabled=true
    _buttons["Стоп"].disabled=false
    var zone: String = zones.get_item_text(zones.selected)
    var model_path: String = str(selected.get("resource",""))
    var reuse_environment: bool=is_instance_valid(world) and world.environment_ready and world.zone==zone and zone!="Дежурная"
    if _cached_model_path!=model_path:
        _cached_model=null
        _cached_model_path=""
    if is_instance_valid(world): world.load_token+=1
    if is_instance_valid(world) and not reuse_environment:
        world.queue_free()
        world=null
        await get_tree().process_frame
    if not is_inside_tree() or token!=serial: return
    # V106 is already mounted and warmed for this viewer session. Do not
    # discard its warmup references on every actor/category selection.
    _progress("Подготовка среды просмотра…")
    if not reuse_environment:
        world = World.new()
        if world==null:
            _load_failed("Не удалось создать среду просмотра",token)
            return
        add_child(world)
    for connection in world.load_progress.get_connections():
        world.load_progress.disconnect(connection.callable)
    world.load_progress.connect(_world_progress.bind(token))
    if _cached_model!=null and model_path==_cached_model_path:
        world.spawner.cache[model_path]=_cached_model
    if not world.is_node_ready(): await world.ready
    if token!=serial or not is_inside_tree(): return
    if zone=="Дежурная":
        if str(selected.get("role",""))!="officer":
            _load_failed("Для этой среды выберите дежурную по станции",token)
            return
    var count: int = [1,3,5,10,20][group_count.selected]
    _progress("Подготовка «%s»: %s" % [zone,selected.get("name","")])
    var ready: bool
    if reuse_environment: ready=await world.replace_actors(selected,count)
    else: ready=await world.setup_zone(zone,selected,count,packs)
    if not is_inside_tree() or token!=serial: return
    if not ready:
        _load_failed(world.error_message,token)
        return
    if world.primary()==null:
        _load_failed("Модель не создала игрового NPC",token)
        return
    # One retained PackedScene accelerates switching back to the same actor;
    # replacing it releases the previous strong reference.
    if world.spawner.cache.has(model_path):
        _cached_model_path=model_path
        _cached_model=world.spawner.cache[model_path] as PackedScene
    _progress("Подготовка списка анимаций…")
    await get_tree().process_frame
    if token!=serial or not is_inside_tree(): return
    if comparison.selected>0:
        if zone not in ["Площадка","Ходьба","Телефон"]:
            status.text="Сравнение доступно на нейтральной площадке, в ходьбе и телефоне"
        else:
            var actor: Node3D = world.primary()
            if actor!=null:
                actor.position = Vector3(-.8,0,0)
                var other: Node3D = await world.spawn_actor(filtered[comparison.selected-1],Vector3(.8,0,0),100)
                if token!=serial or not is_inside_tree(): return
                if other==null:
                    _load_failed(world.error_message,token)
                    return
    clips.clear()
    var actor: Node3D = world.primary()
    for clip in world.clips(actor): clips.add_item(str(clip))
    _progress("Настройка камеры…")
    await get_tree().process_frame
    if token!=serial or not is_inside_tree(): return
    world.looping=loop
    _frame()
    busy=false
    raw_play=true
    _refresh_buttons()
    _report()
    if zone=="Телефон": _action("Телефон")
    information.text += "\nТелефон использует плавное игровое состояние одной руки; отдельные кости пальцев исходным 26-костным ригом не предусмотрены."

func _refresh_buttons() -> void:
    if not is_instance_valid(world): return
    var zone: String = world.zone
    var is_officer: bool = str(selected.get("role",""))=="officer"
    var actor: Node3D = world.primary()
    for name in _buttons:
        var button: Button = _buttons[name]
        var supported: bool = actor!=null
        var reason: String = ""
        if name in ["Открыть двери","Закрыть двери"]:
            supported = supported and zone in ["Салон","Платформа"]
            reason = "Двери доступны на пассажирском стенде; цикл дежурной управляет ими сам"
        elif name in ["Ожидание","Осмотр","Поезд прибыл","Пассажир остался","Пассажир вышел","Подготовить сигнал","Подать сигнал","Вернуть диск","Полный цикл"]:
            supported = supported and zone=="Дежурная"
            reason = "Действие служебной среды дежурной"
        elif zone=="Дежурная": supported=false;reason="Для отдельных клипов выберите список анимаций"
        elif name in ["Сидеть","Встать","Поручень"]:
            supported = supported and zone=="Салон" and not is_officer
            reason = "Требуются реальные сиденья/поручни V106 и пассажирский контроллер"
        elif name in ["Посадка","Высадка"]:
            supported = supported and zone=="Платформа" and not is_officer
            reason = "Требуется исходный дверной проём и пассажирская очередь"
        elif name=="Телефон": supported=supported and not is_officer;reason="В служебной модели не зарегистрирован телефон NPC"
        elif name not in ["Стоит","Стоп"] and is_officer: supported=false;reason="Используйте служебную среду или исходные клипы"
        if supported and actor!=null:
            var required_clip: String = "Sit down (chair)" if name=="Сидеть" else ("Stand up (chair)" if name=="Встать" else ("Walk" if name in ["Ходьба","Прямо","Налево","Направо","Разворот","Обход","К точке","Вернуться","Посадка","Высадка"] else "Idle"))
            if not world.clips(actor).has(required_clip): supported=false;reason="Отсутствует исходный клип: "+required_clip
        button.disabled = not supported or busy
        button.tooltip_text = reason if not supported else "Исходный игровой контроллер"

func _cancel_preparation(message: String = "Подготовка отменена") -> void:
    serial+=1
    if is_instance_valid(world):
        world.load_token+=1
        world.queue_free()
    world=null
    for button in _buttons.values(): button.disabled=true
    _load_failed(message,serial)

func _action(name: String) -> void:
    if busy:
        if name=="Стоп": _cancel_preparation()
        return
    if not is_instance_valid(world): return
    if name=="Стоит": world.set_clip("Idle")
    else: world.action(name)
    raw_play=true
    _report()

func _step(dt: float) -> void:
    raw_play=false
    if not is_instance_valid(world) or world.primary()==null: return
    var actor: Node3D = world.primary()
    if actor.animation.player==null: return
    world.seek(actor.animation.player.current_animation_position+dt)
    _report()

func _report() -> void:
    if _updating_display or not is_instance_valid(world): return
    var actor: Node3D = world.primary()
    if actor==null: status.text=world.error_message;return
    _updating_display=true
    var animation: AnimationPlayer = actor.animation.player
    var clip: String = animation.current_animation if animation!=null else "нет AnimationPlayer"
    var time: float = animation.current_animation_position if animation!=null and not clip.is_empty() else 0
    information.text = "%s\n%s · %s\nID: %s\n%s\nИсточник: %s\nКонтроллер: %s\nСостояние: %s\nКлип: %s · %.2f с\nПозиция: %s\nПуть: %d точек\nВзаимодействие: %s\nСкелет: %s" % [selected.get("name",""),selected.get("category",""),selected.get("kind",""),selected.get("id",""),selected.get("resource",""),selected.get("source",""),selected.get("controller",""),actor.get("duty_state") if selected.get("role","")=="officer" else actor.state,clip,time,str(actor.global_position),actor.path.size(),str(actor.slot),str(actor.skeleton.get_bone_count())+" костей" if actor.skeleton!=null else "отсутствует"]
    information.text += "\nРиг: отдельные кости пальцев отсутствуют; предметы используют закрытый геометрический хват/позу кисти. Озвучка предупреждения отсутствует.\nСкорость: %.2f×\nНаправление: %s\nЦель: %s\nРесурс: %s" % [rate,str(actor.global_basis.z),str(actor.path[0]) if not actor.path.is_empty() else "нет", "подключён" if is_instance_valid(actor.visual) else "отсутствует"]
    if animation!=null and not clip.is_empty():
        timeline.max_value = animation.get_animation(clip).length
        timeline.set_value_no_signal(time)
    timeline.editable = world.clip_mode
    status.text = world.error_message if not world.error_message.is_empty() else "%s · %s · %.2f× · перемотка %s" % [world.scenario,clip,rate,"клипа" if world.clip_mode else "недоступна для живой навигации"]
    if world.zone=="Дежурная" and world.core!=null:
        var snapshot: Dictionary = world.core.inspection.snapshot()
        status.text = "Дежурная: %s · вагон %d/4 · таймер %.1f · %s" % [snapshot.stage,int(snapshot.car)+1,float(snapshot.warning_left),world.error_message]
    _updating_display=false

func _process(dt: float) -> void:
    if busy:
        if Time.get_ticks_msec()-_load_last_progress>45000:
            _cancel_preparation("Подготовка прервана на этапе: "+_load_stage)
        return
    if not is_instance_valid(world): return
    if raw_play:
        var remaining: float = minf(dt,.1)*rate
        while remaining>0.000001:
            var step: float = minf(remaining,.04)
            world.advance(step)
            remaining-=step
    if is_instance_valid(world.hud) and is_instance_valid(world.hud._tween):
        world.hud._tween.set_speed_scale(rate)
        if raw_play: world.hud._tween.play()
        else: world.hud._tween.pause()
    _clock += dt
    if _clock>.12:
        _clock=0
        _report()

func _frame() -> void:
    if rig==null or not is_instance_valid(world): return
    var actor: Node3D = world.primary()
    if actor==null: return
    rig.frame_point(actor.global_position+Vector3.UP*.9,2.6)
    rig.free_mode=false
    rig._apply(false)

func _view(yaw: float, pitch: float) -> void:
    if rig==null: return
    rig.clear_gestures()
    rig.free_mode=false
    rig.yaw=yaw
    rig.pitch=pitch
    rig._apply(false)

func _detail(index: int) -> void:
    if not is_instance_valid(world) or world.primary()==null: return
    if index==0: _frame();return
    var actor: Node3D = world.primary()
    var keys: Array = ["","head","head","leftshoulder","leftforearm","righthand","spine2","hips","leftleg","leftfoot","spine"]
    var target: Vector3 = actor.global_position+Vector3.UP
    if actor.skeleton!=null:
        for bone in actor.skeleton.get_bone_count():
            if str(actor.skeleton.get_bone_name(bone)).to_lower().ends_with(str(keys[index])):
                target=actor.skeleton.to_global(actor.skeleton.get_bone_global_pose(bone).origin)
                break
    rig.pivot=target
    rig.distance=.4 if index in [1,2,5,9] else .75
    rig.free_mode=false
    rig._apply(false)

func _lighting(index: int) -> void:
    environment.ambient_light_energy=[.65,.42,.3,.1][index]
    environment.background_color=[Color("30383f"),Color("434540"),Color("252b30"),Color("111519")][index]
    sun.light_energy=[1.05,.8,.55,.18][index]

func _exit_tree() -> void:
    serial+=1
    if is_instance_valid(packs) and packs.progress.is_connected(_pack_progress): packs.progress.disconnect(_pack_progress)
    if rig!=null:
        rig.minimum_orbit_distance=_old_minimum
        rig.two_finger_pan=_old_pan
        rig.clear_gestures()
    if packs!=null: packs.release_module_resources("v106")
    if environment!=null:
        environment.background_color=_background
        environment.ambient_light_energy=_ambient
    if is_instance_valid(sun): sun.light_energy=_sun_energy

func _toggle_skeleton() -> void:
    if not is_instance_valid(world): return
    world.diagnostic_skeleton=not world.diagnostic_skeleton
    world.refresh_markers()
func _toggle_markers() -> void:
    if not is_instance_valid(world): return
    world.diagnostic_markers=not world.diagnostic_markers
    world.refresh_markers()
func _toggle_floor() -> void:
    if is_instance_valid(world): world.environment_root.visible=not world.environment_root.visible
func _toggle_loop() -> void:
    loop=not loop
    if is_instance_valid(world):
        world.looping=loop
        for actor in world.preview_actors():
            var player: AnimationPlayer = actor.animation.player
            if player!=null and not player.current_animation.is_empty(): player.get_animation(player.current_animation).loop_mode = Animation.LOOP_LINEAR if loop else Animation.LOOP_NONE
func _clip_selected(index: int) -> void:
    if not is_instance_valid(world): return
    world.set_clip(clips.get_item_text(index))
    _report()
func _scrub(value: float) -> void:
    # Updating max_value can clamp the slider and emit value_changed. That is
    # display refresh, not a user seek; never re-enter _report through it.
    if _updating_display or not is_instance_valid(world): return
    raw_play=false
    world.seek(value)
    _report()
