"""CI-only restoration of exact archived sources and approved texture pixels."""
import hashlib
import json
import os
import subprocess
import urllib.request
import zipfile
from pathlib import Path


class SourceRecovery:
    def __init__(self, repository, git, pins, policy, ci):
        self.repository, self.git = repository, git
        self.pins, self.policy, self.ci = pins, policy, ci
        self.rules = policy.get('source_recoveries', {})
        self.snapshot = pins['registry']['source_of_truth']['publication']['commit']
        self.metadata = None

    def publication(self):
        if self.metadata is None:
            self.repository.fetch(self.snapshot)
            self.metadata = {name: json.loads(self.git('show', self.snapshot + ':metro2/module-viewer/' + name))
                             for name in ['module-packs.json', 'pack-resources.json', 'module-deploy-state.json']}
        return self.metadata

    def describe(self, path):
        rule = self.rules.get(path)
        if not rule:
            return None
        module = rule['source']
        commit = self.pins['sources'][module]['commit']
        publication = self.publication()
        if publication['module-deploy-state.json']['modules'][module]['source_commit'] != commit:
            raise RuntimeError('RECOVERY_PUBLICATION_SOURCE_CONFLICT: ' + path)
        requested = 'res://' + path.removeprefix('metro2/')
        probe = rule.get('proof_resource', requested)
        all_files = publication['pack-resources.json']['resources']
        candidates = publication['module-packs.json']['modules'][module]
        prefix = 'res://.godot/imported/' + probe.rsplit('/', 1)[-1] + '-' + hashlib.md5(probe.encode()).hexdigest()
        providers = [key for key in candidates if any(p == probe or p in [probe+'.import', probe+'.remap'] or p.startswith(prefix) for p in all_files[key])]
        if not providers:
            raise RuntimeError('RECOVERY_PROOF_NOT_PUBLISHED: ' + probe)
        packs = {}
        for key in providers:
            info = publication['module-packs.json']['packs'][key]
            expected = self.pins['registry']['packages'][key]['expected_sha256']
            if info['sha256'] != expected:
                raise RuntimeError('RECOVERY_PACK_VERSION_CONFLICT: ' + key)
            packs[key] = info
        return {'blob': None, 'commit': commit, 'owner': module,
                'recovery': {**rule, 'snapshot': self.snapshot, 'packs': packs}}

    def beneath(self, prefix):
        return {p: self.describe(p) for p in self.rules if p == prefix.rstrip('/') or p.startswith(prefix.rstrip('/') + '/')}

    def _pack(self, key, info):
        folder = self.ci / 'recovery-inputs'
        folder.mkdir(parents=True, exist_ok=True)
        target = folder / (info['sha256'] + '.pck')
        if target.exists() and self._hash(target) == info['sha256']:
            return target
        files = info.get('chunks') or [{'file': info['file'], 'bytes': info['bytes'], 'sha256': info['sha256']}]
        with target.open('wb') as stream:
            for piece in files:
                name = 'metro2/module-viewer/' + piece['file']
                if '..' in Path(name).parts:
                    raise RuntimeError('RECOVERY_PACK_PATH_INVALID')
                data = self.git('show', self.snapshot + ':' + name)
                if len(data) != piece['bytes'] or hashlib.sha256(data).hexdigest() != piece['sha256']:
                    raise RuntimeError('RECOVERY_PACK_CHUNK_CORRUPT: ' + key)
                stream.write(data)
        if target.stat().st_size != info['bytes'] or self._hash(target) != info['sha256']:
            raise RuntimeError('RECOVERY_PACK_HASH_CONFLICT: ' + key)
        return target

    @staticmethod
    def _hash(path):
        result = hashlib.sha256()
        with path.open('rb') as stream:
            for block in iter(lambda: stream.read(1048576), b''):
                result.update(block)
        return result.hexdigest()

    def materialize(self, specifications, stage, source_map, helper, log):
        selected = {p: spec['recovery'] for p, spec in specifications.items() if spec.get('recovery')}
        if not selected:
            return
        if os.environ.get('GITHUB_ACTIONS') != 'true':
            raise RuntimeError('CI_ONLY_SOURCE_RECOVERY')
        root = self.ci / 'recovery'
        root.mkdir(parents=True, exist_ok=True)
        (root / 'project.godot').write_text('config_version=5\n[rendering]\nrenderer/rendering_method="gl_compatibility"\n')
        packs, entries = {}, []
        for path, rule in selected.items():
            for key, info in rule['packs'].items():
                packs[key] = str(self._pack(key, info))
            if rule['kind'] == 'published_texture':
                entries.append({'kind': 'texture', 'resource': 'res://' + path.removeprefix('metro2/'),
                                'output': str(stage / path.removeprefix('metro2/'))})
        archives = {rule['archive']['sha256']: rule['archive'] for rule in selected.values() if rule['kind'] == 'release_source'}
        for checksum, archive in archives.items():
            entries.append({'kind': 'bytes', 'resource': archive['proof_resource'], 'output': str(root / (checksum + '.json'))})
        control = root / 'request.json'
        control.write_text(json.dumps({'packs': list(packs.values()), 'entries': entries, 'result': str(root / 'result.json')}))
        environment = dict(os.environ, METRO_SOURCE_RECOVERY=str(control), LIBGL_ALWAYS_SOFTWARE='1')
        # Texture readback requires real resource storage, not a headless dummy
        # RenderingServer. No main scene, nodes, screenshots or render loop.
        command = ['xvfb-run', '-a', 'godot', '--display-driver', 'x11', '--rendering-method', 'gl_compatibility',
                   '--rendering-driver', 'opengl3', '--audio-driver', 'Dummy', '--disable-render-loop',
                   '--path', str(root), '--script', str(helper)]
        with log.open('wb') as stream:
            completed = subprocess.run(command, env=environment, stdout=stream, stderr=subprocess.STDOUT,
                                       timeout=self.policy['process_timeout_seconds'])
        text = log.read_text(errors='replace')
        if completed.returncode or any(v in text for v in ['SCRIPT ERROR', 'Parse Error', 'ERROR:']):
            raise RuntimeError('SOURCE_RECOVERY_FAILED: ' + text[-6000:])
        evidence = json.loads((root / 'result.json').read_text())
        for checksum, archive in archives.items():
            target = root / (checksum + '.zip')
            if not target.exists() or self._hash(target) != checksum:
                with urllib.request.urlopen(archive['url'], timeout=120) as response, target.open('wb') as stream:
                    total = 0
                    while True:
                        block = response.read(1048576)
                        if not block: break
                        total += len(block)
                        if total > archive['bytes']: raise RuntimeError('RECOVERY_ARCHIVE_SIZE_LIMIT')
                        stream.write(block)
            if target.stat().st_size != archive['bytes'] or self._hash(target) != checksum:
                raise RuntimeError('RECOVERY_ARCHIVE_HASH_CONFLICT')
            expected = json.loads((root / (checksum + '.json')).read_text())
            with zipfile.ZipFile(target) as saved:
                recipe = json.loads(saved.read('assets/cab_r21/cab_r21.json'))
                if recipe.get('entry_version') != 'cab-r2.1' or expected.get('entry_version') != 'cab-r2.1' or recipe.get('source_commit') != archive['original_source_commit'] or recipe.get('glb_sha256') != expected.get('glb_sha256'):
                    raise RuntimeError('CAB_ARCHIVE_RECIPE_VERSION_CONFLICT')
                glb = saved.read('assets/cab_r21/cab_r21.glb')
                if hashlib.sha256(glb).hexdigest() != expected['glb_sha256']:
                    raise RuntimeError('CAB_ARCHIVE_GEOMETRY_HASH_CONFLICT')
                for path, rule in selected.items():
                    if rule['kind'] != 'release_source' or rule['archive']['sha256'] != checksum: continue
                    member = rule['member']
                    item = saved.getinfo(member)
                    if item.file_size > 134217728: raise RuntimeError('RECOVERY_MEMBER_SIZE_LIMIT')
                    data = (root / (checksum + '.json')).read_bytes() if member.endswith('/cab_r21.json') else saved.read(item)
                    if member.endswith('.mp3') and hashlib.sha256(data).hexdigest() != expected['audio'][Path(member).name]:
                        raise RuntimeError('CAB_ARCHIVE_AUDIO_HASH_CONFLICT')
                    destination = stage / path.removeprefix('metro2/')
                    destination.parent.mkdir(parents=True, exist_ok=True)
                    destination.write_bytes(data)
                    evidence.append({'resource': 'res://' + path.removeprefix('metro2/'), 'kind': 'archived_original',
                                     'sha256': hashlib.sha256(data).hexdigest(), 'archive_sha256': checksum})
        for path in selected:
            if not (stage / path.removeprefix('metro2/')).is_file():
                raise RuntimeError('RECOVERED_SOURCE_MISSING: ' + path)
            source_map['res://' + path.removeprefix('metro2/')] = specifications[path]['unit']
        (log.parent / 'source-recovery.json').write_text(json.dumps({'sources': evidence}, ensure_ascii=False))
