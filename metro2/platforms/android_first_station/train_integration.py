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
RUNTIME_TOOLS={'runtime.gd','plan.gd','idle_doors.gd'}
OUTPUT_RUNTIME={'plan.res','prepared_train.gd','prepared_train.tscn'}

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

def bootstrap():
    _ci()
    mode=_variant(_profile(TARGET))
    shutil.copytree(REPO/'metro2/tools/train_converter',TARGET/'tools/train_converter',dirs_exist_ok=True)
    label='Optimized' if mode=='optimized' else 'Original'
    filename='MinskMetro2-Mini-Route-02-V106-'+label+'-ARM64.apk'
    with open(os.environ['GITHUB_OUTPUT'],'a') as out:
        out.write('variant='+mode+'\napk_file='+filename+'\nartifact_name='+filename[:-4]+'\n')
    with open(os.environ['GITHUB_ENV'],'a') as out:
        out.write('TRAIN_VARIANT='+mode+'\nAPK_FILE='+filename+'\n')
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
    request=_converter().stage(TARGET,TRAIN_STAGE,NATIVE,os.environ['GITHUB_SHA'],
        HERE/'train_optimizer_profile.json',dependencies)
    if request['module_id']!=pins['module_id']:
        raise RuntimeError('TRAIN_DERIVATIVE_ID_CONFLICT')
    _save(REPO/'build/android/train-source-pins.json',dict(pins,
        conversion_commit=os.environ['GITHUB_SHA'],source_key=request['source_key']))

def publish():
    _ci()
    profile=_profile(TARGET)
    if _variant(profile)=='original':
        from route_resources import make_registry
        make_registry(TARGET)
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
    selection={'schema':1,'variant':'optimized','module_id':request['module_id'],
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
    if (selection.get('schema')!=1 or selection.get('variant')!='optimized'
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
    if receipt['source_key']!=selection['source_key'] or receipt['source_commit']!=selection['source_commit']:
        raise RuntimeError('OPTIMIZED_TRAIN_RECEIPT_SOURCE_CONFLICT')
    return scene.removeprefix('res://')

if __name__=='__main__':
    commands={'bootstrap':bootstrap,'stage':stage,'publish':publish}
    if len(sys.argv)!=2 or sys.argv[1] not in commands:
        raise SystemExit('Use bootstrap, stage or publish in the Android workflow')
    commands[sys.argv[1]]()
