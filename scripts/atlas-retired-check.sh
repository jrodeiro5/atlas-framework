#!/bin/bash
# atlas-retired-check.sh [dev_root] — detect leftovers of retired tools
# (gitnexus, codealmanac) in repo folders, instructions and skills.
# Prints "<repo>: <path> (<tool>)" for each leftover. Exit 0 if clean, 1 if found.
set -euo pipefail

dev="${1:-$HOME/dev}"
hits=0

while IFS= read -r g; do
  r="${g%/.git}"
  name="$(basename "$r")"
  if [[ -d "$r/almanac" ]]; then
    printf '%s: almanac/ (codealmanac)\n' "$name"
    hits=$((hits + 1))
  fi

  # atlas and atlas-framework legitimately document the retirement in ADRs/docs
  [[ "$name" == "atlas" || "$name" == "atlas-framework" ]] && continue

  for tool in gitnexus codealmanac; do
    # 1. Leftover skill directories
    for sdir in "$r/.claude/skills" "$r/.agents/skills"; do
      [[ -d "$sdir" ]] || continue
      while IFS= read -r m; do
        [[ -n $m ]] || continue
        printf '%s: %s (%s)\n' "$name" "${m#$r/}" "$tool"
        hits=$((hits + 1))
      done < <(find "$sdir" -maxdepth 2 -iname "*${tool}*" 2>/dev/null)
    done
    # 2. Leftover mentions in CLAUDE.md / AGENTS.md (skip lines explicitly noting retirement)
    for f in CLAUDE.md AGENTS.md; do
      [[ -f "$r/$f" && ! -L "$r/$f" ]] || continue
      if grep -iE "$tool" "$r/$f" 2>/dev/null | grep -ivE 'retir|remov|deprecat|frozen|legacy|replaced' >/dev/null 2>&1; then
        printf '%s: %s (%s)\n' "$name" "$f" "$tool"
        hits=$((hits + 1))
      fi
    done
  done
done < <(find "$dev" -maxdepth 3 -name .git -type d 2>/dev/null | sort)

(( hits == 0 ))
