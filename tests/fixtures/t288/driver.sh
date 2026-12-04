#!/usr/bin/env bash
set -euo pipefail
out="$RUNNER_TEMP/t288"
setup="$out/setup"
test "$SOURCE_WORKSPACE" = "$RUNNER_TEMP/t288-source"
export CARGO_TARGET_DIR="$SOURCE_WORKSPACE/target"
cd "$SOURCE_WORKSPACE"
phase=$1
shift
mkdir -p "$out/diag"
test "$(git rev-parse HEAD^{tree})" = "$CANDIDATE_TREE"
sha256sum --check "$setup/config-sha256.txt"
test "$CARGO_BUILD_JOBS" -ge 1
test "$CARGO_BUILD_JOBS" -le 2
filter='(not (package(solidcraft-kernel) & binary(boolean_props))) & not (package(=solidcraft-gpu) & test(/^path::/))'
capture() { bash "$setup/capture.sh" "$out/diag/$1" 300 "${@:2}"; }
seal() { (cd "$1" && find . -type f ! -name SHA256SUMS -print0 | sort -z | xargs -0 sha256sum > SHA256SUMS); }
verify() { (cd "$1" && sha256sum --strict -c SHA256SUMS); }
runtime_identity() {
  rustc -vV
  cargo --version
  cargo nextest --version
  uname -m
  getconf GNU_LIBC_VERSION
  dpkg-query -W mesa-vulkan-drivers libvulkan1
  printf 'image=%s/%s\n' "${ImageOS:-unknown}" "${ImageVersion:-unknown}"
}
archive_check() {
  python3 -I "$setup/handoff.py" verify-payload "$out/input"
  test "$(cat "$out/input/kind.txt")" = archive
  runtime_identity > "$out/diag/runtime.txt"
  cmp "$out/input/runtime.txt" "$out/diag/runtime.txt"
  test "$(cat "$out/input/tree.txt")" = "$CANDIDATE_TREE"
  test "$(cat "$out/input/commit.txt")" = "$(git rev-parse HEAD)"
  test "$(cat "$out/input/run.txt")" = "$GITHUB_RUN_ID"
  test "$(cat "$out/input/workspace.txt")" = "$SOURCE_WORKSPACE"
  test -s "$out/input/tests.tar.zst"
}
build_identity() {
  export CARGO_HOME="$RUNNER_TEMP/t288-cargo"
  mkdir -p "$CARGO_HOME"
  test "$(command -v cargo-nextest)" = "$HOME/.cargo/bin/cargo-nextest"
  runtime_identity > "$out/diag/runtime.txt"
  printf 'CARGO_HOME=%s\nCARGO_TARGET_DIR=%s\nCARGO_BUILD_JOBS=%s\nRUSTC_WRAPPER=%s\nCARGO_INCREMENTAL=%s\n' "$CARGO_HOME" "$CARGO_TARGET_DIR" "$CARGO_BUILD_JOBS" "${RUSTC_WRAPPER:-}" "$CARGO_INCREMENTAL" > "$out/diag/build-env.txt"
}
case "$phase" in
  restore)
    stage=$1
    test "$stage" = 2 || test "$stage" = 3
    build_identity
    python3 -I "$setup/handoff.py" verify-payload "$out/input"
    test "$(cat "$out/input/tree.txt")" = "$CANDIDATE_TREE"
    test "$(cat "$out/input/commit.txt")" = "$(git rev-parse HEAD)"
    test "$(cat "$out/input/run.txt")" = "$GITHUB_RUN_ID"
    test "$(cat "$out/input/workspace.txt")" = "$SOURCE_WORKSPACE"
    test "$(cat "$out/input/kind.txt")" = checkpoint
    python3 -I "$setup/handoff.py" require-stage "$out/input/handoff.json" "$((stage-1))"
    cmp "$out/input/runtime.txt" "$out/diag/runtime.txt"
    cmp "$out/input/build-env.txt" "$out/diag/build-env.txt"
    test ! -e target
    test ! -e "$CARGO_HOME/registry"
    python3 -I "$setup/source_inputs.py" restore "$out/input/source-inputs.json"
    capture restore-registry tar --zstd --no-same-owner -xf "$out/input/registry.tar.zst" -C "$CARGO_HOME"
    capture restore-target tar --zstd --no-same-owner -xf "$out/input/target.tar.zst" -C "$SOURCE_WORKSPACE"
    python3 -I "$setup/source_inputs.py" verify "$out/input/source-inputs.json"
    git diff --exit-code HEAD --
    python3 -I "$setup/handoff.py" verify-restored "$out/input/fingerprints.json" target
    mkdir -p "$out/restore"
    cp "$out/input/fingerprints.json" "$out/restore/fingerprints-before.json"
    cp "$out/input/source-inputs.json" "$out/restore/source-inputs.json"
    cp "$out/input/handoff.json" "$out/restore/prior-handoff.json"
    cp "$out/input/SHA256SUMS" "$out/restore/input-SHA256SUMS.txt"
    cp "$out/diag/runtime.txt" "$out/diag/build-env.txt" "$out/restore/"
    cp "$out/input/tree.txt" "$out/input/commit.txt" "$out/input/run.txt" "$out/input/workspace.txt" "$out/restore/"
    printf 'stage=%s\nstatus=restored_not_yet_proven_reused\n' "$stage" > "$out/restore/status.txt"
    printf 'restore_verified=true\n' > "$out/diag/build-stage.txt"
    seal "$out/restore"
    rm -rf "$out/input"
    ;;
  build)
    stage=$1
    minutes=$2
    test "$stage" = 1 || test "$stage" = 2 || test "$stage" = 3
    test "$minutes" = 50
    mkdir -p "$out/payload"
    build_identity
    if [ "$stage" -gt 1 ]; then
      verify "$out/restore"
      grep -Fx "stage=$stage" "$out/restore/status.txt"
      grep -Fx 'status=restored_not_yet_proven_reused' "$out/restore/status.txt"
      cmp "$out/restore/runtime.txt" "$out/diag/runtime.txt"
      cmp "$out/restore/build-env.txt" "$out/diag/build-env.txt"
      test "$(cat "$out/restore/tree.txt")" = "$CANDIDATE_TREE"
      test "$(cat "$out/restore/commit.txt")" = "$(git rev-parse HEAD)"
      test "$(cat "$out/restore/run.txt")" = "$GITHUB_RUN_ID"
      test "$(cat "$out/restore/workspace.txt")" = "$SOURCE_WORKSPACE"
      python3 -I "$setup/handoff.py" verify-restored "$out/restore/fingerprints-before.json" target
      cp "$out/restore/fingerprints-before.json" "$out/diag/fingerprints-before.json"
      cp "$out/restore/prior-handoff.json" "$out/diag/prior-handoff.json"
      cp "$out/restore/source-inputs.json" "$out/diag/source-inputs.json"
      python3 -I "$setup/source_inputs.py" verify "$out/diag/source-inputs.json"
    else
      python3 -I "$setup/source_inputs.py" capture "$out/diag/source-inputs.json"
    fi
    printf 'stage=%s\nstatus=not_verified_reused\n' "$stage" > "$out/diag/build-stage.txt"
    # Same complete workspace build on each stage. --cargo-verbose changes output only.
    rc=0
    capture compile python3 -I "$setup/handoff.py" run "$((minutes*60))" 120 "$out/diag/process.json" cargo nextest archive --workspace --cargo-profile ci --locked --cargo-verbose --archive-file "$out/payload/tests.tar.zst" || rc=$?
    printf '%s\n' "$rc" > "$out/diag/build-exit.txt"
    grep -Fx "command=$rc" "$out/diag/compile/status.txt"
    grep -Fx 'tee=0' "$out/diag/compile/status.txt"
    if [ "$rc" -eq 0 ]; then
      python3 -I "$setup/handoff.py" require-safe "$out/diag/process.json" completed
    elif [ "$rc" -eq 124 ]; then
      python3 -I "$setup/handoff.py" require-safe "$out/diag/process.json" planned_timeout
    else
      exit "$rc"
    fi
    python3 -I "$setup/source_inputs.py" verify "$out/diag/source-inputs.json"
    if [ "$stage" -gt 1 ]; then
      reuse_rc=0
      python3 -I "$setup/handoff.py" reuse "$out/diag/fingerprints-before.json" target "$out/diag/compile/command.log" "$out/diag/reuse.json" || reuse_rc=$?
      test "$reuse_rc" -eq 0 || test "$reuse_rc" -eq 3

    fi
    if [ "$rc" -eq 0 ]; then
      test -s "$out/payload/tests.tar.zst"
      kind=archive
    elif [ "$stage" -lt 3 ] && [ "$rc" -eq 124 ]; then
      test -d target
      rm -f "$out/payload/tests.tar.zst"
      git diff --exit-code HEAD --
      test -d "$CARGO_HOME/registry"
      python3 -I "$setup/handoff.py" snapshot target "$out/payload/fingerprints.json"
      cp "$out/diag/source-inputs.json" "$out/payload/source-inputs.json"
      du -sh target | tee "$out/diag/target-size.txt"
      test "$(df -PB1 . | awk 'END {print $4}')" -ge 21474836480
      date -u +%s > "$out/diag/pack-start-epoch.txt"
      capture checkpoint tar --format=pax -I 'zstd -T1 -3' -cf "$out/payload/target.tar.zst" target
      capture registry tar --format=pax -I 'zstd -T1 -3' -cf "$out/payload/registry.tar.zst" -C "$CARGO_HOME" registry
      date -u +%s > "$out/diag/pack-end-epoch.txt"
      test "$(du -sb "$out/payload" | cut -f1)" -le 12884901888
      python3 -I "$setup/handoff.py" verify-restored "$out/payload/fingerprints.json" target
      cp "$out/payload/fingerprints.json" "$out/diag/fingerprints-after.json"
      kind=checkpoint
    else
      printf 'stage=%s\nstatus=no_complete_archive\n' "$stage" > "$out/diag/build-stage.txt"
      python3 -I "$setup/handoff.py" combine "$stage" exhausted "$out/diag/prior-handoff.json" "$out/diag/reuse.json" "$out/diag/handoff.json"
      exit "$rc"
    fi
    python3 -I "$setup/handoff.py" combine "$stage" "$kind" "$out/diag/prior-handoff.json" "$out/diag/reuse.json" "$out/payload/handoff.json"
    printf '%s\n' "$kind" > "$out/payload/kind.txt"
    printf '%s\n' "$CANDIDATE_TREE" > "$out/payload/tree.txt"
    git rev-parse HEAD > "$out/payload/commit.txt"
    printf '%s\n' "$GITHUB_RUN_ID" > "$out/payload/run.txt"
    printf '%s\n' "$SOURCE_WORKSPACE" > "$out/payload/workspace.txt"
    cp "$out/diag/runtime.txt" "$out/payload/runtime.txt"
    cp "$out/diag/build-env.txt" "$out/payload/build-env.txt"
    cp "$out/payload/handoff.json" "$out/diag/handoff.json"
    seal "$out/payload"
    python3 -I "$setup/handoff.py" verify-payload "$out/payload"
    printf 'kind=%s\nartifact=t288-build-%s-%s\n' "$kind" "$stage" "$GITHUB_RUN_ATTEMPT" >> "$GITHUB_OUTPUT"
    ;;
  inventory)
    archive_check
    mkdir -p "$out/inventory"
    cargo nextest list --archive-file "$out/input/tests.tar.zst" --workspace-remap . --extract-to . --extract-overwrite --profile ci --ignore-default-filter -E "$filter" --message-format json > "$out/inventory/list.json"
    python3 -I "$setup/coverage.py" inventory "$out/inventory/list.json" "$setup/expected.tsv" "$out/inventory/expected.json"
    sha256sum "$out/input/tests.tar.zst" | cut -d' ' -f1 > "$out/inventory/archive-sha.txt"
    printf '%s\n' "$GITHUB_RUN_ID" > "$out/inventory/run.txt"
    printf '%s\n' "$CANDIDATE_TREE" > "$out/inventory/tree.txt"
    cp "$out/input/handoff.json" "$out/inventory/handoff.json"
    seal "$out/inventory"
    ;;
  shard)
    shard=$1
    archive_check
    mkdir -p "$out/result"
    sha256sum "$out/input/tests.tar.zst" | cut -d' ' -f1 > "$out/result/archive-sha.txt"
    printf '%s\n' "$GITHUB_RUN_ID" > "$out/result/run.txt"
    printf '%s\n' "$CANDIDATE_TREE" > "$out/result/tree.txt"
    printf '%s\n' "$shard" > "$out/result/shard.txt"
    rm -f "$CARGO_TARGET_DIR/nextest/ci/junit.xml"
    rc=0
    capture tests cargo nextest run --archive-file "$out/input/tests.tar.zst" --workspace-remap . --extract-to . --extract-overwrite --profile ci --no-tests=pass --ignore-default-filter -E "$filter" --partition "count:$shard/3" || rc=$?
    printf '%s\n' "$rc" > "$out/result/nextest-exit.txt"
    if [ -f "$CARGO_TARGET_DIR/nextest/ci/junit.xml" ]; then
      cp "$CARGO_TARGET_DIR/nextest/ci/junit.xml" "$out/result/junit.xml"
    fi
    seal "$out/result"
    grep -Fx "command=$rc" "$out/diag/tests/status.txt"
    grep -Fx 'tee=0' "$out/diag/tests/status.txt"
    test "$rc" -eq 0 || test "$rc" -eq 100 || exit "$rc"
    test -s "$out/result/junit.xml"
    # Exit 100 is pending the original grader, not an accepted test result.
    ;;
  labels)
    archive_check
    cargo nextest list --archive-file "$out/input/tests.tar.zst" --workspace-remap . --extract-to . --extract-overwrite --list-type binaries-only --message-format json > "$out/diag/binaries.json"
    cli="$CARGO_TARGET_DIR/ci/solidcraft-cli"
    test -x "$cli"
    capture labels cargo xtask i18n --check --cli "$cli"
    ;;
  grade)
    verify "$out/inventory"
    cp "$out/inventory/handoff.json" "$out/diag/handoff.json"
    handoff_status=$(python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))["status"])' "$out/diag/handoff.json")
    printf "handoff_status=%s\n" "$handoff_status" > "$out/diag/handoff-gate.txt"
    printf "native_test_gate=not_passed\n" > "$out/diag/native-test-gate.txt"
    mkdir -p "$out/reports"
    python3 -I "$setup/coverage.py" grade "$out/inventory" "$out/results" "$out/reports" "$GITHUB_RUN_ID" "$CANDIDATE_TREE" | tee "$out/diag/coverage.log"
    # Grade each original report with its true exit, then all reports together.
    grade_rc=0
    for i in 1 2 3; do
      rc=$(cat "$out/reports/$i.exit")
      capture "grade-$i" cargo xtask known-failing --junit "$out/reports/$i.xml" --nextest-exit "$rc" || grade_rc=1
    done
    rc=$(cat "$out/reports/aggregate.exit")
    capture aggregate cargo xtask known-failing --junit "$out/reports" --nextest-exit "$rc" || grade_rc=1
    if [ "$SHARDS_RESULT" = success ] && [ "$LABELS_RESULT" = success ] && [ "$grade_rc" -eq 0 ]; then
      printf "native_test_gate=passed\n" > "$out/diag/native-test-gate.txt"
    else
      printf "native_test_gate=failed\n" > "$out/diag/native-test-gate.txt"
      exit 1
    fi
    test "$handoff_status" = verified || test "$handoff_status" = not_exercised
    ;;
  *) exit 64 ;;
esac
