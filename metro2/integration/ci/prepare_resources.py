#!/usr/bin/env python3
"""CI-only pinned resource preparation. No scene instantiation or game execution."""
import argparse
import hashlib
import json
import os
import posixpath
import re
import shutil
import subprocess
from urllib.parse import unquote
from pathlib import Path, PurePosixPath
from recover_sources import SourceRecovery
from generated_resources import materialize_generated

REPO = Path(__file__).resolve().parents[3]
INTEGRATION = REPO / 'metro2/integration'
CI = REPO / '.metro2-resources'
POLICY = json.loads((INTEGRATION / 'ci/resource_policy.json').read_text())
PINS = json.loads((INTEGRATION / 'version_contracts_tz90_2_1.json').read_text())
BINDINGS = json.loads((INTEGRATION / 'module_resource_bindings.json').read_text())
SHA = re.compile(r'^[0-9a-f]{40}$')
TEXT = set(POLICY['text_extensions'])
ACTIVE = {k: v for k, v in BINDINGS['modules'].items() if v['loadable']}
ROOTS = {p: k for k in ACTIVE for p in PINS['modules'][k]['paths']}
OVERRIDES = PINS['cab_v03_resolution']['result_file_blobs']
SOURCES = {k: v['commit'] for k, v in PINS['sources'].items()}


def require(condition, reason):
    if not condition:
        raise RuntimeError(reason)


def digest(value):
    return hashlib.sha256(value).hexdigest()


def file_digest(path):
    checksum = hashlib.sha256()
    with path.open('rb') as stream:
        for block in iter(lambda: stream.read(1048576), b''):
            checksum.update(block)
    return checksum.hexdigest()


def canonical(value):
    return json.dumps(value, sort_keys=True, ensure_ascii=False, separators=(',', ':')).encode()


def write(path, value):
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_suffix(path.suffix + '.tmp')
    temporary.write_bytes(canonical(value) + b'\n')
    temporary.replace(path)


def run(args, *, data=None, check=True, timeout=None):
    result = subprocess.run(args, cwd=REPO, input=data, stdout=subprocess.PIPE,
                            stderr=subprocess.PIPE, timeout=timeout or POLICY['process_timeout_seconds'])
    if check and result.returncode:
        raise RuntimeError('COMMAND_FAILED: ' + ' '.join(args[:5]) + '\n' + result.stderr.decode(errors='replace')[-6000:])
    return result


def git(*args, **kwargs):
    return run(['git', *args], **kwargs).stdout


def resource(path):
    return 'res://' + path.removeprefix('metro2/')


def relative(path):
    name = path.removeprefix('res://')
    require(not name.startswith('/') and '..' not in PurePosixPath(name).parts and '\\' not in name, 'UNSAFE_PATH: ' + path)
    return name if name.startswith('metro2/') else 'metro2/' + name


def under(path, prefix):
    return path == prefix.rstrip('/') or path.startswith(prefix.rstrip('/') + '/')


def descendants(graph, root):
    ordered, marks = [], {}
    def visit(key):
        require(key in graph, 'DEPENDENCY_NOT_FOUND: ' + key)
        require(marks.get(key) != 1, 'DEPENDENCY_CYCLE: ' + key)
        if marks.get(key) == 2:
            return
        marks[key] = 1
        for dep in graph[key]:
            visit(dep)
        marks[key] = 2
        ordered.append(key)
    visit(root)
    return ordered


def seed_paths(key):
    paths = list(PINS['modules'][key]['paths']) if key in ACTIVE else list(PINS['dependency_groups'].get(key, {}).get('paths', []))
    for component in BINDINGS.get('components', {}).values():
        if component.get('initialization_contract') in ['reference_only', 'not_a_game_module']: continue
        if key in component.get('loader_dependencies', []): paths += component['source_paths']
    return list(dict.fromkeys(paths))


def schema_entries():
    entries = {}
    for key, value in PINS['modules'].items():
        if key in ACTIVE:
            require(ACTIVE[key]['source_commit'] == SOURCES[value['source']], 'MODULE_VERSION_CONFLICT: ' + key)
            entries[key] = {'version': SOURCES[value['source']], 'source_commit': SOURCES[value['source']]}
    for key, group in PINS['dependency_groups'].items():
        versions = {resource(path): SOURCES.get(PINS['shared_file_owners'].get(path, group.get('source')), '') for path in group.get('paths', [])}
        entries[key] = {'version': digest(canonical(versions)), 'source_commit': SOURCES.get(group.get('source'), ''), 'path_versions': versions}
    entries['integration_boot'] = {'version': SOURCES['integration_boot'], 'source_commit': SOURCES['integration_boot']}
    return entries


