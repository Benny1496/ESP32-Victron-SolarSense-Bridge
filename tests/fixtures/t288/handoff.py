#!/usr/bin/env python3
"""T288-only process ownership and Cargo reuse evidence (Linux)."""
import ctypes
import hashlib
import json
import os
import pathlib
import re
import signal
import subprocess
import sys
import time


def require(ok, message):
    if not ok:
        raise RuntimeError(message)


def save(path, data):
    path = pathlib.Path(path)
    tmp = path.with_suffix(path.suffix + '.tmp')
    tmp.write_text(json.dumps(data, indent=2, sort_keys=True) + '\n')
    os.replace(tmp, path)


def proc(pid):
    try:
        s = pathlib.Path(f'/proc/{pid}/stat').read_text(errors='replace')
    except (FileNotFoundError, ProcessLookupError):
        return None
    a, _, b = s.rpartition(') ')
    f = b.split()
    return dict(pid=int(pid), comm=a.split(' (', 1)[1], state=f[0],
                ppid=int(f[1]), pgid=int(f[2]), sid=int(f[3]), start=int(f[19]))


def descendants():
    # /proc task/children is optional on some Linux kernels. Use an explicit
    # PPID graph instead, and rely on waitpid(ECHILD) as the final proof.
    by_parent = {}
    for entry in pathlib.Path('/proc').iterdir():
        if entry.name.isdecimal():
            p = proc(entry.name)
            if p:
                by_parent.setdefault(p['ppid'], []).append(p)
    seen = {os.getpid()}
    todo = list(by_parent.get(os.getpid(), []))
    result = []
    while todo:
        p = todo.pop()
        if p['pid'] in seen:
            continue
        seen.add(p['pid'])
        result.append(p)
        todo.extend(by_parent.get(p['pid'], []))
    return sorted(result, key=lambda x: x['pid'])


def send(record, sig):
    # pidfd prevents signaling a reused PID. Recheck identity after opening it.
    try:
        fd = os.pidfd_open(record['pid'])
    except ProcessLookupError:
        return
    try:
        current = proc(record['pid'])
        if current and current['start'] == record['start'] and current['state'] != 'Z':
            signal.pidfd_send_signal(fd, sig)
            return True
    except ProcessLookupError:
        pass
    finally:
        os.close(fd)


