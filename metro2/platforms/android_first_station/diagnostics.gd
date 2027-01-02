
extends CanvasLayer
const Feeds = preload("res://integration/render_feed_budget.gd")
## Offline diagnostics for this Android variant. All durations use monotonic clocks.
const MONITORS = {
    "fps":Performance.TIME_FPS, "process_s":Performance.TIME_PROCESS,
    "physics_s":Performance.TIME_PHYSICS_PROCESS, "nodes":Performance.OBJECT_NODE_COUNT,
    "resources":Performance.OBJECT_RESOURCE_COUNT, "draw_calls":Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME,
    "render_objects":Performance.RENDER_TOTAL_OBJECTS_IN_FRAME, "primitives":Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME,
    "physics_active":Performance.PHYSICS_3D_ACTIVE_OBJECTS, "pairs":Performance.PHYSICS_3D_COLLISION_PAIRS,
    "physics_islands":Performance.PHYSICS_3D_ISLAND_COUNT, "godot_static_bytes":Performance.MEMORY_STATIC,
    "godot_static_peak_bytes":Performance.MEMORY_STATIC_MAX
}
const LIMIT_MS = [8,12,17,25,34,50,67,100,150,250,500,1000,2000,5000]
const EXPORT = "user://minsk-metro-diagnostics.json"
const LOG_DIR = "user://diagnostic-journal"
const STORAGE_LIMIT = 700000
const FILES_PER_STREAM = 5
const TRANSFER_WINDOW_USEC := 5000000
const TRANSFER_MAX_USEC := 12000000
const TRANSFER_SPANS := ["player.physics","physics.player_move_slide","player.passage","player.walk_gate",
    "loader.load.async_wall","loader.release.async_wall","module.instantiate","module.initialize.async_wall",
    "npc.add_platform.async_wall","npc.tick","npc.board_dispatch","observer.flush"]
var host: Node
var _session: String
var _sequence := 0
var _last_us := 0
var _last_background := false
var _started_us := 0
var _window_us := 0
var _last_flush := 0
var _thermal_refresh_due := 0
var _last_census := 0
var _window := {}
var _context := {}
var _context_key := ""
var _windows := {}
var _cost := {}
var _counters := {}
var _peaks := {}
var _stack: Array = []
var _ring: Array = []
var _pending: Array[String] = []
var _priority: Array[String] = []
var _transfer_rows: Array[String] = []
var _station_motion_rows: Array[String] = []
var _mirror_activation_rows: Array[String] = []
var _station_motion: Dictionary = {}
var _transfer: Dictionary = {}
var _recent_frames: Array[float] = []
var _recent_frame_cursor:=0
var _recent_region_jobs: Array[Dictionary] = []
var _last_thermal: Variant = null
var _cooldown: Dictionary = {}
var _jobs: Array = []
var _job_overflow := 0
var _station_nodes: Dictionary = {}
var _geometry: Dictionary = {}
var _last_crowd: Dictionary = {}
var _last_portals: Dictionary = {}
var _state_since := 0
var _block_since := 0
var _movement_probe_due := 0
var _after_spike := false
var _device := {}
var _manifest := {}
var _launch_memory := -1
var _previous_route_memory := -1
var _station_memory := -1
var _memory_station := ""
var _menu_button: Button
var _dialog: AcceptDialog
var _status: Label
var _bridge: Object
var _bridge_state := ""
var _limitations := {
    "hardware_cpu_utilization":null, "hardware_gpu_time_compatibility":null, "hardware_vram":null,
    "thermal":"Android PowerManager thermal severity (API 29+), sampled asynchronously every 10 s; no component temperatures.", "power_mode":null, "per_material_gpu_cost":null,
    "blocked_main_thread_live_trace":null, "native_crash_cause":null,
    "render_metrics":"Godot frame counters and per-Viewport draw/primitive counters. CPU dispatcher timings do not measure GPU work.",
    "scope_us":"Synchronous inclusive/exclusive wall time of instrumented calls on the main thread. Deferred engine work is outside scopes.",
    "async_us":"Elapsed time including awaits. Never summed into synchronous costs.",
    "frame_percentile":"Upper bounds of histogram bins, null for the overflow bin.",
    "memory":"Godot allocator static bytes when available. Excludes total OS RSS and hardware VRAM. Tunnel lease bytes are estimates and disk counters measure on-disk files.",
    "visibility":"visible in tree and populated mesh are scene properties, not visibility after clipping/occlusion."
}

func _ready() -> void:
    # CI runs the existing resource compilers with SceneTree on Linux.
    if not OS.has_feature("android"):
        set_process(false)
        return
    layer = 115
    process_mode = Node.PROCESS_MODE_ALWAYS
    _session = "%d-%d" % [int(Time.get_unix_time_from_system()*1000.0), Time.get_ticks_usec()]
    _started_us = Time.get_ticks_usec()
    _last_us = _started_us
    _window_us = _started_us
    DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(LOG_DIR))
    if FileAccess.file_exists("res://diagnostic_provenance.json"):
        var metadata: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://diagnostic_provenance.json"))
        if metadata is Dictionary: _manifest = metadata
    _device = {
        "model":OS.get_model_name(), "os":OS.get_name(), "os_version":OS.get_version(),
        "cpu":Engine.get_architecture_name(), "cores":OS.get_processor_count(),
        "godot":Engine.get_version_info(), "renderer_setting":ProjectSettings.get_setting("rendering/renderer/rendering_method.mobile"),
        "gpu_adapter":RenderingServer.get_video_adapter_name(), "gpu_vendor":RenderingServer.get_video_adapter_vendor(),
        "video_api":RenderingServer.get_video_adapter_api_version(),
        "screen":str(DisplayServer.screen_get_size()), "window":str(get_window().size), "fps_limit":Engine.max_fps,
        "package":_manifest.get("build",{}).get("package",""),
        "version":_manifest.get("build",{}).get("version","")
    }
    var old_session := FileAccess.get_file_as_string(LOG_DIR + "/open").strip_edges()
    if not old_session.is_empty(): event("previous_session_not_closed", {"previous":old_session, "cause":null}, true)
    var marker := FileAccess.open(LOG_DIR + "/open",FileAccess.WRITE)
    if marker != null:
        marker.store_string(_session)
        marker.close()
    if Engine.has_singleton("MetroReport"): _bridge = Engine.get_singleton("MetroReport")
    _create_interface()
    event("start", {"device":_device, "build":_manifest.get("build",{})}, true)
    _flush()