class SourceRepository:
    def __init__(self):
        self.fetched, self.trees, self.contents = set(), {}, {}
        self.recovery = SourceRecovery(self, git, PINS, POLICY, CI)

    def fetch(self, commit):
        require(SHA.fullmatch(commit), 'INVALID_SOURCE_COMMIT: ' + commit)
        if commit not in self.fetched:
            git('fetch', '--depth=1', '--filter=blob:none', '--no-tags', 'origin', commit)
            require(git('rev-parse', commit + '^{commit}').decode().strip() == commit, 'SOURCE_COMMIT_NOT_FOUND: ' + commit)
            self.fetched.add(commit)

    def listing(self, commit, prefix):
        self.fetch(commit)
        key = (commit, prefix.rstrip('/'))
        if key not in self.trees:
            for tree in PINS['source_tree_owners']:
                if tree['path'] == key[1] and SOURCES[tree['source']] == commit:
                    require(git('rev-parse', commit + ':' + key[1]).decode().strip() == tree['git_object'], 'PINNED_TREE_CONFLICT: ' + key[1])
            result = {}
            for row in git('ls-tree', '-r', '-z', commit, '--', key[1]).split(b'\0'):
                if not row:
                    continue
                header, name = row.split(b'\t', 1)
                mode, kind, blob = header.decode().split()
                require(mode == '100644' or mode == '100755', 'UNSUPPORTED_GIT_FILE_MODE: ' + name.decode())
                require(kind == 'blob', 'UNSUPPORTED_GIT_OBJECT: ' + name.decode())
                result[name.decode()] = blob
            self.trees[key] = result
        return self.trees[key]

    def blob(self, sha):
        if sha not in self.contents:
            require(int(git('cat-file', '-s', sha)) <= POLICY['max_blob_bytes'], 'SOURCE_BLOB_SIZE_LIMIT: ' + sha)
            data = git('cat-file', 'blob', sha)
            require(hashlib.sha1(b'blob ' + str(len(data)).encode() + b'\0' + data).hexdigest() == sha, 'GIT_BLOB_MISMATCH: ' + sha)
            # Keep metadata/text only; large binaries are never held in this cache.
            if len(data) < 1048576:
                self.contents[sha] = data
            return data
        return self.contents[sha]

    def owner(self, path):
        if path in OVERRIDES:
            return 'resolved_v03', POLICY['resolved_blob_commit']
        if path in POLICY.get('source_file_owners', {}):
            declared = POLICY['source_file_owners'][path]
            require(SOURCES.get(declared['source']) == declared['commit'], 'EXPLICIT_SOURCE_OWNER_VERSION_CONFLICT: ' + path)
            return declared['source'], declared['commit']
        if path in PINS['shared_file_owners']:
            key = PINS['shared_file_owners'][path]
            return key, SOURCES[key]
        candidates = []
        for item in PINS['source_tree_owners']:
            if under(path, item['path']):
                candidates.append((len(item['path']), item['source'], SOURCES[item['source']]))
        for group in PINS['dependency_groups'].values():
            if group.get('source') in SOURCES:
                for prefix in group.get('paths', []):
                    if under(path, prefix):
                        candidates.append((len(prefix.rstrip('/')), group['source'], SOURCES[group['source']]))
        require(candidates, 'SOURCE_OWNER_UNMAPPED: ' + path)
        length = max(c[0] for c in candidates)
        winners = [c for c in candidates if c[0] == length]
        require(len({c[2] for c in winners}) == 1, 'SOURCE_PATH_VERSION_CONFLICT: ' + path)
        winner = next((c for c in winners if c[1] in ACTIVE), winners[0])
        return winner[1], winner[2]

    def files(self, path):
        generated = POLICY.get('generated_resources', {}).get(path)
        if generated:
            require(generated['kind'] == 'native_tunnel_resources' and generated['resource_only'] is True and generated['main_scene_run'] is False, 'GENERATED_RESOURCE_RULE_INVALID: ' + path)
            owner = generated['source']
            commit = SOURCES[owner]
            compiler = self.listing(commit, generated['compiler']).get(generated['compiler'])
            require(compiler == generated['compiler_blob'], 'GENERATED_COMPILER_VERSION_CONFLICT: ' + path)
            return {path: {'blob': None, 'commit': commit, 'owner': owner, 'generated': generated}}
        owner, commit = self.owner(path)
        if path in OVERRIDES:
            self.fetch(commit)
            actual = git('rev-parse', commit + ':' + path).decode().strip()
            require(actual == OVERRIDES[path], 'V03_OVERRIDE_CONFLICT: ' + path)
            return {path: {'blob': actual, 'commit': commit, 'owner': owner}}
        result = self.listing(commit, path)
        if path in POLICY.get('source_file_owners', {}):
            require(result.get(path) == POLICY['source_file_owners'][path]['blob'], 'EXPLICIT_SOURCE_BLOB_CONFLICT: ' + path)
        if not result and path.endswith(('.glb', '.gltf')):
            parent = posixpath.dirname(path)
            manifest_name = parent + '/parts/manifest.json'
            manifest = self.listing(commit, manifest_name).get(manifest_name)
            if manifest:
                document = json.loads(self.blob(manifest))
                require(document.get('filename') == posixpath.basename(path), 'MODEL_RESTORE_TARGET_CONFLICT: ' + path)
                parts = self.files(parent + '/parts')
                parts[path] = {'blob': manifest, 'commit': commit, 'owner': owner, 'restore_from': manifest_name}
                return parts
        if not result:
            restored = self.recovery.describe(path)
            if restored:
                if restored['recovery']['kind'] == 'release_source':
                    return self.recovery.beneath(posixpath.dirname(path))
                return {path: restored}
        require(result, 'SOURCE_FILE_OR_DIRECTORY_MISSING: ' + path)
        resolved = {}
        for name in result:
            if any(part in POLICY['skip_segments'] for part in PurePosixPath(name).parts):
                continue
            actual_owner, actual_commit = self.owner(name)
            if name in OVERRIDES or actual_commit != commit:
                resolved.update(self.files(name))
            else:
                resolved[name] = {'blob': result[name], 'commit': commit, 'owner': actual_owner}
        for target, restored in self.recovery.beneath(path).items():
            if target not in resolved: resolved[target] = restored
        return resolved


