"""Independent CI requests/cache receipts for the existing station compiler."""
from pathlib import Path
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys

VERSION = '1.0.0'
RENDER_VERSION = '2.2.0'
PHYSICS_CONTRACT = 'walk-portal-v3'
PORTAL_BAKE = 'station-local-portals/1'
OCTOBER_PORTABLE_SHA256 = 'f361dc9a523a943dac1caeedd19835fd159b7dcdecf7b42f016bff3227a0a810'
OCTOBER_PORTABLE_RENDER = 'tools/station_converter/oktyabrskaya_portable_render.gd'
STAIR_BUILDER = 'tools/station_converter/stair_collisions.gd'
# This exact revision only changes how new stair bodies are attached. Rendering
# an already packed station never runs Stairs.apply, so its existing render is
# still reusable. Any later change to the builder gets its own cache key.
STAIR_NAME_FIX = '6447bcc1444f420b47e33de3856eb782179925644edbb7168822fc182e01ce26'
STAIR_RENDER_COMPATIBLE = 'eec4ded80915769228ef46f83c9681fc888e92ba59cfca95695c5e24c0550370'
PLATFORM = 'platforms/android_first_station/'
DIRECTORY = 'generated/stations/mihalovo' # Existing callers keep their default.

def stage(repository, target, modules=None):
    modules = list(modules or ['mihalovo'])
    source = repository/'metro2/tools/station_converter'
    shutil.copytree(source, target/'tools/station_converter', dirs_exist_ok=True)
    pool = 'tools/train_converter/resource_pool.gd'
    (target/pool).parent.mkdir(parents=True,exist_ok=True)
    shutil.copyfile(repository/'metro2'/pool,target/pool)
    runtime = repository/'metro2/integration/prepared_station.gd'
    runtime_target = target/'integration/prepared_station.gd'
    runtime_target.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(runtime, runtime_target)
    keys = {}
    for module_id in modules:
        config_path = target/'tools/station_converter'/f'{module_id}.json'
        config = json.loads(config_path.read_text())
        assert config['module_id'] == module_id, 'STATION_CONVERTER_CONFIG_CONFLICT'
        # Self-contained modules do not necessarily use the legacy infrastructure
        # script. Their retained runtime nodes are described in their own config.
        if config.get('legacy_infrastructure',True):
            path = target/f'modules/stations/{module_id}/station_infrastructure.gd'
            text = path.read_text()
            old = 'func _ready() -> void:\n    _contact_rails()'
            assert text.count(old)==1, 'PREPARED_INFRASTRUCTURE_SOURCE_CONFLICT: '+module_id
            text = text.replace(old, 'func _ready() -> void:\n    if not get_meta("metro_prepared_static",false): _contact_rails()', 1)
            if module_id == 'mihalovo':
                old = '    for track in range(2):\n        # Internal track 1 runs -Z, track 2 +Z: only their respective head portals have clocks.\n        _clock(track,track)'
                new = '    if not get_meta("metro_prepared_static",false):\n        for track in range(2):\n            _clock(track,track)'
            else:
                old = '    for track in range(2):\n        _clock(track,0 if track==0 else 1)'
                new = '    if not get_meta("metro_prepared_static",false):\n        for track in range(2):\n            _clock(track,0 if track==0 else 1)'
            assert text.count(old)==1, 'PREPARED_CLOCK_SOURCE_CONFLICT: '+module_id
            path.write_text(text.replace(old,new,1))
        if module_id == 'malinovka':
            song = target/'modules/stations/malinovka/column_birdsong.gd'
            text = song.read_text()
            old = 'func _ready() -> void:\n'
            assert text.count(old)==1, 'PREPARED_BIRDSONG_SOURCE_CONFLICT'
            if 'get_node_or_null("QuietRobinAtNearestCarvedColumn")' not in text:
                song.write_text(text.replace(old,old+'''    if get_meta("metro_prepared_static",false):
        _player=get_node("QuietRobinAtNearestCarvedColumn") as AudioStreamPlayer3D
        return
''',1))
        pending = set((target/f'modules/stations/{module_id}').rglob('*'))
        # Each station depends on shared compiler code and its own adapter/config,
        # never another station's config or generated output.
        pending.update(target/'tools/station_converter'/name for name in [
            'prebuild.gd','mesh_compiler.gd','portable_data.gd',
            'station_adapter.gd','stair_collisions.gd'])
        pending.add(config_path)
        pending.add(target/config['adapter'][6:])
        pending.add(runtime_target)
        pending.update(target/name for name in [
            'modules/gameplay/walk_lite.gd','modules/gameplay/station_seating.gd',
            'modules/gameplay/gameplay_rules.json','modules/line/build_budget.gd'])
        files = set()
        while pending:
            path = pending.pop()
            if path in files or not path.is_file() or '.godot' in path.parts: continue
            files.add(path)
            if path.suffix not in ('.gd','.tscn','.tres','.gdshader','.json'): continue
            for match in re.findall(r'res://[A-Za-z0-9_./-]+',path.read_text()):
                dependency = target/match[6:]
                if dependency.is_file() and dependency not in files: pending.add(dependency)
        hasher = hashlib.sha256()
        hasher.update(('Godot-4.3-station-converter-'+VERSION).encode())
        evidence = {}
        for path in sorted(files):
            if path.suffix in ('.uid','.pyc'): continue
            name = path.relative_to(target).as_posix()
            digest = hashlib.sha256(path.read_bytes()).hexdigest()
            hasher.update((name+'\0'+digest+'\n').encode())
            evidence[name] = digest
        key = hasher.hexdigest()
        request = {'schema':1,'module_id':module_id,'version':VERSION,'source_key':key,
            'config':'res://tools/station_converter/'+module_id+'.json','inputs':evidence}
        folder = target/'station_requests'
        folder.mkdir(exist_ok=True)
        (folder/f'{module_id}.json').write_text(json.dumps(request,indent=2)+'\n')
        keys[module_id] = key
    (target/'station_conversion.json').write_text(
        (target/'station_requests'/f'{modules[0]}.json').read_text())
    output = os.environ.get('GITHUB_OUTPUT')
    if output:
        with open(output,'a') as stream:
            for module_id,key in keys.items(): stream.write(module_id+'_key='+key+'\n')
            stream.write('station_key='+keys.get('mihalovo',keys[modules[0]])+'\n')
    return keys

