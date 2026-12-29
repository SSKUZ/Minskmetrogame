extends Node
## A small queue per viewing viewport. Requests are coalesced by destination.
## 3D images share one render slot per frame; inexpensive 2D panels use another.
const KEY := &"metro_render_feed_budget"
const STATION_LIGHT_LAYER := 1 << 15
const PRIORITY := {"cab_mirror":3,"station_mirror":2,"decorative_reflection":1,
    "passenger_ticker":2,"destination_sign":3}
const MAX_WAIT_US := 500000

var _pending: Dictionary = {}
var _tracked_targets: Dictionary = {}
var _elections: Dictionary = {}
var _election_frame := -1
var _counts: Dictionary = {}
var _last_views: Dictionary = {}
var _interval_us := 0
var _timed_us := 0
var _dispatches := 0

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

static func request(origin: Node, target: SubViewport, kind: String, guard: Callable = Callable()) -> void:
    if not is_instance_valid(target) or not target.is_inside_tree() or not origin.is_inside_tree(): return
    var scheduler := _for_view(origin.get_viewport())
    scheduler.call("_queue",origin,target,kind,guard)

func _queue(origin: Node, target: SubViewport, kind: String, guard: Callable) -> void:
    var id := target.get_instance_id()
    if not _tracked_targets.has(id):
        _tracked_targets[id] = true
        target.tree_exiting.connect(_forget_target.bind(id),CONNECT_ONE_SHOT)
    var old: Dictionary = _pending.get(id,{})
    _pending[id] = {"origin":weakref(origin),"view":weakref(target),"guard":guard,"kind":kind,
        "queued":old.get("queued",Time.get_ticks_usec())}
    set_process(true)

func _forget_target(id: int) -> void:
    _pending.erase(id)
    _tracked_targets.erase(id)
    for views in _last_views.values(): views.erase(id)
    if _pending.is_empty(): set_process(false)

func _process(_delta: float) -> void:
    var started := Time.get_ticks_usec()
    if _interval_us == 0: _interval_us = started
    var best: Dictionary = {}
    for id in _pending.keys():
        var row: Dictionary = _pending[id]
        var producer: Node = row.origin.get_ref()
        var view: SubViewport = row.view.get_ref()
        var age: int = started-int(row.queued)
        if (not is_instance_valid(producer) or not producer.is_inside_tree() or not producer.can_process()
                or not is_instance_valid(view) or not view.is_inside_tree() or age>MAX_WAIT_US):
            _pending.erase(id)
            continue
        if row.guard.is_valid() and not bool(row.guard.call()):
            _pending.erase(id)
            continue
        var type: int = int(view.disable_3d)
        var rank: float = float(PRIORITY.get(row.kind,1))+float(age)/75000.0
        if not best.has(type) or rank>float(best[type].rank):
            best[type]={"id":id,"rank":rank,"view":view,"row":row}
    for selected in best.values():
        selected.view.render_target_update_mode = SubViewport.UPDATE_ONCE
        var kind: String = selected.row.kind
        _counts[kind] = int(_counts.get(kind,0))+1
        var last: Dictionary = _last_views.get(kind,{})
        last[selected.id] = selected.row.view
        _last_views[kind] = last
        _dispatches += 1
        _pending.erase(selected.id)
    _timed_us += Time.get_ticks_usec()-started
    if _pending.is_empty(): set_process(false)

static func visible_surface(camera: Camera3D, surface: GeometryInstance3D) -> bool:
    if camera==null or not is_instance_valid(surface) or not surface.is_visible_in_tree(): return false
    if (camera.cull_mask & surface.layers)==0: return false
    return visible_box(camera,surface.global_transform,surface.get_aabb())

static func visible_box(camera: Camera3D, pose: Transform3D, bounds: AABB) -> bool:
    # Reject only when every corner lies outside the SAME frustum plane.
    # This includes wide panels and surfaces that cross the near plane.
    for plane in camera.get_frustum():
        var all_outside := true
        for index in 8:
            if plane.distance_to(pose*bounds.get_endpoint(index)) <= 0.015:
                all_outside = false
                break
        if all_outside: return false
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
        "dispatcher_cpu_us":_timed_us,"pending":_pending.size()}
    _last_views.clear()
    _counts.clear()
    _timed_us = 0
    _dispatches = 0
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