func begin() -> int:
    _stack.append(0)
    return Time.get_ticks_usec()

func end(kind: String, start: int, units: int = 0) -> int:
    var duration := Time.get_ticks_usec()-start
    var child: int = _stack.pop_back()
    if not _stack.is_empty(): _stack[-1] += duration
    _record_cost(kind,duration,maxi(0,duration-child),units)
    return duration

func cost(kind: String, duration: int) -> void:
    _record_cost(kind,duration,0,0)

func _record_cost(kind: String, duration: int, own: int, units: int) -> void:
    var row: Array = _cost.get(kind,[])
    if row.is_empty():
        row = [0,0,0,0,0]
        _cost[kind] = row
    row[0] += 1
    row[1] += duration
    row[2] = maxi(row[2],duration)
    row[3] += own
    row[4] += units

func count(kind: String, amount: int = 1) -> void:
    _counters[kind] = int(_counters.get(kind,0))+amount

func peak(kind: String, value: int) -> void:
    _peaks[kind] = maxi(int(_peaks.get(kind,0)),value)

func reject(station: Node, side: float, reason: String, amount: int = 1) -> void:
    count("npc.place/%s/%d/%s" % [station.get("station_id"),int(side),reason],amount)

func event(kind: String, data: Dictionary = {}, important: bool = false) -> void:
    var limit := 100 if important else 210
    var target := _priority if important else _pending
    if target.size() >= limit:
        count("journal_overflow/"+kind)
        return
    _sequence += 1
    var row := {"session":_session,"seq":_sequence,"us":Time.get_ticks_usec(),
        "utc_ms":int(Time.get_unix_time_from_system()*1000.0),"event":kind,"context":_context,"data":data}
    target.append(JSON.stringify(row))
    if kind != "sample" and kind != "long_frame":
        if _ring.size() >= 24: _ring.pop_front()
        _ring.append({"seq":_sequence,"us":row.us,"event":kind,"data":data})

func alert(kind: String, data: Dictionary = {}, interval_ms: int = 8000) -> void:
    var key := kind + "/" + _context_key
    var now := Time.get_ticks_msec()
    if now < int(_cooldown.get(key,0)): return
    if _cooldown.size() >= 256: _cooldown.clear()
    _cooldown[key] = now + interval_ms
    event(kind,data,true)

func _process(_delta: float) -> void:
    var now := Time.get_ticks_usec()
    var duration := now-_last_us
    _last_us = now
    if not _last_background:
        _frame(duration/1000.0)
        if is_instance_valid(host) and host.playing and not get_tree().paused:
            _transfer_frame(now,duration/1000.0)
        if duration>=100000:
            alert("long_frame",{"ms":duration/1000.0,"before":_ring.duplicate(),"operation_counters":_counters.duplicate(),"last_crowd":_last_crowd,"last_portals":_last_portals},2500)
            _after_spike = true
    if now-_window_us >= 1000000 and not _last_background: _sample(now)
    if now-_last_flush>=4000000: _flush()
    if not _last_background and duration<50000 and not get_tree().paused: _scan_slice()
    _menu_button.visible = is_instance_valid(host) and not host.playing and not host.loading
    if _bridge != null and _dialog.visible:
        var status: String = _bridge.report_status()
        if status != _bridge_state:
            _bridge_state = status
            if status=="saved": _status.text="Отчёт сохранён."
            elif status=="error": _status.text="Android не смог передать файл."
            elif status=="cancelled": _status.text="Сохранение отменено."

func _frame(ms: float) -> void:
    if _window.is_empty():
        var histogram := []
        histogram.resize(LIMIT_MS.size()+1)
        histogram.fill(0)
        _window = {"frames":0,"sum_ms":0.0,"max_ms":0.0,"long":0,"stall_ms":0.0,"histogram":histogram}
    var index := 0
    while index<LIMIT_MS.size() and ms>float(LIMIT_MS[index]): index+=1
    _window.histogram[index] += 1
    _window.frames += 1
    _window.sum_ms += ms
    _window.max_ms = maxf(_window.max_ms,ms)
    if ms>=50.0: _window.long += 1
    if ms>=100.0: _window.stall_ms += ms

func _percentile(bucket: Dictionary, fraction: float) -> Variant:
    var cumulative := 0
    for i in bucket.histogram.size():
        cumulative += int(bucket.histogram[i])
        if cumulative>=ceilf(float(bucket.frames)*fraction):
            if i>=LIMIT_MS.size(): return null
            return LIMIT_MS[i]
    return null

func _allocator_bytes() -> int:
    var bytes := int(Performance.get_monitor(Performance.MEMORY_STATIC))
    return bytes if bytes>0 else -1

func session_start(selection: Dictionary) -> void:
    _launch_memory=_allocator_bytes()
    _station_memory=_launch_memory
    _memory_station=""
    event("launch",selection)

func route_released() -> void:
    _finish_transfer("route_released")
    _finish_station_motion()
    _recent_frames.clear()
    _recent_frame_cursor=0
    _recent_region_jobs.clear()
    _station_nodes.clear()
    _jobs.clear()
    _last_crowd.clear()
    _last_portals.clear()
    var bytes := _allocator_bytes()
    event("route_released",{"godot_static_bytes":bytes if bytes>=0 else null,
        "change_since_previous_release":bytes-_previous_route_memory if bytes>=0 and _previous_route_memory>=0 else null})
    _previous_route_memory=bytes
    if not _session.is_empty(): _flush()