def _base_scene(target, module_id='mihalovo'):
    request_path = target/'station_requests'/f'{module_id}.json'
    if not request_path.is_file(): request_path = target/'station_conversion.json'
    if not request_path.is_file(): return None
    request = json.loads(request_path.read_text())
    folder = target/'generated/stations'/module_id
    receipt_path = folder/'receipt.json'
    if not receipt_path.is_file(): return None
    try:
        config = json.loads((target/request['config'][6:]).read_text())
        receipt = json.loads(receipt_path.read_text())
        profile_file = target/'platforms/android_first_station/build_profile.json'
        profile = json.loads(profile_file.read_text()) if profile_file.is_file() else {}
        reused = profile.get('prepared_resources',{})
        # Immutable artifact selected from a confirmed source build. Its saved
        # input identity stays intact; new NPC/navigation code never rebuilds it.
        refresh = module_id in profile.get('convert_stations',[])+profile.get('patch_stations',[])
        if (not reused or refresh) and receipt.get('source_key')!=request['source_key']: return None
        if receipt.get('version')!=VERSION: return None
        if receipt.get('module_id')!=module_id or receipt.get('source_commit')!=config['source_commit']: return None
        names = {'android.scn','portable_source.scn','portable.json'}
        if set(receipt.get('files',{}))!=names: return None
        for name,digest in receipt['files'].items():
            if hashlib.sha256((folder/name).read_bytes()).hexdigest()!=digest: return None
        return f'generated/stations/{module_id}/android.scn'
    except (OSError,ValueError,KeyError):
        return None



