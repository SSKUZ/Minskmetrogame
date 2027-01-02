"""CI-only assembly of the native short route and its immutable source evidence."""
from pathlib import Path
import hashlib
import json
import math
import os
import re
import shutil
import subprocess
import struct
import posixpath
import sys

BASE = 'd923b9ead9ad6a5549900b7ed6fa59446fdfc926'
DEPOT = '7a00a0d4e01cc7860ea1a25268052f18e36018df'
CONNECTOR = 'a25789fc3ed228fc2a468c45a2287b3ba9cc0995'
TUNNEL = '0c0d817ecd3a3d4c854ad9a7d18df498bb8e5821'
PETROV = '627e80e87863569338ae7dcfd8dc3d6203644ade'
STATIONS = ['malinovka','petrovshchina','mihalovo','grushevka','institut_kultury','ploshchad_lenina','oktyabrskaya','ploshchad_pobedy']
EXTRA_STATIONS = {'mihalovo':'367a94e63d8dff40529e59df90caa284d37dbca6',
                  'grushevka':'10f499f93cc9c706c18034f904f35df60a95c9ca',
                  'institut_kultury':'ac7331f6ff41bb42c0d96b391834ae0af8b3da4a',
                  'ploshchad_lenina':'57566e5788b17da31137f01190ac6af2e7455fd6',
                  'oktyabrskaya':'3236f9af5d192c3d2f81e428e0c6e25f3ae27677',
                  'ploshchad_pobedy':'5b69a8b4a15ed7f389896fabe3c763ef279aa0ff'}
FOLDER = Path(__file__).parent
REPO = FOLDER.parents[2]
TARGET = REPO/'build/tz92'
PROFILE_PATH = os.environ.get('METRO_BUILD_PROFILE')
PROFILE = json.loads(Path(PROFILE_PATH).read_text()) if PROFILE_PATH else {}
if PROFILE:
    selected = PROFILE['station_module_ids']
    require_order = [value for value in STATIONS if value in selected]
    if selected != require_order or len(selected) != len(set(selected)):
        raise RuntimeError('MINI_ROUTE_STATION_ORDER_INVALID')
    STATIONS = selected
    EXTRA_STATIONS = {key:value for key,value in EXTRA_STATIONS.items() if key in STATIONS}

def require(value, message):
    if not value:
        raise RuntimeError(message)

def save(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(data, ensure_ascii=False, indent=2)+'\n')

def git(*args):
    return subprocess.check_output(['git','-C',str(REPO),*args])

