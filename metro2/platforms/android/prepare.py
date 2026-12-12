"""Native CI assembly over the exact TZ90.5 registries. No game scenes are run."""
from pathlib import Path, PurePosixPath
import hashlib
import json
import os
import shutil
import subprocess
import sys
import zipfile

REPO = Path(__file__).resolve().parents[3]
ROOT = REPO / 'metro2'
CI = REPO / '.metro2-resources'
OUT = REPO / 'build/android'
BOOT = {'android_route_startup.gd', 'android_route_startup.tscn', 'unified_package_source.gd'}


def require(value, message):
    if not value:
        raise RuntimeError(message)


def read(path):
    return json.loads(path.read_text())


def write(path, value):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(value, ensure_ascii=False, indent=2) + '\n')


def sha(path):
    h = hashlib.sha256()
    with path.open('rb') as stream:
        for block in iter(lambda: stream.read(1048576), b''):
            h.update(block)
    return h.hexdigest()


def safe_file(value):
    return isinstance(value, str) and PurePosixPath(value).name == value and value not in ['', '.', '..'] and '\\' not in value


def stage(target):
    require(os.environ.get('GITHUB_ACTIONS') == 'true', 'CI_ONLY: no local assembly')
    target = target.resolve()
    require(not target.exists(), 'STAGE_ALREADY_EXISTS: ' + str(target))
    pins = read(ROOT / 'integration/version_contracts_tz90_2_1.json')
    bindings = read(ROOT / 'integration/module_resource_bindings.json')
    profile = read(ROOT / 'integration/full_line_profile.json')
    receipt = read(CI / 'index/assembly-receipt-android.json')
    status = read(CI / 'index/resource-preparation-status.json')
    plan = read(CI / 'plan.json')
    require(status.get('ready') is True and not status.get('errors') and not status.get('module_errors'), 'RESOURCE_PREPARATION_INCOMPLETE: ' + str(status.get('errors')))
    require(bindings['pins_sha256'] == sha(ROOT / 'integration/version_contracts_tz90_2_1.json'), 'VERSION_REGISTRY_DIGEST_CONFLICT')
    active = {k for k, v in bindings['modules'].items() if v.get('loadable')}
    require(len(active) == 24, 'ACTIVE_MODULE_SET_CONFLICT')
    require(active.issubset(receipt['module_packages']), 'REQUIRED_MODULE_KITS_MISSING: ' + str(sorted(active - set(receipt['module_packages']))))
    for key in ['source_commits', 'shared_sources', 'file_pins']:
        require(receipt[key] == plan[key], 'RESOURCE_RECIPE_CONFLICT: ' + key)
    require(len(profile['layout']['station_module_ids']) == 15 and len(profile['layout']['tunnel_lengths_m']) == 14, 'FULL_LINE_PROFILE_INCOMPLETE')
    require(profile['module_sources'] == {k: bindings['modules'][k]['source_commit'] for k in profile['layout']['station_module_ids']}, 'STATION_SOURCE_VERSION_CONFLICT')
    target.mkdir(parents=True)
    (target / 'resource-kits').mkdir()
    records = {}
    for manifest in sorted((CI / 'artifacts').glob('**/resource-kit.json')):
        kit = read(manifest)
        if kit.get('platform') != 'android': continue
        require(kit.get('preparation_status') == 'PREPARED', 'UNPREPARED_ANDROID_KIT: ' + str(kit.get('module_id')))
        name = kit['file']
        require(safe_file(name) and not kit.get('chunks'), 'ANDROID_LOCAL_PCK_INVALID: ' + str(name))
        binary = manifest.parent / name
        require(binary.is_file() and binary.stat().st_size == kit['bytes'] and sha(binary) == kit['content_hash'], 'ANDROID_KIT_INTEGRITY_CONFLICT: ' + name)
        require(name not in records, 'DUPLICATE_ANDROID_KIT: ' + name)
        records[name] = dict(kit, absolute_file=str(binary.resolve()))
    selected = set()
    for pack in receipt['packages'].values():
        name = pack['file']
        require(pack['platform_support'] == ['android'] and pack.get('package_path') == 'res://resource-kits/' + name, 'NONLOCAL_OR_WRONG_PLATFORM_PACKAGE: ' + name)
        require(name in records and pack['sha256'] == records[name]['content_hash'] and pack['resource_hashes'] == records[name]['resource_hashes'], 'RECEIPT_KIT_CONFLICT: ' + name)
        shutil.copyfile(records[name]['absolute_file'], target / 'resource-kits' / name)
        selected.add(name)
    # The APK boot project contains only the existing startup, its verifier,
    # approved branding, and local resource kits. No second gameplay project.
    integration = target / 'integration'
    integration.mkdir()
    for name in BOOT: shutil.copyfile(ROOT / 'integration' / name, integration / name)
    # Apply only compatible TZ89 platform settings to this same game entry.
    project = (ROOT / 'project.godot').read_text()
    project = project.replace('[display]', '[display]\nwindow/stretch/mode="canvas_items"\nwindow/stretch/aspect="expand"\nwindow/handheld/orientation=0', 1)
    project += '\n[input_devices]\npointing/emulate_mouse_from_touch=true\npointing/emulate_touch_from_mouse=false\n'
    project = project.replace('textures/vram_compression/import_etc2_astc=true', 'textures/vram_compression/import_etc2_astc=true\ntextures/vram_compression/import_s3tc_bptc=false')
    (target / 'project.godot').write_text(project)
    shutil.copyfile(Path(__file__).parent / 'export_presets.cfg', target / 'export_presets.cfg')
    runtime = []
    for path in sorted((ROOT / 'integration').glob('*')):
        if path.is_file() and path.suffix in ['.gd', '.tscn', '.json'] and path.name not in BOOT:
            runtime.append({'path': 'res://integration/' + path.name, 'file': str(path.resolve()), 'sha256': sha(path)})
    require(any(x['path'] == 'res://integration/game_world_entry.tscn' for x in runtime), 'EXISTING_WORLD_ENTRY_MISSING')
    branding = [bindings['components'][key]['source_paths'][0].replace('metro2/', 'res://', 1) for key in ['android_icon', 'android_splash']]
    require(branding == ['res://branding/android/icon_foreground.svg', 'res://branding/android/launch_splash.svg'], 'APPROVED_BRANDING_PATH_CONFLICT')
    for path in branding:
        require(any(path in kit['resource_hashes'] for kit in records.values()), 'APPROVED_BRANDING_MISSING: ' + path)
    revision = subprocess.check_output(['git', 'rev-parse', 'HEAD'], cwd=REPO, text=True).strip()
    specification = {'target': str(target), 'runtime': runtime, 'kits': list(records.values()), 'branding': branding, 'integration_commit': revision}
    write(OUT / 'native-assembly-input.json', specification)
    write(integration / 'assembly-receipt-android.json', receipt)
    classes = read(CI / 'index/script-classes-android.json')
    addon = target / 'addons/metro2_native_export'
    addon.mkdir(parents=True)
    for name in ['plugin.cfg', 'plugin.gd', 'export.gd']:
        shutil.copyfile(Path(__file__).parent / name, addon / name)
    write(addon / 'script-classes.json', classes)
    with (target / 'project.godot').open('a') as stream:
        stream.write('\n[editor_plugins]\nenabled=PackedStringArray("res://addons/metro2_native_export/plugin.cfg")\n')
    pack_stage = OUT / 'pack-stage'
    pack_stage.mkdir()
    (pack_stage / 'project.godot').write_text('config_version=5\n[application]\nconfig/features=PackedStringArray("4.3")\n')
    print('ANDROID_STAGE_READY: 24 active modules, 15 stations, 14 spans, 2 depots; project geometry and SpawnPose statuses preserved', flush=True)


