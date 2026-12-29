extends Node
## Loose, hash-addressed resources: unlike mounted PCKs these can be released on Web.
## File names in scene dependencies are user:// paths, identical in CI and runtime.
const Budget = preload("res://modules/line/build_budget.gd")
const MAX_RESIDENT_BYTES := 192 * 1024 * 1024
var _users: Dictionary = {}
var _files: Dictionary = {}
var _pending: Dictionary = {}
var _decoded: Dictionary = {}
var _leases: Dictionary = {}
var _consumer_tokens: Dictionary = {}
var _lease_serial := 0
var _resident_bytes := 0
var _staged: Dictionary={}
var _staged_bytes:=0
const MAX_ARCHIVE_CACHE_BYTES := 24 * 1024 * 1024
var _archive_cache: Dictionary={}
var _archive_order: Array[String]=[]
var _archive_bytes := 0
var error_message := ""
signal progress(consumer_id: int, message: String)

static func shared(consumer: Node) -> Node:
    var root := consumer.get_tree().root
    var service := root.get_node_or_null("MetroStaticResourceStore")
    if service==null:
        service=load("res://modules/line/static_resource_store.gd").new()
        service.name="MetroStaticResourceStore"
        root.add_child(service)
    return service

const NATIVE_DISK_CACHE_BYTES := 24*1024*1024
var _native_verified: Dictionary={}
var _native_disk_cache: Dictionary={}
var _native_disk_bytes:=0
var _io_stats: Dictionary={}

func _io_count(key: String,amount: int=1) -> void:
    _io_stats[key]=int(_io_stats.get(key,0))+amount

func streaming_metrics() -> Dictionary:
    return {"chunk_leases":_leases.size(),"io_pending":_pending.size(),"decoded_refs":_decoded.size(),
        "leased_estimated_resource_bytes":_resident_bytes,"web_archive_bytes":_archive_bytes,
        "native_warm_disk_bytes":_native_disk_bytes,"counts":_io_stats.duplicate()}

func register_station_archives(consumer: Node, chunks: Array) -> void:
    # Build a path catalogue from the EXISTING index. Extract each shared
    # archive once, rather than fetching it again for each station fragment.
    var archives: Dictionary={}
    for chunk in chunks:
        for file in chunk.get("files",[]):
            var key: String=str(file.get("archive",""))
            if key.is_empty(): continue
            if not archives.has(key): archives[key]={}
            archives[key][str(file.path)]=file
    consumer.set_meta("metro_station_archives",archives)
    var token: int=consumer.get_instance_id()
    if not _consumer_tokens.has(token):
        _consumer_tokens[token]=[]
        consumer.tree_exiting.connect(_release_consumer.bind(token),CONNECT_ONE_SHOT)

func _drop_staged(path: String) -> void:
    if not _staged.has(path): return
    _staged_bytes-=int(_staged[path].bytes)
    _staged.erase(path)
    if not _users.has(path) and FileAccess.file_exists(path):
        DirAccess.remove_absolute(path)

func release_staged_consumer(consumer_id: int) -> void:
    for path in _staged.keys():
        if int(_staged[path].consumer)==consumer_id: _drop_staged(str(path))

func _station_priority(reference: WeakRef) -> bool:
    var consumer: Node=reference.get_ref() as Node
    while _alive(reference) and bool(get_meta("station_preparing",false)) and not bool(consumer.get_meta("metro_station_loading",false)):
        await get_tree().process_frame
    return _alive(reference)

