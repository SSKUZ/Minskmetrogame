extends Node
## Content-addressed optional packs. Browser HTTP caching handles reuse across visits.
signal progress(message: String)
signal measured_progress(completed: float, total: float, message: String)
var _download_completed := 0
var _download_total := 0
var _manifest: Dictionary = {}
var _mounted: Dictionary = {} # Godot 4.3 has no PCK unmount API.
var _loading_module := false
var _textures: Dictionary = {}
var _base_url := ""
var error_message := ""
var _last_download_error: String = ""
var _last_http_code := 0
var _bypass_package_cache := false
var _primary_module := ""
var _temporary_root := "/tmp/metro2-viewer" if OS.has_feature("web") else "user://metro2-viewer-cache"
var publication_changed := false

func _ready() -> void:
    DirAccess.make_dir_recursive_absolute(_temporary_root)
    # Old versions placed multi-megabyte runtime packs in persistent userfs.
    # Do not touch saves, departure clocks or other user data.
    var legacy := DirAccess.open("user://")
    if legacy!=null:
        var pattern := RegEx.new()
        pattern.compile("^(module-[a-f0-9]{64}\\.pck|download-[a-f0-9]{64}\\.part)$")
        for name in legacy.get_files():
            if pattern.search(name)!=null: legacy.remove(name)

func _family(key: String) -> String:
    return "v106" if key=="v106" or key in ["car1","car2","car3","car4"] else key

func requires_new_session(key: String) -> bool:
    return OS.has_feature("web") and not _mounted.is_empty() and _primary_module!=_family(key)

func restart_viewer(key: String, state: Dictionary = {}) -> bool:
    if not OS.has_feature("web"): return false
    # A full navigation destroys the old WebAssembly heap, WebGL context and
    # MEMFS/PCK mounts. Recreating only a Godot scene cannot release these.
    var payload := JSON.stringify({"module":key,"state":state})
    var script := "(function(p){try{sessionStorage.setItem('metro2-viewer-resume',JSON.stringify(p));}catch(e){}const u=new URL(window.location.href);u.searchParams.set('module',p.module);if(p.state&&p.state.connections){u.searchParams.set('connections','1');}else{u.searchParams.delete('connections');}u.searchParams.set('viewer_session',String(Date.now()));window.location.replace(u.href);return true;})("+payload+")"
    return bool(JavaScriptBridge.eval(script,true))

func resume_state(key: String) -> Dictionary:
    if not OS.has_feature("web"): return {}
    var raw: Variant=JavaScriptBridge.eval("(function(){try{const p=JSON.parse(sessionStorage.getItem('metro2-viewer-resume')||'null');sessionStorage.removeItem('metro2-viewer-resume');return p?JSON.stringify(p):'';}catch(e){return '';}})()",true)
    if raw==null: return {}
    var parsed: Variant=JSON.parse_string(str(raw))
    if parsed is Dictionary and str(parsed.get("module",""))==key and parsed.get("state") is Dictionary: return parsed.state
    return {}

func release_all_resources() -> void:
    _textures.clear()
    _train_models.clear()


func ensure_module(key: String, consumer: Node = null, refresh_publication: bool = false) -> bool:
    var consumer_ref: WeakRef=weakref(consumer) if consumer!=null else null
    # Serialize viewer switches and station requests, including shared pack files.
    while _loading_module:
        if not _consumer_alive(consumer_ref): return false
        await get_tree().process_frame
    if not _consumer_alive(consumer_ref): return false
    _loading_module=true
    if consumer==null: _primary_module=_family(key)
    _last_http_code=0
    var result: bool=await _ensure_module(key,consumer_ref,refresh_publication)
    # A publication can retire an immutable filename while this page is open.
    # Refresh the registry once after 404, then bypass a cached negative HTTP
    # response for this retry. Unchanged current artifacts get only one retry.
    if not result and _last_http_code==404 and _consumer_alive(consumer_ref):
        if await _refresh_manifest(consumer_ref):
            _last_http_code=0
            _bypass_package_cache=true
            result=await _ensure_module(key,consumer_ref)
            _bypass_package_cache=false
    _loading_module=false
    return result