def stage_route(target, repository):
    require(os.environ.get('GITHUB_ACTIONS')=='true','CI_ONLY_ROUTE_ASSEMBLY')
    for commit in (DEPOT,CONNECTOR,TUNNEL,PETROV,*EXTRA_STATIONS.values()):
        git('fetch','--quiet','--filter=blob:none','--depth=1','origin',commit)
    def copy_scope(commit, prefix, missing_only=False):
        files = git('ls-tree','-r','--name-only',commit,'--','metro2/'+prefix).decode().splitlines()
        require(files,'ROUTE_SOURCE_SCOPE_MISSING: '+prefix)
        excluded = set()
        policy_path = 'metro2/'+prefix+'/pack_exclusions.json'
        if prefix.startswith('modules/stations/') and policy_path in files:
            policy = json.loads(git('show',commit+':'+policy_path))
            excluded = set(policy.get('sources',[]))
        for name in files:
            relative = name.removeprefix('metro2/'+prefix+'/')
            if relative.removesuffix('.import').removesuffix('.remap') in excluded:
                continue
            path = Path(name[7:])
            if path.suffix in ('.md','.py') or '.godot' in path.parts:
                continue
            out = target/path
            if missing_only and out.exists():
                continue
            out.parent.mkdir(parents=True,exist_ok=True)
            out.write_bytes(git('show',commit+':'+name))
    for station_id,commit in EXTRA_STATIONS.items():
        copy_scope(commit,'modules/stations/'+station_id)
    # TZ106: preserve the complete approved Mihalovo source (including its
    # floor shader) and overlay only the restored stair-arch construction.
    # The newer integration commit is not a full station asset snapshot.
    arch_commit = PROFILE.get('sources',{}).get('mihalovo_overlay','a292e377050800648e48552e6faaa7304761c6b0')
    git('fetch','--quiet','--filter=blob:none','--depth=1','origin',arch_commit)
    arch_script = git('show',arch_commit+':metro2/modules/stations/mihalovo/mihalovo.gd')
    (target/'modules/stations/mihalovo/mihalovo.gd').write_bytes(arch_script)
    if PROFILE.get('mihalovo_finish_from_integration',False):
        # The integration source retains the approved arch/wall fixes. Only this
        # station's material overlay replaces its immutable baseline in staging.
        for relative in ('mihalovo.gd','art/polished_floor.gdshader','art/cladding_finish.gdshader'):
            name = 'modules/stations/mihalovo/'+relative
            (target/name).write_bytes(git('show','HEAD:metro2/'+name))
        # This authored stone photo was not used by the earlier clean finish
        # and may be absent from that package's exclusion-filtered copy.
        copy_scope(EXTRA_STATIONS['mihalovo'],'modules/stations/mihalovo/art/wall_marble.jpg',True)
    if PROFILE.get('restore_column_birdsong',False):
        name = 'modules/stations/malinovka/column_birdsong.gd'
        (target/name).write_bytes(git('show','HEAD:metro2/'+name))
    # TZ105.2: run 56 station-converter.log reports this exact expression
    # at generated shader line 9. It comes from stone() in the PINNED builder,
    # not polished_floor.gdshader or the native tunnel resource compiler.
    # Patch the actual staged GDScript before Shader.new().code is executed.
    stone_builder = target/'modules/stations/mihalovo/station_builder.gd'
    builder = stone_builder.read_text()
    original_stone_uv = 'vec2 q=n.x>0.5?p.zy:n.y>0.5?p.xz:p.xy;'
    require(builder.count(original_stone_uv)==1,'MIHALOVO_STONE_SHADER_SOURCE_CHANGED')
    builder = builder.replace(original_stone_uv,'''vec2 q=p.xy;
if (n.x>0.5) {
    q=p.zy;
} else if (n.y>0.5) {
    q=p.xz;
}''',1)
    stone_builder.write_text(builder)
    # This file is included in station_conversion.stage's source fingerprint,
    # so cached geometry containing the previous shader cannot be reused.
    print('TZ105_2_STONE_SHADER_FIXED: mihalovo@'+EXTRA_STATIONS['mihalovo']+
          ' modules/stations/mihalovo/station_builder.gd::stone',flush=True)
    # Keep authored Mihalovo shader intact; normalize its nested vector ternary
    # only in the CI staging copy for Godot 4.3's GLSL compatibility parser.
    floor_shader = target/'modules/stations/mihalovo/art/polished_floor.gdshader'
    shader = floor_shader.read_text()
    original_uv = '''    vec2 uv = n.y > max(n.x, n.z) ? station_position.xz :
        (n.x > n.z ? station_position.zy : station_position.xy);'''
    require(shader.count(original_uv)==1,'MIHALOVO_FLOOR_SHADER_SOURCE_CHANGED')
    shader = shader.replace(original_uv, '''    vec2 uv = station_position.xy;
    if (n.y > max(n.x, n.z)) {
        uv = station_position.xz;
    } else if (n.x > n.z) {
        uv = station_position.zy;
    }''',1)
    floor_shader.write_text(shader)
    # These three procedural stations call load() for their photo textures
    # inside _ready(). Expose only their referenced local images as native scene
    # dependencies so the existing threaded ResourceLoader decodes them before
    # main-thread geometry construction. One ordinary ResourcePreloader per scene.
    for station_id in (value for value in STATIONS if value in ('ploshchad_lenina','oktyabrskaya','ploshchad_pobedy')):
        folder = target/'modules/stations'/station_id
        scripts = '\n'.join(path.read_text() for path in folder.rglob('*.gd'))
        images = []
        for image in sorted(folder.rglob('*')):
            if not image.is_file() or image.suffix.lower() not in ('.png','.jpg','.jpeg','.webp','.svg'):
                continue
            stem = image.stem
            used = image.name in scripts or stem in scripts
            if stem.endswith('_normal') and '_normal.png' in scripts:
                used = used or stem[:-7] in scripts
            if used: images.append(image)
        require(images,'STATION_THREADED_TEXTURES_MISSING: '+station_id)
        scene = folder/(station_id+'.tscn')
        text = scene.read_text()
        require('AndroidThreadedResources' not in text,'STATION_PRELOADER_ALREADY_STAGED: '+station_id)
        text = re.sub(r'load_steps=(\d+)',lambda match:'load_steps='+str(int(match.group(1))+len(images)),text,count=1)
        resources = []
        entries = []
        resource_names = []
        for index,image in enumerate(images):
            resource_id = 'tz104_texture_'+str(index)
            path = 'res://'+str(image.relative_to(target))
            resources.append('[ext_resource type="Texture2D" path='+json.dumps(path)+' id='+json.dumps(resource_id)+']')
            resource_names.append(json.dumps(str(image.relative_to(folder))))
            entries.append('ExtResource('+json.dumps(resource_id)+')')
        first,rest = text.split('\n',1)
        text = first+'\n'+'\n'.join(resources)+'\n'+rest
        text += '\n[node name="AndroidThreadedResources" type="ResourcePreloader" parent="."]\nresources = [PackedStringArray('+', '.join(resource_names)+'), ['+', '.join(entries)+']]\n'
        scene.write_text(text)
    connection_file = target/'native_station_connections.json'
    connection_data = json.loads(connection_file.read_text())
    for station_id in EXTRA_STATIONS:
        scene_text = (target/f'modules/stations/{station_id}/{station_id}.tscn').read_text()
        points = {}
        for name in ('Entry','Exit','Track2Entry','Track2Exit'):
            pattern = r'\[node name="'+name+r'" type="Marker3D" parent="Connections"\]\s*position = Vector3\(([^)]+)\)'
            match = re.search(pattern,scene_text)
            require(match is not None, 'STATION_BASE_MARKER_MISSING: '+station_id+'/'+name)
            points[name] = [float(value.strip()) for value in match.group(1).split(',')]
        connection_data['stations'][station_id] = points
    save(connection_file,connection_data)
    # Copy each module's own declared dependencies through the same closure.
    # Procedural/resource/mixed station formats and native scenes stay intact.
    copy_scope(DEPOT,'modules/depots/depot_malinovka')
    copy_scope(CONNECTOR,'modules/tunnel_connector')
    # Android-only contact-rail alignment. Running rails, gauge, switches and
    # all independent depot source geometry remain unchanged.
    depot_script = target/'modules/depots/depot_malinovka/depot_malinovka.gd'
    depot_text = depot_script.read_text()
    require(depot_text.count('x-1.50') == 2, 'DEPOT_CONTACT_SIDE_INTERFACE_CONFLICT')
    depot_text = depot_text.replace('x-1.50','x+1.48')
    depot_text = depot_text.replace('Vector3(x+side*1.52,',
        'Vector3(x+side*(1.48 if is_equal_approx(x,0.992) else 1.52),')
    depot_script.write_text(depot_text)
    # Existing recorded announcements; no synthetic audio or PCM duplicates.
    catalog = json.loads(git('show','HEAD:metro2/audio/data/audio_catalog.json'))
    route_events = {}
    recordings = {
        'malinovka':('voice_1_051','voice_1_086'),
        'petrovshchina':('voice_1_045','voice_1_092'),
        'mihalovo':('voice_1_019','voice_1_017'),
        'grushevka':('voice_1_026','voice_1_088'),
        'institut_kultury':('voice_1_030','voice_1_034'),
        'ploshchad_lenina':('voice_1_066','voice_1_032'),
        'oktyabrskaya':('voice_1_042','voice_1_057')}
    for station_id in STATIONS:
        if station_id not in recordings: continue
        arrival,following = recordings[station_id]
        for direction in ('forward','reverse'):
            route_events[f'{station_id}|arrival|{direction}'] = arrival
            route_events[f'{station_id}|next_station|{direction}'] = following
    if 'malinovka' in STATIONS:
        route_events['malinovka|arrival|reverse'] = 'voice_1_047'
    # Mihalovo stays an intermediate station of the full line. Announcing the
    # actual next station does not include that station's geometry in the APK.
    boundary_next = {}
    boundary = PROFILE.get('boundary_next_station',{})
    if boundary:
        require(boundary['module_id']==STATIONS[-1],'ROUTE_BOUNDARY_STATION_CONFLICT')
        boundary_next[boundary['module_id']+'|'+boundary['direction']] = boundary['next_id']
        route_events[boundary['next_id']+'|next_station|'+boundary['direction']] = boundary['event_id']
    elif PROFILE and STATIONS[-1]=='mihalovo':
        boundary_next['mihalovo|forward'] = 'grushevka'
        route_events['grushevka|next_station|forward'] = 'voice_1_088'
    # Retain the approved normal passenger-information pool. The Mini profile
    # previously stripped every notice except voice_1_020 from the actual APK.
    service_events = list(dict.fromkeys(catalog.get('service_notice_events',[])))
    # Standalone original warning, using its already catalogued phrase range.
    warning = next(item for item in catalog['assets'] if item['event_id']=='voice_1_032').copy()
    warning.update(event_id='line_doors_warning',playback_segments=[{'from_s':3.86,'to_s':6.18}],warning_seconds=2.32,
                   content_description_ru='Асцярожна, дзверы зачыняюцца — оригинальный фрагмент записи')
    catalog['assets'].append(warning)
    boundary_next['malinovka|reverse']='depot_malinovka'
    route_events['depot_malinovka|next_station|reverse']='line_doors_warning'
    selected = set(route_events.values()) | set(service_events)
    selected.update(item['event_id'] for item in catalog['assets'] if item.get('category')!='announcer')
    assets = [item for item in catalog['assets'] if item['event_id'] in selected]
    require({item['event_id'] for item in assets} == selected, 'ROUTE_INFO_RECORDINGS_MISSING')
    for item in assets:
        # The existing speech preparer handles recorded ranges in finalize().
        # All other announcements continue using their original compact OGG.
        item.pop('prepared_resource',None)
        path = item['resource']
        require(path.startswith('res://audio/'), 'ROUTE_INFO_RESOURCE_PATH_INVALID')
        dest = target/path[6:]
        dest.parent.mkdir(parents=True,exist_ok=True)
        dest.write_bytes(git('show','HEAD:metro2/'+path[6:]))
    route_catalog=dict(catalog)
    route_catalog.update(assets=assets,route_events=route_events,service_notice_events=service_events,
                         boundary_next_stations=boundary_next)
    save(target/'audio/data/android_route_catalog.json',route_catalog)
    if PROFILE:
        # Only the staged APK copy loses announcements of excluded stations.
        # Train motion, door/cab effects, music and all non-announcer audio stay.
        full_path = target/'audio/data/audio_catalog.json'
        # Sparse CI staging does not include the full audio catalog. Use the
        # already-pinned HEAD catalog instead of requiring a staged copy.
        if not full_path.is_file():
            full_path.parent.mkdir(parents=True, exist_ok=True)
            full_path.write_bytes(git('show','HEAD:metro2/audio/data/audio_catalog.json'))
        full = json.loads(full_path.read_text())
        kept = [item for item in full['assets'] if item.get('category') != 'announcer' or item['event_id'] in selected]
        live = {item.get(field) for item in kept for field in ('resource','prepared_resource') if item.get(field)}
        for item in full['assets']:
            if item in kept: continue
            for field in ('resource','prepared_resource'):
                name = item.get(field,'')
                if name.startswith('res://audio/') and name not in live:
                    (target/name[6:]).unlink(missing_ok=True)
                    Path(str(target/name[6:])+'.import').unlink(missing_ok=True)
        full['assets'] = kept+[warning]
        full['route_events'] = route_events
        full['service_notice_events'] = service_events
        save(full_path,full)
    for path in ('modules/tunnels/tunnel_section_16m.tscn','modules/tunnels/tunnel_section_16m.gd',
                 'modules/tunnels/tunnel_parameters.json','modules/tunnels/materials'):
        copy_scope(TUNNEL,path)
    # Android Malinovka only: spatial light-selection bounds, with the exact
    # same geometry dimensions, materials and fixture output.
    builder_path = target/'modules/stations/malinovka/station_builder.gd'
    builder = builder_path.read_text()
    old_box = '''func box(size: Vector3,p: Vector3,mat: Material,basis: Basis=Basis.IDENTITY) -> void:
    batch("box",mat,Transform3D(basis*Basis.from_scale(size),p))'''
    require(builder.count(old_box)==1, 'MALINOVKA_LIGHT_BATCH_BOX_CONFLICT')
    builder = builder.replace(old_box,'''func box(size: Vector3,p: Vector3,mat: Material,basis: Basis=Basis.IDENTITY) -> void:
    var count: int = maxi(1,ceili(size.z/12.0))
    var piece := Vector3(size.x,size.y,size.z/float(count))
    for index in range(count):
        var offset := Vector3(0,0,-size.z*0.5+(float(index)+0.5)*piece.z)
        batch("box",mat,Transform3D(basis*Basis.from_scale(piece),p+basis*offset))''',1)
    old_key = '    var key := kind+str(mat.get_instance_id())'
    require(builder.count(old_key)==1, 'MALINOVKA_LIGHT_BATCH_KEY_CONFLICT')
    builder = builder.replace(old_key,
        old_key+'+":%d:%d" % [floori(pose.origin.x/6.0),floori(pose.origin.z/12.0)]',1)
    builder_path.write_text(builder)
    # Re-aim the existing Petrovshchina mirror horizontally along the doors,
    # rather than towards the rail-bed stop stripe. Stop and platform stay put.
    mirror_path = target/'modules/stations/petrovshchina/petrovshchina.gd'
    mirror_text = mirror_path.read_text()
    old_target = '    var target:=Vector3(.992 if side>0.0 else -11.732,-.158,stop)'
    require(mirror_text.count(old_target)==1, 'PETROVSHCHINA_MIRROR_AIM_INTERFACE_CONFLICT')
    mirror_text = mirror_text.replace(old_target,
        '    var target:=Vector3(CX+side*4.25,eye.y,stop-direction*26.0)',1)
    mirror_text = mirror_text.replace('root.set_meta("stop_line_target_m",target)',
        'root.set_meta("platform_door_target_m",target)',1)
    mirror_path.write_text(mirror_text)
    # Keep the Android station geometry; add only its missing approved interfaces.
    copy_scope(PETROV,'modules/stations/petrovshchina/tunnel_connections.json',True)
    copy_scope(PETROV,'modules/stations/petrovshchina/operational_markers.json',True)
    copy_scope(PETROV,'modules/stations/petrovshchina/connector_trackwork.gd',True)
    from npc_resources import stage as stage_npcs
    stage_npcs(target,repository)
    # Keep pinned station/train assets, then overlay the current compatible scripts.
    current_sources = ['audio/audio_system.gd','scripts/depot/saloon_equipment.gd',
        'scripts/v33_door_controller.gd','scripts/cab_v37.gd',
        'modules/trains/v106/destination_signs.gd',
        'integration/render_feed_budget.gd','integration/station_reflection.gd',
        'modules/gameplay/walk_lite.gd','modules/gameplay/player_controller.gd',
        'modules/gameplay/automatic_service.gd',
        'modules/stations/mihalovo/passenger_physics.gd']
    render_modules = PROFILE.get('render_stations',[])
    for id in render_modules:
        require(id in STATIONS,'STATION_RENDER_MODULE_OUTSIDE_ROUTE: '+id)
        current_sources.append('modules/stations/'+id+'/driver_mirrors.gd')
    if 'oktyabrskaya' in STATIONS and 'oktyabrskaya' not in render_modules:
        current_sources.append('modules/stations/oktyabrskaya/driver_mirrors.gd')
    if 'petrovshchina' in render_modules:
        current_sources.append('modules/stations/petrovshchina/end_reflection.gd')
    if 'mihalovo' in render_modules:
        current_sources.append('modules/stations/mihalovo/floor_reflections.gd')
    for name in current_sources:
        dest=target/name
        dest.parent.mkdir(parents=True,exist_ok=True)
        dest.write_bytes(git('show','HEAD:metro2/'+name))
    # The source depot scripts are required by the native TZ69 section provider.
    pending = ['modules/line/line_path.gd','modules/line/line_train.gd',
               'modules/line/line_tunnel.gd','modules/line/line_tunnel_generator.gd',
               'modules/line/station_streamer.gd','integration/unified_module_loader.gd',
               'platforms/android_first_station/route_passengers.gd',
               'platforms/android_first_station/route_duty.gd',
               'modules/gameplay/automatic_service.gd','modules/core/module_catalog.gd',
               'audio/audio_system.gd','scripts/depot/saloon_equipment.gd',
               'modules/tunnels/tunnel_section_16m.tscn',
               'modules/tunnel_connector/metro_tunnel_connector.gd',
               'modules/tunnel_connector/portal_geometry.gd']
    pending.extend('modules/stations/'+id+'/'+id+'.tscn' for id in EXTRA_STATIONS)
    for name in ('route_path.gd','route_world.gd','route_streamer.gd','route_train.gd','route_automatic.gd',
                 'route_session.gd','route_interaction.gd','route_virtual_service.gd','route_gameplay_ui.gd'):
        pending.append('platforms/android_first_station/'+name)
    seen = set()
    skip = {'integration/module_resource_bindings.json','integration/version_contracts_tz90_2_1.json',
            'integration/route_assembly.json','modules/line/route_layout.json',
            'platforms/android_first_station/depot_connection.json'}
    while pending:
        path = pending.pop()
        if path in seen or path in skip or path.startswith('modules/line/prebuilt/'):
            continue
        seen.add(path)
        out = target/path
        if not out.exists():
            local = repository/'metro2'/path
            payload = local.read_bytes() if local.is_file() else git('show','HEAD:metro2/'+path)
            out.parent.mkdir(parents=True,exist_ok=True)
            out.write_bytes(payload)
        if out.suffix == '.glb' and path.startswith('assets/passengers/'):
            payload = out.read_bytes()
            require(payload[:4] == b'glTF' and payload[16:20] == b'JSON','NPC_GLTF_SOURCE_INVALID: '+path)
            document = json.loads(payload[20:20+struct.unpack_from('<I',payload,12)[0]])
            for item in document.get('images',[])+document.get('buffers',[]):
                uri = item.get('uri','')
                if uri and not uri.startswith('data:'):
                    dependency = posixpath.normpath(posixpath.join(str(Path(path).parent),uri))
                    require(dependency.startswith('assets/passengers/'),'NPC_GLTF_DEPENDENCY_OUTSIDE_MODULE')
                    pending.append(dependency)
        if out.suffix not in ('.gd','.tscn','.gdshader'):
            continue
        text = out.read_text()
        if path=="modules/trains/v106/saloon_finish.gd":
            require(text.count("const RECIPE := \"res://modules/trains/v106/visual_finish.json\"")==1, "TZ100_NATIVE_PATCH_CONFLICT: modules/trains/v106/saloon_finish.gd")
            text = text.replace("const RECIPE := \"res://modules/trains/v106/visual_finish.json\"","const RECIPE := \"res://modules/trains/v106/visual_finish.json\"\nvar _material_records: Dictionary = {}",1)
            require(text.count("        helper._white_leaves(car,doors.get(\"leaves\"),lining)")==1, "TZ100_NATIVE_PATCH_CONFLICT: modules/trains/v106/saloon_finish.gd")
            text = text.replace("        helper._white_leaves(car,doors.get(\"leaves\"),lining)","        helper._white_leaves(car,doors.get(\"leaves\"),lining)\n        helper._door_pocket_panels(car,doors,lining)",1)
            require(text.count("        var bounds: AABB=transform*source.get_aabb()\n        var replacement = ArrayMesh.new()")==1, "TZ100_NATIVE_PATCH_CONFLICT: modules/trains/v106/saloon_finish.gd")
            text = text.replace("        var bounds: AABB=transform*source.get_aabb()\n        var replacement = ArrayMesh.new()","        var bounds: AABB=transform*source.get_aabb()\n        var by_surface: Array = []\n        var has_cuts := false\n        for surface in range(source.mesh.get_surface_count()):\n            var selected: Array[AABB] = []\n            for record in _records_for_material(source.get_active_material(surface),records):\n                var lo := Vector3(float(record.min[0]),float(record.min[1]),float(record.min[2]))\n                var hi := Vector3(float(record.max[0]),float(record.max[1]),float(record.max[2]))\n                var volume := AABB(lo,hi-lo).grow(0.0004)\n                if volume.intersects(bounds): selected.append(volume)\n            has_cuts = has_cuts or not selected.is_empty()\n            by_surface.append(selected)\n        # Keep untouched native resources shared; do not rebuild/discard them.\n        if not has_cuts: continue\n        var replacement = ArrayMesh.new()",1)
            require(text.count("            var color = _base_color(material)\n            var volumes: Array[AABB]=[]\n            for record in records:\n                if not _same_color(color,record.linear_color):continue\n                var lo = Vector3(float(record.min[0]),float(record.min[1]),float(record.min[2]))\n                var hi = Vector3(float(record.max[0]),float(record.max[1]),float(record.max[2]))\n                var volume = AABB(lo,hi-lo).grow(0.0004)\n                if volume.intersects(bounds):volumes.append(volume)")==1, "TZ100_NATIVE_PATCH_CONFLICT: modules/trains/v106/saloon_finish.gd")
            text = text.replace("            var color = _base_color(material)\n            var volumes: Array[AABB]=[]\n            for record in records:\n                if not _same_color(color,record.linear_color):continue\n                var lo = Vector3(float(record.min[0]),float(record.min[1]),float(record.min[2]))\n                var hi = Vector3(float(record.max[0]),float(record.max[1]),float(record.max[2]))\n                var volume = AABB(lo,hi-lo).grow(0.0004)\n                if volume.intersects(bounds):volumes.append(volume)","            var volumes: Array[AABB] = by_surface[surface]",1)
            cut_loop='            var kept = PackedInt32Array()\n            for i in range(0,indices.size(),3):'
            require(text.count(cut_loop)==1,'V106_FINISH_TRIANGLE_CONTEXT')
            text=text.replace(cut_loop,'''            var kept = PackedInt32Array()
            var emitted: Dictionary={}
            for i in range(0,indices.size(),3):
                var ia: int=indices[i]
                var ib: int=indices[i+1]
                var ic: int=indices[i+2]
                if (vertices[ib]-vertices[ia]).cross(vertices[ic]-vertices[ia]).length_squared()<1e-14:
                    changed=true
                    continue
                var key:=Vector3i(ia,ib,ic)
                if ib<ia and ib<ic: key=Vector3i(ib,ic,ia)
                elif ic<ia and ic<ib: key=Vector3i(ic,ia,ib)
                if emitted.has(key):
                    changed=true
                    continue
                emitted[key]=true''',1)
            text += "\nfunc _door_pocket_panels(car: Node3D,doors: Node,paint: StandardMaterial3D) -> void:\n    if str(car.name) not in [\"OriginalV106Car01\",\"OriginalV106Car04\"]: return\n    if car.has_node(\"FixedDoorPocketLining\"): return\n    var catalog: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(\"res://assets/saloon_v49/mounts.json\"))\n    var data: Dictionary = catalog[str(car.name)]\n    var cab_end: float = -1.0 if str(car.name)==\"OriginalV106Car01\" else 1.0\n    var first: float = INF\n    for leaf in doors.leaves:\n        if car.is_ancestor_of(leaf.parts[0].node):\n            first=minf(first,float(leaf.seam)*cab_end*-1.0)\n    first*=cab_end*-1.0\n    var holder := Node3D.new()\n    holder.name = \"FixedDoorPocketLining\"\n    holder.set_meta(\"portable_role\",\"cab_adjacent_door_pocket_lining\")\n    holder.set_meta(\"converter_dynamic\",true)\n    car.add_child(holder)\n    var travel: float = preload(\"res://scripts/v33_door_controller.gd\").SLIDE_METERS\n    var index := 0\n    for leaf in doors.leaves:\n        var original := leaf.parts[0].node as Node3D\n        if original==null or not car.is_ancestor_of(original) or absf(float(leaf.seam)-first)>0.02: continue\n        var bounds: AABB = leaf.parts[0].bounds\n        var side: float = signf((leaf.center as Vector3).x)\n        var direction: float = float(leaf.direction)\n        # Only the pocket on the cab end lacks its lining. Keep the intact\n        # window-side pockets and the rest of the consist untouched.\n        if direction!=cab_end: continue\n        var inboard: float = bounds.position.x if side>0.0 else bounds.end.x\n        var edge: float = bounds.end.z if direction>0.0 else bounds.position.z\n        # Flush with the inboard cladding, outside the swept doorway.\n        var center := Vector3(inboard-side*.019,bounds.get_center().y,edge+direction*travel*.5)\n        var pieces: Array[Rect2] = [Rect2(center.z-travel*0.5,bounds.position.y,travel,bounds.size.y)]\n        # Keep the native artwork visible: cut only its existing projected footprint.\n        var masks: Array[Rect2] = []\n        for mount in data.mounts:\n            if not mount.has(\"center\") or signf(float(mount.center[0]))!=side: continue\n            var half_z: float = (absf(float(mount.right[2]))*float(mount.size[0])+absf(float(mount.up[2]))*float(mount.size[1]))*0.5\n            var half_y: float = (absf(float(mount.right[1]))*float(mount.size[0])+absf(float(mount.up[1]))*float(mount.size[1]))*0.5\n            masks.append(Rect2(float(mount.center[2])-half_z,float(mount.center[1])-half_y,half_z*2.0,half_y*2.0).grow(0.008))\n        var goodmix := car.get_node_or_null(\"GoodmixUprightV54\")\n        if goodmix!=null:\n            for node in goodmix.get_children():\n                if not node is MeshInstance3D or node.mesh==null: continue\n                var box: AABB = car.global_transform.affine_inverse()*node.global_transform*node.get_aabb()\n                if signf(box.get_center().x)==side and box.size.x<0.12:\n                    masks.append(Rect2(box.position.z,box.position.y,box.size.z,box.size.y).grow(0.008))\n        for mask in masks:\n            var remainder: Array[Rect2] = []\n            for rect in pieces:\n                var cut: Rect2 = rect.intersection(mask)\n                if not cut.has_area():\n                    remainder.append(rect)\n                    continue\n                for piece in [Rect2(rect.position.x,rect.position.y,cut.position.x-rect.position.x,rect.size.y),\n                    Rect2(cut.end.x,rect.position.y,rect.end.x-cut.end.x,rect.size.y),\n                    Rect2(cut.position.x,rect.position.y,cut.size.x,cut.position.y-rect.position.y),\n                    Rect2(cut.position.x,cut.end.y,cut.size.x,rect.end.y-cut.end.y)]:\n                    if piece.has_area(): remainder.append(piece)\n            pieces = remainder\n        if pieces.is_empty(): continue\n        var tool := SurfaceTool.new()\n        tool.begin(Mesh.PRIMITIVE_TRIANGLES)\n        for rect in pieces:\n            var a:=Vector3(0.0,rect.position.y-center.y,rect.position.x-center.z)\n            var b:=Vector3(0.0,rect.end.y-center.y,rect.position.x-center.z)\n            var c:=Vector3(0.0,rect.end.y-center.y,rect.end.x-center.z)\n            var d:=Vector3(0.0,rect.position.y-center.y,rect.end.x-center.z)\n            var points: Array[Vector3]=[a,b,c,a,c,d] if side>0.0 else [a,c,b,a,d,c]\n            for point in points:\n                tool.set_normal(Vector3(-side,0,0))\n                tool.set_uv(Vector2(point.z,point.y))\n                tool.add_vertex(point)\n        var panel := MeshInstance3D.new()\n        panel.name = \"DoorPocketLining%02d\" % index\n        panel.position = center\n        panel.mesh = tool.commit()\n        panel.material_override = paint\n        panel.layers = 1 | 16\n        panel.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF\n        holder.add_child(panel)\n        index += 1\n\nfunc _records_for_material(material: Material,records: Array) -> Array:\n    var key: int = material.get_instance_id() if material!=null else 0\n    if not _material_records.has(key):\n        var selected: Array = []\n        var colour: Color = _base_color(material)\n        for record in records:\n            if _same_color(colour,record.linear_color): selected.append(record)\n        _material_records[key] = selected\n    return _material_records[key]\n"
        if path=="scripts/v33_door_controller.gd":
            # Keep the seam seal and window rubber. The parallel dark inboard
            # strips originate in the stationary trim relocated onto each leaf.
            extra_trim = '                            if half.size() < 3: continue'
            require(text.count(extra_trim)==1,'DOOR_REDUNDANT_INBOARD_TRIM_CONTEXT')
            text=text.replace(extra_trim,extra_trim+'''
                            if _redundant_inner_seam_strip(half,material,float(opening["split"])):
                                extracted=true
                                continue''',1)
            text += '''
func _redundant_inner_seam_strip(poly: Array,material: Material,seam: float) -> bool:
    if not material is StandardMaterial3D or material.albedo_texture!=null: return false
    var shade: Color=material.albedo_color
    if maxf(shade.r,maxf(shade.g,shade.b))>.14: return false
    var lo: Vector3=poly[0][0]
    var hi: Vector3=lo
    for vertex in poly:
        var point: Vector3=vertex[0]
        lo=lo.min(point)
        hi=hi.max(point)
    var z: float=absf((lo.z+hi.z)*.5-seam)
    return z>.024 and z<.17 and (lo.z-seam)*(hi.z-seam)>0.0 and hi.z-lo.z<.035 and hi.y-lo.y>.04
'''
        if path=="scripts/v106_four_cars_preview.gd":
            # The two original headlights project 105 m shadow maps with default
            # bias. Disable only these shadows on Android Compatibility; their
            # beam colour/energy/cone/range and cab switch remain unchanged.
            require(text.count("        headlight.shadow_enabled = true")==1,'V106_HEADLIGHT_SHADOW_SOURCE_CONFLICT')
            text = text.replace("        headlight.shadow_enabled = true","        headlight.shadow_enabled = false",1)
        if path in ('modules/gameplay/automatic_service.gd','modules/gameplay/virtual_train_service.gd'):
            # These existing service deadlines use wall ticks; subtract only
            # time explicitly spent paused so their 60 s headway does not elapse.
            clock = 'return float(Time.get_ticks_msec())/1000.0'
            require(text.count(clock)==1, 'ANDROID_PAUSE_CLOCK_INTERFACE_CONFLICT: '+path)
            text = text.replace(clock, 'return float(Time.get_ticks_msec()-int(service.get_tree().root.get_meta("metro_paused_msec",0)))/1000.0',1)
        if path=='modules/gameplay/virtual_train_service.gd' and PROFILE:
            original = 'var incoming: int=-direction if (index==0 and direction>0) or (index==service.line.stations.size()-1 and direction<0) else direction'
            require(text.count(original)==1,'MINI_BOUNDARY_ARRIVAL_INTERFACE_CONFLICT')
            text=text.replace(original,'var incoming: int=direction # Boundary reuse happens beyond the platform, on the opposite track.',1)
        if path=='modules/gameplay/virtual_train_service.gd':
            text = text.replace('box.end.z>96.0-8.0','box.end.z>float(service.line.path.upper_z)-8.0')
            text = text.replace('    train.info_binding.audio.train_audio.stop_layers()',
                '    if train.info_binding.audio.train_audio!=null: train.info_binding.audio.train_audio.stop_layers()')
            text = text.replace('var player: AudioStreamPlayer=train.info_binding.audio.effects._players.get(channel)',
                'var player: AudioStreamPlayer=train.info_binding.audio.effects._players.get(channel) if train.info_binding.audio.effects!=null else null')
            text = text.replace('К Площади Ленина','К Площади Победы').replace('К Пл. Ленина','К Площади Победы').replace('К Уручью','К Малиновке')
        if path=='modules/gameplay/automatic_service.gd' and PROFILE:
            original = '''            if next<0 or next>=service.line.stations.size():
                phase=Phase.TERMINAL
                _phase_at=_now()
                return'''
            require(text.count(original)==1,'MINI_BOUNDARY_DEPARTURE_INTERFACE_CONFLICT')
            text=text.replace(original,'''            if next<0 or next>=service.line.stations.size():
                if not service.automatic.boundary_departure_ready(target,direction):
                    phase=Phase.TERMINAL
                    _phase_at=_now()
                    return''',1)
        if path=='modules/gameplay/automatic_service.gd':
            # Audio for the new stations is outside TZ101. Missing optional
            # recordings must not disable the existing physical door sequence.
            missing = '''                        _block("Нет подготовленного объявления о закрытии дверей")
                        return'''
            require(text.count(missing)==1, 'TZ67_OPTIONAL_ANNOUNCEMENT_INTERFACE_CONFLICT')
            text = text.replace(missing,'''                        doors.request_close()
                        phase=Phase.CLOSING
                        _phase_at=_now()
                        return''',1)
            obstructed = '''            if not _doorway_clear():
                phase=Phase.WARNING
                return'''
            require(text.count(obstructed)==1, 'TZ104_CLOSING_INTERLOCK_INTERFACE_CONFLICT')
            text = text.replace(obstructed,'''            if not _doorway_clear():
                var platform_side: int = int(service.train.cab_runtime.door_side)
                if platform_side in [-1,1]:
                    doors.side_targets[platform_side]=true
                    doors.target_open=true
                phase=Phase.OPENING
                _phase_at=_now()
                return''',1)
        if path=='modules/core_gameplay/train_inspection_controller.gd':
            # Mini uses the same controller/tokens/guards for one external pass.
            # Other embedded/full-line sessions retain their four-car sequence.
            old='            "exit": stage = "transfer" if car < int(session.rules.cars) - 1 else "signal"'
            require(text.count(old)==1,'MINI_PATROL_STAGE_INTERFACE_CONFLICT')
            text=text.replace(old,'            "exit": stage = "signal" if bool(session.rules.get("platform_inspection",false)) else ("transfer" if car < int(session.rules.cars) - 1 else "signal")',1)
            old='        stage = "approach_player"'
            require(text.count(old)==1,'MINI_PATROL_WARNING_INTERFACE_CONFLICT')
            text=text.replace(old,'        stage = "warning" if bool(session.rules.get("platform_inspection",false)) else "approach_player"',1)
            old='        event("inspection_occupant", snapshot())'
            require(text.count(old)==1,'MINI_PATROL_OCCUPANT_INTERFACE_CONFLICT')
            text=text.replace(old,old+'\n        if stage == "warning":\n            warned_at = session.now\n            event("inspection_warning", {"text":"Конечная станция. Пожалуйста, покиньте вагон","seconds":session.rules.eviction_seconds})',1)
        if path=='modules/gameplay/player_interaction.gd':
            original='const StationSeats = preload("res://modules/gameplay/station_seating.gd")'
            require(text.count(original)==1,'MINI_STATION_SEATS_INTERFACE_CONFLICT')
            text=text.replace(original,'const StationSeats = preload("res://platforms/android_first_station/route_station_seating.gd")',1)
        if path=='modules/gameplay/gameplay_ui.gd':
            text = text.replace('stick.visible=not service.driver_seated and not service.player.seated and service.train.camera_mode in ["walk","flight"]',
                'stick.hide() # Existing Android host owns the only movement joystick.')

        if path=='assets/saloon_v49/interior_wear.gdshader':
            # The original shader adds footprints and alternating cushion bands.
            # Keep the original blue/floor base paints and eliminate those masks.
            mat_begin=text.index('    if (surface_kind==0) {\n        // Sparse')
            mat_end=text.index('    } else if (surface_kind==2)',mat_begin)
            text=text[:mat_begin]+'''    if (surface_kind==0) {
        tint=1.0;
        rough=0.88;
    } else if (surface_kind==1) {
        tint=1.0;
        rough=0.79;
'''+text[mat_end:]
            require(text.count('    float enabled=zone*inward;')==1, 'V49_WEAR_INTERFACE_CONFLICT')
            text = text.replace('    float enabled=zone*inward;', '''    if (surface_kind==4) {
        zone=step(passenger_z.x,p.z)*step(p.z,passenger_z.y)*step(abs(p.x),1.6)*step(3.10,p.y);
        inward=step(0.5,-car_normal.y);
    }
    float enabled=zone*inward;''',1)
            text = text.replace('        tint=1.0-0.018*patch-0.018*patch*near_door-0.016*scratches;',
                '''        float lower=1.0-smoothstep(1.25,2.1,p.y);
        float fixing=1.0-smoothstep(0.01,0.055,length(fract(vec2(p.z*1.6,p.y*2.0))-vec2(0.5)));
        tint=1.0-0.018*patch-0.018*patch*near_door-0.016*scratches-0.024*lower*patch-0.014*fixing;''',1)
            text = text.replace('    } else {\n        tint=1.0-0.012*patch;', '''    } else if (surface_kind==4) {
        float panel=hash21(vec2(floor(p.z/0.6),floor(p.x/0.5))+seed);
        float seam=1.0-smoothstep(0.005,0.018,min(fract(p.z/0.6),1.0-fract(p.z/0.6)));
        tint=0.990+0.010*panel-0.008*seam;
        rough=clamp(original_roughness+0.025*panel,0.0,1.0);
    } else {
        tint=1.0-0.012*patch;''',1)
        if path=='modules/gameplay/walk_lite.gd':
            tag='    collision.name=name'
            require(text.count(tag)==1,'SEAT_COLLISION_KIND_INTERFACE_CONFLICT')
            text=text.replace(tag,tag+'\n    collision.set_meta("metro_walk_kind",name)',1)
            require(text.count("            if not record.is_empty():\n                var bounds: AABB=pose*AABB(-dimensions*0.5,dimensions)")==1, 'TZ103_WALK_INTERFACE_CONFLICT')
            text = text.replace("            if not record.is_empty():\n                var bounds: AABB=pose*AABB(-dimensions*0.5,dimensions)","            elif native is ConcavePolygonShape3D or native is ConvexPolygonShape3D:\n                var vertices: PackedVector3Array = native.get_faces() if native is ConcavePolygonShape3D else native.points\n                if not vertices.is_empty():\n                    var source_box := AABB(vertices[0],Vector3.ZERO)\n                    for vertex in vertices: source_box = source_box.expand(vertex)\n                    var exact: AABB = pose*source_box\n                    record = box_record(source_box,pose,\"existing_physical_trimesh\")\n                    record[\"kind\"] = \"native_static\"\n                    record[\"convex\"] = native is ConvexPolygonShape3D\n                    record[\"bounds\"] = [array3(exact.position),array3(exact.size)]\n            if not record.is_empty():\n                var bounds: AABB=AABB(v(record.bounds[0]),v(record.bounds[1])) if record.has(\"bounds\") else pose*AABB(-dimensions*0.5,dimensions)\n                var owner_body := node.get_parent() as CollisionObject3D\n                record[\"native_active\"] = owner_body!=null and (owner_body.collision_layer & WORLD)!=0",1)
            require(text.count("        if not semantic and not structural: continue")==1, 'TZ103_WALK_INTERFACE_CONFLICT')
            text = text.replace("        if not semantic and not structural: continue","        if not mesh is PrimitiveMesh and not semantic and not structural: continue",1)
            require(text.count("            if bounds.size.length()<0.08: continue")==1, 'TZ103_WALK_INTERFACE_CONFLICT')
            text = text.replace("            if bounds.size.length()<0.08: continue","            if bounds.size.length()<0.08: continue\n            if mesh is PrimitiveMesh:\n                # A unit-sized batch mesh says nothing about its world-scale\n                # tread, railing or furniture instance. Classify the real pose.\n                var size: Vector3 = bounds.size\n                var tread: bool = size.y<0.35 and maxf(size.x,size.z)>0.3 and minf(size.x,size.z)>0.18\n                var solid: bool = size.y>0.25 and size.x>0.08 and size.z>0.08\n                var rail: bool = mesh is CylinderMesh and size.length()>0.5\n                if not semantic and not (tread or solid or rail): continue\n                # Native platform slabs already carry the finish tiles. Do not\n                # add thousands of coplanar tile/paint collision surfaces.\n                if not navigation.is_empty() and size.y<0.12 and absf(bounds.end.y-float(navigation.height))<0.12: continue\n                var key_native: String = str(bounds.position.snapped(Vector3.ONE*0.001))+str(bounds.size.snapped(Vector3.ONE*0.001))\n                if (root.get_meta(\"android_native_collision_bounds\",{}) as Dictionary).has(key_native): continue",1)
            require(text.count("    var result: Dictionary={\"schema\":1")==1, 'TZ103_WALK_INTERFACE_CONFLICT')
            text = text.replace("    var result: Dictionary={\"schema\":1","    if root.get_meta(\"android_native_collision_world\",false): floor_found=false\n    var result: Dictionary={\"schema\":1",1)
            require(text.count("        if str(record.get(\"label\",\"\"))!=\"existing_physical_box\": continue")==1, 'TZ103_WALK_INTERFACE_CONFLICT')
            text = text.replace("        if str(record.get(\"label\",\"\"))!=\"existing_physical_box\": continue","        if str(record.get(\"label\",\"\")) not in [\"existing_physical_box\",\"existing_physical_trimesh\"]: continue",1)
            require(text.count("        var native: bool=str(record.get(\"label\",\"\"))==\"existing_physical_box\"")==1, 'TZ103_WALK_INTERFACE_CONFLICT')
            text = text.replace("        var native: bool=str(record.get(\"label\",\"\"))==\"existing_physical_box\"","        var native: bool=str(record.get(\"label\",\"\")) in [\"existing_physical_box\",\"existing_physical_trimesh\"]",1)
            require(text.count("        if mesh==null: continue\n        var box: AABB=mesh.get_aabb()")==1, 'TZ104_WALK_INTERFACE_CONFLICT')
            text = text.replace("        if mesh==null: continue\n        var box: AABB=mesh.get_aabb()","        if mesh==null: continue\n        if str(root.get(\"station_id\")) in [\"ploshchad_pobedy\",\"oktyabrskaya\"] and node is MeshInstance3D and label.contains(\"vaultsections\"):\n            # Builder.flush merges disconnected oak seat skins by material.\n            # Their common AABB bridges the real passage between bench rows.\n            var wood_only: bool = mesh.get_surface_count()>0\n            for surface in range(mesh.get_surface_count()):\n                var paint = node.get_active_material(surface) as BaseMaterial3D\n                if paint==null or paint.albedo_texture==null or paint.albedo_texture.resource_path.get_file()!=\"bench_oak.jpg\":\n                    wood_only=false\n                    break\n            if wood_only: continue # Dedicated source-sized bench bodies below.\n        var box: AABB=mesh.get_aabb()",1)


            # Prebuilt shapes retain the native bounded walking-region activator.
            shape_anchor = '        if record.kind=="capsule":'
            require(text.count(shape_anchor)==1,'PREPARED_REGION_SHAPE_INTERFACE_CONFLICT')
            text = text.replace(shape_anchor,'''        if record.has("prepared_shape"):
            collision.shape=record.prepared_shape
        elif record.kind=="capsule":''',1)
            scale_anchor = "        if collision.shape is BoxShape3D: collision.shape.size*=scale"
            require(text.count(scale_anchor)==1,'PREPARED_REGION_SCALE_INTERFACE_CONFLICT')
            text = text.replace(scale_anchor,'''        if record.has("prepared_pose"):
            pose=record.prepared_pose
        elif collision.shape is BoxShape3D: collision.shape.size*=scale''',1)

            # TZ105: thin merged trim/skinning can still have disconnected
            # footprints, beyond the oak material treated in TZ104. Preserve
            # actual triangles instead of solidifying their common empty AABB.
            probe = "        var box: AABB=mesh.get_aabb()"
            require(text.count(probe)==1,'POBEDY_AGGREGATE_INTERFACE_CONFLICT')
            text = text.replace(probe,probe+"""
        if str(root.get("station_id")) in ["ploshchad_pobedy","mihalovo"] and node is MeshInstance3D and label.contains("vaultsections"):
            var floor_y: float=float(navigation.get("height",1.1805))
            var frame: Transform3D=inverse*node.global_transform
            var envelope: AABB=frame*box
            var eligible: bool=box.size.y<0.35 or minf(box.size.x,box.size.z)<0.18
            if eligible and envelope.end.y>floor_y+0.15 and envelope.position.y<floor_y+1.74:
                var physical: Dictionary=ensure_exact_station_surface(root,node,mesh,frame)
                if not physical.is_empty(): records.append(physical)
            continue # An aggregate's enclosing box is never a physical wall.
""",1)
            text += """
static func ensure_exact_station_surface(root: Node3D,node: MeshInstance3D,mesh: Mesh,frame: Transform3D) -> Dictionary:
    var body: StaticBody3D=node.get_meta("metro_exact_station_body",null)
    if not is_instance_valid(body):
        var shape: ConcavePolygonShape3D=mesh.create_trimesh_shape()
        if shape==null: return {}
        shape.backface_collision=true
        body=StaticBody3D.new()
        body.name="SourceSurfacePassengerCollision"
        body.transform=frame
        body.collision_layer=WORLD
        body.collision_mask=0
        body.set_meta("metro_native_walk",true)
        body.set_meta("portable_collision",{"type":"native_triangle_surface","source":str(root.get_path_to(node)),"frame":encode(frame)})
        var hit:=CollisionShape3D.new()
        hit.shape=shape
        body.add_child(hit)
        root.add_child(body)
        node.set_meta("metro_exact_station_body",body)
    var bounds: AABB=frame*mesh.get_aabb()
    return {"kind":"native_static","label":"existing_physical_trimesh","bounds":[array3(bounds.position),array3(bounds.size)],
        "size":array3(bounds.size),"pose":encode(frame),"native_active":true}
"""

            require(text.count("        for pose in poses:\n            if absf(pose.basis.determinant())<0.0000001: continue")==1, 'TZ104_WALK_INTERFACE_CONFLICT')
            text = text.replace("        for pose in poses:\n            if absf(pose.basis.determinant())<0.0000001: continue","        var pose_index := 0\n        for pose in poses:\n            pose_index+=1\n            if pose_index%128==0 and not await budget.checkpoint(): return {}\n            if absf(pose.basis.determinant())<0.0000001: continue",1)
            text += "\nstatic func ensure_station_bench(root: Node3D,origin: Vector3,frame: Transform3D) -> void:\n    var body := StaticBody3D.new()\n    body.name = \"BenchPassengerCollision\"\n    body.transform = frame*Transform3D(Basis.IDENTITY,origin)\n    body.collision_layer = WORLD\n    body.collision_mask = 0\n    var dimensions: Array[Vector3] = [Vector3(0.60,0.34,2.99),Vector3(0.715,0.095,2.99)]\n    var centres: Array[Vector3] = [Vector3(0,0.21,0),Vector3(0,0.4565,0)]\n    for index in range(dimensions.size()):\n        var shape := BoxShape3D.new()\n        shape.size = dimensions[index]\n        var collision := CollisionShape3D.new()\n        collision.shape = shape\n        collision.position = centres[index]\n        body.add_child(collision)\n    body.set_meta(\"portable_collision\",{\"type\":\"compound_boxes\",\"sizes_m\":dimensions,\"centres_m\":centres,\"source\":\"_bench: native base and curved oak seat envelope\"})\n    root.add_child(body)\n"
        if path=='modules/stations/oktyabrskaya/oktyabrskaya.gd':
            require(text.count("            var o := Vector3(CX+side*COL_X,0,z)")==1, 'TZ103_COLUMN_INTERFACE_CONFLICT')
            text = text.replace("            var o := Vector3(CX+side*COL_X,0,z)","            var o := Vector3(CX+side*COL_X,0,z)\n            _android_column_collision(profile,o,FY,5.22)",1)
            text += "\nfunc _android_column_collision(outline: PackedVector2Array,origin: Vector3,bottom: float,top: float) -> void:\n    var points := PackedVector3Array()\n    for point in outline:\n        points.append(Vector3(point.x,bottom,point.y))\n        points.append(Vector3(point.x,top,point.y))\n    var shape := ConvexPolygonShape3D.new()\n    shape.points = points\n    var body := StaticBody3D.new()\n    body.name = \"NativeColumnPassengerCollision\"\n    body.transform = Transform3D.IDENTITY*Transform3D(Basis.IDENTITY,origin)\n    body.collision_layer = 1<<16\n    body.set_meta(\"portable_collision\",{\"type\":\"convex\",\"points_m\":points,\"source\":\"_column_profile\",\"units\":\"metres\"})\n    var collider := CollisionShape3D.new()\n    collider.shape = shape\n    body.add_child(collider)\n    add_child(body)\n"
        if path in ('modules/stations/oktyabrskaya/oktyabrskaya.gd','modules/stations/ploshchad_pobedy/ploshchad_pobedy.gd'):
            require(text.count("func _bench(p: Vector3) -> void:\n    if not await _line_checkpoint(): return")==1, 'TZ104_BENCH_SOURCE_CONFLICT')
            text = text.replace("func _bench(p: Vector3) -> void:\n    if not await _line_checkpoint(): return","func _bench(p: Vector3) -> void:\n    if not await _line_checkpoint(): return\n    preload(\"res://modules/gameplay/walk_lite.gd\").ensure_station_bench(self,p,Transform3D.IDENTITY)",1)
        if path=='modules/core/module_catalog.gd':
            # The catalogue is a dispatcher, not a request for every station.
            text = text[:text.index('const SCENES')] + text[text.index('const StaticStation'):]
            scenes = {key:'res://modules/stations/'+key+'/'+key+'.tscn' for key in STATIONS}
            text = text.replace('const StaticStation','const SCENES := '+json.dumps(scenes)+'\nconst StaticStation',1)
        if path=='scripts/v106_four_cars_preview.gd':
            # Split the pinned native constructor at its car/view boundary. The
            # prepared route overrides only the car side of this interface.
            from train_integration import staged_preview
            text = staged_preview(text)
            before = '        speed = maxf(speed-dt*SERVICE_BRAKE_DECEL*brake_request*adhesion,0.0)'
            require(text.count(before)==1, 'V106_SERVICE_BRAKE_INTERFACE_CONFLICT')
            text = text.replace(before,'''        var service_gain: float = 1.0 if is_instance_valid(cab_runtime) and bool(cab_runtime.emergency) else 2.0
        speed = maxf(speed-dt*SERVICE_BRAKE_DECEL*service_gain*brake_request*adhesion,0.0)''',1)
        if path=='modules/line/line_train.gd':
            text = text.replace('const LineInfo = preload("res://modules/line/line_info.gd")','')
            text = text.replace('return LineInfo.new()','return null # The route adapter supplies its explicit cab state port.')
            require(text.count('spawn_z=430.0')==1,'LINE_TRAIN_START_INTERFACE_CONFLICT')
            text = text.replace('spawn_z=430.0','spawn_z=float(get_meta("android_start_z",430.0))')
        if path=='modules/line/station_streamer.gd' and PROFILE:
            text=text.replace('_next_index=int(automatic.target)','_next_index=int(automatic.target)\n            if _next_index>=line.stations.size(): _next_index=-1',1)
        if path=='modules/line/station_streamer.gd':
            text = text.replace('is_service_ready(index) and vehicle.line.passengers.platform_ready(index)', 'is_service_ready(index) and (not is_instance_valid(vehicle.line.passengers) or vehicle.line.passengers.platform_ready(index))')
        if path=='modules/line/line_tunnel.gd':
            text = text.replace('96.0','float(path.upper_z)')
        if path=='modules/line/line_tunnel_generator.gd':
            text = text.replace('extends "res://scripts/tunnel_lightweight_straight.gd"','extends "res://modules/tunnels/tunnel_section_16m.gd"',1)
            require(text.count('    super._ready()')==1,'TUNNEL_GENERATOR_READY_INTERFACE_CONFLICT')
            # Keep the authored 2 m lining rings when using the native TZ69
            # geometry bank. Omitting this step reverted the arch to its coarse
            # original profile during Android-only CI resource generation.
            text = text.replace('    super._ready()','    _prepare_bank()\n    _android_detail_ready = true',1)
            require(text.count(']: shell.add_vertex(vertex)')==1, 'TUNNEL_LINING_UV_INTERFACE_CONFLICT')
            # Preserve UVs/tangents when retessellating the native lining.
            text = text.replace(']: shell.add_vertex(vertex)',
                ']:\n                shell.set_uv(Vector2(vertex.z,vertex.y+absf(vertex.x)))\n                shell.add_vertex(vertex)')
            text = text.replace('    _shell=shell.commit()','    shell.generate_tangents()\n    _shell=shell.commit()',1)
            text += '''
var _android_detail_ready := false

func _new_section() -> Node3D:
    var section: Node3D = super._new_section()
    if _android_detail_ready:
        # Use the approved native technical variant, including its cable trays,
        # cabinets, junction boxes, service doors and complete lining.
        _variant(section,"E",16.0)
    return section
'''
        if path in ('modules/tunnel_connector/metro_tunnel_connector.gd','modules/tunnel_connector/portal_geometry.gd'):
            text = _bound_station_portal_work(path,text)
        if path=='modules/tunnel_connector/portal_geometry.gd':
            # Optional depot endpoint parameters; existing station defaults are
            # byte-for-byte identical coordinates. Original loft/rail builder.
            for symbol,z in [('a','z0'),('b','z0'),('c','z1'),('d','z1')]:
                old = 'Vector3(rail_x+'+symbol+'.x,'+symbol+'.y,'+z+')'
                new = ('Vector3(lerpf(signf(rail_x)*float(binding.track.get("depot_rail_center",0.8075)),rail_x,smoothstep(0,2,'+z+'))+'
                       +symbol+'.x,'+symbol+'.y+lerpf(float(binding.track.get("depot_rail_head_y",0)),0,smoothstep(0,2,'+z+')),'+z+')')
                require(text.count(old)==1,'DEPOT_RAIL_INTERFACE_CONFLICT: '+old)
                text = text.replace(old,new)
        out.write_text(text)
        for ref in re.findall(r'res://([^\s\"\'\)]+)',text):
            if '%' not in ref and not ref.endswith('/') and not ref.startswith('.godot/'):
                pending.append(ref)
    # Reuse the existing resource-only compiler, not a game or FullLine scene.
    compiler = git('show','HEAD:metro2/tools/automated_deploy/static_world/prebuild.gd').decode()
    compiler = compiler.replace('load("res://modules/line/line_path.gd").new()','load("res://platforms/android_first_station/route_path.gd").new()')
    compiler = compiler.replace('ceili(96.0/16.0)','ceili(route.upper_z/16.0)').replace('minf(float(slot+1)*16.0,96.0)','minf(float(slot+1)*16.0,route.upper_z)')
    # The native module replaces the old rail mesh and hides its round shell
    # when technical lining is used. Classify the ACTUAL native replacements
    # into the existing base pool, not only the legacy resource identities.
    old_meshes = 'if mesh==builder._shell or mesh==builder._floor or mesh==builder._rail or (mesh is ArrayMesh and mesh in builder._contact_meshes):'
    require(compiler.count(old_meshes)==1, 'NATIVE_TUNNEL_BASE_CLASSIFICATION_CONFLICT')
    compiler = compiler.replace(old_meshes,
        'if mesh==builder._shell or mesh==builder._floor or mesh==builder._rail or mesh==builder._rail_profile or node.name in ["TechnicalLiningAndSoffit","PanelReveals","ConcreteJoints"] or (mesh is ArrayMesh and mesh in builder._contact_meshes):',1)
    dest = target/'tools/automated_deploy/static_world/prebuild.gd'
    dest.parent.mkdir(parents=True,exist_ok=True)
    dest.write_text(compiler)
    rules = json.loads((target/'modules/gameplay/gameplay_rules.json').read_text())
    # Preserve the approved minute interval; do not inherit an older 30 s demo.
    rules['dispatch']['shuttle']['target_interval_seconds'] = float(PROFILE.get('hidden_return_seconds',rules['service']['interval']))
    if PROFILE: save(target/'platforms/android_first_station/build_profile.json',PROFILE)
    save(target/'modules/gameplay/gameplay_rules.json',rules)
    stock = json.loads((target/'modules/stations/malinovka/operational_markers.json').read_text())
    depot = json.loads((target/'modules/depots/depot_malinovka/depot_layout.json').read_text())
    section = 16.0
    # A short depot throat is one conservative train envelope, rounded to native
    # sections. Interstation design length follows the existing service profile.
    depot_span = section*math.ceil(float(stock['consist_length_m'])/section)
    speed = float(rules['service']['cruise_speed'])
    accel = float(rules['service']['acceleration_estimate'])
    decel = float(rules['service']['braking_deceleration'])
    design_time = 60.0
    interstation = section*math.ceil(max(section,speed*(design_time-speed/(2*accel)-speed/(2*decel)))/section)
    datums = {}
    for id in STATIONS:
        binding = json.loads((target/f'modules/stations/{id}/tunnel_connections.json').read_text())
        markers = json.loads((target/f'modules/stations/{id}/operational_markers.json').read_text())
        sockets = json.loads((target/'native_station_connections.json').read_text())['stations'][id]
        # Entry and Exit are authored first-track route markers, not inferred
        # cardinal names. Keep the existing station transform and leading cab.
        # Connector bindings own the actual throat boundaries. In Grushevka
        # and Institut Kultury these intentionally differ from legacy Entry/Exit.
        south = next(item for item in binding['sockets'] if item['id']=='Track1South')['position']
        north = next(item for item in binding['sockets'] if item['id']=='Track1North')['position']
        require(south[2] > north[2] and south[0] == north[0],
                'ROUTE_FIRST_TRACK_DIRECTION_CONFLICT: '+id)
        for marker,position in [('Track1South',south),('Track1North',north)]:
            actual = next(item for item in binding['sockets'] if item['id']==marker)
            require(actual['position'] == position,
                    'ROUTE_CONNECTOR_SOCKET_CONFLICT: '+id+'/'+marker)
        extent = float(binding['connector_length_m'])+section
        # Rotate both stations about their platform centre. Native track 2 now
        # occupies route track 1; native North is arrival, South is departure.
        # This is a proper rotation (positive determinant), never a mirror.
        z_sum = float(north[2])+float(south[2])
        x_sum = float(sockets['Entry'][0])+float(sockets['Track2Entry'][0])
        forward_marker = next(item for item in markers['stops'] if item['track']==2 and item['direction_z']==1)
        native_stop = float(forward_marker['train_root_stop_z']) if 'train_root_stop_z' in forward_marker else float(forward_marker['nose_z'])+float(markers['consist_local_z'][0])
        stop = z_sum-native_stop
        reverse_marker = next(item for item in markers['stops'] if item['track']==1 and item['direction_z']==-1)
        native_reverse = float(reverse_marker['train_root_stop_z']) if 'train_root_stop_z' in reverse_marker else float(reverse_marker['nose_z'])-float(markers['consist_local_z'][0])
        # The consist is NOT rotated at terminals. The existing tail cab leads
        # on return; shift the reference by the fixed four-car envelope sum.
        reverse_stop = z_sum-native_reverse-sum(float(v) for v in markers['consist_local_z'])
        datums[id] = {'stop_local_z':stop,'reverse_stop_local_z':reverse_stop,'entry_local':[south[0],south[1],south[2]+extent],
                      'exit_local':[north[0],north[1],north[2]-extent],
                      'low_local_z':north[2]-extent,'high_local_z':south[2]+extent,
                      'low_profile':[3.15,7.0],'high_profile':[3.15,7.0],
                      'portal_shape':'round','source_connections':binding['source_geometry'],
                      'owned_connector_extent_m':extent,
                      'placement_yaw_degrees':180.0,'placement_origin_local':[x_sum,0,z_sum],
                      'active_native_track':2,'active_native_direction_z':1,
                      'entry_socket':'Track2North','exit_socket':'Track2South',
                      'native_train_root_stop_z':native_stop,
                      'forward_head_local_z':z_sum-float(forward_marker['nose_z']),
                      'reverse_head_local_z':z_sum-float(reverse_marker['nose_z'])}
    entry = depot['operation']['entry']
    upper = float(entry[2])-section
    first_root = upper-depot_span-float(datums['malinovka']['entry_local'][2])
    root_stop = float(depot['operation']['head_stop'][2])-float(stock['consist_local_z'][1])
    layout = {'schema_version':2,'units':'metres','station_module_ids':STATIONS,
              'first_station_root_z':first_root,'tunnel_lengths_m':[interstation]*(len(STATIONS)-1),
              'tunnel_bends_m':[0.0]*(len(STATIONS)-1),'station_datums':datums,'stop_tolerance_m':0.5,
              'depot_tunnel_upper_z':upper,'depot_train_root_z':root_stop,
              'depot_socket_z':float(entry[2]),'depot_rail_head_y':0.087,
              'depot_connection_length_m':section,'depot_clear_span_m':depot_span,
              'coordinate_status':'PROJECT_PENDING_DEVICE_REVIEW','surveyed_metro_distances':False,
              'passengers_per_platform':int(PROFILE.get('passengers_per_platform',18)),
              'boarding_per_platform':int(PROFILE.get('boarding_per_platform',18)),
              'design_duration_seconds':design_time,'distance_formula':'ceil16(v*(t-v/(2*a)-v/(2*b))); existing service estimates, not measured travel time',
              'streaming':{'retain_neighbours':1,'prefetch_min_m':400,'load_estimate_seconds':20,'load_margin_seconds':12,
                           'braking_deceleration_mps2':decel,'approach_guard_m':60,'camera_radius_m':340,
                           'refresh_seconds':0.25,'retry_seconds':15,'max_attempts':3,'service_timeout_seconds':180},
              'free_camera':{'station_exterior_margin':20,'station_tunnel_margin':16,'train_end_margin':16,'train_side_margin':10,'train_top_margin':10,'station_retention_margin':152}}
    if PROFILE:
        # Existing 120 m V106 view, legal station retention, consist envelope and
        # native reuse margins, rounded up to whole existing 16 m sections.
        shuttle=rules['dispatch']['shuttle']
        extent=120.0+float(layout['free_camera']['station_retention_margin'])+float(stock['consist_length_m'])+float(shuttle['visibility_margin_m'])+2*float(shuttle['pose_margin_m'])+float(layout['free_camera']['station_tunnel_margin'])+8.0
        layout['boundary_tail_m']=section*math.ceil(extent/section)
        layout['boundary_tail_basis']='V106 far=120m; existing retention/envelope/reuse margins; ceil16'
    save(target/'modules/line/route_layout.json',layout)
    save(target/'audio/data/route_stations.json',{'station_ids':STATIONS})
    save(target/'platforms/android_first_station/depot_connection.json',{
        'standard':'MetroTunnelConnector/1','connector_length_m':16,'profile_transition_m':[8.5,12,13,16],
        'station_mouth':{'half_width':float(depot['tunnel']['clear_width'])/2,'top_y':float(depot['tunnel']['clear_height']),
                         'crown_rise':0,'floor_y':-0.24,'retain_depth':0},
        'track':{'rail_head_y':0.087,'depot_rail_head_y':0.087,'depot_rail_center':0.762,'rail_centres':[-0.762,0.762],'head_width':0.075,
                 'foundation_width':float(depot['tunnel']['clear_width']),'foundation_top_y':-0.24,'foundation_bottom_y':-0.46,
                 'conductor_offset':-1.52,'conductor_underside_y':0.14}})
    temporary = repository/'build/android/tunnel-source'
    save(repository/'build/android/tunnel-control.json',{'module':'full_line','source_commit':TUNNEL,
         'destination':str(temporary),'index':str(target/'modules/line/prebuilt/tunnels.json'),
         'compact_render_details':bool(PROFILE.get('render_stations'))})
    from station_conversion import stage as stage_station_conversion
    stage_station_conversion(repository,target,STATIONS if PROFILE else ['mihalovo'])
    make_registry(target,native_stage=True)

