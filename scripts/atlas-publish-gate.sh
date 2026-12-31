#!/bin/bash
# atlas-publish-gate.sh [repo] [--visibility public|private] [--skip-prek]
# Pre-publish gate with distinct rules for public vs
# private repositories:
#   - Always: prek run --all-files (unless --skip-prek) + ripwire --quality-delta (advisory)
#   - Public (or unknown visibility, fail-closed):
#       * 5-file tracked baseline MUST pass (blocking); CLAUDE.md/AGENTS.md may be
#         git-ignored instead of tracked, to stay local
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
deep=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --visibility) vis_override="${2:?missing visibility}"; shift 2 ;;
    --skip-prek)  skip_prek=1; shift ;;
    --strict)     strict=1; shift ;;
    --deep)       deep=1; shift ;;
    -h|--help)
      echo "usage: atlas publish-gate [repo] [--visibility public|private] [--skip-prek] [--strict] [--deep]"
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

# Visibility: --visibility flag, else atlas-visibility.sh (gh live, snapshot, public).
visibility="$vis_override"
third_party="false"
posture_json=""
remote_url="$(git -C "$repo" remote get-url origin 2>/dev/null || true)"
nwo="$(printf '%s' "$remote_url" | sed -nE 's#\.git$##; s#^.*github\.com(:[0-9]+)?[:/]([^/]+/[^/]+)$#\2#p')"

[[ -n $visibility ]] || visibility="$("$root/scripts/atlas-visibility.sh" "$nwo")"

if [[ -n $nwo ]] && [[ -f "${ATLAS_GITHUB_DB:-$HOME/.local/share/atlas/github-graph.db}" ]]; then
  posture_json="$(python3 "$root/scripts/github-atlas.py" posture "$nwo" --json 2>/dev/null || true)"
  if [[ -n $posture_json ]]; then
    third_party="$(jq -r '.third_party // false' <<<"$posture_json" 2>/dev/null || echo false)"
  fi
fi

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
base_rc=0
base_out="$("$root/scripts/atlas-baseline-check.sh" "$repo" 2>&1)" || base_rc=$?
if (( base_rc )) && [[ "$visibility" == "public" ]]; then
  # Public repo: agent docs ignored by git are local on purpose. Only that
  # gap is dropped; a missing file, a placeholder or a reversed link still fails.
  for doc in CLAUDE.md AGENTS.md; do
    git -C "$repo" check-ignore -q -- "$doc" 2>/dev/null || continue
    [[ $'\n'"$base_out"$'\n' == *": $doc (untracked)"$'\n'* ]] || continue
    base_out="$(grep -vF ": $doc (untracked)" <<<"$base_out" || true)"
    pass "$doc kept local (git-ignored)"
  done
  [[ -n $base_out ]] || base_rc=0
fi
if (( base_rc == 0 )); then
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
  # No Entire session capture in public repos
  if [[ -e "$repo/.entire" ]]; then
    fail ".entire/ present in public repo (checkpoints are session transcripts)"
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
      fail ".entire/settings.json missing push_sessions:false or telemetry:false"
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

# 5. DESIGN.md (Google @google/design.md linter). Every run, not in the 12h sweep: it
# takes <1s and a stamped sweep would hide the findings on the next push. Exit 1 only
# means errors, so read the JSON to show warnings too. Errors block; warnings do not.
if [[ -f "$repo/DESIGN.md" ]]; then
  if command -v design.md >/dev/null 2>&1; then
    dm_out="$(cd "$repo" && design.md lint DESIGN.md 2>/dev/null)" || true
    if ! dm_sum="$(jq -er '.summary | select((.errors | type) == "number" and (.warnings | type) == "number") | "\(.errors) error(s), \(.warnings) warning(s)"' <<<"$dm_out" 2>/dev/null)"; then
      warn "design: @google/design.md lint gave no readable result (run: design.md lint DESIGN.md)"
    elif [[ $dm_sum == "0 error(s), 0 warning(s)" ]]; then
      pass "design: DESIGN.md passes @google/design.md lint"
    else
      if [[ $dm_sum == "0 error(s),"* ]]; then warn "design: DESIGN.md lint: $dm_sum"; else fail "design: DESIGN.md lint: $dm_sum"; fi
      jq -r '.findings[] | select(.severity != "info") | "       \(.severity) \(.path // "-"): \(.message)"' <<<"$dm_out" >&2 || true
    fi
  else
    warn "design: DESIGN.md present (install @google/design.md or run: pnpm dlx @google/design.md lint DESIGN.md)"
  fi
fi

