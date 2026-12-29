"""Check the real export and emit its artifact provenance before release."""
import hashlib
import json
from pathlib import Path
import sys
import zipfile

apk = Path(sys.argv[1])
with zipfile.ZipFile(apk) as archive:
    files = set(archive.namelist())
    manifest_path = 'assets/diagnostic_provenance.json'
    manifest = json.loads(archive.read(manifest_path))
    hashes = {}
    paths = ['platforms/android_first_station/diagnostics.gd', 'project.binary',
             'integration/module_resource_bindings.json']
    train = manifest['v106']
    profile = manifest['source_profiles']
    identity = profile['diagnostic_build']
    if (manifest['build']['package'] != identity['package'] or
            manifest['build']['versionCode'] != identity['version_code'] or apk.name != identity['apk_file']):
        raise RuntimeError('Diagnostic build identity mismatch')
    if train['variant'] != 'optimized' or train['converter_receipt']['loader_contract'] != 'packed_native_consist_v2':
        raise RuntimeError('Prepared V106 runtime required')
    train_scene = f"generated/trains/{train['module_id']}/prepared_consist.scn"
    if train['scene'] != f"res://generated/trains/{train['module_id']}/prepared_train.tscn":
        raise RuntimeError('Unexpected V106 entry point')
    paths.extend([train_scene,'tools/train_converter/packed_route.gd','tools/train_converter/packed_runtime.gd'])
    if set(manifest['stations']) != set(profile['station_module_ids']):
        raise RuntimeError('Prepared station roster mismatch')
    station_paths = {station:f"generated/stations/{station}/{record.get('exported_scene','android.scn')}"
                     for station, record in manifest['stations'].items()}
    paths.extend(station_paths.values())
    paths.extend(manifest['diagnostic_rewrites'])
    for path in set(paths):
        data = archive.read('assets/'+path)
        hashes[path] = hashlib.sha256(data).hexdigest()
    if hashes[train_scene] != train['files']['prepared_consist.scn']:
        raise RuntimeError('Exported V106 hash mismatch')
    for station, record in manifest['stations'].items():
        render = record['render']
        if (record['exported_scene'] != 'render.scn' or
                render['physics_contract'] != identity['station_physics_contract'] or
                hashes[station_paths[station]] != record['android_scene_sha256'] or
                hashes[station_paths[station]] != render['files']['render.scn']):
            raise RuntimeError(f'Exported station mismatch: {station}')
        if station == 'mihalovo':
            physics = render['passenger_physics']
            if not physics['ready'] or physics['source_key'] != render['source_key']:
                raise RuntimeError('Mihalovo passenger physics receipt mismatch')
    tunnel_path = 'assets/modules/line/prebuilt/tunnels.json'
    tunnel_bytes = archive.read(tunnel_path)
    tunnel_index = json.loads(tunnel_bytes)
    tunnel_proof = manifest['tunnels']
    if (hashlib.sha256(tunnel_bytes).hexdigest() != tunnel_proof['index_sha256'] or
            tunnel_index['native_archive_contract'] != tunnel_proof['archive_contract']):
        raise RuntimeError('Exported tunnel index mismatch')
    embedded = {}
    for span in tunnel_index['spans'].values():
        for section in span.get('archives',[]):
            target = section['embedded_path'].replace('res://','assets/',1)
            if target not in embedded:
                hasher = hashlib.sha256()
                with archive.open(target) as stream:
                    for block in iter(lambda: stream.read(1024 * 1024), b''):
                        hasher.update(block)
                embedded[target] = hasher.hexdigest()
            if embedded[target] != section['sha256']:
                raise RuntimeError(f'Exported tunnel archive mismatch: {target}')
    if not embedded or len(embedded) != tunnel_proof['archive_count']:
        raise RuntimeError('Exported tunnel archive set mismatch')
    for path, hashes_before_after in manifest['diagnostic_rewrites'].items():
        if hashes[path] != hashes_before_after['staged_after']:
            raise RuntimeError(f'Exported patch mismatch: {path}')
    if 'lib/arm64-v8a/libgodot_android.so' not in files:
        raise RuntimeError('ARM64 native library missing')
    if not any(b'Lby/sskuz/diagnostics/MetroReport;' in archive.read(name)
               for name in files if name.startswith('classes') and name.endswith('.dex')):
        raise RuntimeError('Native report plugin missing from DEX')
    manifest['verified_export_sha256'] = hashes
    digest = hashlib.sha256()
    with apk.open('rb') as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b''):
            digest.update(block)
    manifest['apk_sha256'] = digest.hexdigest()
apk.with_name('diagnostic-provenance.json').write_text(json.dumps(manifest,ensure_ascii=False,indent=2)+'\n')
