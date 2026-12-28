"""CI packaging of the published V106 dependency closure; never runs a scene."""
from pathlib import Path, PurePosixPath
import hashlib
import io
import json
import os
import re
import subprocess
import urllib.request
import zipfile

COMMIT = '5f38d0966e6a0f5efb87a7f120d6f3ef4164df20'
ARCHIVE = 'https://github.com/SSKUZ/Minskmetrogame/releases/download/metro2-build-archive/cab-r21-source-7a1ddfc6b07408340eab560904c11de42463b79f-1.zip'
ARCHIVE_SHA256 = '5cafe0c435faf9a1ad78e69732797225bdc6465853cf7df6f41dd2cc31eab4ae'
TEXT = {'.gd', '.tscn', '.tres', '.json', '.gdshader', '.cfg'}

def stage_train(target, repository):
    if os.environ.get('GITHUB_ACTIONS') != 'true':
        raise RuntimeError('CI_ONLY_V106_RESOURCES')
    contract = json.loads((Path(__file__).parent/'contract.json').read_text())
    if contract['train_commit'] != COMMIT:
        raise RuntimeError('V106_ANDROID_SOURCE_PIN_CONFLICT')
    source = repository / 'train-source'
    source.mkdir()
    def git(*args):
        return subprocess.check_output(['git', '-C', str(source), *args])
    git('init', '-q')
    git('remote', 'add', 'origin', 'https://github.com/SSKUZ/Minskmetrogame.git')
    git('fetch', '--quiet', '--filter=blob:none', '--depth=1', 'origin', COMMIT)
    names = set(git('ls-tree', '-r', '--name-only', COMMIT, '--', 'metro2').decode().splitlines())
    # Gameplay code overlays keep the original asset/finish closure pinned.
    # The same entry points are used by the standalone V106 and Android.
    code_overlays = {'scripts/v106_four_cars_preview.gd','scripts/depot/v106_route_placement.gd',
                     'modules/trains/v106/v106_train.gd'}
    done = set()
    pending = ['modules/trains/v106/v106_train.tscn', 'scripts/passengers/passenger_train_adapter.gd',
               'modules/passengers/v106_seats.json', 'assets/saloon_v46/',
               # Runtime FileAccess JSON and warning artwork are not preload dependencies.
               'modules/trains/v106/visual_finish.json',
               'assets/saloon_v49/mounts.json',
               'assets/v106_warning/v106_warning_caution.png',
               # TZ95: use the published train-only visual pipeline and its
               # transitive resources (including the original Goodmix JPEG).
               'scripts/depot/saloon_realism_v49.gd',
               'scripts/depot/goodmix_restore.gd']
    evidence = {}
    cab = None

    def raw(path):
        return git('show', COMMIT+':metro2/'+path)

    def restore(path):
        nonlocal cab
        if path.startswith('assets/cab_r21/') and path.endswith(('.glb', '.json', '.mp3')):
            if cab is None:
                # The exact native cab source archive already approved by TZ90.3.3.
                with urllib.request.urlopen(ARCHIVE, timeout=120) as response:
                    payload = response.read(8666336)
                if len(payload) != 8666335 or hashlib.sha256(payload).hexdigest() != ARCHIVE_SHA256:
                    raise RuntimeError('V106_CAB_ARCHIVE_HASH_CONFLICT')
                cab = zipfile.ZipFile(io.BytesIO(payload))
                recipe = json.loads(cab.read('assets/cab_r21/cab_r21.json'))
                if recipe.get('entry_version') != 'cab-r2.1' or recipe.get('source_commit') != 'aef6e01a10c9750582c93697536b3e56a62ac3f2':
                    raise RuntimeError('V106_CAB_RECIPE_VERSION_CONFLICT')
                if hashlib.sha256(cab.read('assets/cab_r21/cab_r21.glb')).hexdigest() != recipe['glb_sha256']:
                    raise RuntimeError('V106_CAB_GEOMETRY_HASH_CONFLICT')
            return cab.read(path)
        manifest_path = str(PurePosixPath(path).parent / 'parts/manifest.json')
        if 'metro2/'+manifest_path not in names:
            raise RuntimeError('V106_REQUIRED_RESOURCE_MISSING: '+path+' @ '+COMMIT)
        manifest = json.loads(raw(manifest_path))
        if manifest['filename'] != PurePosixPath(path).name:
            raise RuntimeError('V106_MODEL_MANIFEST_TARGET_CONFLICT: '+path)
        output = bytearray()
        for part in manifest['parts']:
            if PurePosixPath(part['name']).name != part['name']:
                raise RuntimeError('V106_UNSAFE_MODEL_PART')
            payload = raw(str(PurePosixPath(manifest_path).parent / part['name']))
            if len(payload) != part['size'] or hashlib.sha256(payload).hexdigest() != part['sha256']:
                raise RuntimeError('V106_MODEL_PART_HASH_CONFLICT: '+part['name'])
            output.extend(payload)
        if len(output) != manifest['size'] or hashlib.sha256(output).hexdigest() != manifest['sha256']:
            raise RuntimeError('V106_MODEL_HASH_CONFLICT: '+path)
        return bytes(output)

    while pending:
        path = pending.pop()
        if path in done:
            continue
        if '..' in PurePosixPath(path).parts or path.startswith('/'):
            raise RuntimeError('V106_UNSAFE_RESOURCE_PATH: '+path)
        done.add(path)
        if path.endswith('/'):
            selected = [n[7:] for n in names if n.startswith('metro2/'+path)
                        and not n.endswith(('.import', '.md', '.py', '.part', '.wav')) and '/parts/' not in n]
            if not selected:
                raise RuntimeError('V106_REQUIRED_DIRECTORY_MISSING: '+path)
            pending.extend(selected)
            continue
        if path in code_overlays:
            payload = subprocess.check_output(['git','-C',str(repository),'show','HEAD:metro2/'+path])
        else:
            payload = raw(path) if 'metro2/'+path in names else restore(path)
        # Artwork textures are referenced by JSON mount records and dynamic load(),
        # so the GDScript res:// dependency scanner cannot discover them.
        # Stage the exact authored assets, without altering geometry or materials.
        if path == 'assets/saloon_v49/mounts.json':
            mounts = json.loads(payload)
            for car in mounts.values():
                for mount in car['mounts']:
                    asset = mount['asset']
                    if not asset.startswith('res://assets/'):
                        raise RuntimeError('V106_UNSAFE_ARTWORK_RESOURCE: '+asset)
                    pending.append(asset[len('res://'):])
                    if mount['kind'] == 'line_diagram':
                        pending.append('assets/signage_v54/moscow_line.svg')
        if PurePosixPath(path).suffix in TEXT:
            text = payload.decode()
            if path == 'scripts/depot/goodmix_restore.gd':
                # Restore side prints from each car's own original framed faces.
                text = text.replace('str(car.name) not in ["OriginalV106Car01","OriginalV106Car04"]',
                    'not str(car.name).begins_with("OriginalV106Car")')
                text = text.replace('        var front := str(car.name)=="OriginalV106Car01"',
                    '        var front := str(car.name)=="OriginalV106Car01"\n        var is_head: bool = str(car.name) in ["OriginalV106Car01","OriginalV106Car04"]')
                text = text.replace('            if box.size.z<0.12 and box.size.x>0.45:',
                    '            if is_head and box.size.z<0.12 and box.size.x>0.45:')
                text = text.replace('        if not found.end:', '        if is_head and not found.end:')
                text = text.replace('\n            if not found[key]:', '\n            if is_head and not found[key]:')
                # The original dark Goodmix faces may be split into several
                # meshes; the authored upright print replaces every old face.
                anchor = '        car.add_child(holder)'
                if text.count(anchor) != 1:
                    raise RuntimeError('GOODMIX_RESTORE_SOURCE_CONFLICT')
                text = text.replace(anchor, '''        for old_face in car.find_children("*","MeshInstance3D",true,false):
            var label := str(old_face.name).to_lower()
            if is_head and label.contains("goodmix") and not label.contains("frame"):
                old_face.hide()
''' + anchor, 1)
            if path == 'scripts/v106_four_cars_preview.gd':
                # Only this staged static APK omits the optional line INFO service.
                # Native model assembly, doors, cab, decorations and lighting are unchanged.
                old = '    info_binding = _create_info_binding()\n    info_binding.name = "RouteInfoBinding"\n    add_child(info_binding)\n    info_binding.call("initialize", self, _info_route_root())'
                if text.count(old) != 1:
                    raise RuntimeError('V106_OPTIONAL_INFO_INTERFACE_CONFLICT')
                text = text.replace(old, '    # TZ92: no route/INFO service in stationary passenger inspection.')
                factory = 'return preload("res://audio/controllers/route_info_binding.gd").new()'
                if text.count(factory) != 1:
                    raise RuntimeError('V106_INFO_FACTORY_VERSION_CONFLICT')
                text = text.replace(factory, 'return null # Optional line service absent in this static APK.')
            payload = text.encode()
            for value in re.findall(r'res://([^\s\"\'\)]+)', text):
                if '%' in value:
                    raise RuntimeError('V106_DYNAMIC_RESOURCE_REQUIRES_EXPLICIT_BINDING: '+value)
                pending.append(value)
        output = target / path
        if output.exists():
            if output.read_bytes() != payload:
                raise RuntimeError('V106_EXISTING_MODULE_VERSION_CONFLICT: '+path)
        else:
            output.parent.mkdir(parents=True, exist_ok=True)
            output.write_bytes(payload)
        # Preserve published GLTF naming, tangent, compression and material
        # settings. Native door/cab bindings depend on these imported names.
        if 'metro2/'+path+'.import' in names:
            sidecar = raw(path+'.import')
            output.with_name(output.name+'.import').write_bytes(sidecar)
            evidence[path+'.import'] = hashlib.sha256(sidecar).hexdigest()
        evidence[path] = hashlib.sha256(payload).hexdigest()
    # Kept outside the exported project; no source parts or archives enter APK.
    (repository/'build/android/v106-resources.json').write_text(json.dumps({
        'source_commit':COMMIT, 'cab_archive_sha256':ARCHIVE_SHA256,
        'gameplay_code_overlays':sorted(code_overlays & set(evidence)),
        'files':evidence, 'scene_execution':False}, indent=2))
    print('TZ92_V106_STAGED: four original GLBs, native cab, original finishes and explicit dependency closure', flush=True)