func _ensure_module(key: String, consumer_ref: WeakRef, refresh_publication: bool = false) -> bool:
    error_message = ""
    if not OS.has_feature("web"):
        return true
    if _base_url.is_empty():
        _base_url = str(JavaScriptBridge.eval("new URL('.', window.location.href).href", true))
    # Explicit optional toolbar requests refresh too. Streamed line requests
    # keep their snapshot; mounted fingerprints still prohibit mixed versions.
    if _manifest.is_empty() or consumer_ref==null or refresh_publication:
        if not await _refresh_manifest(consumer_ref): return false
    var id := "v106" if key == "v106" or key.begins_with("car") else key
    if not _manifest.modules.has(id):
        return _fail("Модуль отсутствует в списке: " + id)
    _download_completed = 0
    _download_total = 0
    for pack_id in _manifest.modules[id]:
        if not _mounted.has(pack_id):
            _download_total += int(_manifest.packs[pack_id].bytes)
    # Mount the selected module's complete dependency set before resolving any
    # image mappings. A later required pack may own an earlier pack's texture.
    # Streaming stations remain separate requests, outside this dependency set.
    for pack_id in _manifest.modules[id]:
        if not _consumer_alive(consumer_ref):
            release_module_resources(id)
            return false
        if not _mounted.has(pack_id):
            if not await _download_pack(str(pack_id), str(_manifest.names[id]), consumer_ref):
                release_module_resources(id)
                return false
            _download_completed += int(_manifest.packs[pack_id].bytes)
    if id=="full_line" and not _current_gameplay_contract(): return false
    # Prepared station fragments resolve only their own material dependencies.
    # Eagerly warming every decorative texture defeats geometry-first streaming.
    var prepared_station := false
    var prepared_index := "res://modules/stations/"+id+"/prebuilt/index.json"
    if FileAccess.file_exists(prepared_index):
        var data: Variant=JSON.parse_string(FileAccess.get_file_as_string(prepared_index))
        prepared_station=data is Dictionary and not bool(data.get("legacy",false))
    for pack_id in _manifest.modules[id]:
        # NPC textures are warmed from the SELECTED model's dependency graph,
        # never all 50 textures from every character in the package.
        if prepared_station or id=="passenger_npc_viewer": continue
        # Godot 4.3 imported GLTF scenes can use a generic Texture2D hint for
        # compressed image dependencies. Resolve their real texture type first.
        var warmup: Array = _manifest.packs[pack_id].get("warmup", [])
        var prepared := 0
        for path in warmup:
            if not _consumer_alive(consumer_ref):
                release_module_resources(id)
                return false
            prepared += 1
            if _textures.has(path): continue
            var texture_path: String=str(path)
            # Older manifests also listed .import settings copied into a pack
            # for CI. A sidecar without its exported source/.remap is not an
            # owned runtime image (e.g. V106's optional Uruchye artwork).
            # Do not load a remote station just to warm its unrelated texture.
            if _import_settings_only(texture_path): continue
            progress.emit("Текстуры «%s»: %d/%d…" % [str(_manifest.names[id]), prepared, warmup.size()])
            var texture := ResourceLoader.load(texture_path) as Texture2D
            if texture == null:
                release_module_resources(id)
                return _fail("Не удалось прочитать текстуру: %s · пакет %s" % [texture_path,str(pack_id)])
            _textures[path] = texture
            await get_tree().process_frame
    progress.emit("Подготовка модуля «%s»…" % str(_manifest.names[id]))
    await get_tree().process_frame
    return true

func _import_settings_only(path: String) -> bool:
    return FileAccess.file_exists(path+".import") and not FileAccess.file_exists(path) and not FileAccess.file_exists(path+".remap")

func release_module_resources(key: String) -> void:
    # Dropping our strong references does not free resources still owned by a
    # train, station or another scene. Godot's Resource cache itself is weak.
    # Mounted PCK files are retained by Godot 4.3. This releases decoded Resource
    # references, not the browser's mounted pack storage or HTTP cache.
    if _family(key)=="v106": _train_models.clear()
    key=_family(key)
    if not _manifest.get("modules",{}).has(key): return
    for id in _manifest.modules[key]:
        for path in _manifest.packs[id].get("warmup",[]):
            _textures.erase(path)

