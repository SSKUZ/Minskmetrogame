extends Node
## Bind the existing TZ67 inspection and TZ68 officer to the native Mini host.
const Core = preload("res://modules/core_gameplay/game_session_manager.gd")
const Duty = preload("res://platforms/android_first_station/route_duty_presentation.gd")
var session: Node
var core: Node
var duty: RefCounted
var hud: CanvasLayer
var active:=false
var permission:=false
var _visit:=""
var _departing:=false
var _evict_started:=false
var _depot_busy:=false
var _depot_ready:=false

func initialize_route(owner_session: Node) -> void:
    session=owner_session
    core=Core.new()
    core.set_meta("embedded",true)
    add_child(core)
    core.set_physics_process(false)
    core.initialize()
    # One physical platform pass; the real consist still has four cars.
    core.rules["platform_inspection"]=true
    core.rules["inspection_stage_seconds"]={"enter":7.0,"inspect":.25,"exit":6.5,"signal":1.0}
    duty=Duty.new()
    duty.configure(session.line.crowd)
    duty._train_geometry_ready=true # Called after successful native prepare_train.
    hud=core.attach_hud()
    core.ports={"inspection":duty.present,"fade":hud.fade,"evict":_evict}
    core.set_meta("station_duty_player",session.player)
    duty.bind_session(core)
    for index in session.line.platform_data:
        register_platform(int(index),session.line.platform_data[index].node)

func register_platform(index: int,root: Node3D) -> void:
    if str(session.line.stations[index].module_id)!="malinovka": return
    duty.add_platform(session.line.stations[index],root,session.line.platform_data[index].navigation)
    if duty.terminals.has("malinovka"):
        preload("res://modules/passenger_npc_viewer/pilotka.gd").apply(duty.terminals.malinovka.actor.visual)

func _all_npcs_alighted() -> bool:
    return is_instance_valid(session) and is_instance_valid(session.line.crowd) and session.line.crowd.terminal_clear()

func can_depart() -> bool:
    return active and permission and core.inspection.cleared and _depot_ready and _all_npcs_alighted()

func _evict(_data: Dictionary) -> bool:
    if not _evict_started:
        _evict_started=true
        session._safe_station=0
        session.respawn("Конечная станция. Пожалуйста, покиньте вагон")
    return true

func _physics_process(delta: float) -> void:
    if not is_instance_valid(session) or not session.running: return
    var train: Node3D=session.train
    if _depot_ready and not session.line.tokens.has("depot_malinovka"): _depot_ready=false
    if int(train.trip_direction)<0 and session.automatic.target==0 and not _depot_ready and not _depot_busy:
        _ensure_depot()
    var station: int=session.station_at_train()
    var key: String=str(train.get_meta("dispatch_train_id","player"))+":"+str(session.automatic.visit)
    if station==0 and int(train.trip_direction)<0 and absf(train.speed)<.05 and key!=_visit:
        _visit=key
        active=true
        permission=false
        _departing=false
        _evict_started=false
        core.route.create_trip(-1,"malinovka",key)
        core.inspection.reset()
        core.terminal.revoke()
        core.event.emit("terminal_arrived",{"station":"malinovka"})
    core.now+=minf(delta,.1)
    core.modes.mode=session.role
    var aboard: bool=is_instance_valid(session.player.aboard)
    var on_platform: bool=not aboard and session.line.station_at_point(session.player.global_position)==session.line.station_instance(0)
    core.facts={"speed_mps":absf(train.speed),"doors_open":float(train.door_system.openness)>=.99,
        "alighting_complete":_all_npcs_alighted(),"player_in_saloon":aboard and not session.driver_seated,
        "player_aboard":aboard,"player_on_safe_platform":on_platform,
        "safe_platform_ready":session.line.host.platform_spawn_ready(0),"inspector_observed":true}
    core.facts.merge(duty.evidence(),true)
    core.facts.merge(hud.evidence(),true)
    core._update_transfer()
    if active and not _departing:
        if core.inspection.stage=="waiting" and bool(core.facts.doors_open) and bool(core.facts.alighting_complete) and duty.check_ready(): core.inspection.begin()
        core.inspection.update(minf(delta,.1))
        if core.inspection.cleared and _all_npcs_alighted() and not permission:
            permission=true
            core.terminal.permission=true
            core.event.emit("depot_permission",{"allowed":true,"text":"РАЗРЕШЕНО СЛЕДОВАНИЕ В ДЕПО"})
        if not core.inspection.cleared and permission:
            permission=false
            core.event.emit("depot_permission",{"allowed":false})
        if permission and absf(train.speed)>.05:
            _departing=true
            core.event.emit("depot_departing",{"station":"malinovka"})
    duty.guard_doors(train.door_system)
    duty.update(delta)
    if _departing:
        var tail: float=float(train.distance)+float(train._train_bounds.position.z)
        if tail>float(session.line.stations[0].high):
            core.event.emit("tail_cleared",{"station":"malinovka"})
            active=false
            _departing=false

func _ensure_depot() -> void:
    _depot_busy=true
    if session.line.tokens.has("depot_malinovka"):
        _depot_ready=true
    else:
        var loaded: Dictionary=await session.line.loader.load_module("depot_malinovka",session.line,"scene")
        if loaded.get("ready",false):
            session.line.tokens.depot_malinovka=str(loaded.release.owner_token)
            _depot_ready=true
        else:
            session.ui.notice("Не готово депо Малиновка: "+str(loaded.get("error","")))
            _depot_busy=false
            return # Keep the existing departure interlock; permit a later retry.
    _depot_busy=false
