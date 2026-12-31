#!/bin/bash
# atlas-marker-check.sh [root] — print every onboarded repo whose CLAUDE.md has a
# marker block that is not a clean start/end pair, one "<repo>:<block>=<n>/<m>"
# per line. Exit 1 if any, 0 if none. Read-only.
#
# Why pairing and not presence: four repos were found torn on 2026-09-06, three of
# them already committed, and none ever failed a gate. atlas-pointer.sh refuses to
# touch a torn file, so a torn block never refreshes again.
set -uo pipefail
root="${1:-$(cd "$(dirname "$(realpath "${BASH_SOURCE[0]}")")/.." && pwd)}"
torn=()

while IFS= read -r g; do
  r="${g%/.git}"
  [[ -f "$r/.atlas-ignore" ]] && continue
  [[ -f "$r/CLAUDE.md" ]] || continue
  [[ "$(git -C "$r" config core.hooksPath 2>/dev/null)" == "$root/hooks" ]] || continue
  cs="$(grep -c '<!-- atlas:start -->' "$r/CLAUDE.md" || true)"
  ce="$(grep -c '<!-- atlas:end -->' "$r/CLAUDE.md" || true)"
  (( cs == ce )) || torn+=("$(basename "$r"):atlas=$cs/$ce")
done < <(find "$HOME/dev" -maxdepth 3 -name .git -type d 2>/dev/null | "$(dirname "$(realpath "${BASH_SOURCE[0]}")")/atlas-active-repos.sh")

((${#torn[@]})) || exit 0
printf '%s\n' "${torn[@]}"
exit 1
