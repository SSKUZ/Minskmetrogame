"""CI binding of the existing train converter to the current native route."""
from pathlib import Path
import hashlib
import importlib.util
import json
import os
import shutil
import sys

HERE=Path(__file__).resolve().parent
REPO=HERE.parents[2]
TARGET=REPO/'build/tz92'
TRAIN_STAGE=REPO/'build/v106-optimized'
NATIVE='res://platforms/android_first_station/route_train.tscn'
RUNTIME_TOOLS={'packed_route.gd','packed_runtime.gd','packed_state.gd','idle_doors.gd'}
OUTPUT_RUNTIME={'prepared_consist.scn','prepared_train.tscn'}

def _ci():
    if os.environ.get('GITHUB_ACTIONS')!='true':
        raise RuntimeError('CI_ONLY_TRAIN_INTEGRATION')

def _read(path):
    return json.loads(path.read_text())

def _save(path,value):
    path.parent.mkdir(parents=True,exist_ok=True)
    path.write_text(json.dumps(value,ensure_ascii=False,indent=2)+'\n')

def _hash(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

def _profile(project):
    return _read(project/'platforms/android_first_station/build_profile.json')

def _variant(profile):
    mode=profile.get('train_variant','original')
    if mode not in ('original','optimized'):
        raise RuntimeError('UNKNOWN_TRAIN_VARIANT')
    return mode

def _converter():
    path=REPO/'metro2/tools/train_converter/prepare.py'
    spec=importlib.util.spec_from_file_location('metro_train_prepare',path)
    module=importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module

def staged_preview(text):
    """Expose the car/view boundary in the pinned Android preview only."""
    start = '    train = Node3D.new()'
    end = '    _create_route_tunnel()\n    camera = Camera3D.new()'
    if text.count(start) != 1 or text.count(end) != 1:
        raise RuntimeError('V106_NATIVE_CONSTRUCTOR_BOUNDARY_CHANGED')
    first, last = text.index(start), text.index(end)
    body = text[first:last]
    text = text[:first] + '    _mount_consist()\n' + text[last:]
    anchor = 'func _attach_fourth_car('
    if text.count(anchor) != 1:
        raise RuntimeError('V106_NATIVE_FOURTH_CAR_BOUNDARY_CHANGED')
    body = 'func _mount_consist() -> void:\n' + body + '\n'
    text = text.replace(anchor, body + anchor, 1)
    # Lazy source loading also avoids retaining the imported scene templates in
    # memory on a prepared trip. The original constructor remains selectable.
    import re
    text, count = re.subn(
        r'(?m)^const (CAR03_SCENE|CAR02_SCENE|V106_SCENE) = preload\(("res://[^"\n]+")\)$',
        r'const \1 = \2', text)
    if count != 3:
        raise RuntimeError('V106_NATIVE_CAR_RESOURCE_CONTRACT_CHANGED')
    for symbol in ('CAR03_SCENE', 'CAR02_SCENE', 'V106_SCENE'):
        text = text.replace(symbol + '.instantiate()', '(load(' + symbol + ') as PackedScene).instantiate()', 1)
    old = 'var _bogie_visuals = BOGIE_VISUALS.new()'
    if text.count(old) != 1:
        raise RuntimeError('V106_BOGIE_FACTORY_CONTRACT_CHANGED')
    return text.replace(old, 'var _bogie_visuals = null', 1).replace(
        start, '    _bogie_visuals = BOGIE_VISUALS.new()\n' + start, 1)


def stage_native_runtime(project):
    changes = {
        'scripts/cab_v37.gd': (
            ('const CAB_SCENE = preload("res://assets/cab_r21/cab_r21.glb")',
             'const CAB_SCENE = "res://assets/cab_r21/cab_r21.glb"'),
            ('model = CAB_SCENE.instantiate() as Node3D',
             'model = (load(CAB_SCENE) as PackedScene).instantiate() as Node3D'),
        ),
        'scripts/train_interior_v36.gd': (
            ('    button = Button.new()',
             '    bind_controls(ui)\n\nfunc bind_controls(ui: CanvasLayer) -> void:\n    button = Button.new()'),
        ),
        'scripts/depot/v106_bogies.gd': (
            ('func _init() -> void:', 'func _init(build_geometry: bool = true) -> void:\n    if not build_geometry: return'),
        ),
    }
    for name, substitutions in changes.items():
        path = project / name
        text = path.read_text()
        for before, after in substitutions:
            if text.count(before) != 1:
                raise RuntimeError('V106_PREPARATION_SOURCE_CONFLICT: ' + name)
            text = text.replace(before, after, 1)
        path.write_text(text)


def bootstrap():
    _ci()
    profile=_profile(TARGET)
    mode=_variant(profile)
    stage_native_runtime(TARGET)
    shutil.copytree(REPO/'metro2/tools/train_converter',TARGET/'tools/train_converter',dirs_exist_ok=True)
    identity=profile['diagnostic_build']
    filename=identity['apk_file']
    with open(os.environ['GITHUB_OUTPUT'],'a') as out:
        out.write('variant='+mode+'\napk_file='+filename+'\nartifact_name='+filename[:-4]+'\n')
    with open(os.environ['GITHUB_ENV'],'a') as out:
        for name,value in {'TRAIN_VARIANT':mode,'APK_FILE':filename,'ANDROID_DIAGNOSTIC_PACKAGE':identity['package'],
                           'ANDROID_DIAGNOSTIC_VERSION':identity['version_code'],'APK_RELEASE_PREFIX':identity['release_prefix']}.items():
            out.write(f'{name}={value}\n')
    if mode=='original':
        preset=TARGET/'export_presets.cfg'
        text=preset.read_text()
        text=text.replace('exclude_filter="','exclude_filter="tools/train_converter/*,',1)
        preset.write_text(text)

def stage():
    _ci()
    profile=_profile(TARGET)
    if _variant(profile)=='original':
        print('V106_ORIGINAL_SELECTED: converter not run')
        return
    pins=profile['train_preparation']
    native=_read(REPO/'build/android/v106-resources.json')
    if native['source_commit']!=pins['native_train_source_commit']:
        raise RuntimeError('CURRENT_V106_SOURCE_PIN_CONFLICT')
    dependencies=[name for name in native['files'] if not name.endswith('.import')]
    directories=('assets/cab_r21','assets/v106_lod1','assets/v106_original',
        'assets/saloon_v46','assets/saloon_v49','assets/v106_warning',
        'modules/trains/v106','audio/resources','audio/prebuilt')
    dependencies += [name for name in directories if (TARGET/name).is_dir()]
    dependencies.append('platforms/android_first_station/route_gangways.gd')
    request=_converter().stage(TARGET,TRAIN_STAGE,NATIVE,os.environ['GITHUB_SHA'],
        HERE/'train_optimizer_profile.json',dependencies)
    if request['module_id']!=pins['module_id']:
        raise RuntimeError('TRAIN_DERIVATIVE_ID_CONFLICT')
    _save(REPO/'build/android/train-source-pins.json',dict(pins,
        conversion_commit=os.environ['GITHUB_SHA'],source_key=request['source_key'],
        cab_archive_sha256=native['cab_archive_sha256'], native_source_files=native['files']))
    with open(os.environ['GITHUB_OUTPUT'],'a') as out:
        out.write('source_key='+request['source_key']+'\n')

def publish():
    _ci()
    profile=_profile(TARGET)
    if _variant(profile)=='original':
        from route_resources import make_registry
        make_registry(TARGET)
        _save(TARGET/'train_runtime_selection.json',{'schema':2,'variant':'original',
              'scene':NATIVE,'source_commit':os.environ['GITHUB_SHA'],
              'source_pins':profile['train_preparation']})
        print('V106_ORIGINAL_READY')
        return
    scene=_converter().prepared_scene(TRAIN_STAGE)
    if not scene:
        raise RuntimeError('OPTIMIZED_TRAIN_RECEIPT_REQUIRED')
    request=_read(TRAIN_STAGE/'train_conversion.json')
    folder=TRAIN_STAGE/'generated/trains'/request['module_id']
    receipt=_read(folder/'receipt.json')
    runtime_inputs={}
    for name in request['inputs']:
        if name=='project.godot':
            continue
        if name.startswith('tools/train_converter/') and Path(name).name not in RUNTIME_TOOLS:
            continue
        if name=='platforms/android_first_station/train_conversion_adapter.gd':
            continue
        source=TRAIN_STAGE/name
        destination=TARGET/name
        destination.parent.mkdir(parents=True,exist_ok=True)
        shutil.copyfile(source,destination)
        runtime_inputs[name]=_hash(destination)
    destination=TARGET/'generated/trains'/request['module_id']
    destination.mkdir(parents=True,exist_ok=True)
    for name in OUTPUT_RUNTIME:
        shutil.copyfile(folder/name,destination/name)
    selection={'schema':2,'variant':'optimized','module_id':request['module_id'],
        'scene':scene,'source_key':request['source_key'],'source_commit':request['source_commit'],
        'source_pins':profile['train_preparation'],'inputs':runtime_inputs,
        'files':{name:_hash(destination/name) for name in OUTPUT_RUNTIME},
        'converter_receipt':receipt}
    _save(TARGET/'train_runtime_selection.json',selection)
    from route_resources import make_registry
    make_registry(TARGET)
    binding=_read(TARGET/'integration/module_resource_bindings.json')['modules']['v106']
    if binding['scene_path']!=scene:
        raise RuntimeError('OPTIMIZED_TRAIN_NOT_BOUND_TO_GAME_LOADER')
    _save(REPO/'build/android/train-runtime-selection.json',selection)
    print('V106_OPTIMIZED_BOUND: '+scene)

def selected_scene(project):
    profile=_profile(project)
    if _variant(profile)=='original':
        return None
    selection=_read(project/'train_runtime_selection.json')
    expected=profile['train_preparation']['module_id']
    scene='res://generated/trains/'+expected+'/prepared_train.tscn'
    if (selection.get('schema')!=2 or selection.get('variant')!='optimized'
            or selection.get('module_id')!=expected or selection.get('scene')!=scene
            or selection.get('source_pins')!=profile['train_preparation']
            or selection.get('source_commit')!=os.environ['GITHUB_SHA']):
        raise RuntimeError('OPTIMIZED_TRAIN_SELECTION_CONFLICT')
    folder=project/'generated/trains'/expected
    if set(selection.get('files',{}))!=OUTPUT_RUNTIME:
        raise RuntimeError('OPTIMIZED_TRAIN_RUNTIME_FILES_INCOMPLETE')
    for name,digest in selection['files'].items():
        if _hash(folder/name)!=digest:
            raise RuntimeError('OPTIMIZED_TRAIN_RUNTIME_HASH_CONFLICT: '+name)
    for name,digest in selection['inputs'].items():
        if _hash(project/name)!=digest:
            raise RuntimeError('OPTIMIZED_TRAIN_NATIVE_INPUT_CHANGED: '+name)
    receipt=selection['converter_receipt']
    if (receipt.get('loader_contract')!='packed_native_consist_v2'
            or receipt['source_key']!=selection['source_key']
            or receipt.get('schema')!=2):
        raise RuntimeError('OPTIMIZED_TRAIN_RECEIPT_SOURCE_CONFLICT')
    return scene.removeprefix('res://')

if __name__=='__main__':
    commands={'bootstrap':bootstrap,'stage':stage,'publish':publish}
    if len(sys.argv)!=2 or sys.argv[1] not in commands:
        raise SystemExit('Use bootstrap, stage or publish in the Android workflow')
    commands[sys.argv[1]]()