func _read_streaming(location: String) -> Dictionary:
    var bytes := _allocator_bytes()
    var memory := {"godot_static_bytes":bytes if bytes>=0 else null,
        "change_since_launch":bytes-_launch_memory if bytes>=0 and _launch_memory>=0 else null}
    if _memory_station!=location:
        memory["change_since_previous_location"]=bytes-_station_memory if bytes>=0 and _station_memory>=0 else null
        _station_memory=bytes
        _memory_station=location
    var result := {"memory":memory}
    var world: Node = host.active_route if is_instance_valid(host) else null
    if is_instance_valid(world):
        if is_instance_valid(world.loader): result["modules"]=world.loader.streaming_metrics()
        if is_instance_valid(world.streamer): result["stations"]=world.streamer.streaming_metrics()
        if is_instance_valid(world.train): result["movement_resource_wait"]=world.train.resource_wait_metrics()
        if is_instance_valid(world.gameplay):
            var pending: Dictionary=world.gameplay.timetable.pending
            if not pending.is_empty():
                result["incoming_service"]={"station":pending.station,"direction":pending.direction,
                    "state":pending.state,"reason":pending.get("reason",""),"attempts":pending.get("attempts",0)}
        var physics := {}
        for record in world.platform_data.values():
            var station: Node = record.node
            if is_instance_valid(station) and station.has_meta("station_physics_live"):
                physics[str(station.get_meta("route_station_index",station.name))]=station.get_meta("station_physics_live")
        result["station_physics"]=physics
        if is_instance_valid(world.crowd): result["passenger_models"]=world.crowd.spawner.model_metrics()
        var tunnels: Array = []
        for tunnel in world.tunnels:
            if is_instance_valid(tunnel): tunnels.append(tunnel.streaming_metrics())
        result["tunnels"]=tunnels
    var resources := get_tree().root.get_node_or_null("MetroStaticResourceStore")
    if is_instance_valid(resources): result["loose_resources"]=resources.streaming_metrics()
    return result

func _sample(now: int) -> void:
    var started := Time.get_ticks_usec()
    var next := _read_context()
    var key := "%s|%s|%s|%s|%s" % [next.location,next.role,next.direction,next.phase,next.side]
    if key != _context_key:
        _context_key = key
        _context = next
        _state_since = now
        event("state",next)
    _context = next
    if _window.is_empty(): return
    var readings := {}
    for id in MONITORS: readings[id] = Performance.get_monitor(MONITORS[id])
    var w := _window
    w["seconds"] = float(now-_window_us)/1000000.0
    w["fps_mean"] = float(w.frames)*1000.0/maxf(1.0,w.sum_ms)
    w["fps_worst_frame_equivalent"] = 1000.0/maxf(0.001,w.max_ms)
    w["frame_mean_ms"] = w.sum_ms/maxi(1,w.frames)
    w["p50_upper_ms"] = _percentile(w,.5)
    w["p95_upper_ms"] = _percentile(w,.95)
    w["p99_upper_ms"] = _percentile(w,.99)
    _windows[key] = int(_windows.get(key,0))+1
    var allocations := _read_crowd()
    var view := get_viewport()
    var graphics := {"main_view":Feeds.metrics(view),"feeds":Feeds.read_counters(view),
        "world_3d_suspended":view.disable_3d,"pass_types":{"0":"visible","1":"shadow","2":"canvas"}}
    var thermal: Variant = null
    if is_instance_valid(_bridge) and _bridge.has_method("thermal_status") and _bridge.has_method("refresh_thermal_status"):
        if now>=_thermal_refresh_due:
            _thermal_refresh_due=now+10000000
            _bridge.refresh_thermal_status()
        var status: int = _bridge.thermal_status()
        if status>=0: thermal=status
    var streaming:=_read_streaming(str(next.location))
    _sample_station_motion(now,next,w,graphics,streaming,thermal)
    _record_mirror_activation_peak(next,w,graphics,thermal)
    event("sample",{"target_context_at_end":next,"frame":w,"metrics":readings,"cost":_cost,"graphics":graphics,
        "counts":_counters,"peaks":_peaks,"crowd":allocations,"portals":_last_portals,"after_spike":_after_spike,
        "streaming":streaming,"android_thermal_status":thermal,
        "sample_self_us":Time.get_ticks_usec()-started})
    _last_crowd = allocations
    _last_thermal=thermal
    if not _transfer.is_empty(): _transfer_sample()
    if _after_spike: _flush()
    _after_spike = false
    _window = {}
    _cost = {}
    _counters = {}
    _peaks = {}
    _window_us = now

func _record_mirror_activation_peak(context: Dictionary, frame: Dictionary, graphics: Dictionary, thermal: Variant) -> void:
    if float(frame.max_ms)<100.0: return
    var feeds: Dictionary=graphics.feeds
    var first_frames: Array=feeds.get("mirror_first_frames",[])
    if first_frames.is_empty(): return
    # Temporal correlation only. Post-draw notification is not a GPU timer.
    if _mirror_activation_rows.size()>=12: _mirror_activation_rows.pop_front()
    _sequence+=1
    _mirror_activation_rows.append(JSON.stringify({"session":_session,"seq":_sequence,"us":Time.get_ticks_usec(),
        "utc_ms":int(Time.get_unix_time_from_system()*1000.0),"event":"mirror_first_draw_with_long_frame",
        "context":context,"data":{"window_seconds":frame.seconds,"worst_frame_in_window_ms":frame.max_ms,
        "first_draws":first_frames,"transitions":feeds.get("mirror_transitions",[]),"active":feeds.get("active_mirrors",{}),
        "extra_rendering":feeds.get("secondary_views_rendered",{}),"android_thermal_status":thermal}}))

