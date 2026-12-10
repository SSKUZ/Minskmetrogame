extends Node3D
## Native host. The menu, its approved splash, music and presentation stay shared.
## The build gate requires a compatible authored world; no legacy fallback.
const MenuScene = preload("res://modules/startup_main_menu/startup_main_menu.tscn")
const LocalLoader = preload("res://platforms/android/local_loader.gd")
var busy := false
var menu: Node3D
var loader: Node
var launcher: Node

func _ready() -> void:
    loader = LocalLoader.new()
    add_child(loader)
    menu = MenuScene.instantiate()
    menu.set("hold_startup", true)
    add_child(menu)
    menu.exit_requested.connect(func(): get_tree().quit())
    menu.selection_changed.connect(_restrict_choices)
    get_tree().node_added.connect(_on_node_added)
    await menu.module_prepared
    menu.finish_startup()
    var config: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://platforms/android/source-lock.json"))
    var scene_path: String = str(config.get("world_scene", ""))
    # WorldLauncher already supports the explicit startup adapter contract.
    launcher = menu.create_world_launcher(self, loader, {"full_line":scene_path})
    add_child(launcher)
    menu.set_launch_handler(launcher.launch)

func _on_node_added(node: Node) -> void:
    if node.get_script() == preload("res://modules/startup_main_menu/components/menu_card.gd"):
        _restrict_card.call_deferred(node)

func _restrict_choices(_selection: Dictionary) -> void:
    for card in menu.get("_cards"):
        _restrict_card(card)

func _restrict_card(card: Node) -> void:
    if not is_instance_valid(card): return
    var id: String = str(card.get("item_id"))
    if id in ["driver", "passenger", "depot", "uruchye", "borisovsky_trakt"]: return
    var button: Button = card.get("_button") as Button
    if button != null:
        button.disabled = true
        button.tooltip_text = "Недоступно в первой Android-сборке"

func accept_startup_world(source_menu: Node3D, _world: Node3D) -> void:
    busy = false
    source_menu.queue_free()
    menu = null
