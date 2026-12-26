extends Node
## Decorative original officer. No inspection/departure authority.
class DecorativeService extends "res://scripts/passengers/station_duty_service.gd":
    func _prepare_geometry(id: String,root: Node3D) -> void:
        if terminals.has(id):
            terminals[id].geometry_ready=preload("res://modules/gameplay/walk_lite.gd").verify_floor(root.get_meta("metro_walk_lite_data",{}))

    func bind_platform(station: Dictionary,root: Node3D,nav: RefCounted) -> void:
        var id: String=str(station.module_id)
        if terminals.has(id): return
        add_platform(station,root,nav)
        if not terminals.has(id): return
        var actor: Node3D=terminals[id].actor
        preload("res://modules/passenger_npc_viewer/pilotka.gd").apply(actor.visual)
        actor.velocity_mps=0.0
        actor.set_duty_state("IDLE")

var session: Node
var duty: RefCounted
var presentation_step:=0.0

func initialize_route(owner_session: Node) -> void:
    session=owner_session
    duty=DecorativeService.new()
    duty.configure(session.line.crowd)
    for index in session.line.platform_data:
        register_platform(int(index),session.line.platform_data[index].node)

func register_platform(index: int,root: Node3D) -> void:
    duty.bind_platform(session.line.stations[index],root,session.line.platform_data[index].navigation)

func _physics_process(delta: float) -> void:
    if not is_instance_valid(session) or not session.running or duty.terminals.is_empty(): return
    presentation_step+=delta
    if presentation_step<1.0/30.0: return
    var dt: float=minf(presentation_step,.10)
    presentation_step=0.0
    var train: Node3D=session.train
    var doors: Node=train.door_system
    for entry in duty.terminals.values():
        var actor: Node3D=entry.actor
        if not is_instance_valid(actor): continue
        var serving: bool=train.train.visible and absf(float(train.distance)-actor.global_position.z)<115.0
        if not serving and absf(session.host.camera.global_position.z-actor.global_position.z)>180.0: continue
        var focus: Vector3=entry.waiting
        var phase: String="waiting"
        if serving:
            var offset: float=clampf(actor.global_position.z-float(train.distance),train._train_bounds.position.z,train._train_bounds.end.z)
            focus=Vector3(train.track_x,2.1,train.distance+offset+float(train.trip_direction)*(-3.0))
            phase="approach"
            if absf(train.speed)<.05:
                phase="stopped"
                if doors.target_open:
                    entry.observed_opening=true
                    phase="passengers"
                elif bool(entry.get("observed_opening",false)):
                    phase="dispatch"
            elif entry.get("presentation_phase","") in ["passengers","dispatch","departure"]:
                phase="departure"
            else:
                entry.observed_opening=false
        else:
            entry.observed_opening=false
        entry.presentation_phase=phase
        actor.observe_platform(entry.waiting,focus,session.line.crowd.simulation_agents(),dt,serving,phase,entry.mirror)
