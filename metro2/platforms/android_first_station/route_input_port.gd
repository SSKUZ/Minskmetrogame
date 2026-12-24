extends Node
## Existing INFO controller and native recordings, fed by this route's real state.
const Bank = preload("res://audio/audio_resources.gd")
const Announcer = preload("res://audio/metro_announcer.gd")
const Info = preload("res://audio/controllers/info_controller.gd")
const Tracker = preload("res://audio/controllers/station_position_tracker.gd")
class AudioPort extends Node:
    var announcer: Node
    var info: Node
    var bank: RefCounted
    var train_audio: Node
    var effects: Node
    var _last_speed := 0.0
    var _motion_sampled := false
var audio: AudioPort
var tracker: RefCounted
var bank: RefCounted
var owner_route: Node
var passenger_mode := false
var applying_auto_input := false
var _state: Dictionary = {}
var _boundary_next: Dictionary = {}
var _button: Button

func initialize_audio() -> bool:
    var catalog: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://audio/data/android_route_catalog.json"))
    _boundary_next = catalog.get("boundary_next_stations",{})
    bank = Bank.new()
    if not bank.configure(catalog): return false
    audio = AudioPort.new()
    add_child(audio)
    audio.bank = bank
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
    tracker.route_ids = owner_route.layout.station_module_ids
    var points: Array[Dictionary] = []
    for record in owner_route.stations:
        points.append({"id":str(record.info_id),"position":owner_route.path.position_at(float(record.stop_z)),"side":-1})
    tracker.configure(points,"forward")
    return true

func _sync_info() -> void:
    if audio==null or not is_instance_valid(owner_route.train): return
    var train: Node3D = owner_route.train
    tracker.set_direction("forward" if train.trip_direction>0 else "reverse")
    for index in range(tracker.stations.size()):
        tracker.stations[index].position = owner_route.path.position_at(float(owner_route.stations[index].stop_z),train.track_x)
    # LineTrain poses cars independently; its container stays on the first track.
    # INFO follows the authoritative path reference on the currently assigned track.
    _state = tracker.update(owner_route.path.position_at(train.distance,train.track_x))
    if _state.is_empty():
        # Keep the last visit's door/motion state current between station zones.
        # This lets a pending post-close notice finish through the same controller.
        audio.info.update_train_state(false,false,float(train.door_system.openness)>=0.99,train.door_system.can_move())
        return
    var next_id: String = str(_state.next_station_id)
    if next_id.is_empty():
        next_id=str(_boundary_next.get(str(_state.station_id)+"|"+tracker.direction,""))
    audio.info.set_route_context(str(_state.station_id),next_id,tracker.direction,str(_state.visit_id))
    var stopped: bool = bool(_state.at_station) and absf(train.speed)<0.05
    var open: bool = float(train.door_system.openness)>=0.99
    var approaching: bool = float(_state.distance_m)>tracker.stop_radius_m and (train.distance-float(tracker.stations[tracker.active_index].position.z))*float(train.trip_direction)>=0.0 and absf(train.speed)>0.05
    audio.info.update_train_state(approaching,stopped,open,train.door_system.can_move())

func _physics_process(_delta: float) -> void:
    if audio==null or not owner_route.ready_for_service: return
    if passenger_mode and is_instance_valid(owner_route.gameplay): return
    _sync_info()
    if passenger_mode:
        audio.info.on_auto_approach()
        audio.info.on_auto_departure()
        audio.info.on_auto_service()
    elif audio.info._doors_opened_this_visit and audio.info._departure_used and not audio.info._service_used and audio.info.doors_closed and not audio.info.stopped and not audio.announcer.is_busy():
        # The existing visit token consumes this phase once, including repeated
        # close events and CAB_A/CAB_B handoffs. Station INFO remains manual.
        audio.info.press_info()

func passenger_information() -> Dictionary:
    if not is_instance_valid(owner_route) or not is_instance_valid(owner_route.train): return {}
    var train: Node3D = owner_route.train
    var at_depot: bool = train.distance>float(owner_route.stations[0].high)
    var target: int = int(owner_route.automatic.target) if is_instance_valid(owner_route.automatic) else 0
    var travel: int = train.trip_direction
    if not is_instance_valid(owner_route.automatic) or owner_route.host.route_role=="driver":
        var found := false
        var order: Array = owner_route.stations.duplicate()
        if travel<0: order.reverse()
        for candidate in order:
            if (train.distance-float(candidate.stop_z))*float(travel)>=-1.0:
                target = int(candidate.index)
                found = true
                break
        if not found: target = owner_route.stations.size()-1 if travel>0 else 0
    var record: Dictionary = owner_route.stations[target]
    var stopped: bool = absf(train.distance-float(record.stop_z))<1.0 and absf(train.speed)<0.05
    var location: String = "ДЕПО МАЛИНОВКА" if at_depot else "ПЕРЕГОН"
    for station in owner_route.stations:
        if train.distance>=float(station.low) and train.distance<=float(station.high):
            location = str(station.title)
            break
    var following: int = target+travel
    return {"current_station":location,
        "next_station":str(record.title) if not stopped else (str(owner_route.stations[following].title) if following>=0 and following<owner_route.stations.size() else "ГРАНИЦА УЧАСТКА"),
        "at_station":stopped}

func press_info() -> String:
    if audio==null: return "Ресурсы информатора не готовы"
    _sync_info()
    var message: String = audio.info.press_info()
    owner_route.host.notice(message)
    return message

func _exit_tree() -> void:
    if audio!=null and is_instance_valid(audio.announcer): audio.announcer.stop_all()
