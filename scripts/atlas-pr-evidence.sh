#!/bin/bash
# atlas-pr-evidence.sh [range] [--no-trace] — read-only PR evidence bundle combining
# only non-overlapping capabilities:
#   1. sem certify <range>                 (entity-level diff + untouched callers)
#   2. ripwire . --quality-delta           (structural quality regression)
#   3. agent-strace review --entire        (session proof vs Entire checkpoints)
# Never installs hooks, never starts MCP servers, never modifies the checkout.
set -uo pipefail

range="main..HEAD"
run_trace=1
for arg in "$@"; do
  case "$arg" in
    --no-trace) run_trace=0 ;;
    -h|--help)
      echo "usage: atlas pr-evidence [base..HEAD] [--no-trace]"
      exit 0 ;;
    *) range="$arg" ;;
  esac
done

tmpd=""
cleanup() {
  local rc=$?
  [[ -n $tmpd ]] && rm -rf "$tmpd" || true
  exit "$rc"
}
trap cleanup EXIT

echo "== sem certify ($range)"
if command -v sem >/dev/null 2>&1; then
  sem certify "$range" 2>&1 || true
else
  echo "  note sem not installed (brew install sem-cli)"
fi

echo
echo "== ripwire quality-delta"
if command -v ripwire >/dev/null 2>&1; then
  rw_rc=0
  rw_out="$(ripwire . --quality-delta 2>&1)" || rw_rc=$?
  if [[ -n $rw_out ]]; then
    printf '%s\n' "$rw_out"
  elif (( rw_rc == 0 )); then
    echo "  ok   no structural regression"
  fi
  (( rw_rc == 2 )) && echo "  WARN ripwire reported structural regression (exit 2)"
else
  echo "  note ripwire not installed"
fi

echo
echo "== agent-strace review (Entire)"
if (( ! run_trace )); then
  echo "  note skipped (--no-trace)"
elif [[ ! -f .entire/settings.json ]]; then
  echo "  note no .entire/settings.json in this repo"
elif command -v uvx >/dev/null 2>&1; then
  tmpd="$(mktemp -d)"
  DO_NOT_TRACK=1 uvx --from agent-strace agent-strace --trace-dir "$tmpd" review --entire --commits "$range" 2>&1 || true
else
  echo "  note uvx not installed"
fi
