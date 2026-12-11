"""CI-only wrapper around the pinned, existing native tunnel resource compiler.

No FullLine scene, train or gameplay is instantiated. The authored compiler builds
its existing 16 m curved sections as resources; no generator is reimplemented.
"""
import hashlib
import json
import os
import shutil
from pathlib import PurePosixPath


def require(condition, reason):
    if not condition:
        raise RuntimeError(reason)


def materialize_generated(specifications, stage, source_map, unit, platform, ci, policy, command_log):
    generated = [(path, spec) for path, spec in specifications.items()
                 if spec.get('generated') and spec['unit'] == unit]
    if not generated:
        return
    require(os.environ.get('GITHUB_ACTIONS') == 'true', 'CI_ONLY_GENERATED_RESOURCES')
    for path, spec in generated:
        rule = spec['generated']
        require(rule['kind'] == 'native_tunnel_resources' and rule['resource_only'] and not rule['main_scene_run'], 'UNSUPPORTED_GENERATED_RESOURCE: ' + path)
        compiler = stage / rule['compiler'].removeprefix('metro2/')
        data = compiler.read_bytes()
        require(hashlib.sha1(b'blob ' + str(len(data)).encode() + b'\0' + data).hexdigest() == rule['compiler_blob'], 'GENERATED_COMPILER_BLOB_CONFLICT')
        prefix = PurePosixPath(rule['output_prefix'])
        require(not prefix.is_absolute() and '..' not in prefix.parts and str(prefix) == 'modules/line/prebuilt', 'GENERATED_OUTPUT_PATH_INVALID')
        output = ci / 'generated' / (unit + '-' + platform)
        output.mkdir(parents=True, exist_ok=True)
        control = output / 'control.json'
        control.write_text(json.dumps({'module': 'full_line', 'scene': '', 'destination': str(output.resolve()),
                                       'index': str((output / 'index.json').resolve()), 'source_commit': spec['commit']}))
        previous = os.environ.get('METRO_STATIC_CONTROL')
        os.environ['METRO_STATIC_CONTROL'] = str(control.resolve())
        try:
            command_log(['godot', '--headless', '--path', str(stage), '--script', 'res://' + rule['compiler'].removeprefix('metro2/')], ci / 'output' / 'native-tunnel-generation.log')
        finally:
            if previous is None:
                os.environ.pop('METRO_STATIC_CONTROL', None)
            else:
                os.environ['METRO_STATIC_CONTROL'] = previous
        index_path = output / 'index.json'
        require(index_path.is_file(), 'GENERATED_TUNNEL_INDEX_MISSING')
        index = json.loads(index_path.read_text())
        require(index.get('schema') == 3 and index.get('source_commit') == spec['commit'] and index.get('base') and index.get('spans') and index.get('base_part_kinds'), 'GENERATED_TUNNEL_INDEX_INCOMPLETE')
        target = stage / path.removeprefix('metro2/')
        target.parent.mkdir(parents=True, exist_ok=True)
        # Base resources already live under res://modules/line/prebuilt/base.
        # Retain exact streamed archives too, without rewriting their resource
        # paths or requiring a network endpoint in the preparation receipt.
        archives = {}
        for span in index['spans'].values():
            for archive in span.get('archives', []):
                name = str(archive['file'])
                require(PurePosixPath(name).name == name and '\\' not in name, 'GENERATED_ARCHIVE_PATH_INVALID')
                source = output / name
                require(source.is_file() and source.stat().st_size == int(archive['bytes']), 'GENERATED_ARCHIVE_MISSING: ' + name)
                checksum = hashlib.sha256()
                with source.open('rb') as stream:
                    for block in iter(lambda: stream.read(1048576), b''):
                        checksum.update(block)
                require(checksum.hexdigest() == archive['sha256'], 'GENERATED_ARCHIVE_HASH_CONFLICT: ' + name)
                local = str(prefix / 'archives' / name)
                if name not in archives:
                    destination = stage / local
                    destination.parent.mkdir(parents=True, exist_ok=True)
                    shutil.copyfile(source, destination)
                    archives[name] = 'res://' + local
        index['prepared_archive_sources'] = archives
        index['native_detail_transport_status'] = 'LOCAL_ARCHIVES_INCLUDED_RUNTIME_BINDING_REQUIRED'
        index['source_geometry_modified'] = False
        target.write_text(json.dumps(index, ensure_ascii=False, separators=(',', ':')))
        # Generated outputs have one explicit owner, also when staged as inputs
        # for another unit. Only that owner's independent kit packages them.
        total = 0
        for file in (stage / str(prefix)).rglob('*'):
            if not file.is_file():
                continue
            total += file.stat().st_size
            require(total <= policy['max_source_bytes_per_unit'], 'GENERATED_RESOURCE_SIZE_LIMIT')
            require(not file.is_symlink(), 'GENERATED_RESOURCE_SYMLINK')
            resource = 'res://' + file.relative_to(stage).as_posix()
            require(resource not in source_map or source_map[resource] == spec['unit'], 'GENERATED_RESOURCE_OWNER_CONFLICT: ' + resource)
            source_map[resource] = spec['unit']
