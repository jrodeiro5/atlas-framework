#!/bin/bash
# pre-commit-worktree-test.sh — a linked worktree uses the main checkout's untracked
# config; with no config anywhere the hook still blocks.
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
sandbox="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rc=$?; rm -rf "$sandbox" || true; exit $rc' EXIT
export HOME="$sandbox/home" GIT_CONFIG_NOSYSTEM=1
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE   # run from a git hook, these point at the caller's repo
mkdir -p "$HOME" "$sandbox/bin"
printf '#!/bin/bash\necho "$*" >"%s/args"\nexit "${PREK_RC:-0}"\n' "$sandbox" >"$sandbox/bin/prek"
printf '#!/bin/bash\ncat >/dev/null\n' >"$sandbox/bin/betterleaks"
chmod +x "$sandbox/bin"/*
export PATH="$sandbox/bin:$PATH"

git init -q -b main "$sandbox/repo"
git -C "$sandbox/repo" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
git -C "$sandbox/repo" worktree add -q -b wt "$sandbox/wt"

fails=0
expect() { # <label> <dir> <want rc> <want prek args>
  local rc=0
  rm -f "$sandbox/args"
  ( cd "$2" && "$root/hooks/pre-commit" ) >/dev/null 2>&1 || rc=$?
  local args; args="$(cat "$sandbox/args" 2>/dev/null || true)"
  if [[ $rc == "$3" && $args == "$4" ]]; then echo "ok   $1"; else echo "FAIL $1: rc=$rc args=$args"; fails=$((fails + 1)); fi
}
expect "worktree, no config anywhere: blocks" "$sandbox/wt" 1 ""
expect "main checkout, no config: blocks" "$sandbox/repo" 1 ""
echo 'repos: []' >"$sandbox/repo/.pre-commit-config.yaml"
expect "main checkout uses its config" "$sandbox/repo" 0 "run"
expect "worktree falls back to the main checkout" "$sandbox/wt" 0 "run -c $sandbox/repo/.pre-commit-config.yaml"
PREK_RC=1 expect "worktree: a failing check still blocks" "$sandbox/wt" 1 "run -c $sandbox/repo/.pre-commit-config.yaml"
echo 'repos: []' >"$sandbox/wt/.pre-commit-config.yaml"
expect "worktree prefers its own config" "$sandbox/wt" 0 "run"

(( fails == 0 )) || { echo "FAILED: $fails"; exit 1; }
echo "ALL OK"
