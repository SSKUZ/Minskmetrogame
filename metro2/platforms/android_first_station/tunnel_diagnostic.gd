extends Node3D
# Standalone Android diagnostic: real LineTunnel + real prepared base resources.
# No game scenes, train meshes, station meshes, NPC, or mocked readiness.
const RoutePath = preload("res://platforms/android_first_station/route_path.gd")
const Tunnel = preload("res://modules/line/line_tunnel.gd")
var gameplay: Node = null
var streamer: Node = null
var train: Node3D
var path: RefCounted
var tunnel: Node3D
var label: Label
var started: int
var finished := false

func is_loaded(_index: int) -> bool:
    return false

func _ready() -> void:
    streamer = self
    var layer := CanvasLayer.new()
    add_child(layer)
    label = Label.new()
    label.position = Vector2(32, 48)
    label.add_theme_font_size_override("font_size", 25)
    layer.add_child(label)
    label.text = "Tunnel Loader: preparing real route..."
    var layout: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://modules/line/route_layout.json"))
    if layout.is_empty():
        _fail("ROUTE_LAYOUT_MISSING")
        return
    path = RoutePath.new()
    if not path.configure_route(layout, {"station_ids":["malinovka","petrovshchina"]}):
        _fail("ROUTE_PATH_INVALID")
        return
    train = Node3D.new()
    train.name = "PositionOnlyTrain"
    add_child(train)
    train.position.z = float(layout.depot_train_root_z)
    var camera := Camera3D.new()
    add_child(camera)
    camera.position.z = train.position.z
    tunnel = Tunnel.new()
    tunnel.name = "OriginalNativeLineTunnel"
    tunnel.path = path
    tunnel.line = self
    add_child(tunnel)
    var index: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://modules/line/prebuilt/tunnels.json"))
    if index.is_empty() or index.get("base",{}).is_empty() or index.get("base_part_kinds",[]).is_empty():
        _fail("BASE_INDEX_OR_PART_KINDS_MISSING")
        return
    started = Time.get_ticks_msec()
    tunnel.configure(train,AABB(Vector3(-1,-1,-40),Vector3(2,3,80)),camera)
    label.text = "Tunnel Loader: real base pool + local resources (0%)"

func _process(_delta: float) -> void:
    if finished or not is_instance_valid(tunnel): return
    var count: int = tunnel._base_active.size()
    var total: int = tunnel._base_wanted.size()
    var pool: int = tunnel._base_pool.size()
    label.text = "Tunnel Loader: %d / %d base tiles; free pool %d" % [count,total,pool]
    if tunnel.base_ready:
        finished = true
        label.text = "SUCCESS: base_ready = true; %d/%d tiles" % [count,total]
        return
    if Time.get_ticks_msec()-started > 60000:
        var uncovered: Array[String] = []
        for slot in tunnel._base_required_slots:
            if not bool(tunnel._base_coverage.get(slot, false)):
                uncovered.append(str(slot))
        var missing: Array[String] = []
        for key in tunnel._base_wanted:
            if not tunnel._base_active.has(key):
                missing.append(str(key))
        _fail("TIMEOUT: tiles=%d/%d pool=%d pool_ready=%s busy=%s required=%d uncovered=%s missing=%s" % [
            count, total, pool, str(tunnel._pool_ready), str(tunnel._base_busy),
            tunnel._base_required_slots.size(), ",".join(uncovered), ",".join(missing)
        ])

func _fail(reason: String) -> void:
    finished = true
    push_error("ANDROID_TUNNEL_DIAGNOSTIC: "+reason)
    if is_instance_valid(label): label.text = "ERROR: "+reason
