#!/usr/bin/env bash
# atlas-github.sh — run GitHubGraph (https://github.com/jrodeiro5/githubgraph) on atlas' database.
# Every atlas caller goes through here, so the database path lives in one place.
set -euo pipefail
db="${ATLAS_GITHUB_DB:-$HOME/.local/share/atlas/github-graph.db}"
gg="$(command -v githubgraph || true)"
[[ -n $gg ]] || gg="$HOME/.local/bin/githubgraph"   # launchd has no ~/.local/bin on PATH
[[ -x $gg ]] || { echo "atlas: githubgraph not installed (run: uv tool install githubgraph)" >&2; exit 127; }
# A database written by the old built-in scanner reads fine but cannot take new snapshots:
# set it aside once and start a new one.
if [[ ${1:-} == scan && -f $db ]] && ! sqlite3 -readonly "$db" "SELECT partial FROM snapshots LIMIT 0" >/dev/null 2>&1; then
  mv "$db" "$db.pre-githubgraph"
  echo "atlas: old GitHub database moved to $db.pre-githubgraph" >&2
fi
exec "$gg" --db "$db" "$@"