def finalize():
    spec = read(OUT / 'native-assembly-input.json')
    target = Path(spec['target'])
    receipt = read(target / 'integration/assembly-receipt-android.json')
    boot = read(OUT / 'native-boot-package.json')
    require(boot['integration_commit'] == spec['integration_commit'], 'BOOT_INTEGRATION_VERSION_CONFLICT')
    receipt['boot_package'] = boot
    receipt['native_build'] = {'integration_commit': spec['integration_commit'], 'engine': '4.3-stable', 'architecture': 'arm64-v8a', 'offline_resources': True, 'runtime_geometry_validated': False}
    write(target / 'integration/assembly-receipt-android.json', receipt)


def artifact(apk):
    """Packaging integrity only; no application installation or gameplay run."""
    spec = read(OUT / 'native-assembly-input.json')
    target = Path(spec['target'])
    receipt_path = target / 'integration/assembly-receipt-android.json'
    receipt = read(receipt_path)
    classes = read(CI / 'index/script-classes-android.json')['classes']
    with zipfile.ZipFile(apk) as bundle:
        paths = set(bundle.namelist())
        require(any(p.startswith('lib/arm64-v8a/') and p.endswith('.so') for p in paths), 'NATIVE_ARM64_LIBRARY_MISSING')
        require(not any(p.startswith(('lib/armeabi-v7a/', 'lib/x86/', 'lib/x86_64/')) for p in paths), 'UNEXPECTED_ANDROID_ABI')
        require(bundle.read('assets/integration/assembly-receipt-android.json') == receipt_path.read_bytes(), 'APK_RECEIPT_MISSING_OR_CHANGED')
        # Classes from separately mounted PCK kits are not registered in
        # Godot's boot-project cache before the kits are mounted at runtime.
        # Validate their pinned source paths against the assembled kits instead.
        packaged_sources = set()
        for pack in receipt['packages'].values():
            packaged_sources.update(pack['resource_hashes'])
        boot_cache = bundle.read('assets/.godot/global_script_class_cache.cfg').decode()
        for item in classes:
            source = item['path']
            require(source in packaged_sources or (item['class'] in boot_cache and source in boot_cache),
                    'APK_SCRIPT_CLASS_SOURCE_MISSING: ' + item['class'] + ' at ' + source)
        for pack in list(receipt['packages'].values()) + [receipt['boot_package']]:
            path = 'assets/' + pack['package_path'][6:]
            h = hashlib.sha256()
            with bundle.open(path) as stream:
                for block in iter(lambda: stream.read(1048576), b''): h.update(block)
            require(h.hexdigest() == pack['sha256'], 'APK_LOCAL_KIT_HASH_CONFLICT: ' + path)
        require(not any(p.endswith(('.html', '.wasm')) for p in paths), 'WEB_CONTAINER_CONTENT_REJECTED')
    print('NATIVE_APK_PACKAGED: ' + str(apk) + ' sha256=' + sha(apk), flush=True)


if __name__ == '__main__':
    try:
        require(os.environ.get('GITHUB_ACTIONS') == 'true', 'CI_ONLY: no local import/export or checks')
        command = sys.argv[1]
        if command == 'stage': stage(Path(sys.argv[2]))
        elif command == 'finalize': finalize()
        elif command == 'artifact': artifact(Path(sys.argv[2]))
        else: raise RuntimeError('UNKNOWN_NATIVE_PREPARATION_COMMAND: ' + command)
    except Exception as error:
        print('ANDROID_PREPARATION_ERROR: ' + str(error), file=sys.stderr, flush=True)
        raise