def _bound_station_portal_work(path, text):
    # The approved native connector remains the source of shapes, planes and
    # materials. Stage only execution changes for Android's station loader.
    def patch(old,new):
        nonlocal text
        require(text.count(old)==1,'STATION_PORTAL_WORK_INTERFACE_CONFLICT: '+path)
        text=text.replace(old,new,1)

    if path.endswith('/metro_tunnel_connector.gd'):
        patch('const LENGTH := 16.0','const LENGTH := 16.0\nconst PORTAL_BAKE := "station-local-portals/1"')
        patch('func prepare(station: Node3D, binding: Dictionary, tunnel_scene: PackedScene) -> bool:',
              'func prepare(station: Node3D, binding: Dictionary, tunnel_scene: PackedScene, policy: Dictionary={}) -> bool:')
        patch("""    if not await _prepare_portals(binding): return false
    for node in _originals:""","""    if not bool(policy.get("baked",false)):
        var budget=preload("res://modules/line/build_budget.gd").new(self,int(policy.get("slice_us",1500)))
        if not await _prepare_portals(binding,budget): return false
        _install_portal_cuts()
    show()
    return true

func bake_portals(station: Node3D, binding: Dictionary) -> Dictionary:
    # The converter operates on a detached PackedScene. No station _ready,
    # physical registration, or live reflection/camera is needed for clipping.
    if station.is_inside_tree() or binding.get("standard","")!="MetroTunnelConnector/1" or binding.get("sockets",[]).size()!=4:
        return {}
    _station=station
    if not await _prepare_portals(binding,null): return {}
    _install_portal_cuts()
    return {"contract":PORTAL_BAKE,"sources":_originals.size(),"replacements":_replacements.size()}

func _install_portal_cuts() -> void:
    for node in _originals:""")
        patch("""    show()
    return true

func _prepare_portals(binding: Dictionary) -> bool:""","""

func _prepare_portals(binding: Dictionary, budget: RefCounted) -> bool:""")
        patch("""    var nodes := _station.find_children("*","GeometryInstance3D",true,false)
    var processed := 0""","""    var nodes := _station.find_children("*","GeometryInstance3D",true,false)
    var offline: bool=budget==null
    var station_inverse: Transform3D=Transform3D.IDENTITY if offline else _station.global_transform.affine_inverse()""")
        patch("""        if self.is_ancestor_of(node) or not node.is_visible_in_tree() or _protected(node): continue
        var pose: Transform3D = _station.global_transform.affine_inverse()*node.global_transform""","""        if budget!=null and (not await budget.checkpoint() or not is_instance_valid(_station)): return false
        if not is_instance_valid(node) or self.is_ancestor_of(node): continue
        var pose: Transform3D
        if offline:
            if not _locally_visible(node): continue
            pose=_local_portal_pose(node)
        else:
            if not node.is_visible_in_tree(): continue
            pose=station_inverse*node.global_transform""")
        patch("        if not volumes.any(func(volume: AABB): return volume.intersects(bounds)): continue",
              "        if not volumes.any(func(volume: AABB): return volume.intersects(bounds)) or _protected(node): continue")
        for mesh,pose in [('original.mesh','pose'),('mm.mesh','instance_pose')]:
            patch(f'await _geometry.subtract({mesh},{pose},volumes,self)',
                  f'await _geometry.subtract({mesh},{pose},volumes,null if offline else self,budget)')
        patch("""                if i%128==127:
                    await get_tree().process_frame
                    if not is_instance_valid(_station): return false""","""                if i%32==31 and (not await budget.checkpoint() or not is_instance_valid(_station)): return false""")
        patch("""        processed += 1
        if processed%8==0:
            await get_tree().process_frame
            if not is_instance_valid(_station): return false""","""        if not is_instance_valid(_station): return false""")
        patch("""            if replacement==null: continue
            var part := MeshInstance3D.new()""","""            if not is_instance_valid(original) or not is_instance_valid(_station): return false
            if replacement==null: continue
            var part := MeshInstance3D.new()""")
        patch("""                if replacement==null:
                    retained.append(i)""","""                if not is_instance_valid(original) or not is_instance_valid(_station):
                    for part in parts: part.free()
                    return false
                if replacement==null:
                    retained.append(i)""")
        patch("""                if i%32==31 and (not await budget.checkpoint() or not is_instance_valid(_station)): return false""",
              """                if budget!=null and i%32==31 and (not await budget.checkpoint() or not is_instance_valid(_station) or not is_instance_valid(original)):
                    for part in parts: part.free()
                    return false""")
        patch('func _protected(node: Node) -> bool:',"""func _local_portal_pose(node: Node3D) -> Transform3D:
    var pose:=Transform3D.IDENTITY
    var current: Node=node
    while current!=_station:
        if current is Node3D: pose=(current as Node3D).transform*pose
        current=current.get_parent()
    return pose

func _locally_visible(node: Node3D) -> bool:
    var current: Node=node
    while current!=_station:
        if current is Node3D and not (current as Node3D).visible: return false
        current=current.get_parent()
    return _station.visible

func _protected(node: Node) -> bool:""")
        patch('    original.get_parent().add_child(replacement)',
              '    original.get_parent().add_child(replacement,true)')
    else:
        patch("volumes: Array[AABB],host: Node = null) -> ArrayMesh:",
              "volumes: Array[AABB],host: Node = null,budget: RefCounted=null) -> ArrayMesh:")
        patch("""    if eligible.is_empty(): return null
    var result := ArrayMesh.new()""","""    if eligible.is_empty(): return null
    var clip_planes: Array=[]
    for volume in eligible:
        var planes: Array[Plane]=[]
        for axis in range(3):
            var normal:=Vector3.ZERO
            normal[axis]=1
            planes.append(Plane(normal,volume.end[axis]))
            planes.append(Plane(-normal,-volume.position[axis]))
        clip_planes.append(planes)
    var result := ArrayMesh.new()""")
        patch("""            if index>0 and index%6144==0 and host!=null:
                await host.get_tree().process_frame""","""            if budget!=null and index%192==0:
                if not await budget.checkpoint(): return null
            elif budget==null and index>0 and index%6144==0 and host!=null:
                await host.get_tree().process_frame""")
        patch("""            for volume in eligible:
                if not volume.intersects(triangle): continue
                var planes: Array[Plane] = []
                for axis in range(3):
                    var normal := Vector3.ZERO
                    normal[axis]=1
                    planes.append(Plane(normal,volume.end[axis]))
                    planes.append(Plane(-normal,-volume.position[axis]))""","""            for i in eligible.size():
                if not eligible[i].intersects(triangle): continue
                var planes: Array[Plane]=clip_planes[i]""")
    return text


