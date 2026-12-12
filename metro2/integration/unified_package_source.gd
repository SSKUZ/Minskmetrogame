extends Node
## Retains the existing verifier and chunk/cache format without inheriting the viewer.
## The legacy viewer's
## ensure_module/native-success shortcut and browser URL discovery are NOT used.
## One process-wide mount ledger; freeing a scene never claims to unmount a PCK.
signal source_progress(sample: Dictionary)
static var mounted_packages: Dictionary = {}
static var mounted_paths: Dictionary = {}
static var mounted_digests: Dictionary = {}
var web_base_url := ""
var _package_busy := false
var _progress_owner := 0

func _ready() -> void:
    # Do not run viewer cache cleanup/boot logic when this verifier's parent
    # implementation is upgraded. The only adapter API is prepare_package.
    pass

func prepare_package(id: String, descriptor: Dictionary) -> Dictionary:
    while _package_busy:
        await get_tree().process_frame
    _package_busy = true
    var result: Dictionary = await _prepare_package(id, descriptor)
    _package_busy = false
    return result

func _prepare_package(id: String, info: Dictionary) -> Dictionary:
    _progress_owner = int(info.get("owner_id", 0))
    web_base_url = str(info.get("web_base_url", ""))
    var digest: String = str(info.get("sha256", ""))
    if not _digest_valid(digest): return _source_error("PACKAGE_HASH_MISSING", id)
    if mounted_packages.has(id):
        if not bool(mounted_packages[id].valid): return _source_error("FAILED_MOUNT_RESTART_REQUIRED", id)
        if mounted_packages[id].sha256 != digest: return _source_error("PACKAGE_VERSION_CONFLICT_RESTART_REQUIRED", id)
        if mounted_packages[id].resource_hashes != info.get("resource_hashes", {}): return _source_error("MOUNTED_PACKAGE_METADATA_CONFLICT", id)
        return {"ready": true, "error": null, "mounted_storage": "persistent_accounted"}
    if mounted_digests.has(digest):
        var existing: Dictionary = mounted_digests[digest]
        if not bool(existing.valid): return _source_error("FAILED_MOUNT_RESTART_REQUIRED", id)
        if existing.resource_hashes != info.get("resource_hashes", {}): return _source_error("MOUNTED_PACKAGE_METADATA_CONFLICT", id)
        mounted_packages[id] = existing
        return {"ready": true, "error": null, "mounted_storage": "persistent_accounted"}
    var hashes: Dictionary = info.get("resource_hashes", {})
    if hashes.is_empty(): return _source_error("PACKAGE_RESOURCE_CLOSURE_UNCONFIRMED", id)
    # Detect collisions BEFORE a PCK mount. replace_files=false cannot repair a
    # stale resource that was already present in the boot/native filesystem.
    for path in hashes:
        if not str(path).begins_with("res://") or not _digest_valid(str(hashes[path])):
            return _source_error("PACKAGE_RESOURCE_HASH_INVALID", str(path))
        if mounted_paths.has(path) and mounted_paths[path] != hashes[path]:
            return _source_error("RESOURCE_VERSION_CONFLICT_RESTART_REQUIRED", str(path))
        if ResourceLoader.has_cached(str(path)) and not mounted_paths.has(path):
            return _source_error("CACHED_RESOURCE_VERSION_UNCONFIRMED", str(path))
        if FileAccess.file_exists(str(path)):
            if not await _verified_file(str(path), str(hashes[path]), weakref(self)):
                return _source_error("EXISTING_RESOURCE_VERSION_CONFLICT", str(path))
        elif ResourceLoader.has_cached(str(path)):
            return _source_error("CACHED_RESOURCE_VERSION_UNCONFIRMED", str(path))
    var path: String = str(info.get("package_path", ""))
    if path.begins_with("https://") or path.begins_with("http://"):
        return _source_error("USE_EXPLICIT_WEB_SOURCE", id)
    if not path.is_empty():
        if not (path.begins_with("res://") or path.begins_with("user://") or path.is_absolute_path()):
            return _source_error("PACKAGE_PATH_INVALID", path)
        if not FileAccess.file_exists(path): return _source_error("PACKAGE_FILE_MISSING", path)
        source_progress.emit({"owner_id": _progress_owner, "stage": "PREPARING", "completed": 0, "total": null, "unit": "unknown"})
        if not await _verified_file(path, digest, weakref(self)): return _source_error("PACKAGE_HASH_MISMATCH", id)
    else:
        # Android must use a real local path, never a viewer's WEB publication.
        if not OS.has_feature("web"): return _source_error("LOCAL_PACKAGE_REQUIRED", id)
        if not web_base_url.begins_with("https://") or not web_base_url.ends_with("/"):
            return _source_error("WEB_BASE_URL_REQUIRED", id)
        path = "user://module-" + digest + ".pck"
        if not FileAccess.file_exists(path) or not await _verified_file(path, digest, weakref(self)):
            var downloaded: Dictionary = await _download_verified_package(info, path)
            if not downloaded.ready: return downloaded
    if not ProjectSettings.load_resource_pack(path, false): return _source_error("PACKAGE_MOUNT_FAILED", path)
    # Even a failed post-mount validation is persistent and requires a restart.
    mounted_packages[id] = {"sha256": digest, "path": path, "valid": false, "resource_hashes": hashes.duplicate()}
    mounted_digests[digest] = mounted_packages[id]
    for resource in hashes:
        mounted_paths[resource] = hashes[resource]
        if not FileAccess.file_exists(str(resource)) or not await _verified_file(str(resource), str(hashes[resource]), weakref(self)):
            return _source_error("MOUNTED_RESOURCE_INVALID_RESTART_REQUIRED", str(resource))
    mounted_packages[id].valid = true
    return {"ready": true, "error": null, "mounted_storage": "persistent_accounted"}