func instantiate_chunk(description: Dictionary, consumer: Node) -> Node3D:
    error_message=""
    var reference: WeakRef=weakref(consumer)
    if not await _station_priority(reference): return null
    var reserved: Array[String]=[]
    for file in description.files+description.get("textures",[]):
        var path: String=str(file.path)
        if not _users.has(path):
            # An eagerly extracted file moves into the ordinary lease budget.
            if _staged.has(path):
                _staged_bytes-=int(_staged[path].bytes)
                _staged.erase(path)
            if _native_disk_cache.has(path):
                _native_disk_bytes-=int(_native_disk_cache[path])
                _native_disk_cache.erase(path)
                _io_count("native_disk_reuse")
            _trim_archives(int(file.bytes))
            if _resident_bytes+_archive_bytes+_staged_bytes+int(file.bytes)>MAX_RESIDENT_BYTES:
                error_message="Недостаточно свободной памяти для геометрии"
                _release_paths(reserved)
                return null
            _files[path]=file
            _resident_bytes+=int(file.bytes)
        _users[path]=int(_users.get(path,0))+1
        reserved.append(path)
    if not await _ensure_chunk(description,reference):
        _release_paths(reserved)
        return null
    if not _alive(reference):
        _release_paths(reserved)
        return null
    # Prepare one mesh/material/texture resource at a time. Scene parsing then
    # reuses these decoded resources instead of decoding an entire station graph.
    var decoding=Budget.new(self,1500)
    # Resolve source images without generic Texture2D binary hints first, as
    # required by Godot 4.3 exported CTEX mappings. Keep references only for leases.
    for file in description.get("textures",[])+description.files:
        if not await _station_priority(reference):
            _release_paths(reserved)
            return null
        var path: String=str(file.path)
        if path==str(description.scene) or _decoded.has(path): continue
        await decoding.checkpoint()
        if not _alive(reference):
            _release_paths(reserved)
            return null
        var resource: Resource=await _decode(path,"",reference) if int(file.bytes)>262144 else ResourceLoader.load(path,"",ResourceLoader.CACHE_MODE_REUSE)
        if resource==null:
            error_message="Не удалось подготовить ресурс геометрии: "+path
            _release_paths(reserved)
            return null
        _decoded[path]=resource
    # One small prepared scene per frame; resource parsing cannot be preempted on Web.
    await get_tree().process_frame
    if not _alive(reference):
        _release_paths(reserved)
        return null
    var scene := (await _decode(str(description.scene),"PackedScene",reference)) as PackedScene
    var node: Node3D=scene.instantiate() as Node3D if scene!=null else null
    scene=null
    if node==null:
        error_message="Не удалось прочитать подготовленную геометрию: "+str(description.scene)
        _release_paths(reserved)
        return null
    var consumer_id: int=consumer.get_instance_id()
    if not _consumer_tokens.has(consumer_id):
        _consumer_tokens[consumer_id]=[]
        consumer.tree_exiting.connect(_release_consumer.bind(consumer_id),CONNECT_ONE_SHOT)
    _lease_serial+=1
    _leases[_lease_serial]={"paths":reserved,"consumer":consumer_id}
    _consumer_tokens[consumer_id].append(_lease_serial)
    node.set_meta("static_resource_token",_lease_serial)
    return node

func _decode(path: String,hint: String,reference: WeakRef) -> Resource:
    if not _alive(reference): return null
    if OS.has_feature("web") or ResourceLoader.has_cached(path):
        return ResourceLoader.load(path,hint,ResourceLoader.CACHE_MODE_REUSE)
    var code:=ResourceLoader.load_threaded_request(path,hint,false,ResourceLoader.CACHE_MODE_REUSE)
    if code!=OK and code!=ERR_BUSY: return null
    var started:=Time.get_ticks_usec()
    var status:=ResourceLoader.load_threaded_get_status(path)
    while status==ResourceLoader.THREAD_LOAD_IN_PROGRESS:
        await get_tree().process_frame
        status=ResourceLoader.load_threaded_get_status(path)
    if status!=ResourceLoader.THREAD_LOAD_LOADED: return null
    var resource:=ResourceLoader.load_threaded_get(path)
    _io_count("native_decode_us",Time.get_ticks_usec()-started)
    return resource if _alive(reference) else null

func _ensure_chunk(description: Dictionary, reference: WeakRef) -> bool:
    for archive in description.archives:
        if not await _station_priority(reference): return false
        var files: Array=[]
        for file in description.files:
            if str(file.archive)==str(archive.file): files.append(file)
        if not await _ensure_archive(archive,files,reference): return false
    return true

