"""Select live Pages payloads without deleting archived publications from Git."""
from pathlib import Path
import hashlib
import json
import re
import struct


def world_files(pack):
    """Read static-world JSON indexes from an unencrypted Godot 4.3 PCK.

    This reads the archive directory and JSON data only; no Godot scene runs.
    """
    records = {}
    with Path(pack).open('rb') as stream:
        def read(size):
            data = stream.read(size)
            if len(data) != size:
                raise RuntimeError('Truncated resource pack: '+str(pack))
            return data

        magic, version, major, minor, patch, flags, base = struct.unpack('<6IQ', read(32))
        if magic != 0x43504447 or version != 2 or flags & 1:
            raise RuntimeError('Unsupported/encrypted resource pack: '+str(pack))
        read(64)
        count, = struct.unpack('<I', read(4))
        indexes = []
        for _ in range(count):
            length, = struct.unpack('<I', read(4))
            if length > 1024*1024:
                raise RuntimeError('Invalid PCK resource path')
            name = read(length).rstrip(b'\0').decode('utf-8')
            offset, size = struct.unpack('<QQ', read(16))
            read(16)  # Native per-file MD5.
            file_flags, = struct.unpack('<I', read(4))
            if name.endswith('.json') and '/prebuilt/' in name:
                if file_flags & 1 or size > 64*1024*1024:
                    raise RuntimeError('Unsupported static-world index: '+name)
                indexes.append((base+offset, size))

        def collect(value):
            if isinstance(value, dict):
                name = value.get('file', '')
                if (isinstance(name, str) and re.fullmatch(r'world-[0-9a-f]+\.bin', name)
                        and not value.get('embedded_path')):
                    record = {key: value[key] for key in ('file', 'bytes', 'sha256')}
                    if not isinstance(record['bytes'], int) or record['bytes'] <= 0:
                        raise RuntimeError('Invalid static archive size: '+name)
                    if not re.fullmatch('[0-9a-f]{64}', record['sha256']):
                        raise RuntimeError('Invalid static archive digest: '+name)
                    if name in records and records[name] != record:
                        raise RuntimeError('Conflicting static archive: '+name)
                    records[name] = record
                for child in value.values():
                    collect(child)
            elif isinstance(value, list):
                for child in value:
                    collect(child)

        for offset, size in indexes:
            stream.seek(offset)
            collect(json.loads(read(size)))
    return sorted(records.values(), key=lambda item: item['file'])