def supervise(seconds, grace, evidence, command):
    require(seconds > 0 and grace > 0 and command, 'invalid supervisor arguments')
    require(sys.platform == 'linux' and hasattr(os, 'pidfd_open') and hasattr(signal, 'pidfd_send_signal'), 'Linux pidfd required')
    libc = ctypes.CDLL(None, use_errno=True)
    require(libc.prctl(36, 1, 0, 0, 0) == 0, 'PR_SET_CHILD_SUBREAPER failed')
    flag = ctypes.c_int()
    require(libc.prctl(37, ctypes.byref(flag), 0, 0, 0) == 0 and flag.value == 1, 'subreaper verification failed')
    evidence = pathlib.Path(evidence)
    evidence.parent.mkdir(parents=True, exist_ok=True)
    trace = evidence.with_suffix('.jsonl')
    # Keep compiler descendants away from the outer tee pipe. If an unsafe child
    # cannot be stopped, the diagnostic wrapper can still finish.
    raw_path = evidence.parent.parent / (evidence.stem + '-' + str(os.getpid()) + '.raw')
    with raw_path.open('xb') as raw:
        root = subprocess.Popen(command, start_new_session=True, stdout=raw, stderr=subprocess.STDOUT)
    reader = raw_path.open('rb')
    root_status = None
    start = time.monotonic()
    stop_at = None
    reason = 'completed'
    signaled = set()
    external = [False]

    def interrupted(sig, frame):
        external[0] = True

    signal.signal(signal.SIGTERM, interrupted)
    signal.signal(signal.SIGINT, interrupted)

    def record(event, processes, **extra):
        row = dict(event=event, elapsed=round(time.monotonic()-start, 3), processes=processes)
        row.update(extra)
        with trace.open('a') as f:
            f.write(json.dumps(row, sort_keys=True) + '\n')

    def pump(drain=False):
        remaining = None if drain else 16
        while remaining is None or remaining > 0:
            block = reader.read(65536)
            if not block:
                break
            sys.stdout.buffer.write(block)
            if remaining is not None:
                remaining -= 1
        sys.stdout.buffer.flush()

    def reap():
        nonlocal root_status
        while True:
            try:
                pid, status = os.waitpid(-1, os.WNOHANG)
            except ChildProcessError:
                return True  # no children, including reparented descendants
            if pid == 0:
                return False
            rc = os.waitstatus_to_exitcode(status)
            record('reaped', [], pid=pid, exit=rc)
            if pid == root.pid:
                root_status = rc
                root.returncode = rc

    try:
        record('start', descendants(), supervisor=os.getpid(), root=root.pid)
        while True:
            pump()
            empty = reap()
            now = time.monotonic()
            if empty:
                require(root_status is not None, 'root exit missing')
                require(not descendants(), 'inconsistent child state')
                break
            if stop_at is None and (external[0] or now-start >= seconds or root_status is not None):
                reason = 'external' if external[0] else ('orphan_after_root' if root_status is not None else 'planned_timeout')
                stop_at = now
                record('stop_requested', descendants(), reason=reason)
            if stop_at is not None:
                ps = descendants()
                record('drain', ps)
                for p in ps:
                    identity = (p['pid'], p['start'])
                    if identity not in signaled and p['state'] != 'Z':
                        if send(p, signal.SIGTERM):
                            signaled.add(identity)
                            record('term_sent', [p])
                if now-stop_at >= grace:
                    record('grace_expired', descendants())
                    # No checkpoint on escalation. Clean up only owned descendants.
                    for p in descendants():
                        send(p, signal.SIGKILL)
                    end = time.monotonic()+5
                    while time.monotonic() < end and not reap():
                        for p in descendants():
                            send(p, signal.SIGKILL)
                        time.sleep(.1)
                    pump()
                    save(evidence, dict(outcome='unsafe', reason=reason, root_exit=root_status, quiescent=False))
                    return 125
            time.sleep(.25)
        pump(drain=True)
        if external[0]:
            reason = 'external'
        elif reason == 'planned_timeout' and not signaled:
            reason = 'completed'  # no TERM sent: preserve the root's real exit
        safe = reason in ('completed', 'planned_timeout')
        result = dict(outcome=reason, root_exit=root_status, quiescent=safe,
                      elapsed=round(time.monotonic()-start, 3), supervisor=os.getpid(), root=root.pid,
                      reaped_all_children=True, term_signals=len(signaled), remaining=descendants())
        save(evidence, result)
        record('end', [], **result)
        if not safe:
            return 125
        if reason == 'planned_timeout':
            return 124
        return root_status if root_status >= 0 else 128-root_status
    except BaseException as exc:
        save(evidence, dict(outcome='unsafe', quiescent=False, reason='supervisor_exception', exception=type(exc).__name__))
        # Failure to inspect is not permission to archive or signal by name.
        try:
            ps = descendants()
            record('exception', ps, exception=type(exc).__name__)
            for p in ps:
                send(p, signal.SIGKILL)
        finally:
            if root_status is None:
                try:
                    root.kill()
                except ProcessLookupError:
                    pass
        raise
    finally:
        reader.close()


