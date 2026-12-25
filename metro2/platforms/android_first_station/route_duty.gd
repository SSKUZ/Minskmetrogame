extends Node
## Decorative original officer. No inspection/departure authority.
class DecorativeService extends "res://scripts/passengers/station_duty_service.gd":
    func _prepare_geometry(id: String,root: Node3D) -> void:
        if terminals.has(id):
            terminals[id].geometry_ready=preload("res://modules/gameplay/walk_lite.gd").verify_floor(root.get_meta("metro_walk_lite_data",{}))

    func _mirror_wait(root: Node3D,nav: RefCounted,id: String) -> Vector3:
        var preferred: Vector3=super._mirror_wait(root,nav,id)
        if not preferred.is_finite(): return preferred
        for offset in [Vector3.ZERO,Vector3(0,0,.8),Vector3(0,0,-.8),Vector3(0,0,1.6),Vector3(0,0,-1.6)]:
            var point: Vector3=preferred+offset
            if not nav.platform.has_point(Vector2(point.x,point.z)) or not nav.clear_segment(point,point): continue
            var occupied: bool=false
            for person in manager.agents:
                if is_instance_valid(person) and absf(person.global_position.y-point.y)<1.5 and Vector2(person.global_position.x-point.x,person.global_position.z-point.z).length()<.85:
                    occupied=true;break
            if not occupied: return point
        return Vector3(INF,INF,INF)

var session: Node
var duty: RefCounted
var active:=false

func initialize_route(owner_session: Node) -> void:
    session=owner_session
    duty=DecorativeService.new()
    duty.configure(session.line.crowd)
    for index in session.line.platform_data:
        register_platform(int(index),session.line.platform_data[index].node)

func register_platform(index: int,root: Node3D) -> void:
    if str(session.line.stations[index].module_id)!="malinovka": return
    duty.add_platform(session.line.stations[index],root,session.line.platform_data[index].navigation)
    if duty.terminals.has("malinovka"):
        var actor: Node3D=duty.terminals.malinovka.actor
        preload("res://modules/passenger_npc_viewer/pilotka.gd").apply(actor.visual)
        actor.velocity_mps=0.0
        actor.set_duty_state("IDLE")

func _physics_process(delta: float) -> void:
    if not is_instance_valid(session) or not session.running: return
    for actor in duty.actors():
        actor.velocity_mps=0.0
        actor.set_duty_state("IDLE")
        actor.animate(delta)