def unit_for(path, owner):
    matches = [(len(prefix), module) for prefix, module in ROOTS.items() if under(path, prefix)]
    if matches:
        return max(matches)[1]
    roots = [t['path'] for t in PINS['source_tree_owners'] if under(path, t['path']) and t['path'].startswith('metro2/assets/')]
    identity = max(roots, key=len).removeprefix('metro2/') if roots else 'shared/' + owner
    return 'support-' + re.sub('[^a-zA-Z0-9_-]', '-', identity)


def plan():
    require(os.environ.get('GITHUB_ACTIONS') == 'true', 'CI_ONLY: no preparation in Work')
    require(len(ACTIVE) == POLICY['active_modules'], 'ACTIVE_REGISTRY_COUNT_CONFLICT')
    require(BINDINGS['pins_sha256'] == digest((INTEGRATION / 'version_contracts_tz90_2_1.json').read_bytes()), 'SOURCE_REGISTRY_DIGEST_CONFLICT')
    graph = {k: list(v['dependencies']) for k, v in ACTIVE.items()}
    graph.update({k: [] for k in PINS['dependency_groups']})
    graph['integration_boot'] = []
    entries = schema_entries()
    repository = SourceRepository()
    known, modules, errors, links = {}, {}, {}, {}
    exclusions = set(PINS["preservation_policies"]["npc_pack_cleanup"]["exclude_runtime_paths"] + PINS["preservation_policies"]["uruchye_pack_cleanup"]["excluded_sources"])
    blocked = {v['scene_path'] for v in BINDINGS['modules'].values() if not v['loadable']}
    blocked.update(str(PurePosixPath(path).with_suffix('.gd')) for path in list(blocked))
    optional = {v['scene_path'] for v in BINDINGS['modules'].values()}
    for module, definition in ACTIVE.items():
        try:
            require(definition['source_kind'] in ['procedural', 'resource', 'package', 'mixed'], 'SOURCE_KIND_UNSUPPORTED: ' + module)
            require(definition['scene_path'] == PINS['modules'][module]['scene'] and definition['source_path'] == definition['scene_path'], 'SOURCE_ENTRY_CONFLICT: ' + module)
            require(definition['dependencies'] == PINS['modules'][module]['requires'], 'SOURCE_DEPENDENCY_CONFLICT: ' + module)
            closure = descendants(graph, module)
            todo = []
            for key in closure:
                todo += seed_paths(key)
                if key == 'integration_boot': todo += ['metro2/modules/core/module_catalog.gd', 'metro2/viewers/module_pack_loader.gd']
            own_files, seen = {}, set()
            while todo:
                seed = relative(todo.pop())
                if PurePosixPath(seed).suffix in POLICY['source_only_extensions']:
                    continue # Optional source/provenance links do not authorize runtime assets.
                if seed in seen:
                    continue
                seen.add(seed)
                acquired = repository.files(seed)
                for name, spec in acquired.items():
                    if PurePosixPath(name).suffix in POLICY['source_only_extensions']:
                        continue # Provenance/tooling links are not runtime resources.
                    if resource(name).removesuffix('.import').removesuffix('.remap') in exclusions:
                        require(seed != name, 'EXCLUDED_RESOURCE_EXPLICITLY_REQUIRED: ' + name)
                        continue
                    if name in own_files:
                        require(own_files[name] == spec, 'FILE_VERSION_CONFLICT: ' + name)
                        continue
                    if resource(name) in blocked:
                        require(seed != name, 'RETIRED_SCENE_DEPENDENCY: ' + name)
                        continue
                    own_files[name] = spec
                    if spec.get('generated'):
                        for dependency in spec['generated']['inputs']:
                            links.setdefault(name, set()).add(dependency)
                            todo.append(dependency)
                        continue # Index is produced by the pinned CI compiler, not Git.
                    if spec.get('recovery') or PurePosixPath(name).suffix not in TEXT or PurePosixPath(name).name in POLICY.get('provenance_only_manifests', []):
                        continue
                    data = repository.blob(spec['blob']).decode('utf-8')
                    if name.endswith('.json'):
                        document = json.loads(data)
                        for field in POLICY.get('nonloading_json_fields', {}).get(name, []): document.pop(field, None)
                        data = json.dumps(document, ensure_ascii=False)
                    refs = re.findall(r'''["']res://([^"'\r\n]+)["']''', data)
                    for ref in refs:
                        if 'res://' + ref in POLICY.get('nonloading_literals', {}).get(name, []): continue
                        if name.endswith('.json') and 'res://' + ref in exclusions: continue
                        ref = ref.split('::', 1)[0] # Godot subresource/metadata anchor, not part of a filename.
                        if name in POLICY['metadata_dispatchers'] and ('res://' + ref in optional or ref.startswith('modules/stations/')):
                            continue
                        # Dynamic construction cannot be treated as a confirmed file.
                        if '%' in ref or '{' in ref or '?' in ref:
                            prefix = re.split(r'[%{?]', ref, maxsplit=1)[0]
                            directory = posixpath.dirname(prefix)
                            require(directory and directory not in ['modules', 'assets', 'scripts'], 'DYNAMIC_RESOURCE_BINDING_REQUIRED: ' + name + ' -> ' + ref)
                            repository.owner(relative(directory))
                            ref = directory + '/'
                        target = relative(ref)
                        links.setdefault(name, set()).add(target)
                        todo.append(target)
                    if name.endswith('.gltf'):
                        document = json.loads(data)
                        for external in document.get('images', []) + document.get('buffers', []):
                            uri = unquote(external.get('uri', ''))
                            if uri and not uri.startswith('data:'):
                                require('://' not in uri, 'EXTERNAL_MODEL_RESOURCE_UNBOUND: ' + uri)
                                target = posixpath.normpath(posixpath.join(posixpath.dirname(name), uri))
                                links.setdefault(name, set()).add(target)
                                todo.append(target)
            require(len(own_files) <= POLICY['max_files_per_unit'], 'RESOURCE_FILE_LIMIT: ' + module)
            for name, spec in own_files.items():
                if name in known:
                    require(known[name] == spec, 'CROSS_MODULE_FILE_CONFLICT: ' + name)
                known[name] = spec
            modules[module] = {'closure': closure, 'files': sorted(own_files)}
        except Exception as error:
            errors[module] = str(error)
            modules[module] = {'closure': [], 'files': []}
    # Non-game boot/branding resources have no invented scene/module ID.
    # They are independent shared resource kits, taken from the same component
    # registry, and are not silently injected into gameplay dependencies.
    for component in BINDINGS.get('components', {}).values():
        if component.get('initialization_contract') in ['reference_only', 'not_a_game_module'] or component.get('loader_dependencies'): continue
        for path in component.get('source_paths', []):
            known.update(repository.files(path))
    units = {k: {'files': [], 'dependencies': [], 'error': errors.get(k)} for k in ACTIVE}
    for name, spec in known.items():
        spec['unit'] = unit_for(name, spec['owner'])
        units.setdefault(spec['unit'], {'files': [], 'dependencies': [], 'error': None})['files'].append(name)
    for module, info in modules.items():
        providers = sorted({known[p]['unit'] for p in info['files']})
        units[module]['dependencies'] = [p for p in providers if p != module]
    # Stage only a support pack's own dependency closure, never the union of
    # all consuming station worlds. Class-name edges are source dependencies too.
    classes = {}
    for path, spec in known.items():
        if path.endswith('.gd'):
            text = repository.blob(spec['blob']).decode('utf-8')
            match = re.search(r'^class_name\s+(\w+)', text, re.MULTILINE)
            if match:
                require(match[1] not in classes or classes[match[1]] == path, 'GLOBAL_CLASS_CONFLICT: ' + match[1])
                classes[match[1]] = path
    for path, spec in known.items():
        if path.endswith('.gd'):
            tokens = set(re.findall(r'\b\w+\b', repository.blob(spec['blob']).decode('utf-8')))
            for name in tokens & classes.keys():
                if classes[name] != path: links.setdefault(path, set()).add(classes[name])
    for unit, info in units.items():
        needed = set(info['files']) if unit not in ACTIVE else set(modules[unit]['files'])
        pending = list(needed)
        while pending:
            path = pending.pop()
            # A referenced resource provider is an atomic kit. In particular a
            # GLB's external textures/parts cannot be inferred from GDScript.
            for sibling in units[known[path]['unit']]['files']:
                if sibling not in needed:
                    needed.add(sibling)
                    pending.append(sibling)
            for reference in links.get(path, set()):
                targets = [p for p in known if under(p, reference)]
                if not targets:
                    info['error'] = 'RESOURCE_CLOSURE_UNRESOLVED: ' + reference
                for target in targets:
                    if target not in needed:
                        needed.add(target)
                        pending.append(target)
        info['stage_files'] = sorted(needed)
        info['dependencies'] = sorted({known[p]['unit'] for p in needed} - {unit})
    for unit, info in units.items():
        commits = {known[p]['commit'] for p in info['files']}
        info['source_commit'] = ACTIVE[unit]['source_commit'] if unit in ACTIVE else (next(iter(commits)) if len(commits) == 1 else None)
        if unit not in ACTIVE and len(commits) != 1: info['error'] = 'SUPPORT_SOURCE_COMPOSITION_UNRESOLVED'
    group_units = {}
    for key in entries:
        if key in ACTIVE:
            continue
        required = seed_paths(key)
        if key == 'integration_boot': required += ['metro2/modules/core/module_catalog.gd', 'metro2/viewers/module_pack_loader.gd']
        owners = {known[p]['unit'] for p in known if any(under(p, prefix) for prefix in required)}
        expanded, pending = set(owners), list(owners)
        while pending:
            for dependency in units[pending.pop()]['dependencies']:
                if dependency not in expanded:
                    expanded.add(dependency)
                    pending.append(dependency)
        group_units[key] = sorted(expanded)
    tool_hash = digest(b''.join(p.read_bytes() for p in sorted((INTEGRATION / 'ci').glob('*')) if p.is_file()) + (REPO / 'metro2/tools/automated_deploy/pack_module.gd').read_bytes())
    output = {'format': 'metro2.resource-plan/1', 'godot': POLICY['godot'], 'entries': entries,
              'source_commits': SOURCES, 'shared_sources': PINS['shared_file_owners'],
              'file_pins': {resource(p): v for p, v in OVERRIDES.items()},
              'modules': modules, 'group_units': group_units, 'units': units, 'files': known, 'errors': errors, 'jobs': []}
    for unit, info in units.items():
        if info['error']:
            continue # Preserve the diagnostic in the plan; do not install Godot for a doomed job.
        for platform, profile in POLICY['profiles'].items():
            selected_platform = os.environ.get('METRO_RESOURCE_PLATFORM', '')
            require(not selected_platform or selected_platform in POLICY['profiles'], 'RESOURCE_PLATFORM_UNSUPPORTED')
            if selected_platform and platform != selected_platform: continue
            identity = {'unit': unit, 'files': {p: known[p] for p in info['stage_files']}, 'godot': POLICY['godot'], 'platform': platform, 'profile': profile, 'tool_hash': tool_hash}
            output['jobs'].append({'unit': unit, 'platform': platform, 'fingerprint': digest(canonical(identity))})
    require(output['jobs'], 'NO_PREPARABLE_RESOURCE_UNITS: inspect plan diagnostics')
    require(len(output['jobs']) <= POLICY['max_matrix_jobs'], 'MATRIX_LIMIT_EXCEEDED')
    write(CI / 'plan.json', output)
    with open(os.environ['GITHUB_OUTPUT'], 'a') as stream:
        stream.write('matrix=' + json.dumps({'include': output['jobs']}, separators=(',', ':')) + '\n')
    print('Pinned modules:', len(ACTIVE), 'resource units:', len(units), 'unresolved modules:', len(errors))
    if errors: print(json.dumps({'module_errors': errors}, ensure_ascii=False, indent=2), flush=True)


