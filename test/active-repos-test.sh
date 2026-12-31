#!/bin/bash
# active-repos-test.sh — atlas-active-repos.sh drops only repos archived in the last snapshot,
# and atlas-retired-check.sh goes through it.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
sandbox="$(mktemp -d)"
trap 'rc=$?; rm -rf "$sandbox" || true; exit $rc' EXIT
export ATLAS_GITHUB_DB="$sandbox/g.db"

fails=0
check() {
  if [[ "$2" == "$3" ]]; then printf 'ok   %s\n' "$1"
  else printf 'FAIL %s\n       expected: %s\n       actual:   %s\n' "$1" "$2" "$3"; fails=$((fails + 1)); fi
}
mk() { # <dir> [origin]
  git init -q "$sandbox/dev/x/$1"
  [[ -z ${2:-} ]] || git -C "$sandbox/dev/x/$1" remote add origin "$2"
  mkdir "$sandbox/dev/x/$1/almanac"
}
active() { find "$sandbox/dev" -name .git -type d | sort | "$root/scripts/atlas-active-repos.sh" | sed 's#.*/x/##; s#/.git##' | paste -sd ' ' -; }

mk live https://github.com/me/live.git
mk local
mk old-https https://github.com/Me/Old-https.git
mk old-ssh git@github.com:me/old-ssh.git
mk other https://github.com/you/old-ssh.git
mk back https://github.com/me/back

check "no DB: every repo is active" "back live local old-https old-ssh other" "$(active)"
python3 - "$ATLAS_GITHUB_DB" <<'PY'
import sqlite3, sys
c = sqlite3.connect(sys.argv[1])
c.executescript("CREATE TABLE snapshots(id); INSERT INTO snapshots VALUES(1),(2);"
  "CREATE TABLE repo_posture(repo, archived, snapshot_id);"
  "INSERT INTO repo_posture VALUES('me/live',0,2),('me/old-https',1,2),('me/old-ssh',1,2),('me/back',1,1),('me/back',0,2);")
PY
check "archived dropped by owner/name; unarchived one is back" "back live local other" "$(active)"
out="$("$root/scripts/atlas-retired-check.sh" "$sandbox/dev" || true)"
check "retired-check reports active repos only" "back live local other" "$(sed 's/:.*//' <<<"$out" | paste -sd ' ' -)"

((fails == 0))
