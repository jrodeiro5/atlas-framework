#!/bin/bash
# atlas-adr-test.sh — deterministic symbolic ADR queries (active/superseded/proposed/check).
set -euo pipefail

root="$(cd "$(dirname "$(realpath "${BASH_SOURCE[0]}")")/.." && pwd)"
sandbox="$(mktemp -d)"
trap 'rc=$?; rm -rf "$sandbox" || true; exit $rc' EXIT

mkdir -p "$sandbox/repo/docs/adr"
cat >"$sandbox/repo/docs/adr/1001-initial.md" <<'MD'
# ADR-1001: Initial design

## Status

Superseded by ADR-1002 (2026-12-01).
MD

cat >"$sandbox/repo/docs/adr/1002-current.md" <<'MD'
# ADR-1002: Current design

## Status

Accepted (2026-12-01).
MD

cat >"$sandbox/repo/docs/adr/1003-future.md" <<'MD'
# ADR-1003: Future idea

## Status

Proposed (2026-12-20).
MD

cat >"$sandbox/repo/docs/adr/1004-old.md" <<'MD'
# ADR-1004: Retired tool

## Status

Retirado (2026-12-24).
MD

active="$("$root/scripts/atlas-adr.py" active "$sandbox/repo")"
grep -q 'ADR-1002' <<<"$active"
! grep -q 'ADR-1001' <<<"$active"
! grep -q 'ADR-1004' <<<"$active"

sup="$("$root/scripts/atlas-adr.py" superseded "$sandbox/repo")"
grep -q 'ADR-1001.*-> ADR-1002' <<<"$sup"

prop="$("$root/scripts/atlas-adr.py" proposed "$sandbox/repo")"
grep -q 'ADR-1003' <<<"$prop"

"$root/scripts/atlas-adr.py" check "$sandbox/repo" >/dev/null

# Broken supersession target must fail check
cat >"$sandbox/repo/docs/adr/1005-broken.md" <<'MD'
# ADR-1005: Broken link

## Status

Superseded by ADR-9999.
MD
if "$root/scripts/atlas-adr.py" check "$sandbox/repo" >/dev/null 2>&1; then
  echo "FAIL: broken supersession target accepted" >&2
  exit 1
fi

echo "atlas-adr: all passed"
