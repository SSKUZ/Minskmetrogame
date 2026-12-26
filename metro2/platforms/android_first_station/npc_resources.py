"""Pinned NPC source/dependency staging; no actor or scene execution."""
import json
import re
import subprocess
from pathlib import Path, PurePosixPath

COMMIT = 'ff786cb13c5fceb5f7b7aff898b68650bedbdc9d'

def stage(target, repository):
    def git(*args):
        return subprocess.check_output(['git','-C',str(repository),*args])
    git('fetch','--quiet','--filter=blob:none','--depth=1','origin',COMMIT)
    def raw(path):
        return git('show',COMMIT+':metro2/'+path)
    def copy(path):
        out = target/path
        out.parent.mkdir(parents=True,exist_ok=True)
        try:
            payload = raw(path)
        except subprocess.CalledProcessError:
            manifest_path = str(PurePosixPath(path).parent/'parts/manifest.json')
            manifest = json.loads(raw(manifest_path))
            if manifest['filename'] != PurePosixPath(path).name: raise RuntimeError('NPC_PART_TARGET_MISMATCH')
            import hashlib
            payload = bytearray()
            for item in manifest['parts']:
                part = raw(str(PurePosixPath(manifest_path).parent/item['name']))
                if len(part)!=item['size'] or hashlib.sha256(part).hexdigest()!=item['sha256']:
                    raise RuntimeError('NPC_PART_HASH_MISMATCH')
                payload.extend(part)
            if hashlib.sha256(payload).hexdigest()!=manifest['sha256']: raise RuntimeError('NPC_MODEL_HASH_MISMATCH')
        out.write_bytes(payload)
        return out
    # Retain the train's existing door/seat adapter. Other NPC controllers and
    # original models come together from the accepted independent publication.
    scripts = ['passenger_agent','passenger_animation','passenger_behaviour',
        'passenger_spawner','passenger_manager','passenger_navigation',
        'station_duty_service','station_duty_officer','station_duty_routes']
    pending = ['scripts/passengers/'+name+'.gd' for name in scripts]
    pending += ['assets/passengers/manifest.json',
        'modules/passenger_npc_viewer/npc_registry.json',
        'modules/passenger_npc_viewer/pilotka.gd',
        'modules/core_gameplay/game_session_manager.gd']
    registry = json.loads(raw('modules/passenger_npc_viewer/npc_registry.json'))
    pending += [entry['resource'][6:] for entry in registry['entries']]
    pending += re.findall(r'res://(assets/passengers/[^"]+)',raw('scripts/passengers/passenger_spawner.gd').decode())
    copied = set()
    forced = set(pending)
    while pending:
        path = pending.pop()
        if path in copied: continue
        if not path.startswith(('scripts/passengers/','assets/passengers/','modules/passenger_npc_viewer/','modules/core_gameplay/')): continue
        if '..' in PurePosixPath(path).parts: raise RuntimeError('NPC_DEPENDENCY_PATH_INVALID')
        copied.add(path)
        out = target/path
        if path in forced or not out.is_file(): out = copy(path)
        if out.suffix in ('.gd','.tscn','.tres','.gdshader'):
            for ref in re.findall(r'res://[A-Za-z0-9_./-]+',out.read_text()):
                name=ref[6:]
                if name.endswith('/') or '%' in name: continue
                pending.append(name)
        elif out.suffix=='.glb':
            import struct, posixpath
            data=out.read_bytes()
            info=json.loads(data[20:20+struct.unpack_from('<I',data,12)[0]])
            for item in info.get('images',[])+info.get('buffers',[]):
                uri=item.get('uri','')
                if uri and not uri.startswith('data:'):
                    pending.append(posixpath.normpath(posixpath.join(str(PurePosixPath(path).parent),uri)))
    # Apply the targeted boarding correction to the resource actually used by
    # the pinned passenger manager; retain every other accepted NPC dependency.
    for name in ('passenger_boarding','passenger_navigation','passenger_animation','passenger_agent','passenger_behaviour','passenger_spawner','station_duty_officer'):
        (target/f'scripts/passengers/{name}.gd').write_bytes(
            git('show',f'HEAD:metro2/scripts/passengers/{name}.gd'))
    # JSON files are runtime data, not preload statements.
    copy('modules/core_gameplay/rules.json')
    copy('assets/passengers/station_duty_officer/model.json')
    copy('modules/passenger_npc_viewer/pilotka_mesh.json')
    spawner=target/'scripts/passengers/passenger_spawner.gd'
    text=spawner.read_text()
    old='    var variants: Array=_variants'
    extra=[{'file':entry['resource'].removeprefix('res://assets/passengers/')}
           for entry in registry['entries'] if entry['role'] in ('passenger','worker')]
    text=text.replace('    var variants: Array=_variants',
        '    if _variants.size()==12:\n        _variants.append_array('+json.dumps(extra)+')\n    var variants: Array=_variants',1)
    text=text.replace('preload("res://scripts/passengers/passenger_agent.gd")',
        'preload("res://platforms/android_first_station/route_npc_agent.gd")',1)
    spawner.write_text(text)
    behaviour = target/'scripts/passengers/passenger_behaviour.gd'
    text = behaviour.read_text()
    text = text.replace('mesh.find_blend_shape_by_name("PhoneGrip"),activity_blend)',
        'mesh.find_blend_shape_by_name("PhoneGrip"),activity_blend*(.97+.03*sin(age*2.2+phase)))',1)
    behaviour.write_text(text)
    (target/'platforms/android_first_station/npc_source.json').write_text(json.dumps({
        'commit':COMMIT,'integration_overrides':['scripts/passengers/passenger_boarding.gd','scripts/passengers/passenger_navigation.gd','scripts/passengers/passenger_animation.gd','scripts/passengers/passenger_agent.gd','scripts/passengers/passenger_behaviour.gd','scripts/passengers/passenger_spawner.gd','scripts/passengers/station_duty_officer.gd'],'registered_individuals':[entry['id'] for entry in registry['entries']],
        'source_files':sorted(copied)},indent=2)+'\n')

