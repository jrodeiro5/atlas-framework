#!/bin/bash
# atlas-publish-gate.sh [repo] [--visibility public|private] [--skip-prek]
# Pre-publish gate  with distinct rules for public vs
# private repositories:
#   - Always: prek run --all-files (unless --skip-prek) + ripwire --quality-delta (advisory)
#   - Public (or unknown visibility, fail-closed):
#       * 5-file tracked baseline MUST pass (blocking)
#       * .entire/ MUST NOT be present 
#       * tracked root docs MUST NOT leak local $HOME paths (blocking)
#       * github-atlas posture checked locally (advisory)
#   - Private:
#       * 5-file tracked baseline is advisory (WARN) unless --strict
#       * if .entire/settings.json exists, push_sessions:false & telemetry:false MUST hold (blocking)
#       * third-party repos warn if local atlas pointer block is present
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
repo="."
vis_override=""
skip_prek=0
strict=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --visibility) vis_override="${2:?missing visibility}"; shift 2 ;;
    --skip-prek)  skip_prek=1; shift ;;
    --strict)     strict=1; shift ;;
    -h|--help)
      echo "usage: atlas publish-gate [repo] [--visibility public|private] [--skip-prek] [--strict]"
      exit 0 ;;
    *) repo="$1"; shift ;;
  esac
done

repo="$(cd "$repo" && pwd)"
name="$(basename "$repo")"
fails=0
fail() { printf '  FAIL %s\n' "$*" >&2; fails=$((fails + 1)); }
warn() { printf '  WARN %s\n' "$*" >&2; }
pass() { printf '  ok   %s\n' "$*"; }

# Resolve visibility + third-party status:
# 1. explicit --visibility flag
# 2. local github-graph.db posture (<50ms, no network)
# 3. gh repo view fallback
# 4. fail-closed: unknown visibility treated as public
visibility="$vis_override"
third_party="false"
posture_json=""
remote_url="$(git -C "$repo" remote get-url origin 2>/dev/null || true)"
nwo="$(printf '%s' "$remote_url" | sed -nE 's#^.*github\.com[:/]([^/]+/[^/.]+)(\.git)?$#\1#p')"

if [[ -n $nwo ]] && [[ -f "${ATLAS_GITHUB_DB:-$HOME/.local/share/atlas/github-graph.db}" ]]; then
  posture_json="$(python3 "$root/scripts/github-atlas.py" posture "$nwo" --json 2>/dev/null || true)"
  if [[ -n $posture_json ]]; then
    [[ -z $visibility ]] && visibility="$(jq -r '.visibility // empty' <<<"$posture_json" 2>/dev/null || true)"
    third_party="$(jq -r '.third_party // false' <<<"$posture_json" 2>/dev/null || echo false)"
  fi
fi

if [[ -z $visibility ]] && command -v gh >/dev/null 2>&1; then
  is_priv="$(cd "$repo" && gh repo view --json isPrivate -q .isPrivate 2>/dev/null || true)"
  if [[ "$is_priv" == "true" ]]; then
    visibility="private"
  elif [[ "$is_priv" == "false" ]]; then
    visibility="public"
  fi
fi
[[ -z $visibility ]] && visibility="public"

echo "== publish-gate: $name (visibility=$visibility, third_party=$third_party)"

# 1. prek (secrets + dates + skills)
if (( ! skip_prek )); then
  if command -v prek >/dev/null 2>&1 && [[ -f "$repo/.pre-commit-config.yaml" ]]; then
    if (cd "$repo" && prek run --all-files); then
      pass "prek run --all-files"
    else
      fail "prek run --all-files failed"
    fi
  else
    fail "prek or .pre-commit-config.yaml missing"
  fi
fi

# 2. 5-file tracked repository baseline
if base_out="$("$root/scripts/atlas-baseline-check.sh" "$repo" 2>&1)"; then
  pass "5-file tracked repository baseline"
