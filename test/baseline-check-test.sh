#!/bin/bash
# baseline-check-test.sh — verify 5-file tracked baseline detection (AC-01, AC-02).
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
sandbox="$(mktemp -d)"
trap 'rc=$?; rm -rf "$sandbox" || true; exit $rc' EXIT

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

make_valid_repo() {
  local r="$1"
  mkdir -p "$r"
  git -C "$r" init -q
  git -C "$r" config user.email t@t
  git -C "$r" config user.name t
  printf '# Demo\n\nReal instructions.\n' >"$r/CLAUDE.md"
  ln -s CLAUDE.md "$r/AGENTS.md"
  printf '# Demo\n\nReal README.\n' >"$r/README.md"
  printf '# Architecture\n\nReal C4 overview.\n' >"$r/ARCHITECTURE.md"
  printf 'repos: []\n' >"$r/.pre-commit-config.yaml"
  git -C "$r" add -A
  git -C "$r" commit -qm init
}

# 1. Clean repo passes AC-01
r1="$sandbox/goodrepo"
make_valid_repo "$r1"
rc=0
"$root/scripts/atlas-baseline-check.sh" "$r1" >/dev/null 2>&1 || rc=$?
check "clean 5-file tracked repo passes" "0" "$rc"

# 2. Missing ARCHITECTURE.md and untracked .pre-commit-config.yaml fail AC-02 with repo + path
r2="$sandbox/badrepo"
make_valid_repo "$r2"
git -C "$r2" rm -q ARCHITECTURE.md
git -C "$r2" rm -q --cached .pre-commit-config.yaml
rc=0
out="$("$root/scripts/atlas-baseline-check.sh" "$r2" 2>&1)" || rc=$?
check "missing/untracked fails check" "1" "$rc"
check "names missing ARCHITECTURE.md" "yes" "$(grep -q 'badrepo: ARCHITECTURE.md (missing)' <<<"$out" && echo yes || echo no)"
check "names untracked .pre-commit-config.yaml" "yes" "$(grep -q 'badrepo: .pre-commit-config.yaml (untracked)' <<<"$out" && echo yes || echo no)"

# 3. Reversed symlink (CLAUDE.md -> AGENTS.md) and placeholder TODO fail AC-02
r3="$sandbox/reversed"
make_valid_repo "$r3"
rm "$r3/AGENTS.md" "$r3/CLAUDE.md"
printf '# Demo\n' >"$r3/AGENTS.md"
ln -s AGENTS.md "$r3/CLAUDE.md"
printf 'TODO\n' >"$r3/README.md"
rc=0
out3="$("$root/scripts/atlas-baseline-check.sh" "$r3" 2>&1)" || rc=$?
check "reversed symlink + placeholder fail" "1" "$rc"
check "flags reversed CLAUDE.md symlink" "yes" "$(grep -q 'reversed: CLAUDE.md (reversed symlink' <<<"$out3" && echo yes || echo no)"
check "flags placeholder README.md" "yes" "$(grep -q 'reversed: README.md (placeholder)' <<<"$out3" && echo yes || echo no)"

(( fails == 0 )) || { echo "FAILED: $fails"; exit 1; }
echo "ALL OK"
