#!/bin/bash
# post-hooks-chain-test.sh — shared post-checkout/post-merge run the repo-local hook.
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
sandbox="$(mktemp -d)"
trap 'rc=$?; rm -rf "$sandbox" || true; exit $rc' EXIT
export HOOK_OUT="$sandbox/out"

# Only the two hooks under test: the shared dir also holds the commit cascade.
mkdir "$sandbox/hooks"
cp "$root/hooks/post-checkout" "$root/hooks/post-merge" "$sandbox/hooks/"
repo="$sandbox/repo"
git init -q -b main "$repo"
g() { git -C "$repo" -c user.email=t@t -c user.name=t -c core.hooksPath="$sandbox/hooks" "$@"; }
g commit -q --allow-empty -m init
g switch -q -c feat                      # no local hooks: must not fail
g commit -q --allow-empty -m feat
for h in post-checkout post-merge; do
  printf '#!/bin/sh\necho "%s $# $PWD" >>"$HOOK_OUT"\n' "$h" >"$repo/.git/hooks/$h"
  chmod +x "$repo/.git/hooks/$h"
done
g switch -q main
grep -q '^post-checkout 3 ' "$HOOK_OUT" || { echo "FAIL post-checkout not chained with its 3 args"; exit 1; }
g merge -q --ff-only feat
grep -q '^post-merge 1 ' "$HOOK_OUT" || { echo "FAIL post-merge not chained with its arg"; exit 1; }
g worktree add -q -b wt "$sandbox/wt"
grep -q '^post-checkout 3 .*/wt$' "$HOOK_OUT" || { echo "FAIL post-checkout not chained in a linked worktree"; exit 1; }
echo "ALL OK"