func retain_only_module_resources(key: String) -> void:
    var keep: Dictionary={}
    if _manifest.get("modules",{}).has(key):
        for id in _manifest.modules[key]:
            for path in _manifest.packs[id].get("warmup",[]): keep[path]=true
    for path in _textures.keys():
        if not keep.has(path): _textures.erase(path)
    _train_models.clear()

func _consumer_alive(consumer: WeakRef) -> bool:
    if consumer==null: return true
    var node: Node=consumer.get_ref() as Node
    return is_instance_valid(node) and node.is_inside_tree()

func _download_pack(id: String, title: String, consumer: WeakRef = null) -> bool:
    var info: Dictionary = _manifest.packs[id]
    var resumable: bool = id=="passenger_npc_viewer"
    var target := _temporary_root+"/module-" + str(info.sha256) + ".pck"
    # A complete, verified local file may survive a browser session. Otherwise
    # the standard browser cache still reuses the same content-hashed URL.
    if FileAccess.file_exists(target):
        if await _verified_file(target,str(info.sha256),consumer) and ProjectSettings.load_resource_pack(target, false):
            _mounted[id] = str(info.sha256)
            _discard_cached_chunks(info)
            return true
        if not _consumer_alive(consumer): return false
        DirAccess.remove_absolute(target)
    var chunks: Array = info.get("chunks", [])
    if chunks.is_empty(): chunks = [{"file":info.file,"bytes":info.bytes,"sha256":info.sha256}]
    var output := FileAccess.open(target, FileAccess.WRITE)
    if output == null: return _fail("Недостаточно памяти для пакета «%s»" % title)
    var completed_bytes := 0
    var max_attempts: int = 6 if resumable else 3
    for index in range(chunks.size()):
        var chunk: Dictionary = chunks[index]
        var partial := _temporary_root+"/download-" + str(chunk.sha256) + ".part"
        var success := false
        for attempt in range(max_attempts):
            if not _consumer_alive(consumer): break
            if await _fetch_chunk(chunk, partial, title, completed_bytes, int(info.bytes), index+1, chunks.size(), attempt, consumer, resumable):
                success = true
                break
            if _last_http_code==404: break
            if resumable and attempt+1<max_attempts and _consumer_alive(consumer):
                var retry_delay: int = mini(attempt+1,4)
                progress.emit("%s · повтор части %d/%d, попытка %d/%d через %d с; полученные данные собраны в пакет" % [_last_download_error,index+1,chunks.size(),attempt+2,max_attempts,retry_delay])
                await get_tree().create_timer(float(retry_delay)).timeout
            else: await get_tree().process_frame
        if not success:
            output.close()
            DirAccess.remove_absolute(target)
            _discard_cached_chunks(info)
            if not _consumer_alive(consumer): return false
            return _fail("Загрузка «%s» прервана на части %d/%d%s" % [title,index+1,chunks.size()," · "+_last_download_error if not _last_download_error.is_empty() else ""])
        var input := FileAccess.open(partial, FileAccess.READ)
        if input==null:
            output.close()
            DirAccess.remove_absolute(target)
            _discard_cached_chunks(info)
            return _fail("Не удалось прочитать загруженную часть %d/%d" % [index+1,chunks.size()])
        var copied_at: int=Time.get_ticks_usec()
        while input.get_position() < input.get_length():
            if not _consumer_alive(consumer):
                input.close()
                output.close()
                DirAccess.remove_absolute(target)
                _discard_cached_chunks(info)
                return false
            output.store_buffer(input.get_buffer(262144))
            if Time.get_ticks_usec()-copied_at>=2000:
                await get_tree().process_frame
                copied_at=Time.get_ticks_usec()
        input.close()
        # Verified bytes now belong to the assembled PCK. Keeping every NPC
        # part too used to double its ~62 MB footprint before textures/meshes.
        DirAccess.remove_absolute(partial)
        completed_bytes += int(chunk.bytes)
        await get_tree().process_frame
    output.close()
    progress.emit("Проверка целостности пакета «%s»…" % title)
    await get_tree().process_frame
    if not await _verified_file(target,str(info.sha256),consumer):
        DirAccess.remove_absolute(target)
        return _fail("Пакет «%s» загружен не полностью" % title)
    if not ProjectSettings.load_resource_pack(target, false):
        DirAccess.remove_absolute(target)
        return _fail("Не удалось подключить пакет «%s»" % title)
    _mounted[id] = str(info.sha256)
    _discard_cached_chunks(info)
    return true

