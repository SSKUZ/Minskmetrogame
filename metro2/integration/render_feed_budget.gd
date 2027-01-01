extends Node
## A small queue per viewing viewport. Requests are coalesced by destination.
## 3D images share one render slot per frame; inexpensive 2D panels use another.
const KEY := &"metro_render_feed_budget"
const SUSPENDED := &"metro_render_feeds_suspended"
const STATION_LIGHT_LAYER := 1 << 15
const PRIORITY := {"cab_mirror":3,"station_mirror":2,"decorative_reflection":1,
    "passenger_ticker":2,"destination_sign":3}
const MAX_WAIT_US := 500000
const PRESSURED_FRAME_SECONDS := .040
const MAX_PRESSURE_DEFER_US := 220000

var _pending: Dictionary = {}
var _tracked_targets: Dictionary = {}
var _elections: Dictionary = {}
var _election_frame := -1
var _counts: Dictionary = {}
var _last_views: Dictionary = {}
var _interval_us := 0
var _timed_us := 0
var _dispatches := 0
var _coalesced := 0
var _discarded := 0
var _last_3d_dispatch_frame := -2
var _pressure_deferrals := 0

static func _for_view(viewer: Viewport) -> Node:
    if viewer.has_meta(KEY):
        var existing: Node = viewer.get_meta(KEY)
        if is_instance_valid(existing): return existing
    var scheduler: Node = load("res://integration/render_feed_budget.gd").new()
    scheduler.name = "MetroRenderFeedBudget"
    scheduler.process_priority = 100
    scheduler.set_process(false)
    viewer.set_meta(KEY,scheduler)
    # Requests also originate from prepared signage during scene activation.
    viewer.call_deferred("add_child",scheduler)
    return scheduler

static func set_suspended(viewer: Viewport, suspended: bool) -> void:
    viewer.set_meta(SUSPENDED,suspended)
    var scheduler: Node = viewer.get_meta(KEY,null) if viewer.has_meta(KEY) else null
    if suspended and is_instance_valid(scheduler): scheduler.call("_suspend")

static func request(origin: Node, target: SubViewport, kind: String, guard: Callable = Callable(),
        applied: Callable = Callable()) -> void:
    if not is_instance_valid(target) or not target.is_inside_tree() or not origin.is_inside_tree(): return
    var viewer := origin.get_viewport()
    if bool(viewer.get_meta(SUSPENDED,false)): return
    var scheduler := _for_view(viewer)
    scheduler.call("_queue",origin,target,kind,guard,applied)

func _suspend() -> void:
    _discarded+=_pending.size()
    _pending.clear()
    _elections.clear()
    _election_frame=-1
    for reference in _tracked_targets.values():
        var target := reference.get_ref() as SubViewport
        if is_instance_valid(target): target.render_target_update_mode=SubViewport.UPDATE_DISABLED
    set_process(false)

func _queue(origin: Node, target: SubViewport, kind: String, guard: Callable, applied: Callable) -> void:
    var id := target.get_instance_id()
    if not _tracked_targets.has(id):
        _tracked_targets[id] = weakref(target)
        target.tree_exiting.connect(_forget_target.bind(id),CONNECT_ONE_SHOT)
    var old: Dictionary = _pending.get(id,{})
    if not old.is_empty(): _coalesced+=1
    _pending[id] = {"origin":weakref(origin),"view":weakref(target),"guard":guard,"kind":kind,"applied":applied,
        "queued":old.get("queued",Time.get_ticks_usec())}
    set_process(true)

func _forget_target(id: int) -> void:
    _pending.erase(id)
    _tracked_targets.erase(id)
    for views in _last_views.values(): views.erase(id)
    if _pending.is_empty(): set_process(false)

func _process(delta: float) -> void:
    var started := Time.get_ticks_usec()
    var frame:=Engine.get_process_frames()
    var primary_needs_space: bool=delta>=PRESSURED_FRAME_SECONDS and frame==_last_3d_dispatch_frame+1
    if _interval_us == 0: _interval_us = started
    var best: Dictionary = {}
    for id in _pending.keys():
        var row: Dictionary = _pending[id]
        var producer: Node = row.origin.get_ref()
        var view: SubViewport = row.view.get_ref()
        var age: int = started-int(row.queued)
        if (not is_instance_valid(producer) or not producer.is_inside_tree() or not producer.can_process()
                or not is_instance_valid(view) or not view.is_inside_tree() or age>MAX_WAIT_US):
            _discarded+=1
            _pending.erase(id)
            continue
        if row.guard.is_valid() and not bool(row.guard.call()):
            _discarded+=1
            _pending.erase(id)
            continue
        var type: int = int(view.disable_3d)
        # Each 3D feed traverses the same world again. If the preceding feed
        # shared a slow frame, give the primary view one frame by itself.
        # Overdue mirrors still run, and the 2D queue never competes here.
        if type==0 and primary_needs_space and age<MAX_PRESSURE_DEFER_US:
            _pressure_deferrals+=1
            continue
        var rank: float = float(PRIORITY.get(row.kind,1))+float(age)/75000.0
        if not best.has(type) or rank>float(best[type].rank):
            best[type]={"id":id,"rank":rank,"view":view,"row":row}
    for selected in best.values():
        selected.view.render_target_update_mode = SubViewport.UPDATE_ONCE
        if not selected.view.disable_3d: _last_3d_dispatch_frame=frame
        var kind: String = selected.row.kind
        _counts[kind] = int(_counts.get(kind,0))+1
        var last: Dictionary = _last_views.get(kind,{})
        last[selected.id] = selected.row.view
        _last_views[kind] = last
        _dispatches += 1
        _pending.erase(selected.id)
        if selected.row.applied.is_valid(): selected.row.applied.call()
    _timed_us += Time.get_ticks_usec()-started
    if _pending.is_empty(): set_process(false)