def fingerprint_units(target):
    # A successful Cargo unit has a 16-hex fingerprint and matching JSON. Incomplete
    # units are not counted. Exclude run-build-script-only markers from reuse credit.
    base = pathlib.Path(target) / 'ci' / '.fingerprint'
    require(base.is_dir(), 'Cargo ci fingerprint directory missing')
    units = {}
    for p in sorted(base.glob('*/*')):
        if not p.is_file() or not re.match(r'^(lib-|bin-|test-|build-script-)', p.name):
            continue
        if p.suffix == '.json' or p.name.endswith('.d'):
            continue
        raw = p.read_bytes()
        meta = p.with_name(p.name + '.json')
        if not re.fullmatch(rb'[0-9a-f]{16}', raw) or not meta.is_file():
            continue
        package, sep, suffix = p.parent.name.rpartition('-')
        require(sep and re.fullmatch(r'[0-9a-f]{16}', suffix), 'unexpected Cargo fingerprint directory')
        invoked = p.parent / 'invoked.timestamp'
        units[str(p.relative_to(base))] = dict(package=package, marker=raw.decode(),
            mtime_ns=p.stat().st_mtime_ns, json_sha256=hashlib.sha256(meta.read_bytes()).hexdigest(),
            invoked_mtime_ns=invoked.stat().st_mtime_ns if invoked.exists() else None)
    return units


def log_packages(log):
    raw = re.sub(r'\x1b\[[0-?]*[ -/]*[@-~]', '', pathlib.Path(log).read_text(errors='replace'))
    groups = {'Fresh': [], 'Compiling': []}
    for line in raw.splitlines():
        m = re.match(r'^\s*(Fresh|Compiling)\s+(\S+)\s+(v\S+)(?:\s|$)', line)
        if m:
            groups[m[1]].append({'package': m[2], 'version': m[3]})
    return groups


def reuse(before, target, log, report):
    old = json.loads(pathlib.Path(before).read_text())
    new = fingerprint_units(target)
    require(len(old) >= 20, 'too few completed compile units to establish meaningful reuse')
    packages = log_packages(log)
    fresh = {p['package'] for p in packages['Fresh']}
    retained = sorted(k for k, v in old.items() if new.get(k) == v and v['package'] in fresh)
    changed = sorted(set(old) - set(retained))
    fraction = len(retained)/len(old)
    result = dict(status='verified' if fraction >= .8 else 'insufficient_reuse',
                  completed_before=len(old), reused_units=len(retained), fraction=fraction,
                  retained=retained, not_proven_reused=changed, cargo_fresh=packages['Fresh'], cargo_compiling=packages['Compiling'],
                  threshold=.8, note='Unchanged successful fingerprint bytes/mtime, JSON hash and invocation mtime plus Cargo Fresh package evidence; package log alone is insufficient')
    save(report, result)
    print(json.dumps({k:result[k] for k in ('status','completed_before','reused_units','fraction','threshold')}), flush=True)
    return 0 if fraction >= .8 else 3



def validate_handoff(data, kind=None):
    stage = data.get('stage')
    require(type(stage) is int and 1 <= stage <= 3, 'bad handoff stage')
    transfers = data.get('transfers')
    require(isinstance(transfers, list) and len(transfers) == stage-1, 'incomplete transfer history')
    for index, row in enumerate(transfers, 2):
        require(row.get('from_stage') == index-1 and row.get('to_stage') == index, 'wrong transfer sequence')
        n, reused = row.get('completed_before'), row.get('reused_units')
        require(type(n) is int and type(reused) is int and n >= 20 and 0 <= reused <= n, 'bad reuse counts')
        require(row.get('fraction') == reused/n and row.get('threshold') == .8, 'bad reuse fraction')
        require(row.get('status') == ('verified' if reused/n >= .8 else 'insufficient_reuse'), 'bad reuse status')
    final = 'not_exercised' if not transfers else ('verified' if all(r['status'] == 'verified' for r in transfers) else 'insufficient_reuse')
    if kind == 'checkpoint':
        require(stage < 3 and data.get('status') == 'checkpoint_prepared', 'bad checkpoint stage/status')
    elif kind == 'archive':
        require(data.get('status') == final, 'bad final handoff result')
    elif kind == 'exhausted':
        require(stage == 3 and data.get('status') == 'no_complete_archive', 'bad exhausted result')
    return final