func _sample_station_motion(now: int,context: Dictionary,frame: Dictionary,graphics: Dictionary,streaming: Dictionary,thermal: Variant) -> void:
    var world: Node=host.active_route if is_instance_valid(host) else null
    if not is_instance_valid(world) or context.phase in ["menu","no_train","loading","paused"]:
        _finish_station_motion()
        return
    var z: float=context.get("train_z",INF)
    var direction: int=context.direction
    var nearest: Dictionary={}
    var distance:=INF
    # Use the consist's chainage in both roles. The passenger's viewpoint
    # can be on a different car, platform, or stair.
    for record in world.stations:
        if z<float(record.low)-120.0 or z>float(record.high)+120.0: continue
        var distance_to_stop: float=absf(z-float(record.stop_z))
        if distance_to_stop>=distance: continue
        nearest=record
        distance=distance_to_stop
    if nearest.is_empty() or direction==0:
        _finish_station_motion()
        return
    var phase: String=context.phase
    if absf(float(context.get("speed_mps",0.0)))>=.05:
        var stop_z: float=world.reference_stop(nearest,direction)
        phase="arrival" if (z-stop_z)*float(direction)>0.0 and phase!="departing" else "departure"
    var id: String=nearest.module_id
    var key: String="%s/%s/%d/%s" % [id,context.role,direction,phase]
    if _station_motion.get("key")!=key:
        _finish_station_motion()
        _station_motion={"key":key,"station":id,"phase":phase,"started_us":now,
            "samples":0,"worst_frame_ms":0.0,"long_frames":0}
    _station_motion.samples+=1
    _station_motion.long_frames+=int(frame.long)
    if float(frame.max_ms)<=float(_station_motion.worst_frame_ms): return
    _station_motion.worst_frame_ms=frame.max_ms
    var operations: Dictionary={}
    for kind in ["module.instantiate","module.attach","module.initialize.async_wall","station.load.async_wall",
            "station.service.async_wall","station.connector.async_wall","physics.prepare_region.async_wall",
            "v106.physics_android","npc.tick","tunnel.sync","observer.flush"]:
        if _cost.has(kind): operations[kind]=_cost[kind]
    _station_motion["worst_sample"]={"us":now,"window_seconds":frame.seconds,"context":context,
        "thermal_status":thermal,"loader":streaming.get("modules",{}),"stations":streaming.get("stations",{}),
        "station_physics":streaming.get("station_physics",{}),"resource_wait":streaming.get("movement_resource_wait",{}),
        "graphics":graphics,"scope_cost":operations}

func _finish_station_motion() -> void:
    if _station_motion.is_empty(): return
    var episode:=_station_motion
    _station_motion={}
    if float(episode.worst_frame_ms)<100.0: return
    if _station_motion_rows.size()>=16: _station_motion_rows.pop_front()
    _sequence+=1
    _station_motion_rows.append(JSON.stringify({"session":_session,"seq":_sequence,"us":Time.get_ticks_usec(),
        "utc_ms":int(Time.get_unix_time_from_system()*1000.0),"event":"station_motion_episode",
        "context":episode.worst_sample.context,"data":episode}))

func player_transfer(from_car: String,to_car: String,door: int,started: int,point: Vector3) -> void:
    if not is_instance_valid(host) or not host.playing: return
    var ended:=Time.get_ticks_usec()
    if not _transfer.is_empty() and started>=int(_transfer.until_us):
        _finish_transfer("window")
    if _transfer.is_empty():
        var previous: Array[float]=[]
        for i in _recent_frames.size():
            previous.append(_recent_frames[(_recent_frame_cursor+i)%_recent_frames.size()])
        var earlier_regions: Array[Dictionary]=[]
        for job in _recent_region_jobs:
            if started-int(job.ended_us)<=1500000: earlier_regions.append(job)
        _transfer={"started_us":started,"until_us":ended+TRANSFER_WINDOW_USEC,"changes":0,
            "handoffs":[],"frames_before_ms":previous,"frames_after":0,"max_after_ms":0.0,
            "long_after":0,"worst_after":[],"sample_bucket_spans":{},
            "region_jobs_before":earlier_regions,"region_jobs_after":[],"region_job_count":0,
            "before":_transfer_context(),"thermal_before":_last_thermal}
    var platform: Node3D=host.active_route.selected_platform_owner(host.layout) if is_instance_valid(host.active_route) else host.station
    var station_id: String=str(platform.get("station_id")) if is_instance_valid(platform) else ""
    _transfer.changes+=1
    _transfer.until_us=mini(int(_transfer.started_us)+TRANSFER_MAX_USEC,ended+TRANSFER_WINDOW_USEC)
    if _transfer.handoffs.size()<12:
        _transfer.handoffs.append({"direction":"board" if from_car.is_empty() else "alight",
            "station":station_id,"car":to_car if from_car.is_empty() else from_car,"door":door,
            "started_us":started,"ended_us":ended,"handoff_us":ended-started,"position":str(point)})

func transition_region_work(wall_us: int, ready: bool) -> void:
    var job: Dictionary={"ended_us":Time.get_ticks_usec(),"wall_us":wall_us,"ready":ready}
    _recent_region_jobs.append(job)
    if _recent_region_jobs.size()>4: _recent_region_jobs.pop_front()
    if not _transfer.is_empty():
        _transfer.region_job_count+=1
        if _transfer.region_jobs_after.size()<8: _transfer.region_jobs_after.append(job)

func _transfer_context() -> Dictionary:
    if not is_instance_valid(host): return {}
    var result: Dictionary={"walk_pending":host.region_busy,
        "walk_request_version":host._walk_request_version,"walk_request_cell":str(host._walk_requested_cell)}
    var route: Node=host.active_route
    if not is_instance_valid(route): return result
    if is_instance_valid(route.streamer):
        result["stations"]=route.streamer.streaming_metrics()
        result["active_station_indices"]=route.streamer.instances.keys()
    if is_instance_valid(route.loader): result["modules"]=route.loader.streaming_metrics()
    return result

func _transfer_frame(now: int,ms: float) -> void:
    if _recent_frames.size()<8:
        _recent_frames.append(ms)
    else:
        _recent_frames[_recent_frame_cursor]=ms
        _recent_frame_cursor=(_recent_frame_cursor+1)%8
    if _transfer.is_empty(): return
    _transfer.frames_after+=1
    _transfer.max_after_ms=maxf(float(_transfer.max_after_ms),ms)
    if ms>=50.0:
        _transfer.long_after+=1
        var peaks: Array=_transfer.worst_after
        if peaks.size()<6 or ms>float(peaks.back().ms):
            peaks.append({"ms":ms,"us":now})
            peaks.sort_custom(func(a,b):return float(a.ms)>float(b.ms))
            if peaks.size()>6: peaks.pop_back()
    if now>=int(_transfer.until_us): _finish_transfer("window")

func _transfer_sample() -> void:
    for kind in TRANSFER_SPANS:
        if not _cost.has(kind): continue
        var total: Array=_transfer.sample_bucket_spans.get(kind,[0,0,0])
        var sample: Array=_cost[kind]
        total[0]+=sample[0]
        total[1]+=sample[1]
        total[2]=maxi(total[2],sample[2])
        _transfer.sample_bucket_spans[kind]=total

