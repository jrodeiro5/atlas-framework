#!/bin/bash
# publish-gate-test.sh — verify public vs private pre-publish rules .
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

make_repo() {
  local r="$1"
  mkdir -p "$r"
  git -C "$r" init -q
  git -C "$r" config user.email t@t
  git -C "$r" config user.name t
  printf '# Demo\n\nInstructions.\n' >"$r/CLAUDE.md"
  ln -s CLAUDE.md "$r/AGENTS.md"
  printf '# Demo\n\nREADME.\n' >"$r/README.md"
  printf '# Arch\n\nC4.\n' >"$r/ARCHITECTURE.md"
  printf 'repos: []\n' >"$r/.pre-commit-config.yaml"
  git -C "$r" add -A
  git -C "$r" commit -qm init
}

# 1. Clean public repo passes
r_pub="$sandbox/pub-clean"
make_repo "$r_pub"
rc=0
"$root/bin/atlas" publish-gate "$r_pub" --visibility public --skip-prek >/dev/null 2>&1 || rc=$?
check "clean public repo passes" "0" "$rc"

# 2. Public repo missing ARCHITECTURE.md is BLOCKED
r_pub_bad="$sandbox/pub-missing"
make_repo "$r_pub_bad"
git -C "$r_pub_bad" rm -q ARCHITECTURE.md
rc=0
"$root/bin/atlas" publish-gate "$r_pub_bad" --visibility public --skip-prek >/dev/null 2>&1 || rc=$?
check "public repo missing ARCHITECTURE.md fails" "1" "$rc"

# 3. Public repo with .entire/ or $HOME leak is BLOCKED
r_pub_leak="$sandbox/pub-leak"
make_repo "$r_pub_leak"
mkdir -p "$r_pub_leak/.entire"
printf 'path: %s/secret\n' "$HOME" >>"$r_pub_leak/README.md"
rc=0
out_leak="$("$root/bin/atlas" publish-gate "$r_pub_leak" --visibility public --skip-prek 2>&1)" || rc=$?
check "public repo with .entire and HOME leak fails" "1" "$rc"
check "flags .entire in public repo" "yes" "$(grep -q '\.entire/ present in public repo' <<<"$out_leak" && echo yes || echo no)"
check "flags HOME path leak" "yes" "$(grep -q 'local \$HOME path leaked' <<<"$out_leak" && echo yes || echo no)"

# 4. Private repo missing ARCHITECTURE.md WARNS and PASSES (advisory)
r_priv="$sandbox/priv-warn"
make_repo "$r_priv"
git -C "$r_priv" rm -q ARCHITECTURE.md
rc=0
out_priv="$("$root/bin/atlas" publish-gate "$r_priv" --visibility private --skip-prek 2>&1)" || rc=$?
check "private repo missing ARCHITECTURE.md still passes (advisory)" "0" "$rc"
check "private repo prints advisory WARN" "yes" "$(grep -q 'WARN private repository baseline gaps' <<<"$out_priv" && echo yes || echo no)"

# 5. Private repo with unsafe .entire/settings.json is BLOCKED
mkdir -p "$r_priv/.entire"
echo '{"enabled":true}' >"$r_priv/.entire/settings.json"
rc=0
"$root/bin/atlas" publish-gate "$r_priv" --visibility private --skip-prek >/dev/null 2>&1 || rc=$?
check "private repo with unsafe .entire/settings.json fails" "1" "$rc"

(( fails == 0 )) || { echo "FAILED: $fails"; exit 1; }
echo "ALL OK"
