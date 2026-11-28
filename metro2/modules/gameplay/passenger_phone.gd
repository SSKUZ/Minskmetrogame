extends Control
## Passenger smartphone. Screen owns its touches; free space owns look gestures.
const Catalog = preload("res://modules/core/module_catalog.gd")
const PackLoader = preload("res://viewers/module_pack_loader.gd")
const WEATHER_URL := "https://api.open-meteo.com/v1/forecast?latitude=53.9006&longitude=27.5590&current=temperature_2m,apparent_temperature,precipitation,weather_code,wind_speed_10m&timezone=Europe%2FMinsk"
const STATION_NAMES := {"uruchye":"Уручье","borisovsky_trakt":"Борисовский тракт","vostok":"Восток","moskovskaya":"Московская","park_chelyuskintsev":"Парк Челюскинцев","akademiya_nauk":"Академия наук","yakuba_kolasa":"Площадь Якуба Коласа","ploshchad_pobedy":"Площадь Победы","oktyabrskaya":"Октябрьская","ploshchad_lenina":"Площадь Ленина","institut_kultury":"Институт культуры","grushevka":"Грушевка","mihalovo":"Михалово","petrovshchina":"Петровщина","malinovka":"Малиновка"}
var service: Node
var opener: Button
var panel: PanelContainer
var scroll: ScrollContainer
var feed: VBoxContainer
var weather: Label
var route_label: Label
var route_page: Label
var news: Label
var clock_label: Label
var tabs: Array[Button]=[]
var weather_request: HTTPRequest
var weather_updated := 0
var opened := false
var _phone_visual: Node3D
var _loader: Node
var _loading := false
var _animation := 0.0
var _last_second := -1
var _weather_attempt := 0
var _look_touch := -1
var _mouse_look := false
var _last_route_text := ""
var _screen_rect := Rect2()
var _selected_tab := 0
var _ui_font := 0

func initialize(owner_service: Node,parent: Control) -> void:
    service=owner_service;process_priority=100
    set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT);mouse_filter=Control.MOUSE_FILTER_IGNORE
    parent.add_child(self)
    opener=Button.new();opener.text="ТЕЛЕФОН";opener.custom_minimum_size=Vector2(152,46)
    opener.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
    opener.offset_left=-168;opener.offset_right=-12;opener.offset_top=58;opener.offset_bottom=104
    opener.pressed.connect(toggle);add_child(opener)
    panel=PanelContainer.new();panel.mouse_filter=Control.MOUSE_FILTER_STOP
    var style=StyleBoxFlat.new();style.bg_color=Color("#101f2b");style.set_corner_radius_all(9);style.set_content_margin_all(9)
    panel.add_theme_stylebox_override("panel",style);panel.theme=Theme.new();panel.theme.default_font_size=18;add_child(panel)
    var column=VBoxContainer.new();column.add_theme_constant_override("separation",4);panel.add_child(column)
    var bar=HBoxContainer.new();column.add_child(bar)
    clock_label=Label.new();clock_label.text="МИНСК";clock_label.clip_text=true;clock_label.size_flags_horizontal=Control.SIZE_EXPAND_FILL;bar.add_child(clock_label)
    var refresh=Button.new();refresh.text="↻";refresh.tooltip_text="Обновить погоду";refresh.custom_minimum_size=Vector2(36,34);refresh.pressed.connect(func():_refresh(true));bar.add_child(refresh)
    var close=Button.new();close.text="✕";close.custom_minimum_size=Vector2(40,34);close.pressed.connect(close_phone);bar.add_child(close)
    route_label=Label.new();route_label.text="МЕТРО";route_label.clip_text=true;route_label.add_theme_font_size_override("font_size",15);route_label.add_theme_color_override("font_color",Color("#9bded5"));column.add_child(route_label)
    scroll=ScrollContainer.new();scroll.size_flags_vertical=Control.SIZE_EXPAND_FILL;scroll.horizontal_scroll_mode=ScrollContainer.SCROLL_MODE_DISABLED;scroll.mouse_filter=Control.MOUSE_FILTER_STOP;column.add_child(scroll)
    feed=VBoxContainer.new();feed.size_flags_horizontal=Control.SIZE_EXPAND_FILL;scroll.add_child(feed)
    weather=_page("ПОГОДА В МИНСКЕ\nПолучение текущей погоды…");weather.add_theme_font_size_override("font_size",20)
    route_page=_page("МЕТРО · Поездка")
    news=_page("НОВОСТИ МИНСКА\nЛента пока недоступна.")
    var navigation=HBoxContainer.new();navigation.add_theme_constant_override("separation",4);column.add_child(navigation)
    for i in range(3):
        var button=Button.new();button.text=["Погода","Поездка","Новости"][i];button.toggle_mode=true;button.size_flags_horizontal=Control.SIZE_EXPAND_FILL;button.custom_minimum_size.y=40
        button.pressed.connect(_select_tab.bind(i));navigation.add_child(button);tabs.append(button)
    weather_request=HTTPRequest.new();weather_request.timeout=12;weather_request.body_size_limit=262144;add_child(weather_request);weather_request.request_completed.connect(_weather_received)
    _loader=PackLoader.new();add_child(_loader)
    _loader.progress.connect(func(message: String):
        if _loading:opener.text=message)
    _select_tab(0);panel.hide()
    get_viewport().size_changed.connect(_layout_phone)
    _layout_phone()

