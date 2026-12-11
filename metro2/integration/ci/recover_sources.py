"""CI-only restoration of exact archived sources and approved texture pixels."""
import hashlib
import json
import os
import re
import struct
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

    @staticmethod
    def _member(pack, resource):
        """Read an exact unencrypted Godot 4.3 PCK member, without mounting it."""
        with Path(pack).open('rb') as stream:
            length = stream.seek(0, 2)
            stream.seek(0)
            header = stream.read(100)
            if len(header) != 100 or header[:4] != b'GDPC':
                raise RuntimeError('RECOVERY_PCK_HEADER_INVALID')
            version, major, minor, patch, flags = struct.unpack_from('<5I', header, 4)
            base = struct.unpack_from('<Q', header, 24)[0]
            count = struct.unpack_from('<I', header, 96)[0]
            if (version, major, minor, flags) != (2, 4, 3, 0) or count > 100000 or not 100 <= base <= length:
                raise RuntimeError('RECOVERY_PCK_FORMAT_UNSUPPORTED')
            found = None
            for _ in range(count):
                raw = stream.read(4)
                if len(raw) != 4:
                    raise RuntimeError('RECOVERY_PCK_INDEX_TRUNCATED')
                size = struct.unpack('<I', raw)[0]
                if not 1 <= size <= 16384:
                    raise RuntimeError('RECOVERY_PCK_PATH_INVALID')
                name = stream.read(size).rstrip(b'\0').decode('utf-8')
                record = stream.read(36)
                if len(record) != 36:
                    raise RuntimeError('RECOVERY_PCK_INDEX_TRUNCATED')
                offset, size, checksum, entry_flags = struct.unpack('<QQ16sI', record)
                if name == resource:
                    if found is not None or entry_flags or size > 134217728 or base + offset + size > length:
                        raise RuntimeError('RECOVERY_PCK_MEMBER_INVALID: ' + resource)
                    found = (base + offset, size, checksum)
            if stream.tell() > base:
                raise RuntimeError('RECOVERY_PCK_INDEX_OVERLAP')
            if found is None:
                return None
            offset, size, checksum = found
            if offset < base:
                raise RuntimeError('RECOVERY_PCK_MEMBER_OFFSET_INVALID')
            stream.seek(offset)
            data = stream.read(size)
            if len(data) != size or hashlib.md5(data).digest() != checksum:
                raise RuntimeError('RECOVERY_PCK_MEMBER_CORRUPT: ' + resource)
            return data

    def _published_bytes(self, packs, resource):
        matches = [data for pack in packs.values() if (data := self._member(pack, resource)) is not None]
        if not matches:
            raise RuntimeError('RECOVERY_PUBLISHED_MEMBER_MISSING: ' + resource)
        if any(data != matches[0] for data in matches[1:]):
            raise RuntimeError('RECOVERY_PUBLISHED_MEMBER_CONFLICT: ' + resource)
        return matches[0]

    def _texture_payload(self, packs, resource, root):
        # Godot 4.3 scene/resources/compressed_texture.cpp: 36-byte GST2
        # header, image header, then the original encoded lossless image.
        remap = self._published_bytes(packs, resource + '.remap').decode('utf-8')
        paths = re.findall(r'^path="([^"\n]+)"\s*$', remap, re.M)
        expected = 'res://.godot/imported/' + resource.rsplit('/', 1)[-1] + '-' + hashlib.md5(resource.encode()).hexdigest() + '.ctex'
        if paths != [expected]:
            raise RuntimeError('RECOVERY_TEXTURE_REMAP_CONFLICT: ' + resource)
        data = self._published_bytes(packs, expected)
        if len(data) < 56 or data[:4] != b'GST2':
            raise RuntimeError('RECOVERY_TEXTURE_HEADER_INVALID: ' + resource)
        version, width, height = struct.unpack_from('<3I', data, 4)
        encoding, image_width, image_height, mipmaps, image_format, size = struct.unpack_from('<IHHIII', data, 36)
        if version != 1 or not 0 < width <= 16384 or not 0 < height <= 16384 or (width, height) != (image_width, image_height) or mipmaps or image_format not in (4, 5) or size != len(data) - 56:
            raise RuntimeError('RECOVERY_TEXTURE_FORMAT_UNSUPPORTED: ' + resource)
        payload = data[56:]
        if encoding == 1 and payload.startswith(b'\x89PNG\r\n\x1a\n'):
            extension = '.png'
        elif encoding == 2 and payload[:4] == b'RIFF' and payload[8:16] == b'WEBPVP8L' and struct.unpack_from('<I', payload, 4)[0] + 8 == len(payload):
            extension = '.webp'
        else:
            raise RuntimeError('RECOVERY_TEXTURE_NOT_LOSSLESS: ' + resource)
        checksum = hashlib.sha256(data).hexdigest()
        target = root / (checksum + extension)
        target.write_bytes(payload)
        return {'input': str(target), 'width': width, 'height': height,
                'ctex_resource': expected, 'ctex_sha256': checksum}

    def materialize(self, specifications, stage, source_map, helper, log):
        selected = {p: spec['recovery'] for p, spec in specifications.items() if spec.get('recovery')}
        if not selected:
            return
        if os.environ.get('GITHUB_ACTIONS') != 'true':
            raise RuntimeError('CI_ONLY_SOURCE_RECOVERY')
        root = self.ci / 'recovery'
        root.mkdir(parents=True, exist_ok=True)
        (root / 'project.godot').write_text('config_version=5\n')
        packs, entries, provenance = {}, [], {}
        for rule in selected.values():
            for key, info in rule['packs'].items():
                packs[key] = str(self._pack(key, info))
        for path, rule in selected.items():
            if rule['kind'] == 'published_texture':
                resource = 'res://' + path.removeprefix('metro2/')
                payload = self._texture_payload(packs, resource, root)
                provenance[resource] = {key: payload[key] for key in ['ctex_resource', 'ctex_sha256']}
                entries.append({'resource': resource, **payload,
                                'output': str(stage / path.removeprefix('metro2/'))})
        archives = {rule['archive']['sha256']: rule['archive'] for rule in selected.values() if rule['kind'] == 'release_source'}
        for checksum, archive in archives.items():
            (root / (checksum + '.json')).write_bytes(self._published_bytes(packs, archive['proof_resource']))
        evidence = []
        if entries:
            control = root / 'request.json'
            control.write_text(json.dumps({'entries': entries, 'result': str(root / 'result.json')}))
            environment = dict(os.environ, METRO_SOURCE_RECOVERY=str(control))
            # CPU Image decoding only: no ResourceLoader, rendering or scenes.
            command = ['godot', '--headless', '--path', str(root), '--script', str(helper)]
            with log.open('wb') as stream:
                completed = subprocess.run(command, env=environment, stdout=stream, stderr=subprocess.STDOUT,
                                           timeout=self.policy['process_timeout_seconds'])
            text = log.read_text(errors='replace')
            if completed.returncode or any(v in text for v in ['SCRIPT ERROR', 'Parse Error', 'ERROR:']):
                raise RuntimeError('SOURCE_RECOVERY_FAILED: ' + text[-6000:])
            evidence = json.loads((root / 'result.json').read_text())
            for item in evidence:
                item.update(provenance[item['resource']])
        else:
            log.write_text('Verified archived recipe bytes extracted without resource mounting.\n')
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
        (log.parent / 'source-recovery.json').write_text(json.dumps({'publication_commit': self.snapshot, 'packs': {key: rule_info['sha256'] for rule in selected.values() for key, rule_info in rule['packs'].items()}, 'sources': evidence}, ensure_ascii=False))