func _ensure_archive(archive: Dictionary, files: Array, reference: WeakRef) -> bool:
    var key := "archive:"+str(archive.sha256)
    var waiting_since: int=Time.get_ticks_msec()
    while _pending.has(key):
        await get_tree().process_frame
        if not _alive(reference): return false
        if Time.get_ticks_msec()-waiting_since>130000:
            error_message="Не завершена совместная загрузка архива: "+str(archive.file)
            return false
    if not _alive(reference): return false
    var missing := false
    for file in files:
        if not FileAccess.file_exists(str(file.path)): missing=true;break
    var embedded: String=str(archive.get("embedded_path",""))
    if not OS.has_feature("web") and embedded.begins_with("res://modules/line/prebuilt/"):
        _pending[key]=true
        var ready: bool=await _extract_native_archive(archive,files,reference)
        _pending.erase(key)
        return ready
    if not missing: return true
    if not OS.has_feature("web") and embedded.is_empty():
        error_message="Подготовленный участок отсутствует"
        return false
    _pending[key]=true
    var owner_node: Node=reference.get_ref() as Node
    var catalogue: Dictionary=owner_node.get_meta("metro_station_archives",{})
    var all_files: Array=files.duplicate()
    var requested: Dictionary={}
    for file in files: requested[str(file.path)]=true
    for file in catalogue.get(str(archive.file),{}).values():
        if not requested.has(str(file.path)): all_files.append(file)
    var bytes: PackedByteArray=await _download(archive,reference)
    var success: bool=bytes.size()==int(archive.bytes) and not bytes.is_empty()
    if success:
        var writing=Budget.new(self,1500)
        for file in all_files:
            var path: String=str(file.path)
            var file_wait: int=Time.get_ticks_msec()
            while _pending.has(path):
                await get_tree().process_frame
                if not _alive(reference): break
                if Time.get_ticks_msec()-file_wait>130000:
                    error_message="Не завершена запись ресурса: "+path
                    success=false
                    break
            if not success: break
            if not _alive(reference): success=false;break
            if FileAccess.file_exists(path): continue
            var eager: bool=not requested.has(path) and not _users.has(path)
            if eager:
                # Optional future files never evict a live resource or exceed
                # the same cap. If room is unavailable, retain on-demand loading.
                _trim_archives(0)
                if _resident_bytes+_archive_bytes+_staged_bytes+int(file.bytes)>MAX_RESIDENT_BYTES: continue
                _staged[path]={"bytes":int(file.bytes),"consumer":owner_node.get_instance_id(),"pending":true}
                _staged_bytes+=int(file.bytes)
            var offset: int=int(file.offset)
            var length: int=int(file.bytes)
            if offset<0 or length<0 or offset+length>bytes.size():
                if eager:
                    _drop_staged(path)
                    continue
                success=false
                break
            _pending[path]=true
            DirAccess.make_dir_recursive_absolute(path.get_base_dir())
            var partial := path+".partial"
            var output := FileAccess.open(partial,FileAccess.WRITE)
            if output==null:
                _pending.erase(path)
                if eager:
                    _drop_staged(path)
                    continue
                success=false
                break
            for position in range(offset,offset+length,262144):
                output.store_buffer(bytes.slice(position,mini(position+262144,offset+length)))
                await writing.checkpoint()
                if not _alive(reference): break
            success=_alive(reference) and output.get_error()==OK
            output.close()
            if success: success=DirAccess.rename_absolute(partial,path)==OK
            if not success and FileAccess.file_exists(partial): DirAccess.remove_absolute(partial)
            if eager and _staged.has(path):
                if success: _staged[path].pending=false
                else: _drop_staged(path)
            _pending.erase(path)
            if not success and eager and _alive(reference):
                success=true # Optional staging failure must not fail a live chunk.
                continue
            if not success: break
    _pending.erase(key)
    if not success and error_message.is_empty(): error_message="Не удалось распаковать архив: "+str(archive.file)
    return success

