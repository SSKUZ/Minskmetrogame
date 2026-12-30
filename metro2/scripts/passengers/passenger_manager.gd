extends Node3D
const Spawner=preload("res://scripts/passengers/passenger_spawner.gd")
const Layout=preload("res://scripts/passengers/passenger_train_adapter.gd")
const Navigation=preload("res://scripts/passengers/passenger_navigation.gd")
const Boarding=preload("res://scripts/passengers/passenger_boarding.gd")
@export_range(0,200) var passenger_count := 32
@export_range(0,200) var boarding_count := 24
var agents: Array=[]
var layout=Layout.new()
var navigation=Navigation.new()
var spawner=Spawner.new()
var boarding=Boarding.new()
var clock := 0.0
var speed := 0.0
var acceleration := 0.0
var exchange_enabled := false
var _walking_cursor:=0
var _critical_cursor:=0
var _walking_replan_frame:=-1
const CELL_METRES := 1.5
const OPTIONAL_WORK_USEC := 1900
const TOTAL_WALK_WORK_USEC := 3200
var _work_frame:=-1
var _work_us:=0
var _work_started:=-1
var _work_stats: Dictionary={}
var _cells: Dictionary={}
var _indexed: Dictionary={}
var _train_indexed: Dictionary={}
var _visibility_epoch:=0

func note_work(key: String, amount: int=1) -> void:
    _work_stats[key]=int(_work_stats.get(key,0))+amount

func take_work_stats() -> Dictionary:
    var snapshot:=_work_stats
    _work_stats={}
    return snapshot

func _sync_work_frame() -> void:
    var frame:=Engine.get_physics_frames()
    if frame==_work_frame: return
    _work_frame=frame
    _work_us=0
    _work_started=-1

func _work_used(now: int) -> int:
    return _work_us+(now-_work_started if _work_started>=0 else 0)

func work_available() -> bool:
    _sync_work_frame()
    return _work_used(Time.get_ticks_usec())<OPTIONAL_WORK_USEC

func begin_work() -> int:
    _sync_work_frame()
    _work_started=Time.get_ticks_usec()
    return _work_started

func end_work(start: int) -> void:
    var previous:=_work_us
    _work_us+=Time.get_ticks_usec()-start
    _work_started=-1
    if previous<OPTIONAL_WORK_USEC and _work_us>=OPTIONAL_WORK_USEC:
        note_work("budget_frames")

func route_deadline() -> int:
    _sync_work_frame()
    var now:=Time.get_ticks_usec()
    return now+maxi(0,OPTIONAL_WORK_USEC-_work_used(now))

func take_walking_replan() -> bool:
    var frame: int=Engine.get_physics_frames()
    if _walking_replan_frame==frame or not work_available(): return false
    _walking_replan_frame=frame
    return true

func _cell_at(point: Vector3) -> Vector3i:
    return Vector3i((point/CELL_METRES).floor())

func index_person(person: Node3D) -> void:
    var id:=person.get_instance_id()
    if person.space=="train": _train_indexed[id]=person
    else: _train_indexed.erase(id)
    var cell:=_cell_at(person.global_position)
    if _indexed.has(id):
        var entry: Dictionary=_indexed[id]
        entry.epoch=_visibility_epoch
        if entry.cell==cell: return
        _erase_index(id)
    if not _cells.has(cell): _cells[cell]=[]
    _cells[cell].append(person)
    _indexed[id]={"cell":cell,"person":person,"epoch":_visibility_epoch}

func _erase_index(id: int) -> void:
    var entry: Dictionary=_indexed[id]
    var cell: Vector3i=entry.cell
    _cells[cell].erase(entry.person)
    if _cells[cell].is_empty(): _cells.erase(cell)
    _indexed.erase(id)

func _sync_index(active: Array) -> void:
    _visibility_epoch+=1
    for person in active:
        if not person.has_meta("platform_placement_pending"): index_person(person)
    for id in _indexed.keys():
        if int(_indexed[id].epoch)==_visibility_epoch: continue
        _erase_index(id)
        _train_indexed.erase(id)

func prepare_spatial_index(active: Array) -> void:
    _sync_index(active)

func people_near(point: Vector3, metres: float, height: float=1.25) -> Array:
    return people_in_box(point,point,metres,height)

func people_in_box(a: Vector3,b: Vector3,margin: float,height: float=1.25) -> Array:
    var reach:=Vector3(margin,height,margin)
    var low:=a.min(b)-reach
    var high:=a.max(b)+reach
    var first:=_cell_at(low)
    var last:=_cell_at(high)
    var result: Array=[]
    for x in range(first.x,last.x+1):
        for y in range(first.y,last.y+1):
            for z in range(first.z,last.z+1):
                for person in _cells.get(Vector3i(x,y,z),[]):
                    if not is_instance_valid(person) or person.is_queued_for_deletion(): continue
                    var p: Vector3=person.global_position
                    if p.x>=low.x and p.x<=high.x and p.y>=low.y and p.y<=high.y and p.z>=low.z and p.z<=high.z:
                        result.append(person)
    return result