def make_registry(target,native_stage=False):
    current = os.environ['GITHUB_SHA']
    sources = {'android':{'commit':current},'v106':{'commit':'5f38d0966e6a0f5efb87a7f120d6f3ef4164df20'},
               'malinovka':{'commit':'7da95421ec5a6da8ba925c27b4bedffffc3d4e06'},
               'petrovshchina':{'commit':'fedacc8322c0aff44799dfe449d090166f75afd2'},'depot_malinovka':{'commit':DEPOT},'native_tunnel':{'commit':TUNNEL},'connector':{'commit':CONNECTOR}}
    specs = {'malinovka':('malinovka','modules/stations/malinovka/malinovka.tscn'),
             'petrovshchina':('petrovshchina','modules/stations/petrovshchina/petrovshchina.tscn'),
             'depot_malinovka':('depot_malinovka','modules/depots/depot_malinovka/depot_malinovka.tscn'),
             'v106':('v106','platforms/android_first_station/route_train.tscn'),
             'tunnels':('android','platforms/android_first_station/route_tunnel_runtime.tscn'),
             'tunnel_16m':('native_tunnel','modules/tunnels/tunnel_section_16m.tscn'),
             'tunnel_connector':('connector','modules/tunnel_connector/connector.tscn')}
    sources.update({id:{'commit':commit} for id,commit in EXTRA_STATIONS.items()})
    if PROFILE:
        sources['mihalovo_overlay'] = {'commit':current if PROFILE.get('mihalovo_finish_from_integration',False) else PROFILE['sources']['mihalovo_overlay']}
        if PROFILE.get('restore_column_birdsong',False):
            sources['malinovka_birdsong'] = {'commit':current}
    specs.update({id:(id,'modules/stations/'+id+'/'+id+'.tscn') for id in EXTRA_STATIONS})
    # Each independently prepared station keeps its authored scene as fallback.
    from station_conversion import prepared_scene
    for station_id in STATIONS:
        prepared = prepared_scene(target,station_id)
        if prepared: specs[station_id] = (station_id,prepared)
    if not native_stage and PROFILE.get('train_variant','original')=='optimized':
        from train_integration import selected_scene
        scene=selected_scene(target)
        sources['v106_optimized']={'commit':current}
        specs['v106']=('v106_optimized',scene)
    pins = {'format':'metro2.integration.version-contracts','sources':sources,'modules':{},'shared_file_owners':{}}
    for id,(source,scene) in specs.items():
        pins['modules'][id] = {'source':source,'scene':'res://'+scene,'paths':['metro2/'+str(Path(scene).parent)],'requires':[],'status':'scoped_android_composition'}
    pins_path = target/'integration/version_contracts_tz90_2_1.json'
    save(pins_path,pins)
    bound = {}
    modules = {}
    for id,(source,scene) in specs.items():
        commit = sources[source]['commit']
        bound[id] = {'source_commit':commit,'source_path':'res://'+scene,'scene_path':'res://'+scene,'dependencies':[],
                     'source_kind':'mixed','package_path':'','platform_support':['web','android','desktop'],
                     'resource_status':'prepared_local','initialization_contract':'callback','loadable':True,
                     'source_tree_bindings':[],'service_dependencies':[]}
        modules[id] = {'version':commit,'source_commit':commit,'path_versions':{}}
    save(target/'integration/module_resource_bindings.json',{'format':'metro2.module-bindings/1',
         'pins_sha256':hashlib.sha256(pins_path.read_bytes()).hexdigest(),'modules':bound})
    save(target/'integration/route_assembly.json',{'format':'metro2.module-assembly/1','modules':modules,'packages':{},
         'module_packages':{},'directory_files':{},'shared_sources':{},'file_pins':{},
         'source_commits':{id:value['commit'] for id,value in sources.items()},
         'composition':{'integration':current,'native_interfaces':BASE,'petrovshchina_connector_delta':PETROV,
                        'station_geometry_preserved':True,'coordinate_status':'PROJECT_PENDING_DEVICE_REVIEW',
                        'build_profile':PROFILE.get('id','full_android'),
                        'compatible_source_pins':PROFILE.get('sources',{})}})

