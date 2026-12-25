#!/bin/bash
# retired-check-test.sh — verify atlas-retired-check.sh catches planted gitnexus/codealmanac
# leftovers and ignores explicit retirement notes .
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

mkdir -p "$sandbox/dev/infra/cleanrepo/.git" \
         "$sandbox/dev/infra/dirtyrepo/.git" \
         "$sandbox/dev/infra/dirtyrepo/.claude/skills/gitnexus-guide" \
         "$sandbox/dev/infra/dirtyrepo/almanac"

printf '# Clean\n\nGitNexus was retired per retirement policy.\n' >"$sandbox/dev/infra/cleanrepo/CLAUDE.md"
printf '# Dirty\n\nRun gitnexus analyze before editing.\n' >"$sandbox/dev/infra/dirtyrepo/CLAUDE.md"

rc=0
out="$("$root/scripts/atlas-retired-check.sh" "$sandbox/dev" 2>&1)" || rc=$?
check "planted leftovers exit 1" "1" "$rc"
check "catches gitnexus mention in CLAUDE.md" "yes" "$(grep -q 'dirtyrepo: CLAUDE.md (gitnexus)' <<<"$out" && echo yes || echo no)"
check "catches leftover gitnexus skill dir" "yes" "$(grep -q 'dirtyrepo: .claude/skills/gitnexus-guide (gitnexus)' <<<"$out" && echo yes || echo no)"
check "catches leftover almanac dir" "yes" "$(grep -q 'dirtyrepo: almanac/ (codealmanac)' <<<"$out" && echo yes || echo no)"
check "ignores explicit retirement note in cleanrepo" "0" "$(grep -c 'cleanrepo:' <<<"$out" || true)"

rm -rf "$sandbox/dev/infra/dirtyrepo"
rc=0
"$root/scripts/atlas-retired-check.sh" "$sandbox/dev" >/dev/null 2>&1 || rc=$?
check "clean dev root exits 0" "0" "$rc"

(( fails == 0 )) || { echo "FAILED: $fails"; exit 1; }
echo "ALL OK"