func _discard_cached_chunks(info: Dictionary) -> void:
    var chunks: Array = info.get("chunks",[])
    if chunks.is_empty(): chunks=[info]
    for chunk in chunks:
        var path: String = _temporary_root+"/download-"+str(chunk.sha256)+".part"
        if FileAccess.file_exists(path): DirAccess.remove_absolute(path)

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

func _fetch_chunk(info: Dictionary, target: String, title: String, offset: int, total: int, part: int, parts: int, attempt: int, consumer: WeakRef = null, resumable: bool = false) -> bool:
    _last_download_error=""
    _last_http_code=0
    if FileAccess.file_exists(target) and await _verified_file(target,str(info.sha256),consumer):
        if resumable: progress.emit("Часть %d/%d из сохранённых данных · %.1f/%.1f МБ" % [part,parts,float(offset+int(info.bytes))/1048576.0,float(total)/1048576.0])
        return true
    if not _consumer_alive(consumer): return false
    if FileAccess.file_exists(target): DirAccess.remove_absolute(target)
    var request := HTTPRequest.new()
    request.accept_gzip=false
    request.timeout=45.0 if resumable else 60.0
    request.body_size_limit=int(info.bytes)+1024
    request.download_file=target
    add_child(request)
    var completed: Array = []
    request.request_completed.connect(func(result: int, code: int, headers: PackedStringArray, body: PackedByteArray): completed.append([result,code]))
    var url: String = _base_url + str(info.file)
    if attempt>0 or _bypass_package_cache: url += "?retry=%d" % Time.get_ticks_msec()
    var started := request.request(url)
    if started != OK:
        _last_download_error="Не удалось начать запрос (код %d)" % started
        request.queue_free()
        DirAccess.remove_absolute(target)
        return false
    var last_bytes := -1
    var last_change := Time.get_ticks_msec()
    var last_report: int = 0
    var stall_limit: int = 15000 if resumable else 20000
    while completed.is_empty():
        if not _consumer_alive(consumer):
            request.cancel_request()
            request.queue_free()
            DirAccess.remove_absolute(target)
            return false
        var received := request.get_downloaded_bytes()
        if received != last_bytes:
            last_bytes=received
            last_change=Time.get_ticks_msec()
        var stalled := Time.get_ticks_msec()-last_change
        if not resumable or Time.get_ticks_msec()-last_report>=250:
            last_report=Time.get_ticks_msec()
            var waiting: String = " · ожидание сети %d с" % int(stalled/1000) if resumable and stalled>5000 else ""
            progress.emit("Загрузка %s: %d%% · часть %d/%d · %.1f/%.1f МБ%s%s" % [title,mini(100,int((offset+received)*100/ maxi(1,total))),part,parts,float(offset+received)/1048576.0,float(total)/1048576.0," · попытка %d/6" % (attempt+1) if resumable else (" · повтор %d" % (attempt+1) if attempt>0 else ""),waiting])
            measured_progress.emit(float(_download_completed + offset + mini(received, int(info.bytes))), float(_download_total), "Загрузка ресурсов: " + title)
        if stalled>stall_limit:
            _last_download_error="Нет новых данных %d с" % int(stalled/1000)
            print("V106_DOWNLOAD_STALL part=",part," bytes=",received," attempt=",attempt+1)
            request.cancel_request()
            request.queue_free()
            DirAccess.remove_absolute(target)
            return false
        await get_tree().process_frame
    request.queue_free()
    _last_http_code=int(completed[0][1])
    if int(completed[0][0]) != HTTPRequest.RESULT_SUCCESS or int(completed[0][1]) != 200:
        _last_download_error="Сетевая ошибка (HTTP %d, код %d): %s" % [int(completed[0][1]),int(completed[0][0]),str(info.file)]
        DirAccess.remove_absolute(target)
        return false
    if resumable: progress.emit("Проверка части %d/%d…" % [part,parts])
    if not await _verified_file(target,str(info.sha256),consumer):
        _last_download_error="Часть получена не полностью или повреждена"
        DirAccess.remove_absolute(target)
        return false
    return true

