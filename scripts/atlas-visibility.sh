#!/bin/bash
# atlas-visibility.sh <owner/repo> — print public or private.
# gh live first: a snapshot can still say private after a repo went public.
# Then the local github-graph.db; unknown counts as public (fail-closed).
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
nwo="${1:-}"
[[ -n $nwo ]] || { echo public; exit 0; }

case "$(gh repo view "$nwo" --json isPrivate -q .isPrivate </dev/null 2>/dev/null || true)" in
  true)  echo private; exit 0 ;;
  false) echo public; exit 0 ;;
esac
vis=""
if [[ -f "${ATLAS_GITHUB_DB:-$HOME/.local/share/atlas/github-graph.db}" ]]; then
  vis="$(python3 "$root/scripts/github-atlas.py" posture "$nwo" --json </dev/null 2>/dev/null | jq -r '.visibility // empty' 2>/dev/null || true)"
fi
echo "${vis:-public}"
