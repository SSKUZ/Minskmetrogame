extends RefCounted
const State = preload("res://tools/train_converter/packed_state.gd")

## Bind an already instantiated derivative off-tree. Do not mount any part
## until the source identity, service fields and targets have been resolved.
static func mount(game: Node3D, scene: PackedScene, key: String) -> Dictionary:
    var packed := scene.instantiate() as Node3D
    if packed == null: return {"ready":false,"error":"V106_PACKED_SCENE_INVALID"}
    var data: Dictionary = packed.get_meta(State.STATE,{})
    var state := State.new()
    if data.get("schema") != State.SCHEMA or data.get("source_key") != key:
        return _reject(packed,"V106_PREPARED_SOURCE_CONFLICT")
    state.read_tree(packed)
    if not state.error.is_empty(): return _reject(packed,state.error)
    for id in data.materials:
        var original: Material = data.materials[id]
        if original == null: return _reject(packed,"V106_PREPARED_MATERIAL_MISSING: "+str(id))
        state.materials[id] = original.duplicate()
    for binding in data.material_slots:
        var mesh := state.nodes.get(binding.node) as MeshInstance3D
        var paint: Material = state.materials.get(binding.material)
        var slot: int = binding.slot
        if mesh == null or mesh.mesh == null or paint == null or slot < -1 or slot >= mesh.mesh.get_surface_count():
            return _reject(packed,"V106_PREPARED_MATERIAL_SLOT: "+str(binding.node))
        if slot == -1: mesh.material_override = paint
        else: mesh.set_surface_override_material(slot,paint)
    var train := state.nodes.get("consist") as Node3D
    var doors: Node = state.nodes.get("doors")
    var cab: Node3D = state.nodes.get("cab")
    var lighting: Node = state.nodes.get("lighting")
    var signs: Node = state.nodes.get("signs")
    var equipment: Node3D = state.nodes.get("equipment")
    var bogies: RefCounted = game.BOGIE_VISUALS.new(false)
    for pair in [[game,"route"],[bogies,"bogies"],[doors,"doors"],[cab,"cab"],
            [lighting,"lighting"],[signs,"signs"],[equipment,"equipment"],[game.layout,"layout"]]:
        state.restore(pair[0],pair[1],data.services)
        if not state.error.is_empty(): return _reject(packed,state.error)
    if train == null or game.layout.cars.size() != 4 or doors.leaves.size() != 64 or not doors.validated or not cab.ready_for_play:
        return _reject(packed,"V106_PREPARED_SERVICES_INCOMPLETE")
    for binding in data.video_slots:
        if not state.materials.get(binding.material) is BaseMaterial3D or not state.nodes.get(binding.view) is SubViewport:
            return _reject(packed,"V106_PREPARED_VIEWPORT_SLOT: "+str(binding.view))
    game.train = train
    game.door_system = doors
    game.cab_runtime = cab
    game.destination_signs = signs
    game.passenger_equipment = equipment
    game._bogie_visuals = bogies
    cab.game = game
    cab.doors = doors
    signs._game = game
    equipment._game = game
    equipment._train = train
    game.layout.controller = doors
    # Rebuild the native indices using the same leaf/place dictionaries.
    for leaf in doors.leaves:
        doors._leaves_by_side[-1 if leaf.center.x < 0.0 else 1].append(leaf)
    for car in game.layout.cars:
        game.layout._places_by_car[car] = game.layout.places.filter(func(place): return place.car == car)
    train.position.z = game.distance
    # Source materials no longer contain textures referencing the compiler's
    # viewports. Restore live textures only after the new scene is in-tree.
    for child in packed.get_children():
        packed.remove_child(child)
        game.add_child(child)
    for binding in data.video_slots:
        var view := state.nodes[binding.view] as SubViewport
        var paint: BaseMaterial3D = state.materials[binding.material]
        paint.set(binding.property,view.get_texture())
    for item in cab._mirrors:
        item.viewport.world_3d = cab.get_world_3d()
    doors.set_process(false) # Native idle wrapper wakes on its own targets.
    packed.free()
    return {"ready":true,"source_key":key,"version":data.version,"before":data.before,
        "retained_chunks":0,"first_conflict":"","chunks":data.chunks,"compiled_after":data.after}

static func _reject(packed: Node, message: String) -> Dictionary:
    packed.free()
    return {"ready":false,"error":message}
