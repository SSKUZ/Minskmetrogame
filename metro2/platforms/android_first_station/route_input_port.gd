extends Node
## Existing INFO controller and native recordings, fed by this route's real state.
const Bank = preload("res://audio/audio_resources.gd")
const Announcer = preload("res://audio/metro_announcer.gd")
const Info = preload("res://audio/controllers/info_controller.gd")
const Tracker = preload("res://audio/controllers/station_position_tracker.gd")
class AudioPort extends Node:
    var announcer: Node
    var info: Node
var audio: AudioPort
var tracker: RefCounted
var bank: RefCounted
var owner_route: Node
var passenger_mode := false
var applying_auto_input := false
var _state: Dictionary = {}

func initialize_audio() -> bool:
    var catalog: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://audio/data/android_route_catalog.json"))
    bank = Bank.new()
    if not bank.configure(catalog): return false
    audio = AudioPort.new()
    add_child(audio)
    audio.announcer = Announcer.new()
    audio.announcer.bank = bank
    audio.add_child(audio.announcer)
    audio.announcer.configure_routes(catalog.route_events)
    audio.info = Info.new()
    audio.add_child(audio.info)
    audio.info.bind(audio.announcer)
    audio.info.set_mode("auto" if passenger_mode else "manual")
    var notices: Array[String] = []
    for id in catalog.service_notice_events: notices.append(str(id))
    audio.info.configure_service_events(notices)
    tracker = Tracker.new()
    tracker.route_ids = ["malinovka","petrovshchina"]
    var points: Array[Dictionary] = []
    for record in owner_route.stations:
        points.append({"id":str(record.info_id),"position":owner_route.path.position_at(float(record.stop_z)),"side":-1})
    tracker.configure(points,"forward")
    return true

func _sync_info() -> void:
    if audio==null or not is_instance_valid(owner_route.train): return
    var train: Node3D = owner_route.train
    _state = tracker.update(train.train.global_position)
    if _state.is_empty(): return
    audio.info.set_route_context(str(_state.station_id),str(_state.next_station_id),"forward",str(_state.visit_id))
    var stopped: bool = bool(_state.at_station) and absf(train.speed)<0.05
    var open: bool = float(train.door_system.side_open.get(-1,0.0))>=0.99
    var approaching: bool = float(_state.distance_m)>tracker.stop_radius_m and train.distance>=float(tracker.stations[tracker.active_index].position.z) and absf(train.speed)>0.05
    audio.info.update_train_state(approaching,stopped,open,train.door_system.can_move())

func _physics_process(_delta: float) -> void:
    if audio==null or not owner_route.ready_for_service: return
    _sync_info()
    if passenger_mode:
        audio.info.on_auto_approach()
        audio.info.on_auto_departure()
        audio.info.on_auto_service()

func passenger_information() -> Dictionary:
    if not is_instance_valid(owner_route) or not is_instance_valid(owner_route.train): return {}
    var train: Node3D = owner_route.train
    var at_depot: bool = train.distance>float(owner_route.stations[0].high)
    var target: int = 0 if train.distance>=float(owner_route.stations[0].stop_z)-1.0 else 1
    var record: Dictionary = owner_route.stations[target]
    var stopped: bool = absf(train.distance-float(record.stop_z))<1.0 and absf(train.speed)<0.05
    var location: String = "ДЕПО МАЛИНОВКА" if at_depot else "ПЕРЕГОН"
    for station in owner_route.stations:
        if train.distance>=float(station.low) and train.distance<=float(station.high):
            location = str(station.title)
            break
    return {"current_station":location,
        "next_station":str(record.title) if not stopped else ("ПЕТРОВЩИНА" if target==0 else "КОНЕЦ МАРШРУТА"),
        "at_station":stopped}

func press_info() -> String:
    if audio==null: return "Ресурсы информатора не готовы"
    _sync_info()
    var message: String = audio.info.press_info()
    owner_route.host.notice(message)
    return message

func _exit_tree() -> void:
    if audio!=null and is_instance_valid(audio.announcer): audio.announcer.stop_all()
