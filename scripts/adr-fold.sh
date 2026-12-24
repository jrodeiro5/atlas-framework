#!/bin/bash
# adr-fold.sh <repo> — fold accepted ADRs and lessons into the repo entity doc.
# Replaces almanac-fold.sh after CodeAlmanac retirement .
# Deterministic, no LLM; silent (exit 0, no output) when the repo has neither.
set -euo pipefail
repo="${1:?usage: adr-fold.sh <repo>}"
MAX=5

# first frontmatter scalar, unquoted
fm() { awk -v key="$1:" '
  NR == 1 { if ($0 != "---") exit; next }
  /^---$/ { exit }
  $1 == key { sub(/^[^:]+:[[:space:]]*/, ""); print; exit }
' "$2" | sed -E "s/^\"(.*)\"$/\\1/; s/^'(.*)'$/\\1/"; }

heading() { sed -n 's/^# \{1,\}//p' "$1" | head -1; }

# status from frontmatter `status:` or first non-empty line under `## Status` / `**Status:**`
adr_status() {
  local s
  s="$(fm status "$1")"
  if [[ -z $s ]]; then
    s="$(awk '
      /^##[[:space:]]+(Status|Estado)/ { in_s=1; next }
      in_s && /^##/ { exit }
      in_s && NF { print; exit }
      /^\*\*(Status|Estado):?\*\*/ { print; exit }
    ' "$1" 2>/dev/null || true)"
  fi
  printf '%s' "$s" | tr '[:upper:]' '[:lower:]' |
    sed -E 's/[*_]//g; s/^[[:space:]]*((status|estado):?[[:space:]]*)?//; s/[^a-z].*$//'
}

fold_adrs() {
  local dir="$repo/docs/adr" out=() f bn st t
  [[ -d $dir ]] || return 0
  while IFS= read -r f; do
    [[ -f $f ]] || continue
    bn="$(basename "$f")"
    case "$bn" in README.md|index.md) continue ;; esac
    st="$(adr_status "$f")"
    case "$st" in
      accepted|aceptado|aceptada) ;;
      *) continue ;;
    esac
    t="$(fm title "$f")"; [[ -z $t ]] && t="$(heading "$f")"; [[ -z $t ]] && t="${bn%.md}"
    out+=("- [$t](file://$f)")
    (( ${#out[@]} >= MAX )) && break
  done < <(ls -r "$dir"/*.md 2>/dev/null || true)
  ((${#out[@]})) || return 0
  printf '## Decisions\n\n'
  printf '%s\n' "${out[@]}"
  echo
}

fold_lessons() {
  local dir="$repo/docs/lessons" out=() f bn t
  [[ -d $dir ]] || return 0
  while IFS= read -r f; do
    [[ -f $f ]] || continue
    bn="$(basename "$f")"
    [[ $bn == "README.md" ]] && continue
    t="$(fm title "$f")"; [[ -z $t ]] && t="$(heading "$f")"; [[ -z $t ]] && t="${bn%.md}"
    out+=("- [$t](file://$f)")
    (( ${#out[@]} >= MAX )) && break
  done < <(ls -t "$dir"/*.md 2>/dev/null || true)
  ((${#out[@]})) || return 0
  printf '## Lessons\n\n'
  printf '%s\n' "${out[@]}"
  echo
}

fold_adrs
fold_lessons
