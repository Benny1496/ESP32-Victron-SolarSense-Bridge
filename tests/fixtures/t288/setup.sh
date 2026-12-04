#!/usr/bin/env bash
set -euo pipefail
export SOURCE_WORKSPACE="$RUNNER_TEMP/t288-source"
export CARGO_TARGET_DIR="$SOURCE_WORKSPACE/target"
(
set -euo pipefail
out="$RUNNER_TEMP/t288/setup"
mkdir -p "$out"
test "$GITHUB_REPOSITORY" = Benny1496/ESP32-Victron-SolarSense-Bridge
test "$GITHUB_REF" = refs/heads/tests/solidcraft-t288
test "$(git ls-tree -r --name-only HEAD)" = "$(printf '%s\n' .github/workflows/solidcraft-t288.yml tests/fixtures/t288/candidate.patch tests/fixtures/t288/capture.sh tests/fixtures/t288/coverage.py tests/fixtures/t288/driver.sh tests/fixtures/t288/expected.tsv tests/fixtures/t288/handoff.py tests/fixtures/t288/reproduce_checkout.sh tests/fixtures/t288/setup.sh tests/fixtures/t288/source_inputs.py)"
git rev-parse HEAD > "$out/execution-commit.txt"
git show HEAD:.github/workflows/solidcraft-t288.yml > "$out/workflow.yml"
git show HEAD:tests/fixtures/t288/capture.sh > "$out/capture.sh"
for f in setup.sh driver.sh coverage.py handoff.py reproduce_checkout.sh source_inputs.py; do git show "HEAD:tests/fixtures/t288/$f" > "$out/$f"; done
printf '%s  %s\n' e98fd1dafb1ca5e5232ddc8d1f2ff02e8c6db92e65245d591f99ecf484a3fe51 "$out/capture.sh" | sha256sum --check
git show HEAD:tests/fixtures/t288/candidate.patch > "$out/candidate.patch"
git show HEAD:tests/fixtures/t288/expected.tsv > "$out/expected.tsv"
printf '%s  %s\n' '540083631a5ef08d5e534528592e8f20f0a2f04871fa99a7b5b6e61e58b687ac' "$out/candidate.patch" | sha256sum --check
cut -f1,2 "$out/expected.tsv" | sha256sum | grep -Fx "4ed2c78f51806511a0e522d05c5d1edfc7047da16422f6914ab6d7553e2ebac8  -"
test "$(wc -l < "$out/expected.tsv")" -eq 558
printf '%s  %s\n' ac93bb667ea3e506763aa722b9fd26a451e0a7744515e706297c3aa4dbcd0177 "$out/expected.tsv" | sha256sum --check
printf '%s  %s\n' 8121208ee278670e7d1895d96aa17c169e66aa58630b6ba301ec713b87ed4484 "$out/reproduce_checkout.sh" f11cfdca1d264c4813819f8a15f73a857a9eea48fad0bb54de97299534e6ac9e "$out/source_inputs.py" | sha256sum --check
bash "$out/reproduce_checkout.sh" "$SOURCE_WORKSPACE" https://github.com/tangency-labs/solidcraft.git "$MAIN" "$out/candidate.patch" "$CANDIDATE_TREE" 498818f4c252978ba99bf40f4ab30e3adc6c7743 | tee "$out/source-checkout.log"
cd "$SOURCE_WORKSPACE"
test "$(git rev-parse HEAD^)" = "$MAIN"
test "$(git rev-parse HEAD^{tree})" = "$CANDIDATE_TREE"
test "$(git diff --name-only "$MAIN" HEAD | wc -l)" -eq 9
git diff --check "$MAIN" HEAD
test "$(git rev-parse refs/remotes/origin/main)" = fcad8075a74c7d4b6bbb1958f2268db26e5fdcf3
test "$(git rev-parse HEAD:crates/engine/src/cmd/bom_tests.rs)" = 40e70e4e06006952a3d5190d9f441124f1e814e7
test "$(git rev-parse HEAD:crates/engine/src/cmd/drawing_balloon_tests.rs)" = b6ac5da818a03a7a849e8b27c3181bd93b2078e1
test "$(git rev-parse HEAD:crates/engine/src/cmd/drawing_table_tests.rs)" = 009418c0144a7a85c98c04f3bdbb4d5beb27614a
test "$(git rev-parse HEAD:crates/engine/src/cmd/drawing_view_tests.rs)" = 51b5283ccfc3f374671173aff955d16128dfeee7
test "$(git rev-parse HEAD:crates/engine/src/tests.rs)" = 641e96f07621b9b132769bd734cb956088dd81b1
test "$(git rev-parse HEAD:tests/fixtures/w23-assembly-sheet/README.md)" = aad470020a03d19356ab17b64f836450dbf6fb45
test "$(git rev-parse HEAD:tests/fixtures/w23-assembly-sheet/assembly.json)" = 996054a941df730cb735a5ccb6b17793d3b74b1c
test "$(git rev-parse HEAD:tests/fixtures/w23-assembly-sheet/cases.json)" = b595af1237a2fda061c05be1c77dd2a915fc1c6c
test "$(git rev-parse HEAD:tests/fixtures/w23-assembly-sheet/validate.py)" = aede9373c242c13f68c2ccb1ef5fcfc19861050f
test "$(git rev-parse HEAD:Cargo.lock)" = c91455110b03a220e056ee65b10ead81a3baaf9a
test "$(git rev-parse HEAD:rust-toolchain.toml)" = 11983125a16416ca95bec2898d33cf65a94fe42c
test "$(git rev-parse HEAD:.cargo/config.toml)" = 35049cbcb13c204648d1f7897162492f05123199
test "$(git rev-parse HEAD:tests/KNOWN_FAILING_TESTS)" = e6952472adfab98c807e3288ab30cf342e653a85
test "$(git rev-parse HEAD:tests/QUARANTINED_TESTS)" = 25ee04f55b101837c2789f87be72d056ad1716e4
test "$(git rev-parse HEAD:xtask/src/known_failing.rs)" = bc95fa0f67b7204694f9e4f2b1301bcc5e6ba446
test "$(git rev-parse HEAD:scripts/ci/affected.py)" = 46ba836b08a0193c6b108d05f26f0b827e219def
test "$(git rev-parse HEAD:.github/workflows/ci.yml)" = 67a36e915281aa309154d006ecdf1d4c495aec6e
test "$(git rev-parse HEAD:.config/nextest.toml)" = b726808f534382adad77074ec0e7d6660bf142ce
test "$(git rev-parse HEAD:scripts/ci/warm_target.py)" = 04f1c6278c271b5032e5a15481e149065e2102a3
test "$(git rev-parse HEAD:scripts/ci/build-jobs.sh)" = b7e0a9aa34cf6fd5b0e7b01409e6b1773416be0c
test "$(git rev-parse HEAD:Cargo.toml)" = d31686c580d72f4108c427f29d763d57d1d892ae
git show -s --format="%H%n%T%n%P" HEAD > "$out/candidate.txt"
git status --porcelain --untracked-files=all > "$out/worktree-before.txt"
test ! -s "$out/worktree-before.txt"
sha256sum Cargo.lock rust-toolchain.toml .config/nextest.toml tests/KNOWN_FAILING_TESTS tests/QUARANTINED_TESTS > "$out/config-sha256.txt"
printf "candidate ready\n" > "$out/state.txt"
)
(
set -euo pipefail
out="$RUNNER_TEMP/t288/setup"
{
  sudo apt-get update
  sudo apt-get install -y --no-install-recommends mesa-vulkan-drivers libvulkan1
} 2>&1 | tee "$out/vulkan-install.log"
dpkg-query -W mesa-vulkan-drivers libvulkan1 > "$out/vulkan-packages.txt"
)
(
set -euo pipefail
out="$RUNNER_TEMP/t288/setup"
cd "$SOURCE_WORKSPACE"
rustup toolchain install 1.99.1 --profile minimal --component rustfmt --component clippy --target wasm32-unknown-unknown 2>&1 | tee "$out/rust-install.log"
scripts/ci/build-jobs.sh 6 | tee "$out/build-jobs.log"
sized=$(sed -n 's/^CARGO_BUILD_JOBS=\([0-9][0-9]*\)$/\1/p' "$GITHUB_ENV" | tail -n 1)
jobs=1
if [ -n "$sized" ]; then jobs="$sized"; fi
if [ "$jobs" -gt 2 ]; then jobs=2; fi
test "$jobs" -ge 1
test "$jobs" -le 2
printf 'CARGO_BUILD_JOBS=%s\n' "$jobs" >> "$GITHUB_ENV"
printf 'CARGO_BUILD_JOBS=%s\n' "$jobs" > "$out/build-jobs-effective.txt"
git diff --no-renames --name-only -z "$MAIN" HEAD > "$out/changed-paths.nul"
python3 -I scripts/ci/affected.py --paths "$out/changed-paths.nul" | tee "$out/affected.txt"
grep -Fx 'full=true' "$out/affected.txt"
)
(
set -euo pipefail
out="$RUNNER_TEMP/t288/setup"
cd "$SOURCE_WORKSPACE"
tmp=$(mktemp -d "$RUNNER_TEMP/t288-nextest.XXXXXX")
trap 'rc=$?; printf "exit=%s\n" "$rc" > "$out/nextest-install-exit.txt"; rm -rf -- "$tmp"; exit "$rc"' EXIT
test "$(uname -s)" = Linux
test "$(uname -m)" = x86_64
test "${CARGO_HOME:-$HOME/.cargo}" = "$HOME/.cargo"
getconf GNU_LIBC_VERSION | tee "$out/glibc-version.txt"
glibc=$(awk '$1 == "glibc" {print $2}' "$out/glibc-version.txt")
test -n "$glibc"
test "$(printf '%s\n' 2.27 "$glibc" | sort -V | head -n 1)" = 2.27
base=https://github.com/nextest-rs/nextest/releases/download/cargo-nextest-0.9.150
stem=cargo-nextest-0.9.150-x86_64-unknown-linux-gnu
archive="$stem.tar.gz"
expected=b0959bc64232974224cf9fb22c915845398c0e8668fa7831eb5b43fb1eef781f
printf '%s  %s\n' "$expected" "$archive" > "$out/nextest-pinned.sha256"
curl_args=(--fail --silent --show-error --location --proto '=https' --proto-redir '=https' --tlsv1.2 --retry 3 --retry-all-errors --retry-max-time 120 --connect-timeout 15 --max-time 120)
curl "${curl_args[@]}" --output "$out/nextest-publisher.sha256" "$base/$stem.sha256"
published=$(awk -v file="$archive" 'NF == 2 && ($2 == file || $2 == "*" file) {print $1; n++} END {if (n != 1) exit 1}' "$out/nextest-publisher.sha256")
test "$published" = "$expected"
curl "${curl_args[@]}" --output "$tmp/$archive" "$base/$archive"
(cd "$tmp" && sha256sum --check "$out/nextest-pinned.sha256") | tee "$out/nextest-archive-verification.txt"
python3 -I - "$tmp/$archive" "$tmp/cargo-nextest" <<'PYINSTALL'
import pathlib, shutil, sys, tarfile
with tarfile.open(sys.argv[1], 'r:gz') as archive:
    members = [m for m in archive.getmembers() if m.name in ('cargo-nextest', './cargo-nextest')]
    assert len(members) == 1 and members[0].isfile(), 'missing or unsafe cargo-nextest member'
    assert 0 < members[0].size <= 128 * 1024 * 1024, 'unexpected binary size'
    with archive.extractfile(members[0]) as src, pathlib.Path(sys.argv[2]).open('xb') as dst:
        shutil.copyfileobj(src, dst)
PYINSTALL
install -m 0755 "$tmp/cargo-nextest" "$HOME/.cargo/bin/cargo-nextest"
test "$(command -v cargo-nextest)" = "$HOME/.cargo/bin/cargo-nextest"
sha256sum "$HOME/.cargo/bin/cargo-nextest" > "$out/nextest-binary.sha256"
cargo +1.99.1 nextest --version | tee "$out/nextest-install-version.txt"
grep -Eq '^cargo-nextest 0\.9\.150( |$)' "$out/nextest-install-version.txt"
)
out="$RUNNER_TEMP/t288/setup"
cd "$SOURCE_WORKSPACE"
{
  printf 'test=T288\nrun_id=%s\nrun_attempt=%s\njob=%s\nutc=%s\n' "$GITHUB_RUN_ID" "$GITHUB_RUN_ATTEMPT" "$GITHUB_JOB" "$(date -u +%FT%TZ)"
  cat "$out/candidate.txt" "$out/execution-commit.txt" "$out/build-jobs-effective.txt"
  printf '%s\n' 'cargo nextest archive --workspace --cargo-profile ci --locked --cargo-verbose --archive-file tests.tar.zst'
  printf '%s\n' 'cargo nextest run --archive-file tests.tar.zst --workspace-remap . --extract-to . --extract-overwrite --profile ci --no-tests=pass --ignore-default-filter -E "(not (package(solidcraft-kernel) & binary(boolean_props))) & not (package(=solidcraft-gpu) & test(/^path::/))" --partition count:i/3'
  printf '%s\n' 'cargo xtask known-failing --junit FILE --nextest-exit STATUS' 'cargo xtask i18n --check --cli target/ci/solidcraft-cli'
  rustc -vV; cargo --version; cargo nextest --version; nproc; free -h; df -h .
  printf '%s\n' 'ACTION_MATRIX_JOBS=12; original ci profile; local samples only; no external cache writes' 'Builds 1/2/3: 50m compile / 110m job each; at most three builds; 120s process drain; >=80% fingerprint reuse per exercised transfer'
  cargo nextest archive --help > "$out/nextest-archive-help.txt"
  grep -Fq -- '--cargo-verbose' "$out/nextest-archive-help.txt"
} > "$out/report.txt"
printf 'SOURCE_WORKSPACE=%s\nCARGO_TARGET_DIR=%s\n' "$SOURCE_WORKSPACE" "$CARGO_TARGET_DIR" >> "$GITHUB_ENV"
(cd "$out" && find . -type f ! -name SHA256SUMS -print0 | sort -z | xargs -0 sha256sum > SHA256SUMS)
