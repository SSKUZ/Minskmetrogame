"""Archive excluded historical payloads by Git object ID; never run/import Godot.

Only files already excluded from the live Pages artifact can be removed.
No pack is downloaded, rebuilt, interpreted or replaced. Git history is retained.
"""
import argparse
import collections
import gzip
import json
import os
from pathlib import Path
import re
import subprocess

PREFIX = 'metro2/module-viewer/'
PAYLOAD = re.compile(r'[a-z0-9_]+(?:-part)?-[0-9a-f]{20,64}\.(?:pck|bin)$')
TOKEN = re.compile(r'[A-Za-z0-9_.-]+\.(?:pck|bin)')


def git(*args, **kwargs):
    return subprocess.check_output(['git', *args], **kwargs)


def revision():
    return git('rev-parse', 'FETCH_HEAD').decode().strip()


def entries(base):
    result = {}
    for row in git('ls-tree', '-rz', base).split(b'\0'):
        if row:
            info, path = row.decode().split('\t', 1)
            mode, kind, sha = info.split()
            result[path] = (mode, kind, sha)
    return result


def read(base, path):
    return git('show', base+':'+path).decode()


def plan(base, tree):
    # The existing publisher's explicit inclusion policy is the authority for
    # what the site serves. A root bypass marker would invalidate that evidence.
    if '.nojekyll' in tree:
        raise RuntimeError('Jekyll exclusion policy is bypassed; no cleanup allowed')
    config = json.loads(read(base, '_config.yml'))
    required_excludes = {PREFIX+'*.pck', PREFIX+'*.bin', 'metro2/archive'}
    if not required_excludes.issubset(config.get('exclude', [])):
        raise RuntimeError('Missing live-site exclusion policy; no cleanup allowed')
    include = config.get('include')
    if not isinstance(include, list) or not include:
        raise RuntimeError('Missing explicit live payload allowlist')
    protected = set()
    for name in include:
        if not isinstance(name, str) or Path(name).name != name:
            raise RuntimeError('Unsupported inclusion policy; no cleanup allowed')
        path = PREFIX+name
        if path not in tree:
            raise RuntimeError('Included file missing: '+path)
        protected.add(path)

    manifest = json.loads(read(base, PREFIX+'module-packs.json'))
    if not manifest.get('packs'):
        raise RuntimeError('No current package registry')
    # The publisher records external compiled-world dependencies in world_files.
    # An older/unknown registry is deliberately refused, not guessed.
    for key, entry in manifest['packs'].items():
        if not isinstance(entry.get('world_files'), list):
            raise RuntimeError('Incomplete external dependencies for '+key)
        records = (entry.get('chunks') or [entry])+entry['world_files']
        for record in records:
            name = record['file']
            if Path(name).name != name or PREFIX+name not in tree:
                raise RuntimeError('Current dependency missing: '+name)
            protected.add(PREFIX+name)

    # Protect references in every shell, registry and script, including legacy
    # shells in this directory. Native binary dependencies are covered above.
    for path in tree:
        if path.startswith(PREFIX) and path.endswith(('.json', '.html', '.js')):
            protected.update(PREFIX+name for name in TOKEN.findall(read(base, path))
                             if PREFIX+name in tree)
    removed = {}
    for path, record in tree.items():
        if not path.startswith(PREFIX) or path in protected:
            continue
        name = path[len(PREFIX):]
        if '/' not in name and PAYLOAD.fullmatch(name) and record[:2] == ('100644', 'blob'):
            removed[path] = record[2]
    return protected, removed


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--apply', action='store_true')
    args = parser.parse_args()
    # Tree-only fetch: old 3D archives must never hydrate during maintenance.
    git('config', 'remote.origin.promisor', 'true')
    git('config', 'remote.origin.partialclonefilter', 'blob:none')
    git('fetch', '--filter=blob:none', '--no-tags', '--depth=1', 'origin', 'gh-pages')
    base = revision()
    before = entries(base)
    protected, removed = plan(base, before)
    summary = {'base_commit': base, 'protected_payloads': len(protected),
               'removed_files': len(removed),
               'extensions': dict(collections.Counter(Path(p).suffix for p in removed))}
    print(json.dumps(summary, indent=2), flush=True)
    if not args.apply or not removed:
        return

    archive_tag = 'archive/pages-before-revision-2026-12-02-'+base[:12]
    summary.update({'schema': 1, 'archive_tag': archive_tag,
                    'source_commit': os.environ.get('GITHUB_SHA', ''),
                    'restoration': 'Read paths from archive_tag; ordinary Git history is intact.',
                    'removed_blobs': removed})
    payload = gzip.compress((json.dumps(summary, sort_keys=True)+'\n').encode(), mtime=0)
    archive_path = 'metro2/archive/maintenance/'+base+'.json.gz'
    if archive_path in before:
        raise RuntimeError('Refusing to overwrite an existing archive inventory')
    digest = git('hash-object', '-w', '--stdin', input=payload).decode().strip()
    index = Path(os.environ.get('RUNNER_TEMP', '/tmp'))/('metro2-revision-'+base+'.index')
    index.unlink(missing_ok=True)
    env = dict(os.environ, GIT_INDEX_FILE=str(index))
    try:
        git('read-tree', base, env=env)
        git('update-index', '--force-remove', '-z', '--stdin', env=env,
            input=b''.join(p.encode()+b'\0' for p in sorted(removed)))
        git('update-index', '--add', '--cacheinfo', '100644,'+digest+','+archive_path, env=env)
        tree = git('write-tree', '--missing-ok', env=env).decode().strip()
        after = entries(tree)
        # Every retained object must be identical, including all current packs,
        # registries, JS/WASM, boot shell, configuration and old archive pages.
        expected = {p: v for p, v in before.items() if p not in removed}
        expected[archive_path] = ('100644', 'blob', digest)
        if after != expected or any(after[p] != before[p] for p in protected):
            raise RuntimeError('Unexpected retained-file change; refusing publication')
        commit = git('-c', 'user.name=github-actions[bot]', '-c',
                     'user.email=41898282+github-actions[bot]@users.noreply.github.com',
                     'commit-tree', tree, '-p', base,
                     input=('Archive excluded Metro2 payloads; retain all live objects\n').encode()).decode().strip()
        git('update-ref', 'refs/tags/'+archive_tag, base, '0'*40)
        # One normal atomic push: backup anchor and compacted tip both succeed,
        # or neither changes. A competing publication causes a safe rejection.
        git('-c', 'pack.window=0', 'push', '--atomic', '--no-thin', 'origin',
            'refs/tags/'+archive_tag, commit+':refs/heads/gh-pages')
        message = ('Archived '+str(len(removed))+' excluded payloads.\n\n'
                   'Archive: `'+archive_tag+'`\n\nPublication commit: `'+commit+'`\n')
        if os.environ.get('GITHUB_STEP_SUMMARY'):
            Path(os.environ['GITHUB_STEP_SUMMARY']).write_text(message)
        print(message, flush=True)
    finally:
        index.unlink(missing_ok=True)


if __name__ == '__main__':
    main()
