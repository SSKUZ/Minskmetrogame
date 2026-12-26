extends CanvasLayer
var host: Node
var file: FileAccess
var elapsed := 0.0
var frames := 0
var worst := 0.0
var total := 0.0
var costs: Dictionary = {}
var label: Label
var filename := ""
func _ready() -> void:
    layer = 100
    process_mode = Node.PROCESS_MODE_ALWAYS
    filename = "user://metro-diagnostics-%d.jsonl" % int(Time.get_unix_time_from_system())
    file = FileAccess.open(filename, FileAccess.WRITE)
    var button := Button.new()
    button.text = "Диагностика: копировать отчёт"
    button.position = Vector2(12, 12)
    button.pressed.connect(_copy)
    add_child(button)
    label = Label.new()
    label.position = Vector2(12, 55)
    label.mouse_filter = Control.MOUSE_FILTER_IGNORE
    add_child(label)
    event("start", {"baseline":"c35ca77a0a643650aa47a9cd1f550a3d2c98bf6f","device":OS.get_model_name(),"renderer":RenderingServer.get_current_rendering_method()})
func event(kind: String, data: Dictionary = {}) -> void:
    if file == null: return
    file.store_line(JSON.stringify({"ms":Time.get_ticks_msec(),"event":kind,"data":data}))
func cost(kind: String, us: int) -> void:
    var row: Array = costs.get(kind,[0,0,0])
    row[0] += 1
    row[1] += us
    row[2] = maxi(row[2],us)
    costs[kind] = row
func _copy() -> void:
    if file == null: return
    file.flush()
    DisplayServer.clipboard_set(FileAccess.get_file_as_string(filename))
    label.text = "Отчёт скопирован: вставьте в ChatGPT"
func _process(delta: float) -> void:
    elapsed += delta
    frames += 1
    total += delta
    worst = maxf(worst,delta)
    if elapsed < 2.0: return
    var d := {"fps":Engine.get_frames_per_second(),"frame_mean_ms":total*1000.0/maxi(frames,1),"frame_max_ms":worst*1000.0,"process_ms":Performance.get_monitor(Performance.TIME_PROCESS)*1000.0,"physics_ms":Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS)*1000.0,"nodes":Performance.get_monitor(Performance.OBJECT_NODE_COUNT),"draw_calls":Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),"render_objects":Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME),"primitives":Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME),"physics_active":Performance.get_monitor(Performance.PHYSICS_3D_ACTIVE_OBJECTS),"collision_pairs":Performance.get_monitor(Performance.PHYSICS_3D_COLLISION_PAIRS),"static_memory":Performance.get_monitor(Performance.MEMORY_STATIC),"cost_us_count_sum_max":costs.duplicate(true)}
    if is_instance_valid(host):
        d["playing"] = host.playing
        d["loading"] = host.loading
        d["selected_station"] = host.selected_station_id
        if is_instance_valid(host.active_route):
            var route = host.active_route
            d["platform_indices"] = route.platform_data.keys()
            if is_instance_valid(route.crowd):
                var counts: Dictionary = {}
                for person in route.crowd.agents:
                    if not is_instance_valid(person): continue
                    var key: String = str(person.space)
                    counts[key] = int(counts.get(key,0))+1
                d["passengers"] = counts
            if is_instance_valid(host.consist):
                d["speed"] = host.consist.speed
                d["distance"] = host.consist.distance
                d["direction"] = host.consist.trip_direction
                d["station"] = host.consist.info_binding.passenger_information()
        if is_instance_valid(host.player):
            d["player_position"] = str(host.player.global_position)
            var hits: Array = []
            for i in range(host.player.get_slide_collision_count()):
                var hit: KinematicCollision3D = host.player.get_slide_collision(i)
                var collider = hit.get_collider()
                if collider is Node: hits.append(str(collider.get_path()))
            d["player_colliders"] = hits
    event("sample",d)
    if file != null: file.flush()
    label.text = "FPS %d | кадр %.1f мс" % [Engine.get_frames_per_second(),worst*1000.0]
    elapsed = 0.0
    frames = 0
    total = 0.0
    worst = 0.0
    costs.clear()