def restore_parts(stage):
    restored = []
    for path in sorted(stage.glob('**/parts/manifest.json')):
        document = json.loads(path.read_text())
        filename = document.get('filename', '')
        require(filename and PurePosixPath(filename).name == filename and isinstance(document.get('parts'), list), 'MODEL_PART_MANIFEST_INVALID: ' + str(path))
        target = path.parent.parent / filename
        checksum, size = hashlib.sha256(), 0
        with target.open('wb') as out:
            for part in document['parts']:
                require(PurePosixPath(part['name']).name == part['name'], 'MODEL_PART_PATH_INVALID')
                data = (path.parent / part['name']).read_bytes()
                require(len(data) == part['size'] and digest(data) == part['sha256'], 'MODEL_PART_CORRUPT: ' + part['name'])
                out.write(data)
                checksum.update(data)
                size += len(data)
        require(size == document['size'] and checksum.hexdigest() == document['sha256'], 'RESTORED_MODEL_HASH_CONFLICT: ' + filename)
        restored.append((target.relative_to(stage).as_posix(), path.relative_to(stage).as_posix()))
    return restored


def command_log(command, log):
    with log.open('wb') as stream:
        process = subprocess.run(command, cwd=REPO, stdout=stream, stderr=subprocess.STDOUT, timeout=POLICY['process_timeout_seconds'])
    text = log.read_text(errors='replace')
    require(process.returncode == 0 and not any(token in text for token in ['SCRIPT ERROR', 'Parse Error', 'ERROR:']), 'GODOT_PREPARATION_FAILED: ' + str(log) + '\n' + text[-6000:])


