extends Node3D
## Standalone phone showcase: reuses the actual passenger-phone UI without
## loading a train, station, cab, passenger NPCs or game startup.
const Phone = preload("res://modules/gameplay/passenger_phone.gd")

class PreviewPlayer extends Node3D:
    var active := true
    var stick := Vector2.ZERO
    var velocity := Vector3.ZERO
    var aboard: Node3D
    var eye: Node3D
    var yaw := 0.0
    var pitch := 0.0

    func look(relative: Vector2) -> void:
        yaw-=relative.x*0.004
        pitch=clampf(pitch-relative.y*0.004,-1.30,1.30)
        eye.rotation=Vector3(pitch,yaw,0)

class PreviewTrain extends Node3D:
    var speed := 11.5
    var camera_mode := "walk"

class PreviewUI extends Node:
    var camera_touch_id := -1
    var stick: Control
    var interact: Button

class PreviewLine extends Node:
    var stations: Array=[]

class PreviewService extends Node:
    var running := true
    var role := "passenger"
    var player: PreviewPlayer
    var train: PreviewTrain
    var ui: PreviewUI
    var line: PreviewLine
    var start_station := 0

var phone: Control

func _ready() -> void:
    name="PassengerPhoneViewer"
    var camera:=Camera3D.new()
    camera.current=true
    camera.fov=65.0
    var background:=WorldEnvironment.new()
    var env:=Environment.new()
    env.background_mode=Environment.BG_COLOR
    env.background_color=Color("#28333f")
    env.ambient_light_source=Environment.AMBIENT_SOURCE_COLOR
    env.ambient_light_color=Color("#d5e0e9")
    env.ambient_light_energy=0.75
    background.environment=env
    add_child(background)
    _surroundings()
    var service:=PreviewService.new()
    service.set_meta("phone_preview",true)
    add_child(service)
    var player:=PreviewPlayer.new()
    service.player=player
    add_child(player)
    player.eye=Node3D.new()
    player.add_child(player.eye)
    player.eye.add_child(camera)
    service.train=PreviewTrain.new()
    add_child(service.train)
    service.line=PreviewLine.new()
    add_child(service.line)
    service.ui=PreviewUI.new()
    add_child(service.ui)
    service.ui.stick=preload("res://viewers/flight_joystick.gd").new()
    service.ui.add_child(service.ui.stick)
    service.ui.stick.hide()
    service.ui.interact=Button.new()
    service.ui.add_child(service.ui.interact)
    service.ui.interact.hide()
    var controls:=CanvasLayer.new()
    add_child(controls)
    var root:=Control.new()
    root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
    root.mouse_filter=Control.MOUSE_FILTER_IGNORE
    controls.add_child(root)
    phone=Phone.new()
    phone.initialize(service,root)
    # Standalone preview opens the actual phone immediately.
    phone.open_phone()

func _surroundings() -> void:
    # Neutral context in the existing phone preview: visible orientation cues,
    # without loading or impersonating any real station/train module.
    var stone=StandardMaterial3D.new();stone.albedo_color=Color("#89979e");stone.roughness=0.75
    var trim=StandardMaterial3D.new();trim.albedo_color=Color("#465a65");trim.roughness=0.65
    _box(Vector3(16,0.12,32),Vector3(0,-1.7,-8),stone)
    _box(Vector3(0.12,4,32),Vector3(-7,0.3,-8),trim)
    _box(Vector3(0.12,4,32),Vector3(7,0.3,-8),trim)
    for z in [-3.0,-8.0,-13.0]:
        for x in [-3.8,3.8]:_box(Vector3(0.45,3.7,0.45),Vector3(float(x),0.15,float(z)),stone)
    var light=DirectionalLight3D.new();light.rotation_degrees=Vector3(-55,-25,0);light.light_energy=0.7;add_child(light)

func _box(size: Vector3,p: Vector3,material: Material) -> void:
    var mesh=BoxMesh.new();mesh.size=size;mesh.material=material
    var node=MeshInstance3D.new();node.mesh=mesh;node.position=p;add_child(node)
