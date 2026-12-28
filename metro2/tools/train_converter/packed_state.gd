extends RefCounted
## The saved startup fields of the native services. Game/session objects and UI
## bind after mounting; operating state starts at the native script defaults.
const SCHEMA := 2
const CONTRACT := "packed_native_consist_v2"
const ID := &"v106_component_id"
const STATE := &"v106_prepared_state"
const FIELDS := {
    "route": ["_pose_cache", "_rest_poses", "_train_bounds", "_car_centers", "wagon_center"],
    "bogies": ["_cars"],
    "doors": ["leaves", "validated"],
    "cab": ["model", "controls", "moving", "bases", "_source_enabled", "_cab_materials",
        "_cab_light", "_cab_fill", "_horn", "_radio", "_radio_readout", "_readout",
        "_speed_segments", "_pilot_materials", "_pilot_colors", "_gauge_needles",
        "_mirrors", "_monitor", "_lamp_materials", "active_head", "ready_for_play", "cleanup_ready"],
    "lighting": ["lights", "emitters", "cars_lit"],
    "signs": ["_layout", "_boards"],
    "equipment": ["_cars", "_view", "_ticker", "_labels", "_material", "_car_children"],
    "layout": ["doors", "places", "cars", "platform_revision", "_aisles_by_car"],
}
const RENDER_FIELDS := ["layers", "cast_shadow", "gi_mode", "extra_cull_margin",
    "lod_bias", "sorting_offset", "sorting_use_aabb_center", "ignore_occlusion_culling"]

var nodes: Dictionary = {}
var materials: Dictionary = {}
var error := ""

func read_tree(root: Node) -> void:
    var pending: Array[Node] = [root]
    while not pending.is_empty():
        var node: Node = pending.pop_back()
        pending.append_array(node.get_children())
        if not node.has_meta(ID): continue
        var id: String = node.get_meta(ID)
        if id.is_empty() or nodes.has(id):
            error = "V106_DUPLICATE_COMPONENT: " + id
            return
        nodes[id] = node

func restore(target: Object, service: String, data: Dictionary) -> void:
    if target == null or not data.has(service):
        error = "V106_MISSING_SERVICE: " + service
        return
    var fields: Dictionary = data[service]
    if fields.size() != FIELDS[service].size():
        error = "V106_SERVICE_SCHEMA: " + service
        return
    for name in FIELDS[service]:
        if not fields.has(name):
            error = "V106_FIELD_MISSING: " + service + "/" + name
            return
        var value: Variant = decode(fields[name])
        if not error.is_empty(): return
        var current: Variant = target.get(name)
        if current is Array and value is Array:
            current.assign(value) # Keep the native typed Array element contract.
        else:
            target.set(name, value)

func decode(record: Variant) -> Variant:
    if not record is Array: return record
    match record[0]:
        "node":
            var id: String = record[1]
            if not nodes.has(id): error = "V106_COMPONENT_MISSING: " + id
            return nodes.get(id)
        "material":
            var id: String = record[1]
            if not materials.has(id): error = "V106_MATERIAL_MISSING: " + id
            return materials.get(id)
        "array":
            var result: Array = []
            for item in record[1]: result.append(decode(item))
            return result
        "dictionary":
            var result: Dictionary = {}
            for pair in record[1]: result[decode(pair[0])] = decode(pair[1])
            return result
    error = "V106_BINDING_TYPE"
    return null