func _fail(message: String, retryable: bool=true) -> bool:
    error_message = message
    if retryable: error_message += ". Нажмите нужный модуль ещё раз для повторной попытки."
    progress.emit(error_message)
    return false

# Strong references keep warmed models in cache until the scene owns them.
var _train_models: Array[Resource] = []

func prepare_train_scene(path: String) -> PackedScene:
    var paths: Array[String] = [
        "res://assets/cab_r21/cab_r21.glb",
        "res://assets/v106_lod1/v106_car01_lod1_mesh289_normals_fixed.glb",
        "res://assets/v106_original/car02/v106_car_02.glb",
        "res://assets/v106_original/car03/v106_car_03.glb",
        "res://assets/v106_original/car04/v106_car_04.glb"
    ]
    var titles: Array[String] = ["кабина", "вагон 1", "вагон 2", "вагон 3", "вагон 4"]
    _train_models.clear()
    for i in range(paths.size()):
        progress.emit("V106: подготовка %s (%d/%d)…" % [titles[i], i+1, paths.size()])
        # Two frames allow the renderer to display the new stage before loading.
        await get_tree().process_frame
        await get_tree().process_frame
        var start := Time.get_ticks_msec()
        var model := ResourceLoader.load(paths[i], "PackedScene")
        print("V106_LOAD_STAGE ", titles[i], " ", Time.get_ticks_msec()-start, " ms")
        if model == null:
            _fail("Не удалось загрузить: " + titles[i])
            return null
        _train_models.append(model)
    progress.emit("V106: подготовка сцены и рекламы…")
    await get_tree().process_frame
    await get_tree().process_frame
    var scene := ResourceLoader.load(path, "PackedScene") as PackedScene
    if scene == null: _fail("Не удалось подготовить сцену состава V106")
    return scene

func _refresh_manifest(consumer_ref: WeakRef) -> bool:
    publication_changed=false
    progress.emit("Получение списка модулей…")
    var request := HTTPRequest.new()
    # Web Fetch already decodes Content-Encoding; do not decompress twice.
    request.accept_gzip = false
    request.timeout = 30.0
    request.body_size_limit = 2*1024*1024
    add_child(request)
    var started := request.request(_base_url + "module-packs.json?publication=%d" % int(Time.get_unix_time_from_system()*1000.0), PackedStringArray(["Cache-Control: no-store"]))
    if started != OK:
        request.queue_free()
        return _fail("Не удалось запросить список модулей")
    var response: Array = await request.request_completed
    request.queue_free()
    if not _consumer_alive(consumer_ref): return false
    if response[0] != HTTPRequest.RESULT_SUCCESS or response[1] != 200:
        return _fail("Не удалось получить список модулей (HTTP %d, код %d)" % [int(response[1]), int(response[0])])
    var parsed = JSON.parse_string((response[3] as PackedByteArray).get_string_from_utf8())
    if not parsed is Dictionary or not parsed.get("modules") is Dictionary or not parsed.get("packs") is Dictionary or not parsed.get("names") is Dictionary:
        return _fail("Некорректный список модулей")
    if not _valid_manifest(parsed): return _fail("Некорректные размеры или ссылки в списке пакетов",false)
    # Godot 4.3 cannot unmount PCKs or replace already cached Scripts safely.
    # Never combine newly published files with the code of a mounted old line.
    for mounted_id in _mounted:
        if not parsed.packs.has(mounted_id) or str(parsed.packs[mounted_id].get("sha256",""))!=str(_mounted[mounted_id]):
            publication_changed=true
            return _fail("Опубликовано обновление. Закройте страницу просмотрщика и откройте её заново, чтобы загрузить новую версию.",false)
    _manifest = parsed
    return true

