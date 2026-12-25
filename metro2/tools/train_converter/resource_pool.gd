extends RefCounted
## Exact storage signatures, no approximate colours or texture recompression.
var cache: Dictionary = {}
var resources: Dictionary = {}
var active: Dictionary = {}
var unsupported: Dictionary = {}
var aliases := 0
var adapter: Variant

func canonical(resource: Resource) -> Resource:
    if resource == null or adapter.mutable(resource):
        return resource
    var key := signature(resource)
    if key.is_empty():
        return resource
    if resources.has(key):
        if resources[key] != resource:
            aliases += 1
        return resources[key]
    resources[key] = resource
    return resource

func signature(resource: Resource) -> String:
    if resource == null:
        return "null"
    var id := resource.get_instance_id()
    if cache.has(id):
        return cache[id]
    if adapter.mutable(resource) or active.has(id) or unsupported.has(id):
        return ""
    if resource is ViewportTexture or resource is Skin or resource is Animation or resource is Script:
        unsupported[id] = true
        return ""
    active[id] = true
    var values: Array = [resource.get_class()]
    var valid := true
    if resource is Texture2D and not resource.resource_path.is_empty():
        var path: String = resource.resource_path.get_slice("::", 0)
        if FileAccess.file_exists(path):
            # Import options and subresource identity are part of the key.
            var sidecar := FileAccess.get_sha256(path + ".import") if FileAccess.file_exists(path + ".import") else ""
            values.append_array([resource.resource_path, FileAccess.get_sha256(path), sidecar])
        else:
            valid = false
    else:
        for property in resource.get_property_list():
            if not (int(property.usage) & PROPERTY_USAGE_STORAGE):
                continue
            var name := str(property.name)
            if name in ["resource_path", "resource_name", "resource_local_to_scene"]:
                continue
            var encoded: Dictionary = _value(resource.get(name))
            if not encoded.ready:
                valid = false
                break
            values.append([name, encoded.value])
    active.erase(id)
    if not valid:
        unsupported[id] = true
        return ""
    var context := HashingContext.new()
    context.start(HashingContext.HASH_SHA256)
    context.update(var_to_bytes(values))
    var key := context.finish().hex_encode()
    cache[id] = key
    return key

func _value(value: Variant) -> Dictionary:
    if value is Resource:
        var key := signature(value)
        return {"ready": not key.is_empty(), "value": key}
    if value is Object or value is Callable or value is Signal or typeof(value) == TYPE_RID:
        return {"ready": false}
    if value is Array:
        var output: Array = []
        for item in value:
            var encoded := _value(item)
            if not encoded.ready:
                return encoded
            output.append(encoded.value)
        return {"ready": true, "value": output}
    if value is Dictionary:
        var output: Array = []
        for key in value:
            var first := _value(key)
            var second := _value(value[key])
            if not first.ready or not second.ready:
                return {"ready": false}
            output.append([first.value, second.value])
        return {"ready": true, "value": output}
    return {"ready": true, "value": value}
