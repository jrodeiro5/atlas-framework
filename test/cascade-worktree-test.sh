#!/bin/bash
# cascade-worktree-test.sh — linked worktrees stay read-only during cascade
# and atlas-pointer resolves canonical repo identity from git-common-dir.
set -euo pipefail
export ATLAS_OPENWIKI=1

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
sandbox="$(mktemp -d)"
uniq="$(basename "$sandbox")"
trap 'rc=$?; rm -rf "$sandbox" || true; exit $rc' EXIT

mkdir -p "$sandbox/bin" "$sandbox/home/wiki/atlas"

cat >"$sandbox/bin/openwiki" <<'STUB'
#!/bin/bash
echo "openwiki $*" >>"$SANDBOX/calls.log"
[[ "${1:-}" == code ]] || exit 0
mkdir -p openwiki
printf '{"command":"update","gitHead":"%s","model":"stub","status":"complete"}\n' "$(git rev-parse HEAD)" >openwiki/.last-update.json
STUB
for stub in qmd gitleaks osascript curl; do
  printf '#!/bin/bash\nexit 0\n' >"$sandbox/bin/$stub"
done
printf '#!/bin/bash\nprintf true\n' >"$sandbox/bin/gh"
printf '#!/bin/bash\nprintf fake-key\n' >"$sandbox/bin/pass"
chmod +x "$sandbox/bin"/*
: >"$sandbox/calls.log"

fails=0
check() {
  local label="$1" expected="$2" actual="$3"
  if [[ "$expected" == "$actual" ]]; then
    printf 'ok   %s\n' "$label"
  else
    printf 'FAIL %s\n       expected: %s\n       actual:   %s\n' "$label" "$expected" "$actual"
    fails=$((fails + 1))
  fi
}

repo_name="canonrepo-$uniq"
wt_name="wt-different-$uniq"
repo="$sandbox/$repo_name"
wt="$sandbox/$wt_name"

mkdir -p "$repo"
git -C "$repo" init -q
printf '# %s\n\nHand-written prose.\n' "$repo_name" >"$repo/CLAUDE.md"
ln -s CLAUDE.md "$repo/AGENTS.md"
git -C "$repo" add -A
git -C "$repo" -c user.email=t@t -c user.name=t commit -qm init

git -C "$repo" worktree add -q -b feat/wt-test "$wt"
wt_head_before="$(git -C "$wt" rev-parse HEAD)"
wt_claude_before="$(cat "$wt/CLAUDE.md")"

# 1. Cascade on linked worktree: read-only checkout, no openwiki/pointer/commit
( cd "$wt" \
  && PATH="$sandbox/bin:$PATH" HOME="$sandbox/home" \
     ATLAS_RUNS_DIR="$sandbox/runs" ATLAS_SCAN_LOCK="$sandbox/scan.lock.d" \
     ATLAS_WIKI_LOCK="$sandbox/wiki-gen.lock" \
     PROXY_UP=yes SANDBOX="$sandbox" \
     "$root/scripts/atlas-cascade.sh" "$wt" ) >"$sandbox/wt-cascade.log" 2>&1 || true

check "linked worktree: HEAD unchanged (no auto-commit)" \
  "$wt_head_before" "$(git -C "$wt" rev-parse HEAD)"
check "linked worktree: working tree and index clean" \
  "" "$(git -C "$wt" status --porcelain)"
check "linked worktree: CLAUDE.md untouched" \
  "$wt_claude_before" "$(cat "$wt/CLAUDE.md")"
check "linked worktree: AGENTS.md remains symlink" \
  "CLAUDE.md" "$(readlink "$wt/AGENTS.md")"
check "linked worktree: openwiki skipped" \
  "0" "$(grep -c '^openwiki ' "$sandbox/calls.log" || true)"
check "linked worktree: log uses canonical repo name" \
  "yes" "$(grep -q " $repo_name linked worktree: skipping checkout writes" "$sandbox/wt-cascade.log" && echo yes || echo no)"

# 2. Direct atlas-pointer call in linked worktree uses canonical repo identity
"$root/scripts/atlas-pointer.sh" "$wt" >/dev/null
check "atlas-pointer in linked worktree: entity doc uses canonical name" \
  "yes" "$(grep -q "atlas/repos/$repo_name.md" "$wt/CLAUDE.md" && echo yes || echo no)"
check "atlas-pointer in linked worktree: worktree folder name never appears" \
  "0" "$(grep -c "$wt_name" "$wt/CLAUDE.md" || true)"
git -C "$wt" checkout -- CLAUDE.md

# 3. Main checkout behavior remains unchanged
( cd "$repo" \
  && PATH="$sandbox/bin:$PATH" HOME="$sandbox/home" \
     ATLAS_RUNS_DIR="$sandbox/runs" ATLAS_SCAN_LOCK="$sandbox/scan.lock.d" \
     ATLAS_WIKI_LOCK="$sandbox/wiki-gen.lock" \
     PROXY_UP=yes SANDBOX="$sandbox" \
     "$root/scripts/atlas-cascade.sh" "$repo" ) >/dev/null 2>&1 || true

check "main checkout: pointer block written and committed" \
  "yes" "$(grep -q "atlas/repos/$repo_name.md" "$repo/CLAUDE.md" && echo yes || echo no)"
check "main checkout: openwiki ran" \
  "yes" "$(grep -q '^openwiki ' "$sandbox/calls.log" && echo yes || echo no)"

(( fails == 0 )) || { echo "FAILED: $fails"; exit 1; }
echo "ALL OK"