func _finish_transfer(reason: String) -> void:
    if _transfer.is_empty(): return
    _transfer_sample()
    var episode:=_transfer
    _transfer={}
    episode["end_reason"]=reason
    episode["span_columns"]=["calls","inclusive_or_async_wall_us","max_us"]
    episode["after"]=_transfer_context()
    episode["thermal_after"]=_last_thermal
    var now:=Time.get_ticks_usec()
    episode["observed_us"]=now-int(episode.started_us)
    _sequence+=1
    if _transfer_rows.size()>=16: _transfer_rows.pop_front()
    _transfer_rows.append(JSON.stringify({"session":_session,"seq":_sequence,"us":now,
        "utc_ms":int(Time.get_unix_time_from_system()*1000.0),"event":"player_transfer_episode",
        "context":_context,"data":episode}))

func _read_context() -> Dictionary:
    var d := {"location":"menu","role":"menu","direction":0,"phase":"no_train","side":0}
    if not is_instance_valid(host): return d
    if not host.playing:
        if host.loading:
            d.location = host.selected_station_id
            d.phase = "loading"
        return d
    d.role = host.route_role
    d.phase = "no_train"
    var world: Node = host.active_route
    if not is_instance_valid(world): return d
    var player: Node3D = host.player
    if is_instance_valid(player):
        d["position"] = str(player.global_position)
        d["player_active"] = player.active
        d["aboard"] = str(player.aboard.name) if is_instance_valid(player.aboard) else ""
    var camera: Camera3D = get_viewport().get_camera_3d()
    var z: float = camera.global_position.z if is_instance_valid(camera) else 0.0
    if is_instance_valid(player) and player.active: z = player.global_position.z
    var left := "edge"
    var right := "edge"
    var lower_boundary := -INF
    var upper_boundary := INF
    for record in world.stations:
        if z>=float(record.low) and z<=float(record.high):
            d.location = str(record.module_id)
            break
        if float(record.high)<z and float(record.high)>lower_boundary:
            lower_boundary = float(record.high)
            left = str(record.module_id)
        if float(record.low)>z and float(record.low)<upper_boundary:
            upper_boundary = float(record.low)
            right = str(record.module_id)
    if d.location=="menu":
        d.location = "depot_malinovka" if z>float(world.layout.depot_socket_z) else left+"–"+right
    d["modules"] = world.platform_data.keys()
    var train: Node3D = host.consist
    if not is_instance_valid(train): return d
    d["camera"] = train.camera_mode
    d["train_z"] = train.distance
    d["speed_mps"] = train.speed
    d.direction = train.trip_direction
    d["variant"] = train.get_meta("train_variant","unreported")
    if is_instance_valid(world.automatic):
        d["automatic_phase"] = int(world.automatic.phase)
        d["automatic_target"] = int(world.automatic.target)
    if get_tree().paused:
        d.phase = "paused"
        return d
    if not is_instance_valid(train.train) or not train.train.visible or absf(float(train.distance)-z)>160.0: return d
    var controller: Node = train.door_system
    d.phase = "moving"
    if absf(float(train.speed))<.05: d.phase = "stopped_closed"
    if not is_instance_valid(controller): return d
    for side in [-1,1]:
        var value: float = controller.side_open[side]
        var target: bool = controller.side_targets[side]
        if target or value>.001:
            d.side = side
            d.phase = ("open" if value>=.99 else "opening") if target else "closing"
            d["open_fraction"] = value
    if absf(float(train.speed))>=.05 and _context.phase=="stopped_closed": d.phase = "departing"
    elif absf(float(train.speed))>=.05 and is_instance_valid(world.automatic) and int(world.automatic.target)>=0: d.phase = "approaching_or_running"
    return d

func _read_crowd() -> Dictionary:
    if not is_instance_valid(host) or not is_instance_valid(host.active_route): return {}
    var world: Node = host.active_route
    var crowd: Node = world.crowd
    if not is_instance_valid(crowd): return {}
    var rows := {}
    var queues := []
    for person in crowd.agents:
        if not is_instance_valid(person): continue
        var car: Node3D = person.car if person.space=="train" else null
        var index: int = int(person.get_meta("origin_station",-1))
        var id: String = str(world.stations[index].module_id) if index>=0 and index<world.stations.size() else "unknown"
        var key := str(car.name) if is_instance_valid(car) else "%s/%d" % [id,int(person.get_meta("mini_platform_edge",0))]
        var data: Dictionary = rows.get(key,{"tracked":0,"visible":0,"pending":0,"active":0,"states":{}})
        rows[key] = data
        data.tracked += 1
        data.visible += int(person.is_visible_in_tree())
        data.active += int(person.can_process())
        data.pending += int(person.has_meta("platform_placement_pending"))
        data.states[person.state] = int(data.states.get(person.state,0))+1
    var population:= {}
    for index in crowd._platforms:
        var id: String=str(world.stations[index].module_id)
        var status: Dictionary=crowd.platform_population_status(index)
        var visible := 0
        for key in [id+"/-1",id+"/1"]:
            if rows.has(key): visible+=int(rows[key].visible)
        status["visible_now"]=visible
        var root: Node3D=world.station_instance(int(index))
        if is_instance_valid(root):
            status["physics"]=root.get_meta("passenger_physics",{})
            var region: Dictionary=root.get_meta("metro_walk_lite_region",{})
            var ready_areas: Array = region.get("areas",[])
            status["walking_region"]={"revision":region.get("revision",0),"ready":region.get("ready",false),
                "building":region.get("building",false),"area":str(ready_areas[0] if not ready_areas.is_empty() else AABB()),
                "ready_areas":str(ready_areas),"pending_area":str(region.get("pending_area",AABB()))}
        population[id]=status
        if status.state in ["partial","failed"]:
            alert("npc_placement_degraded/"+id,status,15000)
    var doors := []
    for door in crowd.layout.doors:
        if door.enter.is_empty() and door.exit.is_empty() and door.active==null: continue
        queues.append({"id":door.id,"side":door.side,"car":str(door.car.name),"entry":door.enter.size(),"exit":door.exit.size(),"active":door.active!=null})
    if is_instance_valid(host.consist):
        for car in host.consist.layout.cars:
            var geometry: Dictionary = car.get_meta("metro_walk_lite_train",{})
            for portal in geometry.get("portals",[]):
                doors.append({"id":portal.door.id,"car":str(car.name),"side":portal.door.side,
                    "available":portal.door.available,"blocker_disabled":portal.blocker.disabled,"bridge_disabled":portal.bridge.disabled,
                    "desired_revision":portal.get("revision",-1),"applied_revision":portal.get("applied_revision",-1),
                    "support_size":str(portal.bridge.shape.size),"support_pose":str(portal.bridge.transform),
                    "reason":portal.get("reason","")})
    _last_portals = {"doors":doors,"platform_selected":crowd.layout.platform_selected}
    var officers := []
    if is_instance_valid(world.duty) and is_instance_valid(world.duty.duty):
        for actor in world.duty.duty.actors():
            if is_instance_valid(actor): officers.append({"station":actor.get("station_id"),"visible":actor.is_visible_in_tree(),"position":str(actor.global_position)})
    if not queues.is_empty() and Time.get_ticks_usec()-_state_since>25000000:
        alert("exchange_wait",{"queues":queues},16000)
    return {"by_station_side_and_car":rows,"queues":queues,"officers":officers,
        "assignments":crowd.boarding._pending_members.size(),"exchange":crowd.exchange_enabled,
        "population":population,"work":crowd.take_work_stats(),"exchange_work":crowd.boarding.exchange_stats.duplicate(),"closure_fault":crowd.exchange_fault()}

