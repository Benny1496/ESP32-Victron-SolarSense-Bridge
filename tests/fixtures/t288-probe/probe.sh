#!/usr/bin/env bash
set -euo pipefail
phase=${1:?}
base="$RUNNER_TEMP/t288-probe"
source_dir="$RUNNER_TEMP/t288-source"
fixtures="$GITHUB_WORKSPACE/tests/fixtures/t288-probe"
export CARGO_HOME="$RUNNER_TEMP/t288-cargo"
export CARGO_TARGET_DIR="$source_dir/target"
export CARGO_BUILD_JOBS=2 CARGO_INCREMENTAL=0 RUSTC_WRAPPER='' CARGO_TERM_COLOR=never
mkdir -p "$base/diag" "$CARGO_HOME"
cd "$source_dir"
test "$(git rev-parse HEAD)" = "$CANDIDATE_COMMIT"
test "$(git rev-parse HEAD^{tree})" = "$CANDIDATE_TREE"
{ rustc -vV; cargo -V; uname -m; getconf GNU_LIBC_VERSION; printf '%s\n' "${ImageOS:-unknown}/${ImageVersion:-unknown}" "$CARGO_HOME" "$CARGO_TARGET_DIR" "$CARGO_BUILD_JOBS"; } > "$base/diag/runtime.txt"
seal() { (cd "$1" && find . -maxdepth 1 -type f ! -name SHA256SUMS -print0 | sort -z | xargs -0 sha256sum > SHA256SUMS); }
fingerprints() {
  python3 -I - "$fixtures/handoff.py" "$1" <<'PYFP'
import pathlib, runpy, sys
m=runpy.run_path(sys.argv[1])
units=m['fingerprint_units']('target')
assert units and any(v['package']=='solidcore-kernel' for v in units.values()), 'kernel fingerprint missing'
m['save'](pathlib.Path(sys.argv[2]), units)
print('Completed fingerprint units:',len(units))
PYFP
}
build() {
  cargo build --profile ci --locked -p solidcore-kernel --lib -vv 2>&1 | tee "$base/diag/cargo.log"
}
case "$phase" in
  first)
    test ! -e target
    python3 -I "$fixtures/source_inputs.py" capture "$base/diag/source-inputs.json"
    build
    python3 -I "$fixtures/source_inputs.py" verify "$base/diag/source-inputs.json"
    mkdir -p "$base/payload"
    test -d "$CARGO_HOME/registry"
    test ! -e "$CARGO_HOME/git"
    fingerprints "$base/diag/fingerprints.json"
    cp "$base/diag/"{runtime.txt,source-inputs.json,fingerprints.json} "$base/payload/"
    printf '%s\n' "$GITHUB_RUN_ID" > "$base/payload/run.txt"
    printf '%s\n' "$CANDIDATE_COMMIT" > "$base/payload/commit.txt"
    (cd target/ci/deps && sha256sum libsolidcore_kernel-*.rlib) > "$base/payload/kernel.sha256"
    test "$(df -PB1 . | awk 'END {print $4}')" -ge 10737418240
    tar --format=pax -I 'zstd -T1 -3' -cf "$base/payload/target.tar.zst" target
    tar --format=pax -I 'zstd -T1 -3' -cf "$base/payload/registry.tar.zst" -C "$CARGO_HOME" registry
    test "$(du -sb "$base/payload" | cut -f1)" -le 6442450944
    python3 -I "$fixtures/handoff.py" verify-restored "$base/payload/fingerprints.json" target
    seal "$base/payload"
    ;;
  second)
    test ! -e target
    test ! -e "$CARGO_HOME/registry"
    input="$base/input"
    python3 -I - "$input" <<'PY'
import hashlib, pathlib, sys
p=pathlib.Path(sys.argv[1])
expected={'runtime.txt','source-inputs.json','fingerprints.json','run.txt','commit.txt','kernel.sha256','target.tar.zst','registry.tar.zst'}
assert {f.name for f in p.iterdir()} == expected | {'SHA256SUMS'}
seen=set()
for line in (p/'SHA256SUMS').read_text().splitlines():
    digest, rel=line.split('  ',1)
    assert rel.startswith('./') and rel[2:] in expected and rel[2:] not in seen
    f=p/rel
    assert f.is_file() and not f.is_symlink() and f.stat().st_size>0
    with f.open('rb') as stream:
        assert hashlib.file_digest(stream,'sha256').hexdigest()==digest
    seen.add(rel[2:])
assert seen==expected
PY
    test "$(cat "$input/run.txt")" = "$GITHUB_RUN_ID"
    test "$(cat "$input/commit.txt")" = "$CANDIDATE_COMMIT"
    cmp "$input/runtime.txt" "$base/diag/runtime.txt"
    python3 -I "$fixtures/source_inputs.py" restore "$input/source-inputs.json"
    tar --zstd --no-same-owner -xf "$input/target.tar.zst" -C "$source_dir"
    tar --zstd --no-same-owner -xf "$input/registry.tar.zst" -C "$CARGO_HOME"
    python3 -I "$fixtures/source_inputs.py" verify "$input/source-inputs.json"
    python3 -I "$fixtures/handoff.py" verify-restored "$input/fingerprints.json" target
    (cd target/ci/deps && sha256sum --strict -c "$input/kernel.sha256")
    mkdir -p "$base/restore"
    cp "$input/"{source-inputs.json,fingerprints.json,kernel.sha256,SHA256SUMS} "$base/restore/"
    printf 'restore_verified=true\n' > "$base/restore/status.txt"
    ;;
  verify)
    input="$base/input"
    test -f "$base/restore/status.txt"
    grep -Fx 'restore_verified=true' "$base/restore/status.txt"
    python3 -I "$fixtures/source_inputs.py" verify "$input/source-inputs.json"
    python3 -I "$fixtures/handoff.py" verify-restored "$input/fingerprints.json" target
    build
    python3 -I "$fixtures/source_inputs.py" verify "$input/source-inputs.json"
    fingerprints "$base/diag/fingerprints-after.json"
    cmp "$input/fingerprints.json" "$base/diag/fingerprints-after.json"
    (cd target/ci/deps && sha256sum --strict -c "$input/kernel.sha256")
    grep -Eq '^\s*Fresh solidcore-kernel v' "$base/diag/cargo.log"
    if grep -Eq '^\s*(Compiling|Dirty) ' "$base/diag/cargo.log"; then exit 1; fi
    printf 'kernel_reuse_verified=true\n' > "$base/diag/result.txt"
    ;;
  *) exit 64 ;;
esac