def prepare(unit, platform, fingerprint):
    require(os.environ.get('GITHUB_ACTIONS') == 'true', 'CI_ONLY: no local import or packing')
    plan_data = json.loads((CI / 'plan.json').read_text())
    job = next(j for j in plan_data['jobs'] if j['unit'] == unit and j['platform'] == platform)
    require(job['fingerprint'] == fingerprint, 'CACHE_IDENTITY_CONFLICT')
    info = plan_data['units'][unit]
    output, cache, stage = CI / 'output', CI / 'cache', CI / 'stage'
    output.mkdir(parents=True, exist_ok=True)
    cache.mkdir(parents=True, exist_ok=True)
    status = {'module_id': unit, 'resource_set_kind': 'module' if unit in ACTIVE else 'shared_resources', 'source_commit': info['source_commit'], 'platform': platform,
              'artifact_name': 'metro2-resources-' + unit + '-' + platform, 'resource_paths': [],
              'dependencies': info['dependencies'], 'content_hash': None, 'preparation_status': 'FAILED',
              'fingerprint': fingerprint}
    try:
        require(unit not in ACTIVE or platform in ACTIVE[unit]['platform_support'], 'PLATFORM_UNSUPPORTED: ' + unit + ':' + platform)
        require(not info['error'], 'SOURCE_PREPARATION_BLOCKED: ' + str(info['error']))
        cached = cache / 'prepared.json'
        valid_cache = False
        if cached.exists():
            saved = json.loads(cached.read_text())
            file = cache / saved['file']
            valid_cache = saved['fingerprint'] == fingerprint and file.exists() and file_digest(file) == saved['sha256']
        if not valid_cache:
            require(shutil.disk_usage(CI).free > POLICY['max_source_bytes_per_unit'] * 2, 'INSUFFICIENT_RUNNER_STORAGE')
            stage.mkdir(parents=True, exist_ok=True)
            repository, source_map, total = SourceRepository(), {}, 0
            # Batch-fetch only selected blobs, using the same partial-clone
            # protocol as Git's promisor-object fetch (no branch overlays).
            commits = sorted({plan_data['files'][p]['commit'] for p in info['stage_files']})
            for commit in commits:
                repository.fetch(commit)
            blobs = sorted({plan_data['files'][p]['blob'] for p in info['stage_files'] if plan_data['files'][p].get('blob')})
            for offset in range(0, len(blobs), 128):
                git('-c', 'fetch.negotiationAlgorithm=noop', 'fetch', '--filter=blob:none', '--no-tags', '--no-write-fetch-head', 'origin', '--stdin', data=('\n'.join(blobs[offset:offset+128])+'\n').encode())
            for path in info['stage_files']:
                spec = plan_data['files'][path]
                local = stage / path.removeprefix('metro2/')
                local.parent.mkdir(parents=True, exist_ok=True)
                if spec.get('recovery') or spec.get('generated'):
                    source_map[resource(path)] = spec['unit']
                    continue
                if spec.get('restore_from'):
                    source_map[resource(path)] = spec['unit']
                    continue
                data = repository.blob(spec['blob'])
                if data.startswith(b'version https://git-lfs.github.com/spec/v1'):
                    pointer = data.decode()
                    data = run(['git', 'lfs', 'smudge'], data=data).stdout
                    expected = re.search(r'oid sha256:([0-9a-f]{64})', pointer)
                    require(expected and digest(data) == expected[1], 'LFS_RESOURCE_UNRESOLVED: ' + path)
                total += len(data)
                require(total <= POLICY['max_source_bytes_per_unit'], 'SOURCE_SIZE_LIMIT_EXCEEDED')
                local.write_bytes(data)
                source_map[resource(path)] = spec['unit']
            specifications = {p: plan_data['files'][p] for p in info['stage_files']}
            repository.recovery.materialize(specifications, stage, source_map, INTEGRATION / 'ci/recover_sources.gd', output / 'source-recovery.log')
            total += sum((stage / p.removeprefix('metro2/')).stat().st_size for p, spec in specifications.items() if spec.get('recovery'))
            require(total <= POLICY['max_source_bytes_per_unit'], 'RECOVERED_SOURCE_SIZE_LIMIT_EXCEEDED')
            for target, manifest in restore_parts(stage):
                total += (stage / target).stat().st_size
                require(total <= POLICY['max_source_bytes_per_unit'], 'RESTORED_SOURCE_SIZE_LIMIT_EXCEEDED')
                source_map['res://' + target] = source_map['res://' + manifest]
            # Remove stale remaps, preserve original .import settings; the sole
            # editor import regenerates actual platform artifacts below.
            for remap in stage.glob('**/*.remap'):
                remap.unlink()
            profile = POLICY['profiles'][platform]
            (stage / 'project.godot').write_text('config_version=5\n[application]\nconfig/name="MetroResourcePreparation"\n[rendering]\nrenderer/rendering_method="gl_compatibility"\ntextures/vram_compression/import_s3tc_bptc='+str(profile['s3tc_bptc']).lower()+'\ntextures/vram_compression/import_etc2_astc='+str(profile['etc2_astc']).lower()+'\n')
            helper = stage / 'tools/automated_deploy/pack_module.gd'
            helper.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(REPO / 'metro2/tools/automated_deploy/pack_module.gd', helper)
            command_log(['godot', '--headless', '--path', str(stage), '--editor', '--import'], output / 'import.log')
            materialize_generated(specifications, stage, source_map, unit, platform, CI, POLICY, command_log)
            write(CI / 'pack-control.json', {'unit': unit, 'platform': platform, 'sources': source_map,
                  'output': str(cache / 'resources.pck.partial'), 'metadata': str(cache / 'packed.json'),
                  'excluded': PINS['preservation_policies']['npc_pack_cleanup']['exclude_runtime_paths'] + PINS['preservation_policies']['uruchye_pack_cleanup']['excluded_sources']})
            os.environ['METRO_RESOURCE_CONTROL'] = str(CI / 'pack-control.json')
            command_log(['godot', '--headless', '--path', str(stage), '--script', str(INTEGRATION / 'ci/pack_resources.gd')], output / 'pack.log')
            pack = cache / 'resources.pck.partial'
            require(pack.exists() and 0 < pack.stat().st_size <= POLICY['max_pack_bytes'], 'PACK_SIZE_LIMIT_OR_MISSING_OUTPUT')
            pack.replace(cache / 'resources.pck')
            packed = json.loads((cache / 'packed.json').read_text())
            saved = dict(packed, file='resources.pck', sha256=file_digest(cache / 'resources.pck'), fingerprint=fingerprint)
            write(cached, saved)
        else:
            (output / 'cache.log').write_text('Exact compatible resource cache verified; import and packing skipped.\n')
        pack_name = unit + '-' + platform + '-' + saved['sha256'][:20] + '.pck'
        binary = cache / saved['file']
        size = binary.stat().st_size
        chunks = []
        if platform == 'web' and size > POLICY['http_chunk_bytes']:
            with binary.open('rb') as stream:
                index = 0
                while True:
                    block = stream.read(POLICY['http_chunk_bytes'])
                    if not block: break
                    index += 1
                    part = pack_name + '.part%03d' % index
                    (output / part).write_bytes(block)
                    chunks.append({'file': part, 'bytes': len(block), 'sha256': digest(block)})
        else:
            shutil.copyfile(binary, output / pack_name)
        status.update(resource_paths=sorted(saved['resource_hashes']), content_hash=saved['sha256'], preparation_status='PREPARED', file=pack_name, resource_hashes=saved['resource_hashes'], bytes=size)
        if chunks: status['chunks'] = chunks
        status['resource_dependencies'] = saved.get('resource_dependencies', {})
        status['script_classes'] = saved.get('script_classes', [])
        # Recipe is refreshed only after the immutable actual-input fingerprint
        # and complete cached PCK checksum match, never from desired pins alone.
        status['recipe'] = {k: plan_data[k] for k in ['source_commits', 'shared_sources', 'file_pins']}
        status['source_inputs'] = {p: plan_data['files'][p] for p in info['stage_files']}
    except Exception as error:
        status['error'] = str(error)
        raise
    finally:
        write(output / 'resource-kit.json', status)


