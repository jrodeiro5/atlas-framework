#!/bin/bash
# github-atlas-test.sh — scripts/atlas-github.sh hands every call to githubgraph with atlas' database.
# GitHubGraph's own behavior is tested in its repo; here it is a stub.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
sandbox="$(mktemp -d)"
trap 'rc=$?; rm -rf "$sandbox" || true; exit $rc' EXIT

fails=0
check() { if [[ "$2" == "$3" ]]; then echo "  ok   $1"; else echo "  FAIL $1: want [$2] got [$3]"; fails=$((fails + 1)); fi; }

mkdir -p "$sandbox/bin" "$sandbox/home"
printf '#!/bin/sh\necho "$@"\n' >"$sandbox/bin/githubgraph"
chmod +x "$sandbox/bin/githubgraph"
db="$sandbox/github-graph.db"
run() { HOME="$sandbox/home" PATH="$sandbox/bin:/usr/bin:/bin" ATLAS_GITHUB_DB="$db" "$root/bin/atlas" github "$@" 2>&1; }

check "passes atlas' database and the arguments" "--db $db posture acme/site --json" "$(run posture acme/site --json)"

# Database of the old built-in scanner: readable, but scan cannot write to it
sqlite3 "$db" "CREATE TABLE snapshots (id INTEGER PRIMARY KEY, taken_at TEXT, viewer TEXT)"
out="$(run diff)"
check "reading the old database says to scan" "yes" "$(grep -q 'run: atlas github scan' <<<"$out" && echo yes || echo no)"
check "reading leaves the old database in place" "yes" "$([[ -f $db && ! -e $db.pre-githubgraph ]] && echo yes || echo no)"
run scan --help >/dev/null
check "scan --help leaves the old database in place" "yes" "$([[ -f $db && ! -e $db.pre-githubgraph ]] && echo yes || echo no)"
run scan >/dev/null
check "scan sets the old database aside" "yes" "$([[ ! -e $db && -f $db.pre-githubgraph ]] && echo yes || echo no)"

sqlite3 "$db" "CREATE TABLE snapshots (id INTEGER PRIMARY KEY, taken_at TEXT, viewer TEXT, partial INTEGER)"
run scan >/dev/null
check "scan keeps a current database" "yes" "$([[ -f $db ]] && echo yes || echo no)"

rm "$db"; sqlite3 "$db" "CREATE TABLE snapshots (id INTEGER PRIMARY KEY, taken_at TEXT, viewer TEXT)"
run scan >/dev/null
check "scan never overwrites the copy set aside" "yes" "$([[ -f $db ]] && echo yes || echo no)"
rm "$db.pre-githubgraph"; printf 'not a database' >"$db"
run scan >/dev/null
check "scan leaves a database it cannot read" "yes" "$([[ -f $db && ! -e $db.pre-githubgraph ]] && echo yes || echo no)"

rc=0
out="$(HOME="$sandbox/home" PATH="/usr/bin:/bin" ATLAS_GITHUB_DB="$db" "$root/bin/atlas" github audit 2>&1)" || rc=$?
check "missing githubgraph: exit 127" "127" "$rc"
check "missing githubgraph: says how to install" "yes" "$(grep -q 'uv tool install githubgraph' <<<"$out" && echo yes || echo no)"

(( fails == 0 )) || { echo "FAILED: $fails"; exit 1; }
echo "ALL OK"
