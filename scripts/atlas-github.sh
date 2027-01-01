#!/usr/bin/env bash
# atlas-github.sh — run GitHubGraph (https://github.com/jrodeiro5/githubgraph) on atlas' database.
# Every atlas caller goes through here, so the database path lives in one place.
set -euo pipefail
db="${ATLAS_GITHUB_DB:-$HOME/.local/share/atlas/github-graph.db}"
gg="$(command -v githubgraph || true)"
[[ -n $gg ]] || gg="$HOME/.local/bin/githubgraph"   # launchd has no ~/.local/bin on PATH
[[ -x $gg ]] || { echo "atlas: githubgraph not installed (run: uv tool install githubgraph)" >&2; exit 127; }
# A database written by the old built-in scanner cannot take new snapshots, and some reads
# fail on it (`diff`: no such column: partial). `scan` sets it aside once and starts a new
# one; any other command says to scan. Only when its columns were read and `partial` is
# missing: a failed read (locked database, no sqlite3) moves nothing, and neither does an
# earlier copy already set aside. `scan --help` scans nothing, so it moves nothing.
if [[ -f $db && ! -e $db.pre-githubgraph ]]; then
  cols="$(sqlite3 -readonly "$db" "SELECT name FROM pragma_table_info('snapshots')" 2>/dev/null || true)"
  if [[ -n $cols ]] && ! grep -qx partial <<<"$cols"; then
    case " $* " in
      *" -h "*|*" --help "*) ;;
      " scan "*)
        mv "$db" "$db.pre-githubgraph"
        echo "atlas: old GitHub database moved to $db.pre-githubgraph" >&2 ;;
      *) echo "atlas: GitHub database is from the old scanner (run: atlas github scan)" >&2 ;;
    esac
  fi
fi
exec "$gg" --db "$db" "$@"