def collect():
    plan_data = json.loads((CI / 'plan.json').read_text())
    records, errors = {}, []
    for manifest in sorted((CI / 'artifacts').glob('**/resource-kit.json')):
        item = json.loads(manifest.read_text())
        if item.get('preparation_status') == 'PREPARED':
            checksum, length, valid = hashlib.sha256(), 0, True
            pieces = item.get('chunks', [{'file': item['file'], 'bytes': item['bytes'], 'sha256': item['content_hash']}])
            for piece in pieces:
                require(PurePosixPath(piece['file']).name == piece['file'], 'ARTIFACT_PATH_INVALID')
                binary = manifest.parent / piece['file']
                if not binary.is_file() or file_digest(binary) != piece['sha256'] or binary.stat().st_size != piece['bytes']:
                    valid = False
                    break
                with binary.open('rb') as stream:
                    for block in iter(lambda: stream.read(1048576), b''):
                        checksum.update(block)
                        length += len(block)
            if not valid or length != item['bytes'] or checksum.hexdigest() != item['content_hash']:
                item['preparation_status'] = 'FAILED'
                item['error'] = 'ACTUAL_ARTIFACT_HASH_CONFLICT'
        records[(item['module_id'], item['platform'])] = item
    for platform in sorted({job['platform'] for job in plan_data['jobs']}):
        receipt = {'format': 'metro2.module-assembly/1', **{k: plan_data[k] for k in ['source_commits', 'shared_sources', 'file_pins']}, 'modules': {}, 'packages': {}, 'module_packages': {}, 'directory_files': {}}
        platform_paths, unit_packages = {}, {}
        for unit in plan_data['units']:
            item = records.get((unit, platform), {})
            if item.get('preparation_status') != 'PREPARED':
                errors.append({'module_id': unit, 'platform': platform, 'error': item.get('error', 'ARTIFACT_MISSING')})
                continue
            require(item['fingerprint'] == next(j['fingerprint'] for j in plan_data['jobs'] if j['unit'] == unit and j['platform'] == platform), 'ARTIFACT_FINGERPRINT_CONFLICT: ' + unit)
            pack_id = unit + '@' + item['content_hash']
            unit_packages[unit] = pack_id
            pack = {**item['recipe'], 'sha256': item['content_hash'], 'resource_hashes': item['resource_hashes'], 'provides': {}, 'platform_support': [platform], 'bytes': item['bytes'], 'file': item['file']}
            if item.get('chunks'): pack['chunks'] = item['chunks']
            if platform == 'android':
                pack['package_path'] = 'res://resource-kits/' + item['file']
            for path, checksum in item['resource_hashes'].items():
                require(path not in platform_paths or platform_paths[path] == checksum, 'PACK_RESOURCE_PATH_CONFLICT: ' + path)
                platform_paths[path] = checksum
            receipt['packages'][pack_id] = pack
        classes = {}
        for unit in plan_data['units']:
            item = records.get((unit, platform), {})
            if item.get('preparation_status') != 'PREPARED': continue
            for source, dependencies in item.get('resource_dependencies', {}).items():
                for target in dependencies:
                    if target not in platform_paths and target + '.remap' not in platform_paths and target + '.import' not in platform_paths:
                        errors.append({'module_id': unit, 'platform': platform, 'error': 'PREPARED_RESOURCE_DEPENDENCY_MISSING: ' + source + ' -> ' + target})
            for entry in item.get('script_classes', []):
                name = entry['class']
                require(name not in classes or classes[name] == entry, 'SCRIPT_CLASS_VERSION_CONFLICT: ' + name)
                classes[name] = entry
        write(CI / 'index' / ('script-classes-' + platform + '.json'), {'classes': list(classes.values()), 'host_requirement': 'Include these actual class registrations in the boot project through its normal CI import. Do not mount conflicting per-kit global class caches.'})
        # A module is authorized only if EVERY actual resource owner in its
        # source closure has a successfully prepared, compatible artifact.
        for module, composition in plan_data['modules'].items():
            needed = {plan_data['files'][p]['unit'] for p in composition['files']} | {module}
            if module in plan_data['errors'] or not needed.issubset(unit_packages):
                continue
            for key in composition['closure']:
                group = PINS['dependency_groups'].get(key, {})
                if group.get('status') == 'requires_future_implementation':
                    continue
                key_units = needed if key == module else set(plan_data['group_units'].get(key, []))
                if not key_units or not key_units.issubset(unit_packages): continue
                key_packs = sorted(unit_packages[u] for u in key_units)
                receipt['module_packages'][key] = key_packs
                # The root kit attests a source module's complete closure; support
                # groups attest only their own minimal dependency packs.
                provider_unit = module if key == module else sorted(key_units)[0]
                receipt['packages'][unit_packages[provider_unit]]['provides'][key] = plan_data['entries'][key]
                for prefix in group.get('paths', []):
                    if prefix.endswith('/'):
                        receipt['directory_files'][resource(prefix)] = sorted(p for p in platform_paths if p.startswith(resource(prefix)))
        # Keep prepared support units discoverable too; packs with no source
        # proof are not registered automatically by the unified loader.
        for pack in receipt['packages'].values():
            if not pack['provides']:
                for key, selected in receipt['module_packages'].items():
                    if pack['file'] in [receipt['packages'][p]['file'] for p in selected]:
                        pack['provides'][key] = plan_data['entries'][key]
                        break
        receipt['packages'] = {k: v for k, v in receipt['packages'].items() if v['provides']}
        write(CI / 'index' / ('assembly-receipt-' + platform + '.json'), receipt)
    write(CI / 'index/resource-preparation-status.json', {'format': 'metro2.resource-preparation-status/1', 'ready': not errors and not plan_data['errors'], 'errors': errors, 'module_errors': plan_data['errors'], 'kits': list(records.values())})
    if errors or plan_data['errors']:
        # The reason must also be visible without downloading a status artifact.
        print(json.dumps({'module_errors': plan_data['errors'], 'artifact_errors': errors}, ensure_ascii=False, indent=2), flush=True)
    require(not errors and not plan_data['errors'], 'RESOURCE_PREPARATION_INCOMPLETE: see machine-readable status and job logs')


def main():
    require(os.environ.get('GITHUB_ACTIONS') == 'true', 'CI_ONLY: do not run in Work')
    parser = argparse.ArgumentParser()
    parser.add_argument('command', choices=['plan', 'prepare', 'collect'])
    parser.add_argument('--unit')
    parser.add_argument('--platform', choices=list(POLICY['profiles']))
    parser.add_argument('--fingerprint')
    args = parser.parse_args()
    if args.command == 'plan': plan()
    elif args.command == 'prepare': prepare(args.unit, args.platform, args.fingerprint)
    else: collect()


if __name__ == '__main__':
    main()
