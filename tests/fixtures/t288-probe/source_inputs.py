#!/usr/bin/env python3
"""T288 review prototype: restore original mtimes only for identical build inputs."""
import datetime
import hashlib
import json
import os
from pathlib import Path
import stat
import subprocess
import sys

EXCLUDED = {'.git', 'target'}
LOG = '.git/logs/HEAD'


def require(ok, message):
    if not ok:
        raise RuntimeError(message)


def git(*args):
    return subprocess.check_output(['git', *args])


def digest(path):
    with path.open('rb') as f:
        return hashlib.file_digest(f, 'sha256').hexdigest()


def identity(path, root):
    st = path.lstat()
    entry = {'mode': stat.S_IMODE(st.st_mode), 'mtime_ns': st.st_mtime_ns}
    if stat.S_ISREG(st.st_mode):
        entry.update(kind='file', size=st.st_size, sha256=digest(path))
        after = path.lstat()
        require((st.st_ino, st.st_size, st.st_mtime_ns, st.st_ctime_ns) ==
                (after.st_ino, after.st_size, after.st_mtime_ns, after.st_ctime_ns),
                'input changed during read: ' + str(path))
    elif stat.S_ISDIR(st.st_mode):
        entry.update(kind='directory')
    elif stat.S_ISLNK(st.st_mode):
        dest = path.resolve(strict=True).relative_to(root)
        require(dest.parts and dest.parts[0] not in EXCLUDED, 'unsafe link: ' + str(path))
        entry.update(kind='symlink', link=os.readlink(path))
    else:
        raise RuntimeError('unsupported file type: ' + str(path))
    return entry


def scan():
    root = Path.cwd().resolve()
    require(Path(os.fsdecode(git('rev-parse', '--show-toplevel')).strip()).resolve() == root,
            'must run at repository root')
    require((root / '.git').is_dir() and not (root / '.git').is_symlink(), 'ordinary isolated checkout required')
    require(not git('status', '--porcelain', '--untracked-files=all'), 'worktree is not clean')
    index = git('ls-files', '-s', '-z')
    for row in index.split(b'\0'):
        if row:
            meta, name = row.split(b'\t', 1)
            require(meta.split()[0] in (b'100644', b'100755', b'120000') and meta.split()[-1] == b'0', 'unsupported index entry')
            require(Path(os.fsdecode(name)).parts[0] not in EXCLUDED, 'tracked excluded path')
    entries = {}
    def walk(directory):
        for p in sorted(directory.iterdir()):
            if directory == root and p.name in EXCLUDED:
                continue
            rel = p.relative_to(root).as_posix()
            row = identity(p, root)
            entries[rel] = row
            if row['kind'] == 'directory':
                walk(p)
    walk(root)
    require((root / LOG).is_file() and not (root / LOG).is_symlink() and
            not (root / '.git/logs').is_symlink(), 'missing or unsafe HEAD reflog')
    entries[LOG] = identity(root / LOG, root)
    return {'version': 1, 'workspace': str(root), 'head': git('rev-parse', 'HEAD').decode().strip(),
            'tree': git('rev-parse', 'HEAD^{tree}').decode().strip(),
            'index_sha256': hashlib.sha256(index).hexdigest(),
            'utc_date': datetime.datetime.now(datetime.timezone.utc).date().isoformat(),
            'entries': entries}


def save(path, data):
    path.write_text(json.dumps(data, sort_keys=True, indent=2) + '\n')


def compare(expected, actual, check_times):
    require({k: v for k, v in expected.items() if k != 'entries'} ==
            {k: v for k, v in actual.items() if k != 'entries'}, 'checkout identity or UTC date differs')
    old, new = expected['entries'], actual['entries']
    require(old.keys() == new.keys(), 'source path inventory differs')
    for p in old:
        a, b = old[p], new[p]
        if not check_times:
            a = {k: v for k, v in a.items() if k != 'mtime_ns'}
            b = {k: v for k, v in b.items() if k != 'mtime_ns'}
        require(a == b, 'build input differs: ' + p)


def main():
    command, manifest = sys.argv[1:3]
    path = Path(manifest).resolve()
    require(not path.is_relative_to(Path.cwd().resolve()), 'manifest must be outside source checkout')
    current = scan()
    if command == 'capture':
        require(not path.exists(), 'manifest already exists')
        save(path, current)
    elif command == 'verify':
        compare(json.loads(path.read_text()), current, True)
    elif command == 'restore':
        expected = json.loads(path.read_text())
        compare(expected, current, False)  # all identity checks before any mtime write
        entries = expected['entries']
        for name in sorted(entries, key=lambda x: (entries[x]['kind'] == 'directory', -x.count('/'), x)):
            p = Path(name)
            st = p.lstat()
            os.utime(p, ns=(st.st_atime_ns, entries[name]['mtime_ns']), follow_symlinks=False)
        compare(expected, scan(), True)
    else:
        raise RuntimeError('unknown operation')
    print(json.dumps({'operation': command, 'entries': len(current['entries']), 'status': 'verified'}))


if __name__ == '__main__':
    main()
