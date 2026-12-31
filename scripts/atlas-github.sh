#!/usr/bin/env bash
# atlas-github.sh — run GitHubGraph (https://github.com/jrodeiro5/githubgraph) on atlas' database.
# Every atlas caller goes through here, so the database path lives in one place.
set -euo pipefail
db="${ATLAS_GITHUB_DB:-$HOME/.local/share/atlas/github-graph.db}"
gg="$(command -v githubgraph || true)"
[[ -n $gg ]] || gg="$HOME/.local/bin/githubgraph"   # launchd has no ~/.local/bin on PATH
[[ -x $gg ]] || { echo "atlas: githubgraph not installed (run: uv tool install githubgraph)" >&2; exit 127; }
# A database written by the old built-in scanner reads fine but cannot take new snapshots:
# set it aside once and start a new one. Only when its columns were read and `partial` is
# missing: a failed read (locked database, no sqlite3) moves nothing, and neither does an
# earlier copy already set aside.
if [[ ${1:-} == scan && -f $db && ! -e $db.pre-githubgraph ]]; then
  cols="$(sqlite3 -readonly "$db" "SELECT name FROM pragma_table_info('snapshots')" 2>/dev/null || true)"
  if [[ -n $cols ]] && ! grep -qx partial <<<"$cols"; then
    mv "$db" "$db.pre-githubgraph"
    echo "atlas: old GitHub database moved to $db.pre-githubgraph" >&2
  fi
fi
exec "$gg" --db "$db" "$@"