def configuration(base, manifest, report, config, files, prefix, ci, git):
    """Exclude historical binaries from Jekyll, explicitly include every live one."""
    paths = set(git('ls-tree', '-r', '--name-only', base).decode().splitlines())
    paths.update(files)
    keep = {}

    def retain(record):
        name = record['file']
        if Path(name).name != name or not name.endswith(('.pck', '.bin')):
            raise RuntimeError('Invalid live Pages payload: '+name)
        path = prefix+name
        if path not in paths:
            raise RuntimeError('Live Pages payload is missing: '+path)
        size = int(record['bytes'])
        if path in keep and keep[path] != size:
            raise RuntimeError('Conflicting live payload size: '+path)
        if path in files and files[path].stat().st_size != size:
            raise RuntimeError('Incorrect live payload size: '+path)
        keep[path] = size

    boot = config['mainPack']
    retain({'file': boot, 'bytes': config['fileSizes'][boot]})
    for key, entry in manifest['packs'].items():
        # Migrate older package metadata once, by reading its native JSON index.
        # Packages without a compiled index need no archive inspection.
        if 'world_files' not in entry:
            indexed=any('/prebuilt/' in path and path.endswith('.json')
                        for path in report.get('resources',{}).get(key,[]))
            if not indexed:
                entry['world_files'] = []
            else:
                target = ci/'pages-indexes'/(entry['sha256']+'.pck')
                target.parent.mkdir(parents=True, exist_ok=True)
                digest = hashlib.sha256()
                with target.open('wb') as output:
                    for part in entry.get('chunks') or [entry]:
                        data = git('show', base+':'+prefix+part['file'])
                        if len(data) != part['bytes'] or hashlib.sha256(data).hexdigest() != part['sha256']:
                            raise RuntimeError('Corrupt published package: '+key)
                        output.write(data)
                        digest.update(data)
                if digest.hexdigest() != entry['sha256']:
                    raise RuntimeError('Corrupt published package: '+key)
                entry['world_files'] = world_files(target)
                target.unlink()
        for record in (entry.get('chunks') or [entry])+entry['world_files']:
            retain(record)

    # Historical previews stay in Git at their original paths. All registered
    # current modules and their archives stay available through the permanent URL.
    metro_dirs = {path.split('/')[1] for path in paths
                  if path.startswith('metro2/') and path.count('/') >= 2}
    excluded = ['cab-preview', 'preview', 'v106',
                prefix+'*.pck', prefix+'*.bin',
                prefix+'pack-resources.json']
    # This 3.7 MB build report is read from the Git tree by deploy.py, never
    # by the viewer. Keep it in gh-pages for CI, outside the served artifact.
    # Preserve existing exclusions outside the live viewer/runtime paths too:
    # regenerating the policy must not silently republish archived root media.
    previous = git('show', base+':_config.yml', check=False)
    if previous.returncode == 0:
        try:
            prior = json.loads(previous.stdout)
        except ValueError as error:
            raise RuntimeError('Cannot preserve existing Pages exclusion policy') from error
        live_roots = (prefix, 'metro2/runtime', 'metro2/audio-library', 'metro2/audio')
        for item in prior.get('exclude', []):
            if isinstance(item, str) and not item.startswith(live_roots) and item not in excluded:
                excluded.append(item)
    excluded += ['metro2/'+name for name in sorted(metro_dirs-{
        'module-viewer', 'runtime', 'audio-library', 'audio'})]
    # The current shell uses a content-addressed engine executable. Older
    # index.* aliases can be byte-identical copies of that same runtime (one
    # extra WASM alone costs ~35 MB). Keep the active engine and all Git files;
    # exclude only proven duplicate aliases from the generated Pages artifact.
    executable = config.get('executable', '')
    if re.fullmatch(r'engine-[0-9a-f]+', executable):
        for suffix in ('.js', '.wasm', '.audio.worklet.js', '.worker.js'):
            alias_name = 'index'+suffix
            alias = prefix+alias_name
            active = prefix+executable+suffix
            if (alias_name in config.get('fileSizes', {}) or
                    alias not in paths or active not in paths or
                    alias in files or active in files):
                continue
            old = git('rev-parse', '--verify', base+':'+alias, check=False)
            current = git('rev-parse', '--verify', base+':'+active, check=False)
            if old.returncode == 0 and current.returncode == 0 and old.stdout == current.stdout:
                excluded.append(alias)
                print('Pages: omit duplicate engine alias '+alias+'; active '+active, flush=True)
    # Retired shared-engine directory: the live shell now loads the identical
    # content-addressed runtime beside index.html. Preserve every Git blob and
    # exclude only this proven duplicate trio, never a different/new runtime.
    legacy_runtime = 'metro2/runtime/godot-4.3-ea719c20bf372d61/'
    suffixes = ('.js', '.wasm', '.audio.worklet.js')
    duplicates = []
    if re.fullmatch(r'engine-[0-9a-f]+', executable):
        for suffix in suffixes:
            alias = legacy_runtime+'index'+suffix
            active = prefix+executable+suffix
            if alias not in paths or active not in paths or alias in files or active in files:
                break
            old = git('rev-parse', '--verify', base+':'+alias, check=False)
            current = git('rev-parse', '--verify', base+':'+active, check=False)
            if old.returncode or current.returncode or old.stdout != current.stdout:
                break
            duplicates.append(alias)
    if len(duplicates) == len(suffixes):
        # Check served HTML entry points, including inline loader code. Archived
        # previews are already excluded and keep their original Git resources.
        linked = False
        for path in sorted(paths):
            if not path.endswith('.html'):
                continue
            if any(path == item or path.startswith(item+'/') for item in excluded if '*' not in item):
                continue
            data = files[path].read_bytes() if path in files else git('show', base+':'+path)
            if b'runtime/godot-4.3-ea719c20bf372d61' in data:
                linked = True
                print('Pages: retain legacy runtime referenced by '+path, flush=True)
                break
        if not linked:
            excluded.extend(duplicates)
            print('Pages: omit verified duplicate runtime trio; active '+prefix+executable, flush=True)
    # Count the retained runtime, shell and audio as well. Only these small
    # ancillary files are inspected; never hydrate 90,000 historical binaries.
    extra = 0
    for path in sorted(paths):
        if path in keep or path == '.nojekyll':
            continue
        if any(path == item or path.startswith(item+'/') for item in excluded if '*' not in item):
            continue
        if path.startswith(prefix) and path.endswith(('.pck', '.bin')):
            continue
        extra += (files[path].stat().st_size if path in files else
                  int(git('cat-file', '-s', base+':'+path).decode().strip()))
    total = sum(keep.values())+extra
    # The retained count above already includes live packs/world archives,
    # engine, shell and audio. Keep 40 MB for generated metadata/archive framing
    # below the existing decimal 1 GB ceiling; the previous 49 MB reserve
    # rejected the valid 951,573,352-byte Uruchye publication.
    publication_ceiling = 1_000_000_000
    publication_reserve = 40_000_000
    publication_budget = publication_ceiling-publication_reserve
    if total > publication_budget:
        raise RuntimeError('Live Pages payload exceeds the '+str(publication_budget//1_000_000)
                           +' MB publication budget: '+str(total)
                           +' (reserved '+str(publication_reserve)+' bytes)')
    print('Pages publication headroom: '+str(publication_ceiling-total)+' bytes', flush=True)
    print('Pages retained payload: '+str(total//(1024*1024))+' MiB; '+str(len(keep))+' native files', flush=True)
    # JSON is valid YAML. Jekyll EntryFilter applies explicit include before
    # exclude, so new content-addressed files need no growing exclusion list.
    return json.dumps({'include': sorted({Path(path).name for path in keep}), 'exclude': excluded,
                       'plugins': [], 'keep_files': []}, indent=2)+'\n'