func _page(text: String) -> Label:
    var label=Label.new();label.text=text;label.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART;label.size_flags_horizontal=Control.SIZE_EXPAND_FILL;feed.add_child(label);return label

func _select_tab(index: int) -> void:
    _selected_tab=index
    weather.visible=index==0;route_page.visible=index==1;news.visible=index==2
    for i in range(tabs.size()):tabs[i].set_pressed_no_signal(i==index)
    scroll.scroll_vertical=0

func available() -> bool:
    return is_instance_valid(service) and service.running and service.role=="passenger" and is_instance_valid(service.player) and service.player.active and service.train.camera_mode=="walk"

func toggle() -> void:
    if opened:close_phone()
    elif available():open_phone()

func open_phone() -> void:
    if not available() or _loading:return
    opened=true;_clear_gestures();_hold_still()
    _last_second=-1;_update_status();_refresh()
    if not is_instance_valid(_phone_visual):
        _loading=true;opener.text="Подготовка телефона…";opener.show();opener.disabled=true
        var ready: bool=await _loader.ensure_module("passenger_phone",self)
        _loading=false;opener.disabled=false
        if not is_inside_tree() or not opened or not available():return
        if not ready:
            opened=false;opener.text="ТЕЛЕФОН · повторить"
            opener.tooltip_text=str(_loader.error_message)
            return
        _phone_visual=Catalog.create_module("passenger_phone")
        get_viewport().get_camera_3d().add_child(_phone_visual)
        _phone_visual.name="PassengerOwnerHandPhone"
        var base=str(Catalog.SCENES["passenger_phone"]).get_base_dir()+"/art/"
        for i in range(tabs.size()):
            tabs[i].icon=load(base+["weather.svg","route.svg","news.svg"][i]);tabs[i].expand_icon=true;tabs[i].add_theme_constant_override("icon_max_width",25)
    elif _phone_visual.get_parent()!=get_viewport().get_camera_3d():
        _phone_visual.reparent(get_viewport().get_camera_3d(),false)
    opener.tooltip_text=""
    opener.text="ТЕЛЕФОН";opener.hide();_phone_visual.show()

func close_phone() -> void:
    opened=false;panel.hide();_clear_gestures()
    if is_instance_valid(service) and is_instance_valid(service.player):service.player.stick=Vector2.ZERO
    opener.visible=available();opener.text="ТЕЛЕФОН"