func _download_verified_package(info: Dictionary, target: String) -> Dictionary:
    var expected_bytes: int = int(info.get("bytes", 0))
    if expected_bytes <= 0: return _source_error("PACKAGE_SIZE_INVALID", target)
    var chunks: Array = info.get("chunks", [])
    if chunks.is_empty(): chunks = [{"file": info.get("file", ""), "bytes": expected_bytes, "sha256": info.sha256}]
    var sum_bytes := 0
    for chunk in chunks:
        if not chunk is Dictionary or not _safe_file(str(chunk.get("file", ""))) or int(chunk.get("bytes", 0)) <= 0 or not _digest_valid(str(chunk.get("sha256", ""))):
            return _source_error("PACKAGE_CHUNK_INVALID", target)
        sum_bytes += int(chunk.bytes)
    if sum_bytes != expected_bytes: return _source_error("PACKAGE_CHUNK_SIZE_MISMATCH", target)
    var staging := target + ".assembling"
    var output := FileAccess.open(staging, FileAccess.WRITE)
    if output == null: return _source_error("CACHE_NOT_WRITABLE", staging)
    var completed := 0
    var failure: Dictionary = {}
    for chunk in chunks:
        var partial := "user://download-" + str(chunk.sha256) + ".part"
        var reply: Dictionary = await _fetch_verified_chunk(chunk, partial, completed, expected_bytes)
        if not reply.ready:
            failure = reply
            break
        var input := FileAccess.open(partial, FileAccess.READ)
        if input == null:
            failure = _source_error("CACHE_READ_FAILED", partial)
            break
        while input.get_position() < input.get_length():
            output.store_buffer(input.get_buffer(262144))
            if output.get_error() != OK:
                failure = _source_error("CACHE_WRITE_FAILED", staging)
                break
            await get_tree().process_frame
        input.close()
        DirAccess.remove_absolute(partial)
        if not failure.is_empty(): break
        completed += int(chunk.bytes)
    output.close()
    if failure.is_empty():
        source_progress.emit({"owner_id": _progress_owner, "stage": "PREPARING", "completed": 0, "total": null, "unit": "unknown"})
        if not await _verified_file(staging, str(info.sha256), weakref(self)):
            failure = _source_error("PACKAGE_HASH_MISMATCH", target)
    if not failure.is_empty():
        DirAccess.remove_absolute(staging)
        return failure
    if FileAccess.file_exists(target): DirAccess.remove_absolute(target)
    if DirAccess.rename_absolute(staging, target) != OK: return _source_error("CACHE_RENAME_FAILED", target)
    return {"ready": true, "error": null}