def combine(stage, kind, prior, current, report):
    stage = int(stage)
    require(stage in (1, 2, 3) and kind in ('checkpoint', 'archive', 'exhausted'), 'bad combine parameters')
    transfers = []
    if stage > 1:
        previous = json.loads(pathlib.Path(prior).read_text())
        validate_handoff(previous, 'checkpoint')
        require(previous['stage'] == stage-1, 'wrong preceding stage')
        transfers = list(previous['transfers'])
        evidence = json.loads(pathlib.Path(current).read_text())
        summary = {k: evidence[k] for k in ('status', 'completed_before', 'reused_units', 'fraction', 'threshold')}
        summary.update(from_stage=stage-1, to_stage=stage)
        transfers.append(summary)
    else:
        require(not pathlib.Path(prior).exists() and not pathlib.Path(current).exists(), 'unexpected prior transfer')
    data = dict(stage=stage, transfers=transfers)
    final = validate_handoff(data)
    data['status'] = 'checkpoint_prepared' if kind == 'checkpoint' else ('no_complete_archive' if kind == 'exhausted' else final)
    validate_handoff(data, kind)
    save(report, data)


def verify_payload(directory):
    directory = pathlib.Path(directory)
    common = {'kind.txt', 'tree.txt', 'commit.txt', 'run.txt', 'workspace.txt',
              'runtime.txt', 'build-env.txt', 'handoff.json'}
    kind = (directory / 'kind.txt').read_text().strip()
    require(kind in ('checkpoint', 'archive'), 'bad payload kind')
    names = common | ({'target.tar.zst', 'registry.tar.zst', 'source-inputs.json', 'fingerprints.json'}
                      if kind == 'checkpoint' else {'tests.tar.zst'})
    require({p.name for p in directory.iterdir()} == names | {'SHA256SUMS'}, 'payload contains missing or unexpected entries')
    seen = set()
    for line in (directory / 'SHA256SUMS').read_text().splitlines():
        digest, rel = line.split('  ', 1)
        require(rel.startswith('./') and rel[2:] in names and rel[2:] not in seen, 'invalid payload manifest entry')
        p = directory / rel
        require(p.is_file() and not p.is_symlink() and p.stat().st_size > 0, 'invalid payload file')
        with p.open('rb') as f:
            require(hashlib.file_digest(f, 'sha256').hexdigest() == digest, 'payload SHA256 mismatch: ' + rel)
        seen.add(rel[2:])
    require(seen == names, 'incomplete payload manifest')
    handoff = json.loads((directory / 'handoff.json').read_text())
    validate_handoff(handoff, kind)
    if kind == 'checkpoint':
        require(sum(p.stat().st_size for p in directory.iterdir()) <= 12884901888, 'checkpoint exceeds 12 GiB')


def main():
    mode, *args = sys.argv[1:]
    if mode == 'run':
        seconds, grace, evidence, *command = args
        return supervise(float(seconds), float(grace), evidence, command)
    if mode == 'require-safe':
        data = json.loads(pathlib.Path(args[0]).read_text())
        require(data.get('outcome') == args[1] and data.get('quiescent') is True and data.get('reaped_all_children') is True and data.get('remaining') == [] and (args[1] != 'planned_timeout' or data.get('term_signals', 0) > 0), 'unverified process shutdown')
    elif mode == 'snapshot':
        units = fingerprint_units(args[0])
        require(len(units) >= 20, 'insufficient completed compile units')
        save(args[1], units)
    elif mode == 'reuse':
        return reuse(*args)
    elif mode == 'combine':
        combine(*args)
    elif mode == 'require-stage':
        data = json.loads(pathlib.Path(args[0]).read_text())
        validate_handoff(data, 'checkpoint')
        require(data['stage'] == int(args[1]), 'wrong checkpoint stage')
    elif mode == 'verify-payload':
        verify_payload(args[0])
    elif mode == 'verify-restored':
        require(json.loads(pathlib.Path(args[0]).read_text()) == fingerprint_units(args[1]), 'restored Cargo fingerprints differ before compilation')
    else:
        raise RuntimeError('unknown mode')
    return 0


if __name__ == '__main__':
    sys.exit(main())