func watch_module(id: String, root: Node) -> void:
    if is_instance_valid(root):
        var previous: Variant = _station_nodes.get(id)
        if previous is WeakRef and is_instance_valid(previous.get_ref()) and previous.get_ref()!=root:
            alert("simultaneous_module_instances",{"id":id})
        _station_nodes[id] = weakref(root)
        enqueue_census(id,root)

func enqueue_census(id: String, root: Node) -> void:
    if not is_instance_valid(root): return
    if _jobs.size()>=16:
        _job_overflow += 1
        return
    _jobs.append({"id":id,"todo":[weakref(root)],"stats":_blank_census(true)})

func _blank_census(count_materials: bool = false) -> Dictionary:
    var result := {"nodes":0,"processing":0,"meshes":0,"multimeshes":0,"nonempty":0,"surface_slots_all":0,"visible_nonempty":0,"mesh_surface_slots":0,
        "multimesh_instances":0,"chunks":0,"physics_objects":0,"enabled_shapes":0,"visible_lights":0,
        "shadow_lights":0,"subviewports":0,"viewport_updates_enabled":0,"alpha_blend_surface_slots":0}

    if count_materials: result["_materials"] = {}
    return result

func _inventory(item: Node, stats: Dictionary) -> void:
    stats.nodes += 1
    stats.processing += int(item.can_process() and (item.is_processing() or item.is_physics_processing()))
    if item is MeshInstance3D or item is MultiMeshInstance3D:
        var mesh: Mesh = null
        if item is MeshInstance3D:
            stats.meshes += 1
            mesh = item.mesh
        else:
            stats.multimeshes += 1
            if item.multimesh != null:
                mesh = item.multimesh.mesh
                stats.multimesh_instances += item.multimesh.instance_count if item.multimesh.visible_instance_count<0 else item.multimesh.visible_instance_count
        if mesh != null:
            stats.nonempty += 1
            stats.surface_slots_all += mesh.get_surface_count()
        if mesh != null:
            var visible: bool = item.is_visible_in_tree()
            if visible:
                stats.visible_nonempty += 1
                stats.chunks += int(str(item.name).begins_with("Chunk"))
                stats.mesh_surface_slots += mesh.get_surface_count()
            for i in mesh.get_surface_count():
                var material: Material = item.material_override
                if material==null: material=item.get_active_material(i) if item is MeshInstance3D else mesh.surface_get_material(i)
                if material!=null and stats.has("_materials"): stats._materials[material.get_instance_id()] = true
                if visible and material is BaseMaterial3D and material.transparency==BaseMaterial3D.TRANSPARENCY_ALPHA:
                    stats.alpha_blend_surface_slots += 1
    elif item is CollisionObject3D:
        stats.physics_objects += int(item.collision_layer!=0)
    elif item is CollisionShape3D:
        stats.enabled_shapes += int(not item.disabled and item.shape!=null)
    elif item is Light3D and item.is_visible_in_tree():
        stats.visible_lights += 1
        stats.shadow_lights += int(item.shadow_enabled)
    elif item is SubViewport:
        stats.subviewports += 1
        stats.viewport_updates_enabled += int(item.render_target_update_mode!=SubViewport.UPDATE_DISABLED)

func census_once(root: Node) -> Dictionary:
    var start := Time.get_ticks_usec()
    var stats := _blank_census(true)
    var todo: Array = [root]
    while not todo.is_empty():
        var node: Node = todo.pop_back()
        _inventory(node,stats)
        todo.append_array(node.get_children())
    _finish_census(stats)
    stats["census_us"] = Time.get_ticks_usec()-start
    stats["memory_static_bytes"] = Performance.get_monitor(Performance.MEMORY_STATIC)
    return stats

func _finish_census(stats: Dictionary) -> void:
    if stats.has("_materials"):
        stats["materials"] = stats._materials.size()
        stats.erase("_materials")

func _scan_slice() -> void:
    var now := Time.get_ticks_usec()
    if now-_last_census>20000000 and _jobs.is_empty():
        _last_census = now
        for id in _station_nodes.keys():
            var root: Node = _station_nodes[id].get_ref()
            if is_instance_valid(root): enqueue_census(id,root)
            else: _station_nodes.erase(id)
    if _jobs.is_empty(): return
    var job: Dictionary = _jobs[0]
    for _i in range(64):
        if job.todo.is_empty() or Time.get_ticks_usec()-now>350: break
        var item: Node = job.todo.pop_back().get_ref()
        if not is_instance_valid(item): continue
        _inventory(item,job.stats)
        for child in item.get_children(): job.todo.append(weakref(child))
    cost("observer.census_slice",Time.get_ticks_usec()-now)
    if job.todo.is_empty():
        _finish_census(job.stats)
        var module: Node = _station_nodes[job.id].get_ref() if _station_nodes.has(job.id) else null
        if is_instance_valid(module) and module.has_meta("station_render"):
            var provenance: Dictionary = module.get_meta("station_render")
            var groups: Dictionary = provenance.get("geometry",{})
            job.stats["render_source"] = {"key":provenance.source_key,"version":provenance.version,
                "cell_m":groups.get("cell_m"),"mesh_groups":groups.get("mesh_groups",0),
                "instance_groups":groups.get("instance_groups",0),
                "bank_families_retained_for_cost":groups.get("bank_families_retained_for_cost"),
                "bank_surface_slots_saved":groups.get("bank_surface_slots_saved"),
                "bank_surface_slots_added_for_culling":groups.get("bank_surface_slots_added_for_culling")}
        if job.id=="v106" and is_instance_valid(host) and is_instance_valid(host.active_route):
            var crowd: Node=host.active_route.crowd
            var consist: Node=host.consist
            if is_instance_valid(crowd): job.stats["onboard_npc_at_end"]=crowd.riding_people().size()
            if is_instance_valid(consist):
                job.stats["active_cab_at_end"]=consist.get_meta("active_cab",{})
                job.stats["prepared_at_end"]=consist.get_meta("train_prepared_installation",{}).get("compiled_after",{})
        _geometry[job.id] = job.stats
        event("scene_inventory",{"module":job.id,"inventory":job.stats,"dropped_jobs":_job_overflow})
        _jobs.pop_front()