else
  if [[ "$visibility" == "public" ]] || (( strict )); then
    fail "public repository baseline incomplete:"
    while IFS= read -r l; do [[ -n $l ]] && printf '       %s\n' "$l" >&2; done <<<"$base_out"
  else
    warn "private repository baseline gaps (advisory):"
    while IFS= read -r l; do [[ -n $l ]] && printf '       %s\n' "$l" >&2; done <<<"$base_out"
  fi
fi

# 3. Visibility-specific rules
if [[ "$visibility" == "public" ]]; then
  # : no Entire session capture in public repos
  if [[ -e "$repo/.entire" ]]; then
    fail ".entire/ present in public repo "
  else
    pass "no .entire/ in public repo"
  fi

  # No local machine $HOME path leaks in tracked root docs
  leaked=()
  for doc in CLAUDE.md README.md ARCHITECTURE.md; do
    if [[ -f "$repo/$doc" ]] && grep -qF "$HOME" "$repo/$doc" 2>/dev/null; then
      leaked+=("$doc")
    fi
  done
  if ((${#leaked[@]})); then
    fail "local \$HOME path leaked in public docs: ${leaked[*]}"
  else
    pass "no local \$HOME path in root docs"
  fi

  # Advisory GitHub posture & open security alerts from local SQLite snapshot
  if [[ -n $posture_json ]]; then
    bp="$(jq -r '.branch_protected' <<<"$posture_json" 2>/dev/null || echo true)"
    se="$(jq -r '.secure_enabled // "n/a"' <<<"$posture_json" 2>/dev/null || echo n/a)"
    st="$(jq -r '.secure_total // "n/a"' <<<"$posture_json" 2>/dev/null || echo n/a)"
    cs="$(jq -r '.code_scanning_open // 0' <<<"$posture_json" 2>/dev/null || echo 0)"
    dep="$(jq -r '.dependabot_open // 0' <<<"$posture_json" 2>/dev/null || echo 0)"
    if [[ "$bp" == "false" ]] || [[ "$se" != "n/a" && "$st" != "n/a" && "$se" != "$st" ]]; then
      warn "gh-secure posture for $nwo: branch_protected=$bp gh_secure=$se/$st (run: gh secure status --repo $nwo)"
    else
      pass "gh-secure posture for $nwo ($se/$st)"
    fi
    if [[ "$cs" =~ ^[0-9]+$ && "$cs" -gt 0 ]] || [[ "$dep" =~ ^[0-9]+$ && "$dep" -gt 0 ]]; then
      warn "open GitHub security alerts for $nwo: code_scanning=$cs dependabot=$dep"
    else
      pass "no open CodeQL/Dependabot alerts in local snapshot for $nwo"
    fi
  fi
else
  # Private repo: if Entire is enabled, enforce local-only policy 
  if [[ -f "$repo/.entire/settings.json" ]]; then
    if grep -q '"push_sessions": *false' "$repo/.entire/settings.json" \
       && grep -q '"telemetry": *false' "$repo/.entire/settings.json"; then
      pass "entire local-only policy pinned"
    else
      fail ".entire/settings.json missing push_sessions:false or telemetry:false "
    fi
  fi

  # Third-party private repo: warn if local atlas pointer block is in CLAUDE.md
  if [[ "$third_party" == "true" && -f "$repo/CLAUDE.md" ]] && grep -q '<!-- atlas:start -->' "$repo/CLAUDE.md" 2>/dev/null; then
    warn "third-party repo carries local <!-- atlas:start --> block in CLAUDE.md"
  fi
fi

# 4. Advisory structural quality check (ripwire)
if command -v ripwire >/dev/null 2>&1; then
  rw_rc=0
  (cd "$repo" && ripwire . --quality-delta >/dev/null 2>&1) || rw_rc=$?
  if (( rw_rc == 2 )); then
    warn "ripwire --quality-delta reported structural regression (advisory)"
  else
    pass "ripwire --quality-delta"
  fi
fi

(( fails == 0 ))
