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
const ICON_TEXTURES := [
    preload("res://modules/props/passenger_phone/art/app_history.svg"),
    preload("res://modules/props/passenger_phone/art/app_music.svg"),
    preload("res://modules/props/passenger_phone/art/app_mail.svg"),
    preload("res://modules/props/passenger_phone/art/app_search.svg"),
    preload("res://modules/props/passenger_phone/art/app_messages.svg"),
    preload("res://modules/props/passenger_phone/art/app_x.svg"),
    preload("res://modules/props/passenger_phone/art/app_gallery.svg"),
    preload("res://modules/props/passenger_phone/art/app_weather.svg"),
    preload("res://modules/props/passenger_phone/art/app_calendar.svg")
]
const GALLERY_TEXTURES := [
    preload("res://modules/props/passenger_phone/art/gallery_0.jpg"),
    preload("res://modules/props/passenger_phone/art/gallery_1.jpg"),
    preload("res://modules/props/passenger_phone/art/gallery_2.jpg"),
    preload("res://modules/props/passenger_phone/art/gallery_3.jpg"),
    preload("res://modules/props/passenger_phone/art/gallery_4.jpg"),
    preload("res://modules/props/passenger_phone/art/gallery_5.jpg")
]
var calendar_day: Label
const MONTHS := ["Январь","Февраль","Март","Апрель","Май","Июнь","Июль","Август","Сентябрь","Октябрь","Ноябрь","Декабрь"]
const APP_NAMES := ["История","Музыка","Почта","Поиск","Сообщения","X · Новости","Галерея","Погода","Календарь"]
const APP_PAGES := [-2,-2,-2,-2,1,2,3,0,4]
var home: VBoxContainer
var app_grid: GridContainer
var app_buttons: Array[TextureButton]=[]
var app_captions: Array[Label]=[]
var home_date: Label
var page_title: Label
var refresh_button: Button
var home_button: Button
var gallery: VBoxContainer
var calendar: VBoxContainer
var calendar_title: Label
var calendar_grid: GridContainer
var calendar_year := 0
var calendar_month := 0
var _date_key := ""
var _today: Dictionary={}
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
var _selected_tab := -1
var _ui_font := 0
var _ui_size := Vector2.ZERO