static func visible_surface(camera: Camera3D, surface: GeometryInstance3D) -> bool:
    if camera==null or not is_instance_valid(surface) or not surface.is_visible_in_tree(): return false
    if (camera.cull_mask & surface.layers)==0: return false
    return visible_box(camera,surface.global_transform,surface.get_aabb())

static func visible_box(camera: Camera3D, pose: Transform3D, bounds: AABB) -> bool:
    # The support radius gives the same one-plane rejection as all eight
    # transformed corners, including rotated panels and nonuniform scaling.
    var centre := pose*bounds.get_center()
    var half := bounds.size*0.5
    var axis_x := pose.basis.x*half.x
    var axis_y := pose.basis.y*half.y
    var axis_z := pose.basis.z*half.z
    for plane in camera.get_frustum():
        var radius := absf(plane.normal.dot(axis_x))+absf(plane.normal.dot(axis_y))+absf(plane.normal.dot(axis_z))
        if plane.distance_to(centre)-radius>0.015: return false
    return true

static func nearest_reflector(node: MeshInstance3D, camera: Camera3D, group: StringName) -> bool:
    var scheduler := _for_view(node.get_viewport())
    return scheduler.call("_nearest",camera,group) == node

func _nearest(camera: Camera3D, group: StringName) -> MeshInstance3D:
    var frame := Engine.get_process_frames()
    if frame != _election_frame:
        _elections.clear()
        _election_frame = frame
    if not _elections.has(group):
        var nearest: MeshInstance3D
        var maximum := 32.0*32.0
        var eye := camera.global_position
        for candidate in camera.get_tree().get_nodes_in_group(group):
            var mirror := candidate as MeshInstance3D
            if mirror==null or mirror.get_viewport()!=camera.get_viewport(): continue
            var difference := eye-mirror.global_position
            if difference.length_squared()>=maximum or difference.dot(mirror.global_basis.z)<0.10: continue
            if not mirror.call("_feed_surface_visible",camera): continue
            maximum = difference.length_squared()
            nearest = mirror
        _elections[group]=weakref(nearest) if is_instance_valid(nearest) else null
    var reference: WeakRef = _elections[group]
    return reference.get_ref() as MeshInstance3D if reference!=null else null

static func read_counters(viewer: Viewport) -> Dictionary:
    if not viewer.has_meta(KEY): return {}
    var scheduler: Node = viewer.get_meta(KEY)
    return scheduler.call("_take_counters") if is_instance_valid(scheduler) else {}

func _take_counters() -> Dictionary:
    var now := Time.get_ticks_usec()
    var feeds := {}
    for key in _last_views:
        var feeds_of_kind: Array = []
        for reference in _last_views[key].values():
            var view := reference.get_ref() as SubViewport
            if view!=null: feeds_of_kind.append(metrics(view))
        feeds[key] = feeds_of_kind
    var data := {"window_seconds":float(now-_interval_us)/1000000.0 if _interval_us>0 else 0.0,
        "updates":_counts.duplicate(),"secondary_views_rendered":feeds,"dispatches":_dispatches,
        "dispatcher_cpu_us":_timed_us,"pending":_pending.size(),"coalesced":_coalesced,"discarded":_discarded,
        "tracked_targets":_tracked_targets.size(),"pressure_deferrals":_pressure_deferrals}
    _last_views.clear()
    _counts.clear()
    _timed_us = 0
    _dispatches = 0
    _coalesced = 0
    _discarded = 0
    _pressure_deferrals = 0
    _interval_us = now
    return data

static func metrics(viewport: Viewport) -> Dictionary:
    var statistics := {}
    for frame_type in [Viewport.RENDER_INFO_TYPE_VISIBLE,Viewport.RENDER_INFO_TYPE_SHADOW,Viewport.RENDER_INFO_TYPE_CANVAS]:
        statistics[str(frame_type)] = {
            "objects":viewport.get_render_info(frame_type,Viewport.RENDER_INFO_OBJECTS_IN_FRAME),
            "primitives":viewport.get_render_info(frame_type,Viewport.RENDER_INFO_PRIMITIVES_IN_FRAME),
            "draw_calls":viewport.get_render_info(frame_type,Viewport.RENDER_INFO_DRAW_CALLS_IN_FRAME)}
    return {"viewport":str(viewport.name),"pixels":str(viewport.get_visible_rect().size),"type":statistics}