func _extract_native_archive(archive: Dictionary,files: Array,reference: WeakRef) -> bool:
    var embedded: String=str(archive.embedded_path)
    if embedded!="res://modules/line/prebuilt/"+str(archive.file):
        error_message="Некорректный путь встроенного архива тоннеля"
        return false
    var needed: Array=[]
    for file in files:
        var path: String=str(file.path)
        if not _native_verified.has(path) or not FileAccess.file_exists(path): needed.append(file)
    if needed.is_empty(): return true
    var source:=FileAccess.open(embedded,FileAccess.READ)
    if source==null or source.get_length()!=int(archive.bytes):
        error_message="Встроенный архив тоннеля отсутствует или повреждён"
        return false
    var budget=Budget.new(self,1500)
    var started:=Time.get_ticks_usec()
    for file in needed:
        if not await _ensure_native_slice(source,file,reference,budget):
            source.close()
            if _alive(reference): error_message="Не удалось прочитать встроенный ресурс тоннеля: "+str(file.path)
            return false
    source.close()
    _io_count("embedded_read_wall_us",Time.get_ticks_usec()-started)
    return true

func _ensure_native_slice(source: FileAccess,file: Dictionary,reference: WeakRef,budget: RefCounted) -> bool:
    var path: String=str(file.path)
    var digest: String=str(file.sha256)
    if not path.begins_with("user://metro-static/"+digest+".") or path.get_base_dir()!="user://metro-static": return false
    while _pending.has(path):
        await get_tree().process_frame
        if not _alive(reference): return false
    if not _alive(reference): return false
    if _native_verified.has(path) and FileAccess.file_exists(path): return true
    _pending[path]=true
    var ready: bool=await _write_native_slice(source,file,reference,budget)
    _pending.erase(path)
    return ready

func _write_native_slice(source: FileAccess,file: Dictionary,reference: WeakRef,budget: RefCounted) -> bool:
    var path: String=str(file.path)
    var digest: String=str(file.sha256)
    var offset: int=int(file.offset)
    var length: int=int(file.bytes)
    if offset<0 or length<=0 or offset+length>source.get_length(): return false
    DirAccess.make_dir_recursive_absolute(path.get_base_dir())
    var partial:=path+".partial"
    var output:=FileAccess.open(partial,FileAccess.WRITE)
    if output==null: return false
    var hasher:=HashingContext.new()
    hasher.start(HashingContext.HASH_SHA256)
    source.seek(offset)
    var remaining:=length
    while remaining>0 and _alive(reference):
        var block:=source.get_buffer(mini(remaining,262144))
        if block.is_empty(): break
        output.store_buffer(block)
        hasher.update(block)
        remaining-=block.size()
        if not await budget.checkpoint(): break
    var ready: bool=remaining==0 and _alive(reference) and output.get_error()==OK and hasher.finish().hex_encode()==digest
    output.close()
    if ready: ready=DirAccess.rename_absolute(partial,path)==OK
    if not ready:
        DirAccess.remove_absolute(partial)
        return false
    _native_verified[path]=true
    _io_count("embedded_extracted_bytes",length)
    return true

func _drop_native_disk_cache(path: String) -> void:
    if not _native_disk_cache.has(path): return
    _native_disk_bytes-=int(_native_disk_cache[path])
    _native_disk_cache.erase(path)
    _native_verified.erase(path)
    if not _users.has(path) and FileAccess.file_exists(path): DirAccess.remove_absolute(path)

