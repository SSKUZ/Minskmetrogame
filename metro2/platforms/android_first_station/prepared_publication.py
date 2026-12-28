"""Package two prepared station deltas through the existing guarded publisher."""
from pathlib import Path
import hashlib
import json
import os
import re
import sys
import subprocess

REPO = Path(__file__).resolve().parents[3]
TARGET = REPO/'build/tz92'
sys.path.insert(0,str(REPO/'metro2/tools/automated_deploy'))
import deploy
from pages_content import world_files

def main():
    if os.environ.get('GITHUB_ACTIONS') != 'true': raise RuntimeError('CI_ONLY')
    profile = json.loads(Path(os.environ['METRO_BUILD_PROFILE']).read_text())
    ref = deploy.fetch_pages()
    manifest = deploy.published(ref,'module-packs.json')
    state = deploy.published(ref,deploy.POLICY['state_file'])
    modules = {}
    selected = list(dict.fromkeys(profile['convert_stations']+profile.get('web_render_stations',[])))
    if not set(profile.get('web_render_stations',[]))<=set(profile.get('render_stations',[])):
        raise RuntimeError('WEB_RENDER_STATION_NOT_PREPARED')
    for key in selected:
        # These are independently pinned module sources, not assumed ancestors
        # of the Android integration branch. Match the exact previously accepted
        # publication, and retain publish()'s atomic expected-version/dependency
        # guards. Any newer publication is a conflict, never overwritten.
        baseline = profile['publication_baselines'][key]
        current = state['modules'][key]
        if (current['source_commit'] != baseline['source_commit'] or
            current['pack_sha256'] != baseline['pack_sha256'] or
            manifest['packs'][key]['sha256'] != baseline['pack_sha256']):
            raise RuntimeError('PREPARED_PUBLICATION_MOVED: '+key)
        from station_conversion import prepared_scene
        scene = prepared_scene(TARGET,key)
        if not scene: raise RuntimeError('PREPARED_PUBLICATION_SCENE_MISSING: '+key)
        receipt = json.loads((TARGET/'generated/stations'/key/'receipt.json').read_text())
        if receipt['source_commit'] != profile['sources'][key]:
            raise RuntimeError('PREPARED_PUBLICATION_SOURCE_CONFLICT: '+key)
        # Keep the existing catalogue entry/path. Its whole root is the saved
        # scene, never a second procedural station or a static wrapper child.
        original = TARGET/f'modules/stations/{key}/{key}.tscn'
        original.write_text('[gd_scene load_steps=2 format=3]\n\n'
            '[ext_resource type="PackedScene" path="res://'+scene+'" id="1"]\n\n'
            '[node name="'+key+'" instance=ExtResource("1")]\n')
        pending = [original, TARGET/scene, TARGET/'integration/prepared_station.gd']
        pending.extend((TARGET/f'modules/stations/{key}').rglob('*'))
        sources = set()
        while pending:
            path = pending.pop()
            if not path.is_file() or path.suffix in ('.uid','.import','.md','.py'): continue
            name = path.relative_to(TARGET).as_posix()
            if name in sources or '/prebuilt/' in name: continue
            if name.startswith('modules/stations/') and not name.startswith(f'modules/stations/{key}/'):
                raise RuntimeError('FOREIGN_STATION_IN_PREPARED_PACK: '+name)
            sources.add(name)
            if path.suffix in ('.gd','.tscn','.tres','.gdshader','.json'):
                for dependency in re.findall(r'res://[A-Za-z0-9_./-]+',path.read_text()):
                    p = TARGET/dependency[6:]
                    if p.is_file(): pending.append(p)
        bundle = deploy.CI/'bundles'/key
        bundle.mkdir(parents=True,exist_ok=True)
        control = {'mode':'pack','prepared_station':True,'destination':str(TARGET),
            'output':str(bundle/'module.pck'),'base_files':[],'sources':sorted(sources),
            'deleted':[],'foreign_files':[],'resources':str(bundle/'resources.json'),'boot':False}
        control_path = deploy.CI/(key+'-prepared-pack.json')
        deploy.write(control_path,control)
        log = REPO/'build/android'/f'{key}-module-pack.log'
        env = dict(os.environ,METRO_DEPLOY_CONTROL=str(control_path))
        with log.open('w') as stream:
            result = subprocess.run(['Godot_v4.3-stable_linux.x86_64','--headless',
                '--path',str(TARGET),'--script',str(REPO/'metro2/tools/automated_deploy/pack_module.gd')],
                env=env,stdout=stream,stderr=subprocess.STDOUT)
        output = log.read_text()
        if result.returncode or any(value in output for value in ('SCRIPT ERROR:','SHADER ERROR:','ERROR:')):
            raise RuntimeError(output)
        pack = bundle/'module.pck'
        digest = hashlib.sha256(pack.read_bytes()).hexdigest()
        size = pack.stat().st_size
        resources = json.loads((bundle/'resources.json').read_text())
        entry = {'file':key+'-'+digest[:20]+'.pck','sha256':digest,'bytes':size,
            'warmup':[], 'world_files':world_files(pack),
            'station_seating_schema':1,'prepared_station_schema':1,
            'prepared_source_key':receipt['source_key'],'station_source_commit':receipt['source_commit']}
        render_receipt = TARGET/'generated/stations'/key/'render_receipt.json'
        if key in profile.get('web_render_stations',[]):
            render = json.loads(render_receipt.read_text())
            entry['render_source_key'] = render['source_key']
            entry['render_converter_version'] = render['version']
        if size > 32*1024*1024:
            chunks = []
            with pack.open('rb') as stream:
                while True:
                    data = stream.read(deploy.POLICY['chunk_bytes'])
                    if not data: break
                    sha = hashlib.sha256(data).hexdigest()
                    name = key+'-part-'+sha[:20]+'.bin'
                    (bundle/name).write_bytes(data)
                    chunks.append({'file':name,'sha256':sha,'bytes':len(data)})
            entry['chunks'] = chunks
            pack.unlink()
        else:
            pack.rename(bundle/entry['file'])
        spec = {'id':key,'name':manifest.get('names',{}).get(key,key),
            'category':'station','scene':f'modules/stations/{key}/{key}.tscn',
            'dependencies':list(current.get('dependencies',[])),'build_dependencies':[],
            'expected':baseline['pack_sha256']}
        modules[key] = spec
        deploy.write(bundle/'entry.json',{'module':spec,'entry':entry,'source_commit':os.environ['GITHUB_SHA']})
    deploy.write(deploy.PLAN,{'active':True,'head':os.environ['GITHUB_SHA'],
        'branch':os.environ['GITHUB_REF_NAME'],'modules':modules,
        'pages_base':ref,'pack_versions':{key:item['sha256'] for key,item in manifest['packs'].items()}})
    deploy.publish()
    # Wrapper paths changed after the first resource receipt was written.
    # Refresh the existing loader hashes before the sole Android export.
    from route_resources import make_registry
    make_registry(TARGET)

if __name__ == '__main__': main()