func after_door_work() -> void:
    pass

func configure(train: Node3D,doors: Node,stop_offset: float,obstacles: Array[Rect2]) -> void:
    layout.configure(train,doors)
    navigation.obstacles=obstacles
    agents=spawner.spawn(self,passenger_count,navigation,layout.doors)
    for a in agents:
        a.navigation=navigation
        a.wants_board=a.id<boarding_count
        if not a.wants_board:a.position.x=-3.3-float(a.id%2)*0.7
    boarding.layout=layout;boarding.navigation=navigation;boarding.platform_root=self
    boarding.assign(agents,stop_offset)

func request_alight() -> void:
    boarding.request_alight(agents)

func complete() -> bool:
    return boarding.complete(agents)

func riding_people() -> Array:
    return _train_indexed.values()

func simulation_agents() -> Array:
    return agents

func _physics_process(delta: float) -> void:
    var dt:=minf(delta,0.1)
    clock+=dt
    var active: Array=simulation_agents()
    prepare_spatial_index(active)
    boarding.update(active,exchange_enabled)
    var count: int=active.size()
    var critical: Array[Node3D]=[]
    var walking: Array[Node3D]=[]
    for offset in count:
        var a: Node3D=active[(_walking_cursor+offset)%count]
        if not is_instance_valid(a) or a.is_queued_for_deletion(): continue
        a.idle(dt,speed,acceleration)
        if a.state=="standingUp" and a.animation.finished():
            a.visual.position=Vector3.ZERO
            a.state="exitQueued";a.animation.play("Idle")
        elif a.state=="sittingDown" and a.animation.finished():
            a.state="seated";a.animation.play("Sit idle (chair)")
        elif a.state=="aligningSeat":
            a.current_speed=move_toward(a.current_speed,0.0,dt*2.4)
            a.rotation.y=rotate_toward(a.rotation.y,float(a.slot.heading),dt*2.8)
            if absf(angle_difference(a.rotation.y,float(a.slot.heading)))<.025:
                a.rotation.y=float(a.slot.heading)
                a.state="sittingDown"
                a.animation.play("Sit down (chair)",false)
            continue
        if a.path.is_empty():
            a.step_credit=0.0
            continue
        if a.state in ["boarding","alighting","returning"]:
            if exchange_enabled and boarding.can_step(a): critical.append(a)
        elif bool(a.get_meta("clearing_door",false)):
            critical.append(a)
        else:
            walking.append(a)
    var served:=0
    var crossing_count:=critical.size()
    for i in crossing_count:
        var a: Node3D=critical[(_critical_cursor+i)%crossing_count]
        if i>0 and _work_us>=TOTAL_WALK_WORK_USEC:
            a.step_credit=minf(.1,a.step_credit+dt)
            note_work("crossing_steps_deferred")
            continue
        _step_walker(a,dt,active)
        served+=1
    if crossing_count>0: _critical_cursor=(_critical_cursor+maxi(1,served))%crossing_count
    var deferred: Node3D
    for a in walking:
        if not work_available():
            a.step_credit=minf(.1,a.step_credit+dt)
            note_work("steps_deferred")
            if deferred==null: deferred=a
            continue
        _step_walker(a,dt,active)
    if count>0:
        _walking_cursor=active.find(deferred) if deferred!=null else (_walking_cursor+1)%count
    after_door_work()

func _step_walker(a: Node3D,dt: float,active: Array) -> void:
    var elapsed: float=minf(.1,dt+a.step_credit)
    a.step_credit=0.0
    var started:=begin_work()
    var completed: bool=a.step(elapsed,active,people_near(a.global_position,1.8))
    end_work(started)
    index_person(a)
    if not completed: return
    match a.state:
        "queueing":a.state="queued";a.animation.play("Idle")
        "settling":
            if a.slot.get("seated",false):
                a.state="aligningSeat";a.animation.play("Idle")
            else:a.state="riding";a.animation.play("Idle")
        "clearingCarDoor":
            a.remove_meta("clearing_door")
            a.state="riding";a.animation.play("Idle")
        "leaving":
            a.remove_meta("clearing_door")
            a.state="waitingNextTrain";a.animation.play("Idle")

func doors_clear() -> bool:
    for d in layout.doors:
        if d.active!=null:return false
    for a in agents:
        if a.state in ["boarding","alighting","returning","aligningSeat","sittingDown","standingUp"]:return false
    return true