def _render_profile(target):
    profile_path = target/PLATFORM/'build_profile.json'
    if profile_path.is_file():
        return json.loads(profile_path.read_text())
    path = os.environ.get('METRO_BUILD_PROFILE')
    return json.loads(Path(path).read_text()) if path else {}


def _digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def _base_render_request(target, module_id):
    profile = _render_profile(target)
    lock = json.loads((target/PLATFORM/'station_render_sources.json').read_text())
    if lock['schema']!=1 or lock['artifact']!=profile.get('prepared_resources'):
        raise RuntimeError('STATION_RENDER_ARCHIVE_CONFLICT')
    base = lock['stations'][module_id]
    source_id = 'mihalovo_assets' if module_id=='mihalovo' else module_id
    if profile['sources'].get(source_id)!=base['source_commit']:
        raise RuntimeError('STATION_RENDER_SOURCE_PIN_CONFLICT: '+module_id)
    for name,digest in base['construction_scripts'].items():
        if _digest(target/name)!=digest:
            raise RuntimeError('STATION_RENDER_REQUIRES_NEW_PORTABLE_BASE: '+name)
    folder = target/'generated/stations'/module_id
    receipt = json.loads((folder/'receipt.json').read_text())
    for name in ('module_id','source_commit','source_key','files'):
        if receipt.get(name)!=(module_id if name=='module_id' else base[name]):
            raise RuntimeError('STATION_RENDER_BASE_RECEIPT_CONFLICT: '+module_id)
    for name, digest in base['files'].items():
        if _digest(folder/name)!=digest:
            raise RuntimeError('STATION_RENDER_BASE_HASH_CONFLICT: '+module_id+'/'+name)
    original = json.loads((target/'station_requests'/f'{module_id}.json').read_text())
    # The current station sources and renderer code are part of the render key.
    # Godot import sidecars may be rewritten by the mandatory editor import.
    inputs = {path:_digest(target/path) for path in original['inputs'] if not path.endswith('.import')}
    for path in ('integration/render_feed_budget.gd','integration/station_reflection.gd',
                 'tools/train_converter/resource_pool.gd','integration/unified_module_loader.gd',
                 PLATFORM+'route_world.gd',PLATFORM+'route_streamer.gd',
                 'scripts/passengers/passenger_navigation.gd','modules/line/route_layout.json',
                 'modules/tunnel_connector/metro_tunnel_connector.gd','modules/tunnel_connector/portal_geometry.gd',
                 'modules/stations/'+module_id+'/tunnel_connections.json'):
        inputs[path] = _digest(target/path)
    request = {'module_id':module_id,'version':RENDER_VERSION,'engine':'Godot 4.3 Compatibility',
               'baseline':base,'config':original['config'],'inputs':inputs,'physics_contract':PHYSICS_CONTRACT,
               'connector_portals':PORTAL_BAKE,
               'import_options':{path:digest for path,digest in original['inputs'].items() if path.endswith('.import')}}
    if module_id=='oktyabrskaya' and base['files']['portable_source.scn']==OCTOBER_PORTABLE_SHA256:
        inputs[OCTOBER_PORTABLE_RENDER] = _digest(target/OCTOBER_PORTABLE_RENDER)
        request['render_script'] = 'res://'+OCTOBER_PORTABLE_RENDER
    elif inputs.get(STAIR_BUILDER)==STAIR_NAME_FIX:
        inputs[STAIR_BUILDER] = STAIR_RENDER_COMPATIBLE
    request['source_key'] = hashlib.sha256(json.dumps(request,sort_keys=True).encode()).hexdigest()
    return request


