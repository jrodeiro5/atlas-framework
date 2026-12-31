#!/bin/bash
# atlas-active-repos.sh — filter: .git dirs on stdin, the same list on stdout minus the repos
# archived on GitHub. Those are read-only there, so a gap in one cannot be fixed.
# No network: archived comes from the last github-atlas snapshot. No DB or no row = active.
set -euo pipefail
db="${ATLAS_GITHUB_DB:-$HOME/.local/share/atlas/github-graph.db}"
archived=""
[[ -f $db ]] && archived="$(sqlite3 -readonly "$db" "SELECT lower(repo) FROM repo_posture
  WHERE archived=1 AND snapshot_id=(SELECT max(id) FROM snapshots)" 2>/dev/null || true)"
while IFS= read -r g; do
  if [[ -n $archived ]]; then
    nwo="$(git -C "${g%/.git}" remote get-url origin 2>/dev/null \
      | sed -nE 's#\.git$##; s#^.*github\.com(:[0-9]+)?[:/]([^/]+/[^/]+)$#\2#p' | tr '[:upper:]' '[:lower:]' || true)"
    [[ -n $nwo ]] && grep -qxF "$nwo" <<<"$archived" && continue
  fi
  printf '%s\n' "$g"
done