func movement(player: CharacterBody3D, want: Vector3, before: Vector3, reason: String) -> void:
    if want.length_squared()<.0001:
        _block_since = 0
        return
    var moved: Vector3 = player.global_position-before
    var blocked: bool = reason!="collision_or_progress" or moved.dot(want.normalized())<want.length()*.15
    if not blocked:
        _block_since = 0
        return
    count("movement/"+reason)
    var now := Time.get_ticks_msec()
    if _block_since==0: _block_since=now
    if now-_block_since<200 or now<_movement_probe_due: return
    _movement_probe_due = now+1000
    var hits := []
    var wall_contact:=false
    var hit_count: int = mini(4,player.get_slide_collision_count()) if reason=="collision_or_progress" else 0
    for i in hit_count:
        var hit := player.get_slide_collision(i)
        var collider := hit.get_collider() as CollisionObject3D
        if collider==null: continue
        var shape_index := hit.get_collider_shape_index()
        var owner_id := collider.shape_find_owner(shape_index)
        var node := collider.shape_owner_get_owner(owner_id) as CollisionShape3D
        var shape := collider.shape_owner_get_shape(owner_id,0)
        var dimensions := {}
        if shape is BoxShape3D: dimensions.size = str(shape.size)
        elif shape is CapsuleShape3D or shape is CylinderShape3D:
            dimensions.radius = shape.radius
            dimensions.height = shape.height
        elif shape is SphereShape3D: dimensions.radius = shape.radius
        var module: Node = collider
        while module!=null and not module.has_meta("station_prepared") and not str(module.name).begins_with("OriginalV106Car"):
            module=module.get_parent()
        var normal:=hit.get_normal()
        var is_floor: bool=normal.dot(player.up_direction)>=cos(player.floor_max_angle)
        var opposes: bool=not is_floor and normal.dot(want.normalized())<-.15
        wall_contact=wall_contact or opposes
        hits.append({"path":str(collider.get_path()),"module":str(module.name) if module!=null else "",
            "contact":"floor" if is_floor else ("opposes_movement" if opposes else "incidental"),
            "source":str(node.get_meta("metro_walk_source","native")) if node!=null else "",
            "walk_record":int(node.get_meta("metro_walk_record",-1)) if node!=null else -1,
            "body":collider.get_class(),"collider_id":collider.get_instance_id(),"layer":collider.collision_layer,"mask":collider.collision_mask,
            "shape_path":str(node.get_path()) if node!=null else "","shape":shape.get_class() if shape!=null else "",
            "dimensions":dimensions,"shape_position":str(node.global_position) if node!=null else "",
            "point":str(hit.get_position()),"normal":str(hit.get_normal())})
    var outcome:=reason if reason!="collision_or_progress" else ("physical_obstruction" if wall_contact else "limited_progress_without_opposing_contact")
    alert("movement_blocked/"+outcome,{"reason":outcome,"held_ms":now-_block_since,
        "wanted_offset":str(want),"actual_offset":str(moved),"player":str(player.global_position),
        "hits":hits,"portals":_last_portals,
        "on_floor":player.is_on_floor(),
        "walking_regions":host.walk_block_context(before,before+want) if is_instance_valid(host) else {}},1400)

func _write_segment(prefix: String, batch: Array[String], max_files: int=FILES_PER_STREAM) -> void:
    if batch.is_empty(): return
    var directory := DirAccess.open(LOG_DIR)
    if directory==null: return
    var names := Array(directory.get_files()).filter(func(n): return n.begins_with(prefix+"-") and n.ends_with(".jsonl"))
    names.sort()
    var slot: String = names.back() if not names.is_empty() else ""
    var file: FileAccess
    if not slot.is_empty(): file = FileAccess.open(LOG_DIR+"/"+slot,FileAccess.READ_WRITE)
    if file==null or file.get_length()>=STORAGE_LIMIT:
        if file!=null: file.close()
        slot = "%s-%016d-%010d-%s.jsonl" % [prefix,int(Time.get_unix_time_from_system()*1000.0),_sequence,_session]
        file = FileAccess.open(LOG_DIR+"/"+slot,FileAccess.WRITE_READ)
        if file==null: return
        names.append(slot)
        while names.size()>max_files:
            directory.remove(str(names.pop_front()))
    file.seek_end()
    for line in batch: file.store_line(line)
    file.flush()
    file.close()
    batch.clear()

func _flush() -> void:
    var start := Time.get_ticks_usec()
    _last_flush = start
    _write_segment("priority",_priority)
    _write_segment("normal",_pending)
    _write_segment("transfer",_transfer_rows,2)
    _write_segment("station-motion",_station_motion_rows,2)
    _write_segment("mirror-activation",_mirror_activation_rows,2)
    cost("observer.flush",Time.get_ticks_usec()-start)

func _notification(what: int) -> void:
    if _session.is_empty(): return
    if what==NOTIFICATION_APPLICATION_PAUSED:
        _last_background = true
        _finish_transfer("background")
        _finish_station_motion()
        _recent_frames.clear()
        _recent_frame_cursor=0
        event("background")
        _flush()
    elif what==NOTIFICATION_APPLICATION_RESUMED:
        _last_background = false
        _last_us = Time.get_ticks_usec()
        _window_us = _last_us
        _window = {}
        event("foreground")