def prepare_route_speech(target, repository):
    """Reuse the existing frame-accurate preparer for segmented recordings only."""
    android_path = target/'audio/data/android_route_catalog.json'
    route = json.loads(android_path.read_text())
    segmented = [item for item in route['assets'] if item.get('playback_segments')]
    if not segmented:
        return
    full_path = target/'audio/data/audio_catalog.json'
    original = full_path.read_bytes()
    sys.path.insert(0,str(repository/'metro2/tools/automated_deploy'))
    from static_world.prepare import prepare_speech
    try:
        save(full_path,{'assets':segmented})
        prepare_speech(target,target,'v106',[])
        prepared = json.loads(full_path.read_text())
    finally:
        full_path.write_bytes(original)
    by_id = {item['event_id']:item for item in prepared['assets']}
    for path in (android_path,full_path):
        catalog = json.loads(path.read_text())
        catalog['assets'] = [by_id.get(item['event_id'],item) for item in catalog['assets']]
        save(path,catalog)


def finalize():
    require(os.environ.get('GITHUB_ACTIONS')=='true','CI_ONLY_ROUTE_FINALIZE')
    prepare_route_speech(TARGET,REPO)
    path = TARGET/'modules/line/prebuilt/tunnels.json'
    document = json.loads(path.read_text())
    require(document.get('base') and document.get('spans'),'NATIVE_TUNNEL_PREPARATION_EMPTY')
    folder = REPO/'build/android/tunnel-source'
    embedded = {}
    for span in document['spans'].values():
        for archive in span.get('archives',[]):
            name = archive['file']
            source = folder/name
            require(source.name==name and source.is_file(),'NATIVE_TUNNEL_ARCHIVE_MISSING: '+str(source))
            if name not in embedded:
                hasher = hashlib.sha256()
                with source.open('rb') as stream:
                    for block in iter(lambda: stream.read(1024 * 1024), b''):
                        hasher.update(block)
                digest = hasher.hexdigest()
                require(digest==archive['sha256'],'NATIVE_TUNNEL_ARCHIVE_HASH_CONFLICT: '+name)
                shutil.copyfile(source,path.parent/name)
                embedded[name] = digest
            require(embedded[name]==archive['sha256'],'NATIVE_TUNNEL_ARCHIVE_IDENTITY_CONFLICT: '+name)
            archive['embedded_path'] = 'res://modules/line/prebuilt/'+name
    document['native_archive_contract'] = 1
    document['native_archive_count'] = len(embedded)
    save(path,document)
    if PROFILE:
        from station_conversion import prepared_scene
        for station_id in PROFILE['station_module_ids']:
            require(prepared_scene(TARGET,station_id),'REQUIRED_PREPARED_STATION_MISSING: '+station_id)
    make_registry(TARGET,native_stage=True)
    print('TZ96_NATIVE_ROUTE_RESOURCES_READY: local archives; no HTTP/gameplay launch')

if __name__=='__main__':
    require(sys.argv[1:] == ['finalize'],'Use stage_route from the existing stage.py')
    finalize()

