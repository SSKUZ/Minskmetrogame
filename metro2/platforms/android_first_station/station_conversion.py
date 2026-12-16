"""CI staging/cache identity for the standalone station resource compiler."""
from pathlib import Path
import hashlib
import json
import os
import re
import shutil

VERSION = '1.0.0'
DIRECTORY = 'generated/stations/mihalovo'

def stage(repository, target):
    source = repository/'metro2/tools/station_converter'
    shutil.copytree(source, target/'tools/station_converter', dirs_exist_ok=True)
    # A saved PackedScene retains this script as an external dependency.
    # Runtime code must not live under tools/*, excluded by Android export.
    runtime = repository/'metro2/integration/prepared_station.gd'
    runtime_target = target/'integration/prepared_station.gd'
    runtime_target.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(runtime, runtime_target)
    # The source constructor is unchanged in Git; only its staged Android copy
    # skips construction when loading a saved resource. The live clock code,
    # including ConfigFile departure state, remains in service.
    path = target/'modules/stations/mihalovo/station_infrastructure.gd'
    text = path.read_text()
    old = 'func _ready() -> void:\n    _contact_rails()'
    assert text.count(old)==1, 'PREPARED_INFRASTRUCTURE_SOURCE_CONFLICT'
    text = text.replace(old, 'func _ready() -> void:\n    if not get_meta("metro_prepared_static",false): _contact_rails()', 1)
    old = '    for track in range(2):\n        # Internal track 1 runs -Z, track 2 +Z: only their respective head portals have clocks.\n        _clock(track,track)'
    assert text.count(old)==1, 'PREPARED_CLOCK_SOURCE_CONFLICT'
    text = text.replace(old, '    if not get_meta("metro_prepared_static",false):\n        for track in range(2):\n            _clock(track,track)', 1)
    path.write_text(text)
    # Only this station is requested; other stations retain their native path.
    pending = set((target/'modules/stations/mihalovo').rglob('*'))
    pending.update((target/'tools/station_converter').rglob('*'))
    pending.add(runtime_target) # Script changes invalidate old scene dependencies.
    pending.update(target/name for name in ['modules/gameplay/walk_lite.gd',
        'modules/gameplay/station_seating.gd','modules/gameplay/gameplay_rules.json',
        'modules/line/build_budget.gd'])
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
        # Include source .import options; they affect geometry and materials.
        name = path.relative_to(target).as_posix()
        digest = hashlib.sha256(path.read_bytes()).hexdigest()
        hasher.update((name+'\0'+digest+'\n').encode())
        evidence[name] = digest
    key = hasher.hexdigest()
    request = {'schema':1,'module_id':'mihalovo','version':VERSION,'source_key':key,
        'config':'res://tools/station_converter/mihalovo.json','inputs':evidence}
    (target/'station_conversion.json').write_text(json.dumps(request,indent=2)+'\n')
    output = os.environ.get('GITHUB_OUTPUT')
    if output:
        with open(output,'a') as stream: stream.write('station_key='+key+'\n')
    return key

def prepared_scene(target):
    request = json.loads((target/'station_conversion.json').read_text())
    folder = target/DIRECTORY
    receipt_path = folder/'receipt.json'
    if not receipt_path.is_file(): return None
    try:
        receipt = json.loads(receipt_path.read_text())
        if receipt.get('source_key')!=request['source_key'] or receipt.get('version')!=VERSION: return None
        if receipt.get('module_id')!='mihalovo' or receipt.get('source_commit')!='367a94e63d8dff40529e59df90caa284d37dbca6': return None
        names = {'android.scn','portable_source.scn','portable.json'}
        if set(receipt.get('files',{}))!=names: return None
        for name,digest in receipt['files'].items():
            if hashlib.sha256((folder/name).read_bytes()).hexdigest()!=digest: return None
        return DIRECTORY+'/android.scn'
    except (OSError,ValueError,KeyError):
        return None
