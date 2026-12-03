#!/usr/bin/env bash
set -euo pipefail
out="$RUNNER_TEMP/t285"
setup="$out/setup"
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
  verify "$out/input"
  test "$(cat "$out/input/kind.txt")" = archive
  runtime_identity > "$out/diag/runtime.txt"
  cmp "$out/input/runtime.txt" "$out/diag/runtime.txt"
  test "$(cat "$out/input/tree.txt")" = "$CANDIDATE_TREE"
  test "$(cat "$out/input/commit.txt")" = "$(git rev-parse HEAD)"
  test "$(cat "$out/input/run.txt")" = "$GITHUB_RUN_ID"
  test "$(cat "$out/input/workspace.txt")" = "$GITHUB_WORKSPACE"
  test -s "$out/input/tests.tar.zst"
}
case "$phase" in
  build)
    stage=$1
    minutes=$2
    mkdir -p "$out/payload"
    # Isolated public crates.io registry, never upload credentials/config or a shared home.
    export CARGO_HOME="$RUNNER_TEMP/t285-cargo"
    mkdir -p "$CARGO_HOME"
    test "$(command -v cargo-nextest)" = "$HOME/.cargo/bin/cargo-nextest"
    runtime_identity > "$out/diag/runtime.txt"
    if [ "$stage" -gt 1 ]; then
      verify "$out/input"
      test "$(cat "$out/input/tree.txt")" = "$CANDIDATE_TREE"
      test "$(cat "$out/input/commit.txt")" = "$(git rev-parse HEAD)"
      test "$(cat "$out/input/run.txt")" = "$GITHUB_RUN_ID"
      test "$(cat "$out/input/workspace.txt")" = "$GITHUB_WORKSPACE"
      test "$(cat "$out/input/kind.txt")" = checkpoint
      cmp "$out/input/runtime.txt" "$out/diag/runtime.txt"
      test ! -e target
      test ! -e "$CARGO_HOME/registry"
      tar --zstd --no-same-owner -xf "$out/input/registry.tar.zst" -C "$CARGO_HOME"
      tar --zstd --no-same-owner -xf "$out/input/target.tar.zst" -C "$GITHUB_WORKSPACE"
      python3 -I "$setup/coverage.py" restore-times "$out/input/source-times.json"
      git diff --exit-code HEAD --
      rm -rf "$out/input"
    fi
    # Same complete workspace build on each stage. Cargo alone decides what to rebuild.
    rc=0
    capture compile timeout --verbose --kill-after=60s "${minutes}m" bash -c 'ps -o pgid= -p "$BASHPID" | tr -d " " > "$1"; shift; exec "$@"' _ "$out/diag/compiler-pgid.txt" cargo nextest archive --workspace --cargo-profile ci --locked --archive-file "$out/payload/tests.tar.zst" || rc=$?
    grep -Fx "command=$rc" "$out/diag/compile/status.txt"
    grep -Fx 'tee=0' "$out/diag/compile/status.txt"
    if [ "$rc" -eq 0 ]; then
      test -s "$out/payload/tests.tar.zst"
      kind=archive
    elif [ "$rc" -eq 124 ] && grep -Fq 'timeout: sending signal TERM to command' "$out/diag/compile/command.log"; then
      # No active compiler may write into the checkpoint.
      pgid=$(cat "$out/diag/compiler-pgid.txt")
      [[ "$pgid" =~ ^[0-9]+$ ]]
      if ps -eo pgid=,stat= | awk -v p="$pgid" '$1==p && $2 !~ /^Z/ {print; found=1} END{exit !found}' > "$out/diag/active-process-group.txt"; then
        echo "Compiler process group not quiescent" >&2
        exit 1
      fi
      if pgrep -u "$(id -u)" -x 'cargo|cargo-nextest|rustc' > "$out/diag/active-compilers.txt"; then
        echo 'Compiler still running; refusing to archive a mutable target' >&2
        exit 1
      fi
      test -d target
      rm -f "$out/payload/tests.tar.zst"
      git diff --exit-code HEAD --
      test -d "$CARGO_HOME/registry"
      python3 -I "$setup/coverage.py" save-times "$out/payload/source-times.json"
      du -sh target | tee "$out/diag/target-size.txt"
      test "$(df -PB1 . | awk 'END {print $4}')" -ge 21474836480
      capture checkpoint tar --format=pax -I 'zstd -T1 -3' -cf "$out/payload/target.tar.zst" target
      capture registry tar --format=pax -I 'zstd -T1 -3' -cf "$out/payload/registry.tar.zst" -C "$CARGO_HOME" registry
      test "$(du -sb "$out/payload" | cut -f1)" -le 12884901888
      kind=checkpoint
    else
      exit "$rc"
    fi
    printf '%s\n' "$kind" > "$out/payload/kind.txt"
    printf '%s\n' "$CANDIDATE_TREE" > "$out/payload/tree.txt"
    git rev-parse HEAD > "$out/payload/commit.txt"
    printf '%s\n' "$GITHUB_RUN_ID" > "$out/payload/run.txt"
    printf '%s\n' "$GITHUB_WORKSPACE" > "$out/payload/workspace.txt"
    cp "$out/diag/runtime.txt" "$out/payload/runtime.txt"
    seal "$out/payload"
    printf 'kind=%s\nartifact=t285-build-%s-%s\n' "$kind" "$stage" "$GITHUB_RUN_ATTEMPT" >> "$GITHUB_OUTPUT"
    ;;
  inventory)
    archive_check
    mkdir -p "$out/inventory"
    cargo nextest list --archive-file "$out/input/tests.tar.zst" --workspace-remap . --extract-to . --extract-overwrite --profile ci --ignore-default-filter -E "$filter" --message-format json > "$out/inventory/list.json"
    python3 -I "$setup/coverage.py" inventory "$out/inventory/list.json" "$setup/expected.tsv" "$out/inventory/expected.json"
    sha256sum "$out/input/tests.tar.zst" | cut -d' ' -f1 > "$out/inventory/archive-sha.txt"
    printf '%s\n' "$GITHUB_RUN_ID" > "$out/inventory/run.txt"
    printf '%s\n' "$CANDIDATE_TREE" > "$out/inventory/tree.txt"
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
    test "$SHARDS_RESULT" = success && test "$LABELS_RESULT" = success && test "$grade_rc" -eq 0
    ;;
  *) exit 64 ;;
esac
