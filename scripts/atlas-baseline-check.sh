#!/bin/bash
# atlas-baseline-check.sh <repo> — verify the 5-file tracked repository baseline
# (docs/specs/repository-baseline.md, #2514):
#   CLAUDE.md, AGENTS.md (relative symlink -> CLAUDE.md), README.md,
#   ARCHITECTURE.md, .pre-commit-config.yaml.
# Prints "<repo>: <path> (<reason>)" for each gap. Exit 0 if clean, 1 if gaps.
set -euo pipefail

repo="$(cd "${1:?usage: atlas-baseline-check.sh <repo>}" && pwd)"
name="$(basename "$repo")"
gaps=0

gap() {
  printf '%s: %s (%s)\n' "$name" "$1" "$2"
  gaps=$((gaps + 1))
}

is_tracked() {
  git -C "$repo" ls-files --error-unmatch -- "$1" >/dev/null 2>&1
}

is_placeholder() {
  local f="$1"
  [[ ! -s "$f" ]] && return 0
  grep -qx 'TODO' "$f" 2>/dev/null && return 0
  return 1
}

# 1. CLAUDE.md — regular file, non-placeholder, tracked
if [[ -L "$repo/CLAUDE.md" ]]; then
  gap "CLAUDE.md" "reversed symlink (expected regular file)"
elif [[ ! -f "$repo/CLAUDE.md" ]]; then
  gap "CLAUDE.md" "missing"
else
  if is_placeholder "$repo/CLAUDE.md"; then
    gap "CLAUDE.md" "placeholder"
  elif ! is_tracked "CLAUDE.md"; then
    gap "CLAUDE.md" "untracked"
  fi
fi

# 2. AGENTS.md — relative symlink -> CLAUDE.md, tracked
if [[ ! -L "$repo/AGENTS.md" ]]; then
  if [[ -e "$repo/AGENTS.md" ]]; then
    gap "AGENTS.md" "not a symlink to CLAUDE.md"
  else
    gap "AGENTS.md" "missing symlink -> CLAUDE.md"
  fi
else
  target="$(readlink "$repo/AGENTS.md")"
  if [[ "$target" != "CLAUDE.md" ]]; then
    gap "AGENTS.md" "symlink target is '$target' (expected relative 'CLAUDE.md')"
  elif ! is_tracked "AGENTS.md"; then
    gap "AGENTS.md" "untracked"
  fi
fi

# 3-5. README.md, ARCHITECTURE.md, .pre-commit-config.yaml — present, non-placeholder, tracked
for f in README.md ARCHITECTURE.md .pre-commit-config.yaml; do
  if [[ ! -f "$repo/$f" ]]; then
    gap "$f" "missing"
  elif is_placeholder "$repo/$f"; then
    gap "$f" "placeholder"
  elif ! is_tracked "$f"; then
    gap "$f" "untracked"
  fi
done

(( gaps == 0 ))