func _download(info: Dictionary, reference: WeakRef) -> PackedByteArray:
    # New station packs include their native geometry. Do not perform another
    # HTTP request after the station's complete PCK has already been verified.
    var embedded: String=str(info.get("embedded_path",""))
    if not embedded.is_empty():
        return await _read_embedded_archive(info,embedded,reference)
    var cache_key: String=str(info.sha256)
    if _archive_cache.has(cache_key):
        _archive_order.erase(cache_key)
        _archive_order.append(cache_key)
        return _archive_cache[cache_key]
    var request := HTTPRequest.new()
    var completed: Array=[]
    request.request_completed.connect(func(result: int, code: int, headers: PackedStringArray, body: PackedByteArray): completed.append([result,code,headers,body]))
    request.accept_gzip=false
    request.timeout=40.0
    request.body_size_limit=int(info.bytes)+1024
    add_child(request)
    var base: String=str(JavaScriptBridge.eval("new URL('.', window.location.href).href",true))
    var downloaded := PackedByteArray()
    for attempt in range(3):
        if not _alive(reference): break
        completed.clear()
        if request.request(base+str(info.file))!=OK:
            error_message="Не удалось запросить архив: "+str(info.file)
            continue
        var last_bytes: int=-1
        var last_change: int=Time.get_ticks_msec()
        while completed.is_empty() and _alive(reference):
            var received: int=request.get_downloaded_bytes()
            if received!=last_bytes:
                last_bytes=received
                last_change=Time.get_ticks_msec()
                var node: Node=reference.get_ref() as Node
                progress.emit(node.get_instance_id(),"Геометрия: %.1f / %.1f МБ" % [float(received)/1048576.0,float(info.bytes)/1048576.0])
            if Time.get_ticks_msec()-last_change>20000:
                error_message="Нет данных при загрузке архива: "+str(info.file)
                break
            await get_tree().process_frame
        if completed.is_empty():
            request.cancel_request()
            if not _alive(reference): break
            continue
        var reply: Array=completed[0]
        if not _alive(reference): break
        if int(reply[0])!=HTTPRequest.RESULT_SUCCESS or int(reply[1])!=200:
            error_message="Архив "+str(info.file)+" · HTTP %d, код %d" % [int(reply[1]),int(reply[0])]
            continue
        var bytes: PackedByteArray=reply[3]
        if bytes.size()!=int(info.bytes): continue
        var digest := HashingContext.new()
        digest.start(HashingContext.HASH_SHA256)
        var hashing=Budget.new(self,1500)
        for offset in range(0,bytes.size(),262144):
            digest.update(bytes.slice(offset,mini(offset+262144,bytes.size())))
            await hashing.checkpoint()
            if not _alive(reference): break
        if not _alive(reference): break
        if digest.finish().hex_encode()!=str(info.sha256): continue
        downloaded=bytes
        break
    request.queue_free()
    if downloaded.is_empty():
        if error_message.is_empty(): error_message="Не удалось загрузить архив: "+str(info.file)
    # Station archives are extracted through their index catalogue. Keep raw
    # archive bytes only for tunnel groups, avoiding a second station RAM copy.
    elif downloaded.size()<=MAX_ARCHIVE_CACHE_BYTES and _alive(reference) and not (reference.get_ref() as Node).has_meta("metro_station_archives"):
        _trim_archives(downloaded.size())
        if _resident_bytes+_archive_bytes+_staged_bytes+downloaded.size()<=MAX_RESIDENT_BYTES:
            _archive_cache[cache_key]=downloaded
            _archive_order.append(cache_key)
            _archive_bytes+=downloaded.size()
    return downloaded