def prepared_scene(target,module_id='mihalovo'):
    if module_id not in _render_profile(target).get('render_stations',[]):
        return _base_scene(target,module_id)
    folder = target/'generated/stations'/module_id
    try:
        request = json.loads((target/'station_requests'/f'{module_id}.render.json').read_text())
        receipt = json.loads((folder/'render_receipt.json').read_text())
        if (receipt.get('schema')!=1 or receipt.get('version')!=RENDER_VERSION
                or receipt.get('physics_contract')!=request['physics_contract']
                or receipt.get('source_key')!=request['source_key'] or receipt.get('module_id')!=module_id
                or receipt.get('source_commit')!=request['baseline']['source_commit']
                or receipt.get('base_source_key')!=request['baseline']['source_key']
                or receipt.get('connector_portals',{}).get('contract')!=request['connector_portals']
                or receipt.get('connector_portals',{}).get('source_key')!=request['source_key']
                or (module_id in ('mihalovo','ploshchad_lenina') and (not receipt.get('passenger_physics',{}).get('ready')
                    or receipt['passenger_physics'].get('source_key')!=request['source_key']
                    or receipt['passenger_physics'].get('contract')!=request['physics_contract']))
                or receipt.get('scene')!=f'res://generated/stations/{module_id}/render.scn'
                or receipt.get('files')!={'render.scn':_digest(folder/'render.scn')}):
            return None
        return f'generated/stations/{module_id}/render.scn'
    except (OSError,ValueError,KeyError):
        return None


def plan_render(target):
    if os.environ.get('GITHUB_ACTIONS')!='true':
        raise RuntimeError('STATION_RENDER_CI_ONLY')
    profile = _render_profile(target)
    stations = profile.get('render_stations',[])
    if (len(stations)!=len(set(stations)) or set(stations)!=set(profile['station_module_ids'])
            or set(stations).intersection(profile.get('convert_stations',[])+profile.get('patch_stations',[]))
            or profile['diagnostic_build']['station_physics_contract']!=PHYSICS_CONTRACT):
        raise RuntimeError('STATION_RENDER_PROFILE_CONFLICT')
    keys = {}
    for module_id in stations:
        request = _base_render_request(target,module_id)
        keys[module_id]=request['source_key']
        (target/f'station_requests/{module_id}.render.json').write_text(json.dumps(request,indent=2)+'\n')
    output = os.environ.get('GITHUB_OUTPUT')
    if output:
        key=hashlib.sha256(json.dumps(keys,sort_keys=True).encode()).hexdigest()
        with open(output,'a') as stream: stream.write('stations_key='+key+'\n')


def render_all(target, godot):
    if os.environ.get('GITHUB_ACTIONS')!='true':
        raise RuntimeError('STATION_RENDER_CI_ONLY')
    stations = _render_profile(target).get('render_stations',[])
    for module_id in stations:
        filename = f'station_requests/{module_id}.render.json'
        request = json.loads((target/filename).read_text())
        if request!=_base_render_request(target,module_id):
            raise RuntimeError('STATION_RENDER_INPUT_CHANGED: '+module_id)
        if prepared_scene(target,module_id): continue
        folder = target/'generated/stations'/module_id
        (folder/'render_receipt.json').unlink(missing_ok=True)
        print('STATION_RENDER_BEGIN: '+module_id,flush=True)
        script = request.get('render_script','res://tools/station_converter/prebuild.gd')
        run = subprocess.run([godot,'--verbose','--rendering-method','gl_compatibility','--audio-driver','Dummy',
                              '--path',str(target),'--script',script],
                             env=dict(os.environ,METRO_STATION_RENDER_REQUEST='res://'+filename),
                             stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
        print(run.stdout,flush=True)
        if run.returncode or re.search(r'SCRIPT ERROR:|SHADER ERROR:|ERROR:',run.stdout):
            raise RuntimeError('STATION_RENDER_ENGINE_ERROR: '+module_id)
        print('STATION_RENDER_END: '+module_id,flush=True)
        if not prepared_scene(target,module_id):
            raise RuntimeError('STATION_RENDER_RECEIPT_MISSING: '+module_id)


if __name__=='__main__':
    if len(sys.argv)==3 and sys.argv[1]=='plan':
        plan_render(Path(sys.argv[2]).resolve())
    elif len(sys.argv)==4 and sys.argv[1]=='render':
        render_all(Path(sys.argv[2]).resolve(),sys.argv[3])
    else:
        raise SystemExit('Use station_conversion.py plan <staged-project> or render <staged-project> <godot>')
