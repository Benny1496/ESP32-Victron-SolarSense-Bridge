#!/usr/bin/env bash
# T288 review prototype. Local isolated repository only; no remote writes.
set -euo pipefail
[[ $# -eq 6 ]] || exit 64
source_dir=$1
upstream=$2
main=$3
patch=$4
expected_tree=$5
expected_commit=$6
for sha in "$main" "$expected_tree" "$expected_commit"; do
  [[ "$sha" =~ ^[0-9a-f]{40}$ ]]
done
[[ "$source_dir" = /* && ! -e "$source_dir" && ! -L "$source_dir" ]]
[[ "$patch" = /* && -f "$patch" ]]
mkdir -- "$source_dir"
cd -- "$source_dir"
git init --template= --initial-branch=t288-candidate
git config core.logAllRefUpdates true
git config core.autocrlf false
git config core.filemode true
git config core.symlinks true
git config user.name 'T287 validation'
git config user.email 'validation@example.invalid'
git fetch --no-tags --no-recurse-submodules "$upstream" "$main"
test "$(git rev-parse FETCH_HEAD)" = "$main"
export GIT_AUTHOR_NAME='T287 validation' GIT_AUTHOR_EMAIL='validation@example.invalid'
export GIT_COMMITTER_NAME="$GIT_AUTHOR_NAME" GIT_COMMITTER_EMAIL="$GIT_AUTHOR_EMAIL"
export GIT_AUTHOR_DATE="$(git show -s --format=%cI "$main")"
export GIT_COMMITTER_DATE="$GIT_AUTHOR_DATE"
git checkout --detach "$main"
git update-ref refs/remotes/origin/main "$main"
git apply --index --check "$patch"
git apply --index "$patch"
test "$(git write-tree)" = "$expected_tree"
git diff --cached --check
git commit --no-gpg-sign -m 'Reproduce reviewed W23 candidate'
test "$(git rev-parse HEAD^)" = "$main"
test "$(git rev-parse HEAD^{tree})" = "$expected_tree"
test "$(git rev-parse HEAD)" = "$expected_commit"
test -z "$(git status --porcelain --untracked-files=all)"
test -s .git/logs/HEAD
sha256sum .git/logs/HEAD
