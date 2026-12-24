#!/bin/bash
# pr-evidence-test.sh — stubbed test for atlas pr-evidence (no network, no real tools).
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
sandbox="$(mktemp -d)"
trap 'rc=$?; rm -rf "$sandbox" || true; exit $rc' EXIT

mkdir -p "$sandbox/bin" "$sandbox/repo/.entire"
echo '{"enabled":true}' >"$sandbox/repo/.entire/settings.json"
calls="$sandbox/calls.log"
: >"$calls"

cat >"$sandbox/bin/sem" <<STUB
#!/bin/bash
echo "sem \$*" >>"$calls"
echo "# sem certificate stub"
STUB
cat >"$sandbox/bin/ripwire" <<STUB
#!/bin/bash
echo "ripwire \$*" >>"$calls"
exit 2
STUB
cat >"$sandbox/bin/uvx" <<STUB
#!/bin/bash
echo "uvx \$*" >>"$calls"
echo "Reviewability: pass"
STUB
chmod +x "$sandbox/bin"/*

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

out="$(cd "$sandbox/repo" && PATH="$sandbox/bin:$PATH" "$root/bin/atlas" pr-evidence HEAD~1..HEAD)"
check "invokes sem certify with range" "yes" "$(grep -q '^sem certify HEAD~1..HEAD$' "$calls" && echo yes || echo no)"
check "invokes ripwire --quality-delta" "yes" "$(grep -q '^ripwire \. --quality-delta$' "$calls" && echo yes || echo no)"
check "surfaces ripwire exit 2 warning" "yes" "$(grep -q 'WARN ripwire reported structural regression' <<<"$out" && echo yes || echo no)"
check "invokes agent-strace review --entire" "yes" "$(grep -q 'agent-strace .* review --entire --commits HEAD~1..HEAD$' "$calls" && echo yes || echo no)"

: >"$calls"
out2="$(cd "$sandbox/repo" && PATH="$sandbox/bin:$PATH" "$root/bin/atlas" pr-evidence HEAD~1..HEAD --no-trace)"
check "--no-trace skips uvx/agent-strace" "0" "$(grep -c '^uvx ' "$calls" || true)"
check "--no-trace prints skipped note" "yes" "$(grep -q 'skipped (--no-trace)' <<<"$out2" && echo yes || echo no)"

(( fails == 0 )) || { echo "FAILED: $fails"; exit 1; }
echo "ALL OK"