func initialize(owner_service: Node,parent: Control) -> void:
    service=owner_service;process_priority=100
    set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT);mouse_filter=Control.MOUSE_FILTER_IGNORE
    parent.add_child(self)
    opener=Button.new();opener.text="ТЕЛЕФОН";opener.custom_minimum_size=Vector2(152,46)
    opener.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
    opener.offset_left=-168;opener.offset_right=-12;opener.offset_top=58;opener.offset_bottom=104
    opener.pressed.connect(toggle);add_child(opener)
    panel=PanelContainer.new();panel.mouse_filter=Control.MOUSE_FILTER_STOP
    var style=StyleBoxFlat.new();style.bg_color=Color("#03263b");style.set_corner_radius_all(9);style.set_content_margin_all(6)
    panel.add_theme_stylebox_override("panel",style);panel.theme=Theme.new();panel.theme.default_font_size=18;add_child(panel)
    var column=VBoxContainer.new();column.add_theme_constant_override("separation",4);panel.add_child(column)
    var bar=HBoxContainer.new();column.add_child(bar)
    clock_label=Label.new();clock_label.text="МИНСК";clock_label.clip_text=true;clock_label.size_flags_horizontal=Control.SIZE_EXPAND_FILL;bar.add_child(clock_label)
    refresh_button=Button.new();refresh_button.text="↻";refresh_button.tooltip_text="Обновить погоду";refresh_button.custom_minimum_size=Vector2(32,28);refresh_button.pressed.connect(func():_refresh(true));bar.add_child(refresh_button)
    var close=Button.new();close.text="✕";close.custom_minimum_size=Vector2(32,28);close.pressed.connect(close_phone);bar.add_child(close)
    route_label=Label.new();route_label.text="МЕТРО";route_label.clip_text=true;route_label.add_theme_font_size_override("font_size",15);route_label.add_theme_color_override("font_color",Color("#9bded5"));column.add_child(route_label)
    scroll=ScrollContainer.new();scroll.size_flags_vertical=Control.SIZE_EXPAND_FILL;scroll.horizontal_scroll_mode=ScrollContainer.SCROLL_MODE_DISABLED;scroll.mouse_filter=Control.MOUSE_FILTER_STOP;column.add_child(scroll)
    feed=VBoxContainer.new();feed.size_flags_horizontal=Control.SIZE_EXPAND_FILL;scroll.add_child(feed)
    home=VBoxContainer.new();home.size_flags_horizontal=Control.SIZE_EXPAND_FILL;feed.add_child(home)
    home_date=Label.new();home_date.clip_text=true;home_date.horizontal_alignment=HORIZONTAL_ALIGNMENT_CENTER;home.add_child(home_date)
    app_grid=GridContainer.new();app_grid.columns=3;app_grid.size_flags_horizontal=Control.SIZE_EXPAND_FILL;home.add_child(app_grid)
    for i in range(APP_NAMES.size()):
        var cell=VBoxContainer.new();cell.size_flags_horizontal=Control.SIZE_EXPAND_FILL;cell.add_theme_constant_override("separation",2);app_grid.add_child(cell)
        var button=TextureButton.new();button.texture_normal=ICON_TEXTURES[i];button.ignore_texture_size=true;button.stretch_mode=TextureButton.STRETCH_KEEP_ASPECT_CENTERED
        button.size_flags_horizontal=Control.SIZE_EXPAND_FILL;button.tooltip_text=APP_NAMES[i];button.disabled=APP_PAGES[i]==-2
        if not button.disabled:button.pressed.connect(_select_tab.bind(APP_PAGES[i]))
        cell.add_child(button);app_buttons.append(button)
        if i==8:
            calendar_day=Label.new();calendar_day.horizontal_alignment=HORIZONTAL_ALIGNMENT_CENTER;calendar_day.vertical_alignment=VERTICAL_ALIGNMENT_CENTER;calendar_day.mouse_filter=Control.MOUSE_FILTER_IGNORE
            button.add_child(calendar_day);calendar_day.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT);calendar_day.anchor_top=0.28;calendar_day.anchor_bottom=0.9
            calendar_day.add_theme_color_override("font_color",Color("#555555"))
        var caption=Label.new();caption.text=APP_NAMES[i];caption.horizontal_alignment=HORIZONTAL_ALIGNMENT_CENTER;caption.clip_text=true;caption.size_flags_horizontal=Control.SIZE_EXPAND_FILL
        cell.add_child(caption);app_captions.append(caption)
    page_title=_page("")
    weather=_page("ПОГОДА В МИНСКЕ\nПолучение текущей погоды…")
    route_page=_page("МЕТРО · Поездка")
    news=_page("Новости Минска\nЛента появится позже.")
    gallery=VBoxContainer.new();gallery.size_flags_horizontal=Control.SIZE_EXPAND_FILL;feed.add_child(gallery)
    var photos=GridContainer.new();photos.columns=3;photos.size_flags_horizontal=Control.SIZE_EXPAND_FILL;gallery.add_child(photos)
    for i in range(6):
        var photo=TextureRect.new();photo.texture=GALLERY_TEXTURES[i];photo.expand_mode=TextureRect.EXPAND_IGNORE_SIZE;photo.stretch_mode=TextureRect.STRETCH_KEEP_ASPECT_COVERED
        photo.custom_minimum_size=Vector2(40,60);photo.size_flags_horizontal=Control.SIZE_EXPAND_FILL;photo.mouse_filter=Control.MOUSE_FILTER_IGNORE;photos.add_child(photo)
    var gallery_note=Label.new();gallery_note.text="6 фото · миниатюры";gallery_note.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART;gallery.add_child(gallery_note)
    calendar=VBoxContainer.new();calendar.size_flags_horizontal=Control.SIZE_EXPAND_FILL;feed.add_child(calendar)
    var month_bar=HBoxContainer.new();calendar.add_child(month_bar)
    var previous=Button.new();previous.text="‹";previous.tooltip_text="Предыдущий месяц";previous.pressed.connect(_change_month.bind(-1));month_bar.add_child(previous)
    calendar_title=Label.new();calendar_title.clip_text=true;calendar_title.horizontal_alignment=HORIZONTAL_ALIGNMENT_CENTER;calendar_title.size_flags_horizontal=Control.SIZE_EXPAND_FILL;month_bar.add_child(calendar_title)
    var next=Button.new();next.text="›";next.tooltip_text="Следующий месяц";next.pressed.connect(_change_month.bind(1));month_bar.add_child(next)
    calendar_grid=GridContainer.new();calendar_grid.columns=7;calendar_grid.size_flags_horizontal=Control.SIZE_EXPAND_FILL;calendar.add_child(calendar_grid)
    var today=Button.new();today.text="Сегодня";today.pressed.connect(_current_month);calendar.add_child(today)
    home_button=Button.new();home_button.text="⌂  Домой";home_button.custom_minimum_size.y=30;home_button.pressed.connect(_select_tab.bind(-1));column.add_child(home_button)
    weather_request=HTTPRequest.new();weather_request.timeout=12;weather_request.body_size_limit=262144;add_child(weather_request);weather_request.request_completed.connect(_weather_received)
    _loader=PackLoader.new();add_child(_loader)
    _loader.progress.connect(func(message: String):
        if _loading:opener.text=message)
    _select_tab(-1);panel.hide()
    get_viewport().size_changed.connect(_layout_phone)
    _layout_phone()

func _page(text: String) -> Label:
    var label=Label.new();label.text=text;label.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART;label.size_flags_horizontal=Control.SIZE_EXPAND_FILL;feed.add_child(label);return label

