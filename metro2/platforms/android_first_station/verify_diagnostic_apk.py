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
    if train['variant'] == 'optimized':
        paths.extend([f"generated/trains/{train['module_id']}/prepared_consist.scn",
                      'tools/train_converter/packed_route.gd',
                      'tools/train_converter/packed_runtime.gd'])
    station_paths = {station:f"generated/stations/{station}/{record.get('exported_scene','android.scn')}"
                     for station, record in manifest['stations'].items()}
    paths.extend(station_paths.values())
    paths.extend(manifest['diagnostic_rewrites'])
    for path in set(paths):
        data = archive.read('assets/'+path)
        hashes[path] = hashlib.sha256(data).hexdigest()
    for station, record in manifest['stations'].items():
        if hashes[station_paths[station]] != record['android_scene_sha256']:
            raise RuntimeError(f'Exported station mismatch: {station}')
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
