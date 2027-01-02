"""CI-only staging of pinned menu, Malinovka and the existing walking surface."""
from pathlib import Path
import hashlib
import json
import os
import shutil
import sys

REPO = Path(__file__).resolve().parents[3]
TARGET = REPO / 'build/tz92'
CONFIG = json.loads((Path(__file__).parent / 'contract.json').read_text())

def require(value, message):
    if not value:
        raise RuntimeError(message)

def copy(path, source_root):
    source = REPO / source_root / 'metro2' / path
    require(source.is_file(), 'REQUIRED_SOURCE_MISSING: '+str(source))
    target = TARGET / path
    target.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(source, target)

def stage():
    require(os.environ.get('GITHUB_ACTIONS') == 'true', 'CI_ONLY')
    require(not TARGET.exists(), 'STAGE_ALREADY_EXISTS')
    TARGET.mkdir(parents=True)
    source = REPO / 'menu-source/metro2/modules/startup_main_menu'
    shutil.copytree(source, TARGET / 'modules/startup_main_menu', ignore=shutil.ignore_patterns('source','*.md','.godot'))
    station = REPO / 'station-source/metro2/modules/stations/malinovka'
    exclusions = json.loads((station / 'pack_exclusions.json').read_text())
    require(exclusions.get('schema') == 1 and exclusions.get('module') == 'malinovka', 'TZ76_1_POLICY_INVALID')
    excluded = set(exclusions['sources'])
    for value in excluded:
        require(value.startswith('art/') and '..' not in Path(value).parts and (station/value).is_file(), 'TZ76_1_EXCLUSION_INVALID: '+value)
    def ignore(parent, names):
        base = Path(parent).relative_to(station)
        def skipped(name):
            relative = str(base/name)
            original = relative.removesuffix('.import').removesuffix('.remap')
            return relative in excluded or original in excluded or name.endswith(('.md','.py')) or name in ['.git','.godot']
        return [n for n in names if skipped(n)]
    shutil.copytree(station, TARGET / 'modules/stations/malinovka', ignore=ignore)
    # Independent existing Petrovshchina station: preserve its authored module.
    # Pin the complete later authored station, not the stale Android snapshot.
    petrov_commit = 'fedacc8322c0aff44799dfe449d090166f75afd2'
    import subprocess
    subprocess.check_call(['git', '-C', str(REPO), 'fetch', '--quiet',
                           '--filter=blob:none', '--depth=1', 'origin', petrov_commit])
    station_prefix = 'metro2/modules/stations/petrovshchina/'
    names = subprocess.check_output(['git', '-C', str(REPO), 'ls-tree', '-r',
                                     '--name-only', petrov_commit, '--', station_prefix]).decode().splitlines()
    require(any(name == station_prefix+'petrovshchina.tscn' for name in names),
            'PETROVSHCHINA_PINNED_SCENE_MISSING')
    for name in names:
        relative = Path(name[len(station_prefix):])
        if relative.suffix in ('.md', '.py') or '.godot' in relative.parts:
            continue
        dest = TARGET / 'modules/stations/petrovshchina' / relative
        dest.parent.mkdir(parents=True, exist_ok=True)
        dest.write_bytes(subprocess.check_output(['git', '-C', str(REPO),
                                                   'show', petrov_commit+':'+name]))
    # Station Base connection datums: derive directly from each authored scene.
    # No fabricated interstation distance, tunnel offset or replacement adapter.
    import re
    connector_manifest = {'schema': 1, 'units': 'metres', 'stations': {}}
    # New stations are staged by their pinned native modules in stage_route;
    # their socket contract, rather than a legacy scene marker, is authoritative.
    for station_id in ('malinovka', 'petrovshchina'):
        scene_path = TARGET / 'modules/stations' / station_id / (station_id + '.tscn')
        authored_scene = scene_path.read_text()
        sockets = {}
        for socket in ('Entry', 'Exit', 'Track2Entry', 'Track2Exit'):
            pattern = (r'\[node name="' + socket +
                       r'" type="Marker3D" parent="Connections"\]\s*position = Vector3\(([^)]+)\)')
            match = re.search(pattern, authored_scene)
            require(match is not None, 'STATION_BASE_SOCKET_MISSING: ' + station_id + '/' + socket)
            coords = [float(value.strip()) for value in match.group(1).split(',')]
            require(len(coords) == 3, 'STATION_BASE_SOCKET_COORDINATES_INVALID: ' + station_id)
            sockets[socket] = coords
        require(sockets['Entry'][0] == sockets['Exit'][0],
                'STATION_BASE_TRACK1_SOCKET_MISMATCH: ' + station_id)
        connector_manifest['stations'][station_id] = sockets
    connector_path = TARGET / 'native_station_connections.json'
    connector_path.parent.mkdir(parents=True, exist_ok=True)
    connector_path.write_text(json.dumps(connector_manifest, ensure_ascii=False, indent=2) + '\n')
    # TZ93: Android-only first-track stop and mirror; the pinned source station
    # and its second track, exit stairs, tunnel mouths and platform stay intact.
    staged_station = TARGET / 'modules/stations/malinovka/malinovka.gd'
    # Use the current station-local vestibule edit over the pinned asset tree.
    source_text = subprocess.check_output(['git','-C',str(REPO),'show',
        'HEAD:metro2/modules/stations/malinovka/malinovka.gd']).decode()
    changes = {
        'return ZA+2.10 if side>0.0 else ZB-2.10':
            'return ZA+10.40 if side>0.0 else ZB-2.10',
        'root.position.z=ZA+1.0 if side>0.0 else ZB-1.0':
            'root.position.z=ZA+9.30 if side>0.0 else ZB-1.0',
    }
    for old, new in changes.items():
        require(source_text.count(old) == 1, 'TZ93_STATION_SOURCE_CONFLICT: '+old)
        source_text = source_text.replace(old, new, 1)
    staged_station.write_text(source_text)
    for path in ['modules/gameplay/player_controller.gd','modules/gameplay/world_geometry.gd',
                 'modules/gameplay/walk_lite.gd','modules/gameplay/station_seating.gd',
                 'modules/gameplay/gameplay_rules.json','modules/line/build_budget.gd',
                 'scripts/passengers/passenger_navigation.gd','viewers/inspection_camera.gd','viewers/flight_joystick.gd']:
        copy(path, 'walking-source')
    # Android-only walking speed: preserve the published gameplay module.
    gameplay_rules = TARGET / 'modules/gameplay/gameplay_rules.json'
    gameplay_data = json.loads(gameplay_rules.read_text())
    walking_rules = gameplay_data['walking']
    require(isinstance(walking_rules.get('speed'), (int, float)) and walking_rules['speed'] > 0,
            'ANDROID_WALK_SPEED_SOURCE_INVALID')
    walking_rules['speed'] = round(float(walking_rules['speed']) * 1.5, 6)
    walking_rules['collision_policy']['intercar_passage'] = True
    gameplay_rules.write_text(json.dumps(gameplay_data, ensure_ascii=False, indent=2) + '\n')
    copy('integration/safe_spawn_validator.gd','.')
    from train_resources import stage_train
    stage_train(TARGET, REPO)
    # Android-only warning placement fix. Preserve every other pinned V106 asset.
    warning_path = 'scripts/v106_warning_stickers.gd'
    source_warning = REPO / 'metro2' / warning_path
    staged_warning = TARGET / warning_path
    require(source_warning.is_file() and staged_warning.is_file(),
            'TZ95_WARNING_SOURCE_MISSING')
    require('outer_face + SURFACE_OFFSET' in source_warning.read_text(),
            'TZ95_WARNING_FIX_NOT_PRESENT')
    shutil.copyfile(source_warning, staged_warning)
    # TZ95: keep the complete published finish recipe from the pinned V106\n    # dependency closure; do not overwrite it with an older branch snapshot.\n    # One-second slideshow, Android-only; never modify the approved Web menu.
    presentation = TARGET / 'modules/startup_main_menu/loading/presentation.json'
    slides = json.loads(presentation.read_text())
    require(len(slides.get('slides', [])) == 10 and slides.get('slide_seconds') == 3.0,
            'TZ94_LOADING_PRESENTATION_CONFLICT')
    slides['slide_seconds'] = 1.0
    slides['crossfade_seconds'] = 0.18
    presentation.write_text(json.dumps(slides, ensure_ascii=False, indent=2)+'\n')
    shutil.copytree(Path(__file__).parent, TARGET / 'platforms/android_first_station', ignore=shutil.ignore_patterns('*.py','diagnostic_android'))
    from route_resources import stage_route
    stage_route(TARGET, REPO)
    # Preserve the pinned Goodmix artwork and mounts; compute bounds car-locally.
    goodmix = TARGET / 'scripts/depot/goodmix_restore.gd'
    old = 'car.global_transform.affine_inverse()*original.global_transform*original.get_aabb()'
    text = goodmix.read_text()
    require(text.count(old) == 1, 'GOODMIX_SOURCE_CONFLICT')
    text = text.replace(old, '_car_local_pose(car, original)*original.get_aabb()')
    text += '\nstatic func _car_local_pose(car: Node3D, original: Node3D) -> Transform3D:\n    var pose := Transform3D.IDENTITY\n    var current: Node = original\n    while current != car:\n        if current is Node3D: pose = current.transform * pose\n        current = current.get_parent()\n    return pose\n'
    goodmix.write_text(text)
    player_source = TARGET/'modules/gameplay/player_controller.gd'
    text = player_source.read_text()
    text = text.replace('collision_mask=Geometry.WORLD|Geometry.TRAIN|Geometry.ELECTRIC',
        'collision_mask=Geometry.WORLD|Geometry.TRAIN|Geometry.ELECTRIC|(1<<21)',1)
    text = text.replace('        if object!=null and object.has_meta("metro_electric"):',
        '        _mini_npc_contact(object)\n        if object!=null and object.has_meta("metro_electric"):',1)
    text += '''
func _mini_npc_contact(object: Object) -> void:
    if object==null or not object.has_meta("metro_npc_agent"): return
    var reference: WeakRef=object.get_meta("metro_npc_agent")
    var person: Node3D=reference.get_ref() as Node3D
    var crowd: Node=get_tree().get_first_node_in_group("mini_route_passengers")
    if is_instance_valid(crowd) and is_instance_valid(person): crowd.bump(person,self)
'''
    text=text.replace('        if move_and_collide(motion)!=null:\n            _climb.clear()',
        '        var contact: KinematicCollision3D=move_and_collide(motion)\n        if contact!=null:\n            _mini_npc_contact(contact.get_collider())\n            _climb.clear()',1)
    player_source.write_text(text)
    profile_path = os.environ.get('METRO_BUILD_PROFILE')
    profile = json.loads(Path(profile_path).read_text()) if profile_path else {}
    if profile:
        contract_path = TARGET/'platforms/android_first_station/contract.json'
        contract = json.loads(contract_path.read_text())
        contract['build_profile'] = profile
        contract_path.write_text(json.dumps(contract,ensure_ascii=False,indent=2)+'\n')
        # Filter the existing menu's data/cards and their source photographs only.
        # All ten loading images, shared artwork, music and animations remain.
        menu_root = TARGET/'modules/startup_main_menu'
        menu_path = menu_root/'data/menu.json'
        menu = json.loads(menu_path.read_text())
        menu['stations'] = [item for item in menu['stations'] if item['id'] in profile['station_module_ids']]
        menu['depots'] = [item for item in menu['depots'] if item['id'] in ('malinovka','depot_malinovka')]
        require(len(menu['stations']) == len(profile['station_module_ids']) and len(menu['depots']) == 1,'MINI_ROUTE_MENU_SELECTION_INVALID')
        menu_path.write_text(json.dumps(menu,ensure_ascii=False,indent=2)+'\n')
        credits_path = menu_root/'images/sources.json'
        credits = json.loads(credits_path.read_text())
        keep_ids = {item['image'] for section in ('modes','stations','depots') for item in menu[section]} | {'train'}
        kept = [item for item in credits if item['id'] in keep_ids]
        keep_paths = {item.get('path','') for item in kept}
        loading_text = (menu_root/'loading/presentation.json').read_text()
        for item in credits:
            path = item.get('path','')
            if item['id'] in keep_ids or path in keep_paths or path in loading_text: continue
            if path.startswith('res://modules/startup_main_menu/images/'):
                (TARGET/path[6:]).unlink(missing_ok=True)
        credits_path.write_text(json.dumps(kept,ensure_ascii=False,indent=2)+'\n')
    # Normalize only known Godot 4.3-incompatible nested vec2 ternaries
    # in the actual staged Android resource tree, never in authored modules.
    # Log the exact staged paths so CI diagnostics identify the real inputs.
    nested_uv = {
        'vec2 uv=abs(n.y)>0.55?p.xz:(abs(n.x)>0.55?p.zy:p.xy);':
            'vec2 uv=p.xy; if (abs(n.y)>0.55) { uv=p.xz; } else if (abs(n.x)>0.55) { uv=p.zy; }',
        'vec2 q=axis_normal.z>0.6?p.xy:(axis_normal.x>0.6?p.zy:p.xz);':
            'vec2 q=p.xz; if (axis_normal.z>0.6) { q=p.xy; } else if (axis_normal.x>0.6) { q=p.zy; }',
    }
    for shader_path in sorted(TARGET.rglob('*.gdshader')):
        shader_text = shader_path.read_text()
        for original, replacement in nested_uv.items():
            if original in shader_text:
                shader_text = shader_text.replace(original, replacement)
                print('TZ105_STAGED_SHADER_FIXED: '+str(shader_path.relative_to(TARGET)), flush=True)
        shader_path.write_text(shader_text) if shader_text != shader_path.read_text() else None
    art = TARGET / 'platforms/android_first_station/approved_splash.jpg'
    require(art.is_file() and hashlib.sha256(art.read_bytes()).hexdigest() == '28dbf81f85a24bb7aa97fd34c46dc27bd28a7c0f418772f54b51b8fb2181fe49','APPROVED_SPLASH_MISSING_OR_CHANGED')
    # Only this staged Android menu changes its canvas/safe-area boundary.
    script = TARGET / 'modules/startup_main_menu/startup_main_menu.gd'
    text = script.read_text()
    before = 'if OS.has_feature("android") and not OS.has_feature("web"):'
    require(text.count(before) == 1, 'MENU_LAYOUT_VERSION_CONFLICT')
    text = text.replace(before, 'if false: # TZ91: full canvas; adapter applies content-only safe insets',1)
    original_presentation = 'const Presentation = preload("res://modules/startup_main_menu/loading/presentation.gd")'
    require(text.count(original_presentation)==1, 'TZ100_PROGRESS_PRESENTATION_INTERFACE_CONFLICT')
    text = text.replace(original_presentation,
        'const Presentation = preload("res://platforms/android_first_station/loading_presentation.gd")',1)
    script.write_text(text)
    scene = TARGET / 'modules/startup_main_menu/startup_main_menu.tscn'
    text = scene.read_text()
    before = 'path="res://modules/startup_main_menu/startup_main_menu.gd"'
    require(text.count(before) == 1, 'MENU_SCENE_VERSION_CONFLICT')
    scene.write_text(text.replace(before, 'path="res://platforms/android_first_station/menu_adapter.gd"',1))
    # Validate direct resource paths; dynamic ART/audio directories retain their
    # approved module files. No module substitution or generated placeholder.
    require((TARGET / CONFIG['station_scene'][6:]).is_file(), 'MALINOVKA_SCENE_MISSING')
    preset = (REPO / 'metro2/platforms/android/export_presets.cfg').read_text()
    import re
    identity = profile['diagnostic_build']
    require(identity['package'] not in {identity['previous_package'],identity['previous_optimized_package'],
                identity['previous_11510_package'],identity['previous_11511_package']}
            and identity['version_code']==11512,
            'DIAGNOSTIC_PACKAGE_IDENTITY_CONFLICT')
    for key,value in {
        'version/code':str(identity['version_code']),
        'version/name':json.dumps(identity['version_name'],ensure_ascii=False),
        'package/unique_name':json.dumps(identity['package'],ensure_ascii=False),
        'package/name':json.dumps(identity['display_name'],ensure_ascii=False),
    }.items():
        pattern = rf'(?m)^{re.escape(key)}=.*$'
        preset,count = re.subn(pattern,lambda _match: key+'='+value,preset)
        require(count==1,'DIAGNOSTIC_EXPORT_PRESET_FIELD: '+key)
    preset = re.sub(r'launcher_icons/main_192x192="[^"]*"','launcher_icons/main_192x192="res://modules/startup_main_menu/art/metro_mark.svg"',preset)
    # The prepared station is referenced through JSON bindings only; Godot's
    # dependency scanner cannot discover that dynamic PackedScene path.
    # Explicitly package the compiled scene without its portable source/cache.
    preset = preset.replace('include_filter="*.json,*.pck,*.cfg,*.svg"',
                            'include_filter="*.json,*.bin,*.ogg,*.mp3,*.wav,generated/stations/*/android.scn,generated/stations/*/render.scn,generated/trains/*/prepared_train.tscn,generated/trains/*/prepared_consist.scn"')
    # Retain the full unmerged source in CI, not as a second station in APK.
    preset = re.sub(r'exclude_filter="([^"]*)"', lambda match:
        'exclude_filter="'+','.join(filter(None,[match.group(1),'generated/stations/*/portable_source.scn','generated/stations/*/portable.json','generated/stations/*/receipt.json','station_conversion.json','station_requests/*','tools/station_converter/prebuild.gd','tools/station_converter/mesh_compiler.gd','tools/station_converter/portable_data.gd','tools/station_converter/station_adapter.gd','tools/station_converter/stair_collisions.gd','tools/station_converter/oktyabrskaya_portable_render.gd','tools/station_converter/*.json']))+'"',preset)
    render_excluded = ['generated/stations/*/render_receipt.json']
    render_excluded += ['generated/stations/'+station+'/android.scn' for station in profile.get('render_stations',[])]
    preset = preset.replace('exclude_filter="','exclude_filter="'+','.join(render_excluded)+',',1)
    # Keep the packed runtime scripts exportable; the base tools/* exclusion
    # otherwise strips their dependencies from the optimized train scene.
    preset=preset.replace('tools/*,','',1)
    train_excluded=['generated/trains/*/portable_source.scn','generated/trains/*/portable_module.json',
        'generated/trains/*/summary.json','generated/trains/*/receipt.json',
        'train_conversion.json','train_runtime_selection.json',
        'platforms/android_first_station/train_conversion_adapter.gd',
        'platforms/android_first_station/train_optimizer_profile.json']
    train_excluded += ['tools/train_converter/'+name for name in (
        'prebuild.gd','compiler.gd','v106_adapter.gd','portable_data.gd',
        'resource_pool.gd','shader_adapter.gd','prepare.py','profile.json',
        'request_profile.json','README.md','loader.gd','packed_builder.gd','packed_geometry.gd',
        'plan.gd','runtime.gd')]
    preset=preset.replace('exclude_filter="','exclude_filter="'+','.join(train_excluded)+',',1)
    preset = preset.replace('gradle_build/use_gradle_build=false','gradle_build/use_gradle_build=true')
    preset = preset.replace('[preset.0.options]', '[preset.0.options]\n\nplugins/MetroReport=true',1)
    preset = preset.replace('exclude_filter="','exclude_filter="android/*,',1)
    (TARGET/'export_presets.cfg').write_text(preset)
    (TARGET/'project.godot').write_text('''config_version=5
[application]
config/name="__DIAGNOSTIC_APP_NAME__"
config/icon="res://modules/startup_main_menu/art/metro_mark.svg"
run/main_scene="res://platforms/android_first_station/main.tscn"
run/max_fps=60
config/features=PackedStringArray("4.3", "GL Compatibility")
boot_splash/show_image=false
boot_splash/bg_color=Color(0,0,0,1)
config/quit_on_go_back=false
[autoload]
MetroTrace="*res://platforms/android_first_station/diagnostics.gd"
[display]
window/size/viewport_width=1280
window/size/viewport_height=720
window/handheld/orientation=0
window/stretch/mode="canvas_items"
window/stretch/aspect="expand"
[input_devices]
pointing/emulate_mouse_from_touch=true
pointing/emulate_touch_from_mouse=false
[rendering]
renderer/rendering_method="gl_compatibility"
renderer/rendering_method.mobile="gl_compatibility"
textures/vram_compression/import_etc2_astc=true
textures/vram_compression/import_s3tc_bptc=true
environment/defaults/default_clear_color=Color(0,0,0,1)
'''.replace('__DIAGNOSTIC_APP_NAME__',identity['display_name']))
    print('TZ108_STAGED: Mini Route profile; three independent stations; native V106 CAB_A/CAB_B; existing passenger service',flush=True)

if __name__ == '__main__':
    try: stage()
    except Exception as error:
        print('TZ92_STAGING_ERROR: '+str(error),file=sys.stderr,flush=True)
        raise