func _select_tab(index: int) -> void:
    _selected_tab=index
    home.visible=index==-1;weather.visible=index==0;route_page.visible=index==1;news.visible=index==2;gallery.visible=index==3;calendar.visible=index==4
    page_title.visible=index>=0
    if index>=0:page_title.text=["Погода","Моя поездка","Новости","Галерея","Календарь"][index]
    refresh_button.visible=index==0;home_button.visible=index!=-1;route_label.visible=index==1
    if index==0:_refresh()
    if index==4:_current_month()
    scroll.scroll_vertical=0

func _current_month() -> void:
    var date=Time.get_datetime_dict_from_unix_time(int(Time.get_unix_time_from_system())+10800)
    calendar_year=int(date.year);calendar_month=int(date.month);_build_calendar()

func _change_month(step: int) -> void:
    calendar_month+=step
    if calendar_month<1:calendar_month=12;calendar_year-=1
    elif calendar_month>12:calendar_month=1;calendar_year+=1
    _build_calendar()

func _build_calendar() -> void:
    for child in calendar_grid.get_children():
        calendar_grid.remove_child(child);child.queue_free()
    calendar_title.text="%s %d" % [MONTHS[calendar_month-1],calendar_year]
    for weekday in ["Пн","Вт","Ср","Чт","Пт","Сб","Вс"]:_calendar_cell(weekday,false,true)
    var first=Time.get_unix_time_from_datetime_dict({"year":calendar_year,"month":calendar_month,"day":1,"hour":0,"minute":0,"second":0})
    var date=Time.get_datetime_dict_from_unix_time(first)
    var offset=(int(date.weekday)+6)%7
    var next_month=calendar_month+1;var next_year=calendar_year
    if next_month>12:next_month=1;next_year+=1
    var end=Time.get_unix_time_from_datetime_dict({"year":next_year,"month":next_month,"day":1,"hour":0,"minute":0,"second":0})
    var days=int((end-first)/86400)
    for i in range(42):
        var day=i-offset+1
        var current=day==int(_today.get("day",0)) and calendar_month==int(_today.get("month",0)) and calendar_year==int(_today.get("year",0))
        _calendar_cell(str(day) if day>=1 and day<=days else "",current,false)

func _calendar_cell(text: String,current: bool,heading: bool) -> void:
    var cell=Label.new();cell.text=text;cell.horizontal_alignment=HORIZONTAL_ALIGNMENT_CENTER;cell.vertical_alignment=VERTICAL_ALIGNMENT_CENTER;cell.size_flags_horizontal=Control.SIZE_EXPAND_FILL
    cell.add_theme_font_size_override("font_size",maxi(10,_ui_font-2));cell.custom_minimum_size.y=maxf(20.0,float(_ui_font)*1.6)
    if heading:cell.add_theme_color_override("font_color",Color("#8fb5cc"))
    if current:
        var highlight=StyleBoxFlat.new();highlight.bg_color=Color("#147aa3");highlight.set_corner_radius_all(7);cell.add_theme_stylebox_override("normal",highlight)
    calendar_grid.add_child(cell)

func available() -> bool:
    return is_instance_valid(service) and service.running and service.role=="passenger" and is_instance_valid(service.player) and service.player.active and service.train.camera_mode=="walk"

func toggle() -> void:
    if opened:close_phone()
    elif available():open_phone()

func open_phone() -> void:
    if not available() or _loading:return
    opened=true;_clear_gestures();_hold_still()
    _last_second=-1;_update_status();_select_tab(-1)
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
    if font_size==_ui_font and panel.size.is_equal_approx(_ui_size):return
    _ui_size=panel.size
    _ui_font=font_size
    panel.theme.default_font_size=font_size
    weather.add_theme_font_size_override("font_size",font_size+2)
    route_label.add_theme_font_size_override("font_size",maxi(12,font_size-3))
    var icon_size=clampf((panel.size.x-32.0)/3.0,36.0,100.0)
    app_grid.add_theme_constant_override("h_separation",6);app_grid.add_theme_constant_override("v_separation",maxi(8,int(panel.size.y*0.035)))
    for i in range(app_buttons.size()):
        app_buttons[i].custom_minimum_size=Vector2(0,icon_size)
        app_captions[i].add_theme_font_size_override("font_size",clampi(int(panel.size.x/20.0),9,15))
    home_date.add_theme_font_size_override("font_size",font_size)
    calendar_day.add_theme_font_size_override("font_size",int(icon_size*0.43))
    if calendar_month>0:_build_calendar()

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
    var date_key="%04d-%02d-%02d" % [int(date.year),int(date.month),int(date.day)]
    if date_key!=_date_key:
        _date_key=date_key;_today=date
        home_date.text="%d · %s · %d" % [int(date.day),MONTHS[int(date.month)-1],int(date.year)]
        calendar_day.text=str(int(date.day))
        if _selected_tab==4:_current_month()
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