func _hold_still() -> void:
    service.player.stick=Vector2.ZERO;service.player.velocity=Vector3.ZERO
    service.ui.camera_touch_id=-1;service.ui.stick.reset();service.ui.stick.hide();service.ui.interact.hide()

func _process(delta: float) -> void:
    if not available():
        if opened:close_phone()
        opener.hide();panel.hide();_animation=0.0
        if is_instance_valid(_phone_visual):_phone_visual.hide()
        return
    opener.visible=not opened or _loading
    if opened:_hold_still()
    var target=1.0 if opened and not _loading else 0.0
    _animation=move_toward(_animation,target,delta/(0.34 if target>_animation else 0.25))
    if is_instance_valid(_phone_visual):
        _phone_visual.visible=_animation>0.001
        if _phone_visual.visible:
            _phone_visual.call("pose",get_viewport().get_camera_3d(),get_viewport().get_visible_rect().size,_animation)
            _screen_rect=_phone_visual.call("screen_rect")
            _sync_panel()
    panel.visible=opened and not _loading and _animation>=0.98
    if opened:_update_status()

func _sync_panel() -> void:
    # The UI follows the actual 3D glass, including raising, lowering and resize.
    var inverse=get_global_transform_with_canvas().affine_inverse()
    var top=inverse*_screen_rect.position;var end=inverse*_screen_rect.end
    panel.position=top;panel.size=end-top
    var font_size=clampi(int(round(minf(panel.size.y/18.0,panel.size.x/14.0))),12,30)
    if font_size==_ui_font:return
    _ui_font=font_size
    panel.theme.default_font_size=font_size
    weather.add_theme_font_size_override("font_size",font_size+2)
    route_label.add_theme_font_size_override("font_size",maxi(12,font_size-3))
    # Upright handset: compact icon tabs keep the screen within the actual glass.
    # Page headings retain the selected section's name above its scrollable content.
    for i in range(tabs.size()):
        var button: Button=tabs[i]
        button.text=["Погода","Поездка","Новости"][i] if panel.size.x>=420.0 else ""
        button.tooltip_text=["Погода Минска","Моя поездка","Новости Минска"][i]
        button.custom_minimum_size.y=maxf(40.0,float(font_size)*2.05)
        button.add_theme_constant_override("icon_max_width",maxi(24,int(font_size*1.30)))

func _layout_phone() -> void:
    if opener==null:return
    var inverse=get_global_transform_with_canvas().affine_inverse()
    var bounds=inverse.basis_xform(get_viewport().get_visible_rect().size)
    # Preserve physical space around the phone in either device orientation.
    panel.add_theme_font_size_override("font_size",18 if bounds.y>420 else 15)

func _update_status() -> void:
    var now=int(Time.get_unix_time_from_system())
    if now==_last_second:return
    _last_second=now
    var date=Time.get_datetime_dict_from_unix_time(now+10800)
    clock_label.text=("%02d:%02d" if panel.size.x<200.0 else "МИНСК  %02d:%02d") % [int(date.hour),int(date.minute)]
    var text="Станция не определена"
    if service.has_meta("phone_preview"):
        text="Предпросмотр · пассажир"
    elif is_instance_valid(service.line) and not service.line.stations.is_empty():
        var p: Vector3=service.line.to_local(service.player.global_position)
        var nearest: Dictionary={};var gap=INF
        for entry in service.line.stations:
            var distance=absf(p.z-float(entry.root_z)-39.612)
            if distance<gap:gap=distance;nearest=entry
        var id=str(nearest.get("module_id",""));var title=str(STATION_NAMES.get(id,id))
        text=title if gap<=70.0 else "Перегон · рядом: "+title
        if is_instance_valid(service.player.aboard):text+=" · в поезде"
        else:text+=" · платформа"
    route_label.text="МЕТРО · "+text
    route_page.text="МОЯ ПОЕЗДКА\n"+text+"\nВремя в Минске: %02d:%02d" % [int(date.hour),int(date.minute)]
    if is_instance_valid(service.player.aboard):route_page.text+="\nСкорость: %.0f км/ч" % absf(float(service.train.speed)*3.6)