func _fetch_verified_chunk(info: Dictionary, target: String, offset: int, total: int) -> Dictionary:
    if FileAccess.file_exists(target) and await _verified_file(target, str(info.sha256), weakref(self)):
        return {"ready": true, "error": null}
    var request := HTTPRequest.new()
    request.accept_gzip = false
    request.timeout = 90.0
    request.body_size_limit = int(info.bytes)
    request.download_file = target
    add_child(request)
    var completed: Array = []
    request.request_completed.connect(func(result: int, code: int, _headers: PackedStringArray, _body: PackedByteArray): completed.append([result, code]))
    if request.request(web_base_url + str(info.file)) != OK:
        request.queue_free()
        return _source_error("HTTP_REQUEST_FAILED", str(info.file))
    while completed.is_empty():
        source_progress.emit({"owner_id": _progress_owner, "stage": "PREPARING", "completed": offset + request.get_downloaded_bytes(), "total": total, "unit": "bytes"})
        await get_tree().process_frame
    request.queue_free()
    if int(completed[0][0]) != HTTPRequest.RESULT_SUCCESS or int(completed[0][1]) != 200:
        DirAccess.remove_absolute(target)
        return _source_error("HTTP_DOWNLOAD_FAILED", str(info.file), str(completed[0]))
    var file := FileAccess.open(target, FileAccess.READ)
    var valid_size: bool = file != null and file.get_length() == int(info.bytes)
    if file != null: file.close()
    if not valid_size or not await _verified_file(target, str(info.sha256), weakref(self)):
        DirAccess.remove_absolute(target)
        return _source_error("CHUNK_INTEGRITY_FAILED", str(info.file))
    source_progress.emit({"owner_id": _progress_owner, "stage": "PREPARING", "completed": offset + int(info.bytes), "total": total, "unit": "bytes"})
    return {"ready": true, "error": null}

func _safe_file(path: String) -> bool:
    return not path.is_empty() and not path.is_absolute_path() and not path.contains(":") and not path.contains("..") and not path.contains("\\") and not path.contains("?") and not path.contains("#")

func _digest_valid(value: String) -> bool:
    if value.length() != 64: return false
    for index in value.length():
        if not value.substr(index, 1) in "0123456789abcdef": return false
    return true

func _source_error(code: String, path: String, reason: String = "") -> Dictionary:
    return {"ready": false, "error": {"code": code, "message": path + (": " + reason if not reason.is_empty() else ""), "retryable": false}}

func adopt_verified_mount(id: String, info: Dictionary) -> Dictionary:
    while _package_busy: await get_tree().process_frame
    _package_busy = true
    var result: Dictionary = await _adopt_verified_mount(id, info)
    _package_busy = false
    return result

func _adopt_verified_mount(id: String, info: Dictionary) -> Dictionary:
    if mounted_packages.has(id):
        if mounted_packages[id].sha256 != info.get("sha256") or not bool(mounted_packages[id].valid):
            return _source_error("EXISTING_MOUNT_VERSION_CONFLICT", id)
        return {"ready": true, "error": null}
    var hashes: Dictionary = info.get("resource_hashes", {})
    if hashes.is_empty() or not _digest_valid(str(info.get("sha256", ""))): return _source_error("PACKAGE_PROVENANCE_INVALID", id)
    for path in hashes:
        if not str(path).begins_with("res://") or not _digest_valid(str(hashes[path])): return _source_error("PACKAGE_RESOURCE_HASH_INVALID", str(path))
        if ResourceLoader.has_cached(str(path)) and not mounted_paths.has(path):
            return _source_error("CACHED_RESOURCE_VERSION_UNCONFIRMED", str(path))
        if mounted_paths.has(path) and mounted_paths[path] != hashes[path]:
            return _source_error("RESOURCE_VERSION_CONFLICT_RESTART_REQUIRED", str(path))
        if not await _verified_file(str(path), str(hashes[path]), weakref(self)):
            return _source_error("EXISTING_RESOURCE_VERSION_CONFLICT", str(path))
    mounted_packages[id] = {"sha256": info.sha256, "path": "adopted-existing-mount", "valid": true, "resource_hashes": hashes.duplicate()}
    mounted_digests[str(info.sha256)] = mounted_packages[id]
    for path in hashes: mounted_paths[path] = hashes[path]
    return {"ready": true, "error": null, "mounted_storage": "persistent_accounted"}


func _verified_file(path: String, digest: String, consumer: WeakRef) -> bool:
    var input := FileAccess.open(path,FileAccess.READ)
    if input==null: return false
    var hash := HashingContext.new()
    hash.start(HashingContext.HASH_SHA256)
    var slice_started: int=Time.get_ticks_usec()
    while input.get_position()<input.get_length():
        if not _consumer_alive(consumer):
            input.close()
            return false
        hash.update(input.get_buffer(262144))
        if Time.get_ticks_usec()-slice_started>=2000:
            await get_tree().process_frame
            slice_started=Time.get_ticks_usec()
    input.close()
    return hash.finish().hex_encode()==digest


func _consumer_alive(consumer: WeakRef) -> bool:
    if consumer==null: return true
    var node: Node=consumer.get_ref() as Node
    return is_instance_valid(node) and node.is_inside_tree()

