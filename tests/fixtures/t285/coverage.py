import collections
import hashlib
import json
import os
import pathlib
import shutil
import subprocess
import sys
import xml.etree.ElementTree as ET

def require(ok, message):
    if not ok:
        raise RuntimeError(message)

def read(p):
    return p.read_text().strip()

def tracked():
    return [os.fsdecode(x) for x in subprocess.check_output(["git", "ls-files", "-z"]).split(b"\0") if x]

def times(mode, path):
    names = tracked()
    if mode == "save-times":
        data = {n: os.lstat(n).st_mtime_ns for n in names}
        path.write_text(json.dumps(data))
    else:
        data = json.loads(path.read_text())
        require(set(data) == set(names), "checkpoint source identity mismatch")
        for n in names:
            os.utime(n, ns=(os.lstat(n).st_atime_ns, int(data[n])), follow_symlinks=False)

def inventory(list_file, old_file, output):
    data = json.loads(list_file.read_text())
    ids = []
    for key, suite in data["rust-suites"].items():
        require(key == suite["binary-id"], "binary ID mismatch")
        for name, case in suite.get("testcases", {}).items():
            if not case["ignored"] and case["filter-match"]["status"] == "matches":
                ids.append([key, name])
    require(len(ids) == len(set(map(tuple, ids))) and len(ids) > 558, "incomplete full inventory")
    old = [line.split("\t") for line in old_file.read_text().splitlines()]
    require(len(old) == 558 and sum(g == "w23" for _, _, g in old) == 9, "old inventory mismatch")
    require({(b, n) for b, n, _ in old} <= set(map(tuple, ids)), "missing prior Drawing test identity")
    output.write_text(json.dumps({"tests": sorted(ids), "w23": sorted([b, n] for b, n, g in old if g == "w23")}))
    print("Selected native tests:", len(ids))

def verify(directory):
    manifest = directory / "SHA256SUMS"
    seen = set()
    for line in manifest.read_text().splitlines():
        digest, rel = line.split("  ", 1)
        p = pathlib.PurePosixPath(rel)
        require(not p.is_absolute() and ".." not in p.parts, "unsafe manifest path")
        f = directory / p
        require(f.is_file() and not f.is_symlink() and f not in seen, "missing or duplicate manifest file")
        require(hashlib.sha256(f.read_bytes()).hexdigest() == digest, "manifest hash mismatch")
        seen.add(f)
    require(seen == {f for f in directory.rglob("*") if f.is_file() and f != manifest}, "manifest coverage")

def grade(inv, results, reports, run, tree):
    require(read(inv / "run.txt") == run and read(inv / "tree.txt") == tree, "inventory provenance")
    spec = json.loads((inv / "expected.json").read_text())
    expected = set(map(tuple, spec["tests"]))
    selected = {}
    for d in results.iterdir():
        if not d.is_dir():
            continue
        parts = d.name.split("-")
        require(len(parts) == 4 and parts[:2] == ["t285", "shard"], "unexpected artifact")
        i, attempt = map(int, parts[2:])
        require(i in (1, 2, 3) and attempt >= 1, "bad shard/attempt")
        if i not in selected or attempt > selected[i][0]:
            selected[i] = (attempt, d)
    require(set(selected) == {1, 2, 3}, "not all three shards present")
    outcomes = {}
    failures = []
    any_failure = False
    for i, (_, d) in sorted(selected.items()):
        verify(d)
        require(read(d / "run.txt") == run and read(d / "tree.txt") == tree and read(d / "shard.txt") == str(i), "shard provenance")
        require(read(d / "archive-sha.txt") == read(inv / "archive-sha.txt"), "different build archive")
        rc = int(read(d / "nextest-exit.txt"))
        require(rc in (0, 100), "non-test exit")
        xml = ET.parse(d / "junit.xml").getroot()
        require(xml.tag == "testsuites", "invalid JUnit root")
        failed = 0
        count = 0
        for suite in xml.iter("testsuite"):
            for case in suite.findall("testcase"):
                if case.find("skipped") is not None:
                    continue
                key = (suite.attrib["name"], case.attrib["name"])
                require(key not in outcomes, "duplicate executed identity: " + repr(key))
                failure = case.find("failure") is not None or case.find("error") is not None
                outcomes[key] = "fail" if failure else "pass"
                count += 1
                if failure:
                    failed += 1
                    failures.append(key)
        require(count > 0 and ((rc == 100) == (failed > 0)), "JUnit/exit mismatch")
        any_failure |= bool(failed)
        shutil.copyfile(d / "junit.xml", reports / f"{i}.xml")
        (reports / f"{i}.exit").write_text(str(rc) + "\n")
        print(f"Shard {i}: {count} executed, {failed} failed, nextest={rc}")
    missing = expected - outcomes.keys()
    extra = outcomes.keys() - expected
    print(json.dumps({"expected": len(expected), "executed": len(outcomes), "missing": sorted(missing), "extra": sorted(extra), "failures": sorted(failures), "w23": [[b, n, outcomes.get((b, n), "missing")] for b, n in spec["w23"]]}))
    require(not missing and not extra, "full native test coverage mismatch")
    (reports / "aggregate.exit").write_text("100\n" if any_failure else "0\n")

if __name__ == "__main__":
    mode, *args = sys.argv[1:]
    if mode in ("save-times", "restore-times"):
        times(mode, pathlib.Path(args[0]))
    elif mode == "inventory":
        inventory(*map(pathlib.Path, args))
    elif mode == "grade":
        grade(*map(pathlib.Path, args[:3]), *args[3:])
    else:
        raise RuntimeError("unknown mode")
