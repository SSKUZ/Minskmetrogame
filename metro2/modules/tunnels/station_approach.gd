extends Node3D
## A host-supplied lightweight real portal silhouette, not a station or billboard.
var _proxy: MeshInstance3D
var _light: SpotLight3D
var _host_geometry_ready: bool = false
var _base_energy: float = 1.0

func prepare(mesh: Mesh, world_pose: Transform3D, base_energy: float = 1.0) -> bool:
    if mesh==null or base_energy<0: return false
    if _proxy==null:
        _proxy = MeshInstance3D.new()
        _proxy.name = "AuthoredStationEntrance"
        add_child(_proxy)
        _light = SpotLight3D.new()
        _light.name = "StationSpill"
        _light.light_color = Color(.94,.91,.80)
        _light.spot_range = 38
        _light.spot_angle = 52
        _light.spot_attenuation = 1.5
        _light.shadow_enabled = false
        add_child(_light)
    _proxy.mesh = mesh # Portal materials belong to the supplied real architecture.
    _proxy.global_transform = world_pose
    _light.global_transform = world_pose*Transform3D(Basis(Vector3.UP,PI),Vector3(0,3.0,-1.0))
    _base_energy = base_energy
    _host_geometry_ready = false
    _proxy.show()
    _light.light_energy = _base_energy*.35
    set_process(true)
    return true

func handoff(ready: bool) -> void:
    _host_geometry_ready = ready
    if _proxy!=null: _proxy.visible = not ready
    # Keep a small physical spill until the host removes the approach with its
    # real station; no opaque plane or distance-triggered station substitution.

func _process(_delta: float) -> void:
    if _proxy==null: return
    var camera: Camera3D = get_viewport().get_camera_3d()
    if camera==null: return
    var distance: float = camera.global_position.distance_to(_proxy.global_position)
    var t: float = 1.0-smoothstep(12,150,distance)
    _light.light_energy = _base_energy*lerpf(.18,.65,t)
    _light.visible = distance<180