func _exit_tree() -> void:
    if _session.is_empty(): return
    _finish_transfer("exit_tree")
    _finish_station_motion()
    event("end",{},true)
    _flush()
    DirAccess.remove_absolute(ProjectSettings.globalize_path(LOG_DIR+"/open"))

func _create_interface() -> void:
    _menu_button = Button.new()
    _menu_button.text = "Диагностический отчёт"
    add_child(_menu_button)
    _menu_button.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
    _menu_button.offset_left = -258
    _menu_button.offset_right = -20
    _menu_button.offset_top = -65
    _menu_button.offset_bottom = -18
    _menu_button.pressed.connect(open_report)
    _dialog = AcceptDialog.new()
    _dialog.title = "Диагностика Минского метро"
    add_child(_dialog)
    var column := VBoxContainer.new()
    _dialog.add_child(column)
    _status = Label.new()
    _status.text = "Отчёт накапливается автоматически во время игры."
    column.add_child(_status)
    _button(column,"Поделиться диагностическим отчётом",func(): _deliver(false))
    _button(column,"Сохранить полный отчёт",func(): _deliver(true))
    _button(column,"Скопировать краткую сводку",func(): _deliver(false,true))

func _button(column: VBoxContainer,title: String,action: Callable) -> void:
    var button := Button.new()
    button.text = title
    button.custom_minimum_size.y = 48
    column.add_child(button)
    button.pressed.connect(action)

func open_report() -> void:
    _dialog.popup_centered(Vector2i(430,250))

func _deliver(save: bool,copy: bool = false) -> void:
    if not copy and _bridge!=null and _bridge.report_status()=="busy": return
    _finish_transfer("export")
    _finish_station_motion()
    _flush()
    var data := _collect_report()
    var summary: Dictionary = data.summary
    if copy:
        DisplayServer.clipboard_set("Минское метро 2.0 · диагностика Android\nУстройство %s\nСеансов %d · кадров %d · окно наблюдений %.0f с\nМеста и состояния: %s\nЗначимых записей %d" %
            [_device.model,summary.sessions.size(),summary.frames,summary.seconds,", ".join(summary.coverage.keys()),summary.priority_rows])
        _status.text = "Краткая сводка скопирована."
        return
    if _bridge==null:
        _status.text = "Компонент Android для передачи отчёта недоступен."
        return
    var output := FileAccess.open(EXPORT,FileAccess.WRITE)
    if output==null:
        _status.text = "Не удалось записать файл отчёта."
        return
    output.store_string(JSON.stringify(data))
    output.close()
    if _bridge.send_report(ProjectSettings.globalize_path(EXPORT),save):
        _status.text = "Открывается системное окно Android."

func _collect_report() -> Dictionary:
    var sessions := {}
    var coverage := {}
    var operations := {}
    var priority_rows := 0
    var seconds := 0.0
    var frames := 0
    var events := []
    var anomalies := {}
    var directory := DirAccess.open(LOG_DIR)
    if directory!=null:
        for name in directory.get_files():
            if not name.ends_with(".jsonl"): continue
            var file := FileAccess.open(LOG_DIR+"/"+name,FileAccess.READ)
            if file==null: continue
            while file.get_position()<file.get_length():
                var row: Variant = JSON.parse_string(file.get_line())
                if not row is Dictionary or not row.has("session"): continue
                events.append(row)
                sessions[row.session] = true
                if name.begins_with("priority-") or name.begins_with("transfer-") or name.begins_with("station-motion-") or name.begins_with("mirror-activation-"):
                    priority_rows += 1
                    anomalies[row.event] = int(anomalies.get(row.event,0))+1
                if row.event!="sample": continue
                var context: Dictionary = row.context
                var state := "%s|%s|%s|%s|%s" % [context.location,context.role,context.direction,context.phase,context.side]
                var f: Dictionary = row.data.frame
                if not coverage.has(state):
                    var bins := []
                    bins.resize(LIMIT_MS.size()+1)
                    bins.fill(0)
                    coverage[state] = {"samples":0,"frames":0,"seconds":0.0,"sum_ms":0.0,"max_ms":0.0,
                        "long":0,"stall_ms":0.0,"min_reported_fps":INF,"histogram":bins}
                var c: Dictionary = coverage[state]
                c.samples += 1
                c.frames += f.frames
                c.seconds += f.seconds
                c.sum_ms += f.sum_ms
                c.long += f.long
                c.stall_ms += f.stall_ms
                c.max_ms = maxf(c.max_ms,f.max_ms)
                c.min_reported_fps = minf(c.min_reported_fps,float(row.data.metrics.fps))
                for i in f.histogram.size(): c.histogram[i] += int(f.histogram[i])
                frames += int(f.frames)
                seconds += float(f.seconds)
                for operation in row.data.cost:
                    var v: Array = row.data.cost[operation]
                    var t: Array = operations.get(operation,[0,0,0,0,0,0])
                    t[0] += v[0]
                    t[1] += v[1]
                    t[2] = maxi(t[2],v[2])
                    t[3] += v[3]
                    t[4] += v[4]
                    t[5] = float(t[1])/maxf(1.0,float(t[0]))
                    operations[operation] = t
    for v in coverage.values():
        v["p95_upper_ms"] = _percentile(v,.95)
        v["p99_upper_ms"] = _percentile(v,.99)
        v["fps_mean"] = float(v.frames)*1000.0/maxf(1.0,v.sum_ms)
        v["frame_mean_ms"] = v.sum_ms/maxi(1,v.frames)
    events.sort_custom(func(a,b):return a.session<b.session if a.session!=b.session else a.seq<b.seq)
    return {"schema":2,"device":_device,"provenance":_manifest,"limitations":_limitations,
        "histogram_upper_ms":LIMIT_MS,"cost_columns":["calls","inclusive_us","max_us","exclusive_us","units","mean_us_in_summary"],
        "summary":{"coverage":coverage,"sessions":sessions.keys(),"frames":frames,"seconds":seconds,
            "priority_rows":priority_rows,"observed_deviations":anomalies,"operation_cost":operations,
            "module_inventory_latest":_geometry,
            "interpretation":"Correlated observations require review. Missing coverage does not demonstrate correct behaviour."},
        "events":events}