func _read_embedded_archive(info: Dictionary, path: String, reference: WeakRef) -> PackedByteArray:
    var empty:=PackedByteArray()
    if not _alive(reference): return empty
    # This is path validation, not a dependency on the whole stations folder.
    # Keep the URI scheme separate so the source dependency collector does not
    # mistake a directory prefix for an instruction to package every station.
    if not path.begins_with("res://") or not path.trim_prefix("res://").begins_with("modules/stations/") or not path.ends_with("/"+str(info.file)):
        error_message="Некорректный путь геометрии в пакете станции"
        return empty
    var source:=FileAccess.open(path,FileAccess.READ)
    if source==null or source.get_length()!=int(info.bytes):
        error_message="В пакете станции отсутствует полная геометрия: "+str(info.file)+". Повторите загрузку страницы."
        if source!=null: source.close()
        return empty
    var consumer: Node=reference.get_ref() as Node
    progress.emit(consumer.get_instance_id(),"Подготовка геометрии из пакета станции")
    var bytes:=PackedByteArray()
    var digest:=HashingContext.new()
    digest.start(HashingContext.HASH_SHA256)
    var budget=Budget.new(self,1500)
    while source.get_position()<source.get_length():
        if not _alive(reference):
            source.close()
            return empty
        var block: PackedByteArray=source.get_buffer(262144)
        if block.is_empty():
            source.close()
            error_message="Прервано чтение геометрии из пакета: "+str(info.file)
            return empty
        digest.update(block)
        bytes.append_array(block)
        if not await budget.checkpoint():
            source.close()
            return empty
    source.close()
    if bytes.size()!=int(info.bytes) or digest.finish().hex_encode()!=str(info.sha256):
        error_message="Нарушена целостность геометрии в пакете: "+str(info.file)
        return empty
    return bytes

func _trim_archives(incoming: int) -> void:
    for path in _staged.keys():
        if _resident_bytes+_archive_bytes+_staged_bytes+incoming<=MAX_RESIDENT_BYTES: break
        if not bool(_staged[path].pending): _drop_staged(str(path))
    while not _archive_order.is_empty() and (_archive_bytes+incoming>MAX_ARCHIVE_CACHE_BYTES or _resident_bytes+_archive_bytes+_staged_bytes+incoming>MAX_RESIDENT_BYTES):
        var key: String=_archive_order.pop_front()
        _archive_bytes-=(_archive_cache[key] as PackedByteArray).size()
        _archive_cache.erase(key)

func release_chunk(node: Node) -> void:
    if not is_instance_valid(node): return
    release_token(int(node.get_meta("static_resource_token",0)))
    if node.has_meta("static_resource_token"): node.remove_meta("static_resource_token")

func release_token(token: int) -> void:
    if not _leases.has(token): return
    var lease: Dictionary=_leases[token]
    _leases.erase(token)
    if _consumer_tokens.has(lease.consumer): _consumer_tokens[lease.consumer].erase(token)
    _release_paths(lease.paths)

func _release_consumer(consumer_id: int) -> void:
    release_staged_consumer(consumer_id)
    for token in _consumer_tokens.get(consumer_id,[]).duplicate(): release_token(int(token))
    _consumer_tokens.erase(consumer_id)
    if _consumer_tokens.is_empty():
        _archive_cache.clear()
        _archive_order.clear()
        _archive_bytes=0
        for path in _native_disk_cache.keys(): _drop_native_disk_cache(str(path))

func _release_paths(paths: Array) -> void:
    for path in paths:
        var count: int=int(_users.get(path,0))-1
        if count>0:
            _users[path]=count
            continue
        _users.erase(path)
        var bytes: int=int(_files.get(path,{}).get("bytes",0))
        _resident_bytes-=bytes
        _files.erase(path)
        _decoded.erase(path)
        # Scene instances retain decoded Resources until disposed. Godot's cache
        # is weak; neither this service nor a PCK retains the discarded payload.
        if _native_verified.has(path) and bytes>0 and bytes<=NATIVE_DISK_CACHE_BYTES and not _consumer_tokens.is_empty():
            while _native_disk_bytes+bytes>NATIVE_DISK_CACHE_BYTES and not _native_disk_cache.is_empty():
                _drop_native_disk_cache(str(_native_disk_cache.keys()[0]))
            _native_disk_cache[path]=bytes
            _native_disk_bytes+=bytes
        elif str(path).begins_with("user://metro-static/") and FileAccess.file_exists(path):
            _native_verified.erase(path)
            DirAccess.remove_absolute(path)

func _alive(reference: WeakRef) -> bool:
    var node: Node=reference.get_ref() as Node
    return is_instance_valid(node) and node.is_inside_tree() and not bool(node.get_meta("static_cancelled",false))
