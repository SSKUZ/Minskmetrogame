"""Independent CI requests/cache receipts for the existing station compiler."""
from pathlib import Path
import hashlib
import json
import os
import re
import shutil

VERSION = '1.0.0'
DIRECTORY = 'generated/stations/mihalovo' # Existing callers keep their default.

def stage(repository, target, modules=None):
    modules = list(modules or ['mihalovo'])
    source = repository/'metro2/tools/station_converter'
    shutil.copytree(source, target/'tools/station_converter', dirs_exist_ok=True)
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

def prepared_scene(target, module_id='mihalovo'):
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