func _refresh(force: bool=false) -> void:
    var now=int(Time.get_unix_time_from_system())
    if not force and weather_updated>0 and now-weather_updated<900:return
    if now-_weather_attempt<30 or weather_request.get_http_client_status()!=HTTPClient.STATUS_DISCONNECTED:return
    _weather_attempt=now
    if weather_updated==0:weather.text="ПОГОДА В МИНСКЕ\nПолучение текущей погоды…"
    if weather_request.request(WEATHER_URL)!=OK:_weather_error()

func _weather_error() -> void:
    if weather_updated==0:weather.text="ПОГОДА В МИНСКЕ\nНет соединения. Нажмите ↻, чтобы повторить.\nИсточник: Open-Meteo"
    elif not weather.text.contains("Нет соединения"):weather.text+="\nНет соединения · показаны последние данные."

func _weather_received(result: int,code: int,_headers: PackedStringArray,body: PackedByteArray) -> void:
    if result!=HTTPRequest.RESULT_SUCCESS or code!=200:_weather_error();return
    var data=JSON.parse_string(body.get_string_from_utf8())
    if not data is Dictionary or not data.get("current") is Dictionary:_weather_error();return
    var current: Dictionary=data.current
    if not current.has("temperature_2m"):_weather_error();return
    weather.text="ПОГОДА В МИНСКЕ\n%s °C · ощущается как %s °C\nВетер %s км/ч · осадки %s мм\nОбновлено: %s\nOpen-Meteo" % [str(current.temperature_2m),str(current.get("apparent_temperature","—")),str(current.get("wind_speed_10m","—")),str(current.get("precipitation","—")),str(current.get("time","—")).replace("T"," ")]
    weather_updated=int(Time.get_unix_time_from_system())

func _look(relative: Vector2) -> void:
    if available() and service.player.has_method("look"):service.player.look(relative)

func _unhandled_input(event: InputEvent) -> void:
    if not opened or _loading:return
    if event is InputEventScreenTouch and event.pressed and not event.canceled:
        if not _screen_rect.has_point(event.position) and _look_touch<0:
            _look_touch=event.index;get_viewport().set_input_as_handled()
    elif event is InputEventMouseButton and event.device!=-1 and event.button_index in [MOUSE_BUTTON_LEFT,MOUSE_BUTTON_RIGHT]:
        if event.pressed and not _screen_rect.has_point(event.position):_mouse_look=true;get_viewport().set_input_as_handled()
    elif event is InputEventKey and event.pressed and event.physical_keycode==KEY_ESCAPE:
        close_phone();get_viewport().set_input_as_handled()

func _input(event: InputEvent) -> void:
    if event is InputEventScreenTouch and (not event.pressed or event.canceled) and event.index==_look_touch:
        _look_touch=-1;get_viewport().set_input_as_handled()
    elif opened and event is InputEventScreenDrag and event.index==_look_touch:
        _look(event.relative);get_viewport().set_input_as_handled()
    elif event is InputEventMouseButton and not event.pressed:_mouse_look=false
    elif opened and _mouse_look and event is InputEventMouseMotion and event.device!=-1:
        _look(event.relative);get_viewport().set_input_as_handled()

func _clear_gestures() -> void:
    _look_touch=-1;_mouse_look=false
    if is_instance_valid(service) and is_instance_valid(service.ui):service.ui.camera_touch_id=-1

func _notification(what: int) -> void:
    if what==NOTIFICATION_APPLICATION_FOCUS_OUT:_clear_gestures()

func _exit_tree() -> void:
    _clear_gestures()
    if is_instance_valid(_phone_visual):_phone_visual.queue_free()