# 6. Stack-aware quality sweep (at least once every 12h per repo, or --deep)
stamp_dir="${ATLAS_QUALITY_STAMP_DIR:-$HOME/.local/state/atlas/quality-stamp}"
stamp_file="$stamp_dir/$name"
now_epoch="$(date +%s)"
last_epoch=0
[[ -f "$stamp_file" ]] && last_epoch="$(cat "$stamp_file" 2>/dev/null || echo 0)"
[[ "$last_epoch" =~ ^[0-9]+$ ]] || last_epoch=0
if (( deep )) || (( now_epoch - last_epoch >= 43200 )); then
  # Python stack
  if [[ -f "$repo/pyproject.toml" ]] || compgen -G "$repo/*.py" >/dev/null 2>&1 || compgen -G "$repo/scripts/*.py" >/dev/null 2>&1; then
    if command -v ruff >/dev/null 2>&1; then
      (cd "$repo" && ruff check --quiet . >/dev/null 2>&1) && pass "stack(python): ruff check" || warn "stack(python): ruff check reported findings"
    fi
    if command -v bandit >/dev/null 2>&1; then
      (cd "$repo" && bandit -q -r -ll --exclude .venv,venv,node_modules,test,tests . >/dev/null 2>&1) && pass "stack(python): bandit (-ll)" || warn "stack(python): bandit reported medium/high findings"
    fi
    if [[ -f "$repo/pyproject.toml" ]] && command -v ty >/dev/null 2>&1; then
      (cd "$repo" && ty check >/dev/null 2>&1) && pass "stack(python): ty check" || warn "stack(python): ty check reported findings"
    fi
  fi

  # Node / JS / TS stack
  if [[ -f "$repo/package.json" ]]; then
    if [[ -f "$repo/.nvmrc" ]]; then
      pass "stack(node): .nvmrc present"
    else
      warn "stack(node): missing .nvmrc"
    fi
    if [[ -x "$repo/node_modules/.bin/knip" ]]; then
      (cd "$repo" && ./node_modules/.bin/knip --no-progress >/dev/null 2>&1) && pass "stack(node): knip" || warn "stack(node): knip reported unused files/deps"
    fi
    if [[ -f "$repo/biome.json" ]] && command -v biome >/dev/null 2>&1; then
      (cd "$repo" && biome check . >/dev/null 2>&1) && pass "stack(node): biome" || warn "stack(node): biome reported findings"
    fi
    if [[ -f "$repo/tsconfig.json" && -x "$repo/node_modules/.bin/tsc" ]]; then
      (cd "$repo" && ./node_modules/.bin/tsc --noEmit >/dev/null 2>&1) && pass "stack(ts): tsc --noEmit" || warn "stack(ts): tsc --noEmit reported type errors"
    fi
  fi

  # Go stack
  if [[ -f "$repo/go.mod" ]] && command -v go >/dev/null 2>&1; then
    (cd "$repo" && go vet ./... >/dev/null 2>&1) && pass "stack(go): go vet" || warn "stack(go): go vet reported findings"
  fi

  # Docker / IaC stack
  if { compgen -G "$repo/Dockerfile*" >/dev/null 2>&1 || compgen -G "$repo/*compose*.yml" >/dev/null 2>&1 || compgen -G "$repo/*compose*.yaml" >/dev/null 2>&1; } && command -v trivy >/dev/null 2>&1; then
    (cd "$repo" && trivy config --severity HIGH,CRITICAL --exit-code 1 --quiet . >/dev/null 2>&1) && pass "stack(docker): trivy config" || warn "stack(docker): trivy config reported HIGH/CRITICAL findings"
  fi

  # GitHub Actions workflows
  if { compgen -G "$repo/.github/workflows/*.yml" >/dev/null 2>&1 || compgen -G "$repo/.github/workflows/*.yaml" >/dev/null 2>&1; } && command -v actionlint >/dev/null 2>&1; then
    (cd "$repo" && actionlint >/dev/null 2>&1) && pass "stack(gha): actionlint" || warn "stack(gha): actionlint reported findings"
  fi

  # Shell stack
  if compgen -G "$repo/scripts/*.sh" >/dev/null 2>&1 && command -v shellcheck >/dev/null 2>&1; then
    (cd "$repo" && shellcheck -S error scripts/*.sh >/dev/null 2>&1) && pass "stack(shell): shellcheck (-S error)" || warn "stack(shell): shellcheck reported errors"
  fi

  mkdir -p "$stamp_dir"
  printf '%s\n' "$now_epoch" > "$stamp_file"
else
  pass "stack quality sweep fresh (<12h; pass --deep to force)"
fi

(( fails == 0 ))