func _current_gameplay_contract() -> bool:
    # Inspect scripts before instantiating the line. Do not execute a legacy
    # start_role() which waits for runtime cab mesh cutting.
    var gameplay := ResourceLoader.load("res://modules/gameplay/gameplay_service.gd","Script") as Script
    var access := ResourceLoader.load("res://modules/gameplay/cab_access.gd","Script") as Script
    if gameplay==null or access==null or not gameplay.can_instantiate() or not access.can_instantiate():
        return _fail("Ошибка загрузки кода игрового режима. Вернитесь к выбору модуля и повторите загрузку.")
    var revision: String=str(gameplay.get_script_constant_map().get("STARTUP_REVISION",""))
    var marker_access:=false
    for method in access.get_script_method_list():
        if str(method.name)=="prepare":
            return _fail("Загружена устаревшая подготовка кабины V106. Закройте страницу и откройте просмотрщик заново.",false)
        if str(method.name)=="prepare_points": marker_access=true
    if revision.is_empty() or not marker_access:
        return _fail("Пакет полной линии устарел: отсутствует прямой запуск кабины. Закройте страницу и откройте просмотрщик заново.",false)
    return true

func _valid_manifest(data: Dictionary) -> bool:
    var filename := RegEx.new()
    filename.compile("^[a-zA-Z0-9_-]+\\.(pck|bin)$")
    var digest := RegEx.new()
    digest.compile("^[a-f0-9]{64}$")
    for id in data.modules:
        if not data.names.has(id): return false
        if not data.modules[id] is Array: return false
        for key in data.modules[id]:
            if not data.packs.has(key): return false
    for key in data.packs:
        var info: Variant=data.packs[key]
        if not info is Dictionary or int(info.get("bytes",0))<=0 or digest.search(str(info.get("sha256","")))==null: return false
        var chunks: Variant=info.get("chunks",[])
        if not chunks is Array: return false
        var records: Array=chunks if not chunks.is_empty() else [info]
        var total := 0
        for record in records:
            if not record is Dictionary: return false
            if filename.search(str(record.get("file","")))==null or int(record.get("bytes",0))<=0 or digest.search(str(record.get("sha256","")))==null: return false
            total+=int(record.bytes)
        if total!=int(info.bytes): return false
    return true

func prepare_model_resource(path: String, consumer: Node, current: Callable = Callable()) -> PackedScene:
    # Keep Godot's typed texture workaround but restrict it to one requested
    # model. PackedScene then owns its dependencies; no session-wide warm cache.
    var pending: Array[String]=[path]
    var visited: Dictionary={}
    var warmed: Array[Resource]=[]
    error_message=""
    var consumer_ref: WeakRef=weakref(consumer)
    if not ResourceLoader.exists(path):
        _fail("Модель отсутствует в подключённом пакете: "+path,false)
        return null
    while not pending.is_empty():
        if not _consumer_alive(consumer_ref) or (current.is_valid() and not current.call()): return null
        var resource_path: String=pending.pop_back()
        if visited.has(resource_path): continue
        visited[resource_path]=true
        for item in ResourceLoader.get_dependencies(resource_path):
            var dependency := str(item).get_slice("::",0)
            for field in str(item).split("::"):
                if field.begins_with("res://"): dependency=field
            if not visited.has(dependency): pending.append(dependency)
        if resource_path.get_extension().to_lower() in ["png","jpg","jpeg","webp","svg","ctex"] and not _import_settings_only(resource_path):
            progress.emit("Подготовка текстуры NPC: "+resource_path.get_file())
            # Match the existing V106/imported-texture workaround: resolve the
            # native CompressedTexture2D without forcing the generic type hint.
            var texture := ResourceLoader.load(resource_path,"",ResourceLoader.CACHE_MODE_REUSE) as Texture2D
            if texture==null:
                _fail("Не удалось прочитать текстуру выбранного NPC: "+resource_path,false)
                return null
            warmed.append(texture)
        await get_tree().process_frame
    if not _consumer_alive(consumer_ref) or (current.is_valid() and not current.call()): return null
    progress.emit("Чтение сцены NPC: "+path.get_file())
    var scene := ResourceLoader.load(path,"PackedScene",ResourceLoader.CACHE_MODE_REUSE) as PackedScene
    if scene==null or not scene.can_instantiate():
        _fail("Не удалось создать PackedScene выбранного NPC: "+path,false)
        return null
    return scene
