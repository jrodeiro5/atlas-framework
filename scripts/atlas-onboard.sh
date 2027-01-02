#!/bin/bash
# atlas-onboard.sh <repo> — idempotent bootstrap:
#   CLAUDE.md/AGENTS.md symlink → hooksPath → Entire (private repos) →
#   repo-atlas.sh (ends in qmd update) →
#   verify freshness.
# Safe to re-run; each step is a no-op when already done.
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
repo="$(cd "${1:?usage: atlas-onboard.sh <repo>}" && pwd)"
name="$(basename "$repo")"

git -C "$repo" rev-parse --show-toplevel >/dev/null  # must be a git repo

# --undo: detach the repo from atlas (verified reversal before
# any rollout wave). The generated entity doc stays —
# they're inert without the hook; delete by hand if truly unwanted.
if [[ "${2:-}" == "--undo" ]]; then
  current="$(git -C "$repo" config core.hooksPath || true)"
  if [[ $current == "$root/hooks" ]]; then
    git -C "$repo" config --unset core.hooksPath
    echo "onboard-undo: hooksPath unset — cascade will no longer fire for $name"
  else
    echo "onboard-undo: hooksPath is '${current:-<unset>}', not atlas — nothing to undo"
  fi
  echo "onboard-undo: kept: ~/wiki/atlas/repos/$name.md"
  exit 0
fi

# Run manifest. Below the --undo block on purpose: undo is a one-line
# config unset that reports its own result, while the path that follows is the
# long multi-step one that can die partway
# and leave a repo half-onboarded. Best-effort, same shape as repo-atlas.sh.
_rs="$root/scripts/atlas-run-state.sh"
_run_id="$("$_rs" begin atlas-onboard --kind onboard --operation bootstrap \
  --repo "$name" --trigger "${ATLAS_TRIGGER:-manual}" --pid $$ 2>/dev/null || true)"
_finish_run() {
  local rc=$?
  [[ -n $_run_id ]] || return 0
  if ((rc == 0)); then
    "$_rs" finish "$_run_id" --exit-code 0 --status succeeded >/dev/null 2>&1 || true
  else
    "$_rs" finish "$_run_id" --exit-code "$rc" --status failed --error "exit $rc" >/dev/null 2>&1 || true
  fi
}
trap _finish_run EXIT

# 0. canonical CLAUDE.md, AGENTS.md as symlink (2026-07-20: Claude Code reads
# CLAUDE.md natively; AGENTS.md is the cross-tool standard name — symlink beats
# a Claude-only @import since it resolves at the OS level for any reader).
if [[ -L "$repo/AGENTS.md" ]]; then
  : # already a symlink, no-op
elif [[ -f "$repo/CLAUDE.md" && -f "$repo/AGENTS.md" ]]; then
  echo "onboard: WARNING both CLAUDE.md and real AGENTS.md exist, not touching (resolve manually)" >&2
elif [[ -f "$repo/AGENTS.md" ]]; then
  mv "$repo/AGENTS.md" "$repo/CLAUDE.md"
  ln -s CLAUDE.md "$repo/AGENTS.md"
  echo "onboard: AGENTS.md content moved to CLAUDE.md, symlink created"
elif [[ -f "$repo/CLAUDE.md" ]]; then
  ln -s CLAUDE.md "$repo/AGENTS.md"
  echo "onboard: AGENTS.md -> CLAUDE.md symlink created"
fi

# 0b. atlas back-reference. Without this a repo's CLAUDE.md never tells an agent
# the machine-wide wiki exists, so the entity doc gets written and never read.
# Marker-delimited and idempotent; AGENTS.md mirrors it via the symlink above.
"$root/scripts/atlas-pointer.sh" "$repo"

# 1. hooks — warn instead of silently clobbering a foreign hooksPath
current="$(git -C "$repo" config core.hooksPath || true)"
if [[ -n $current && $current != "$root/hooks" ]]; then
  echo "onboard: WARNING repo has core.hooksPath=$current, overwriting with $root/hooks" >&2
fi
git -C "$repo" config core.hooksPath "$root/hooks"
if [[ -x "$repo/.git/hooks/pre-commit" ]]; then
  echo "onboard: note: existing .git/hooks/pre-commit will be chained by the atlas pre-commit shim"
fi
echo "onboard: hooksPath -> $root/hooks"

# 1b. staged-secret gate. hooks/pre-commit only runs prek when the repo declares
# a config, so a repo without one silently gets no gate at all — true of every
# onboarded repo but the five that already had a config. Seed the minimum;
# never overwrite a config the repo already has.
if [[ ! -f "$repo/.pre-commit-config.yaml" ]] && command -v betterleaks >/dev/null \
  && ! betterleaks stdin --git-diff --no-banner </dev/null >/dev/null 2>&1; then
  # v1 has no --git-diff: a seeded hook would block every commit
  echo "onboard: WARNING betterleaks 2.0 or later needed (stdin --git-diff); upgrade it and re-run — no staged-secret gate" >&2
elif [[ ! -f "$repo/.pre-commit-config.yaml" ]] && command -v betterleaks >/dev/null; then
  cat > "$repo/.pre-commit-config.yaml" <<'YAML'
repos:
  - repo: local
    hooks:
      - id: betterleaks
        name: betterleaks (scan staged changes for secrets)
        entry: bash -c 'git diff --cached -U0 --no-color --no-ext-diff | betterleaks stdin --git-diff --redact --no-banner --exit-code 1'
        language: system
        pass_filenames: false
YAML
  echo "onboard: seeded .pre-commit-config.yaml (betterleaks staged-secret gate)"
elif [[ -f "$repo/.pre-commit-config.yaml" ]]; then
  grep -qE 'betterleaks|gitleaks' "$repo/.pre-commit-config.yaml" \
    || echo "onboard: WARNING .pre-commit-config.yaml exists without a betterleaks or gitleaks hook — no staged-secret gate" >&2
fi

# 1c. Entire session capture. `entire enable` writes hooks into the
# SHARED hooksPath — the same class of write that kills the cascade for all 41
# repos at once, which is what the hooks/post-commit check in atlas-check.sh
# exists to catch. Gated three ways:
#   visibility: checkpoints are session transcripts. A sweep measured 11 of 46
#     repos public, and there a push publishes prompts, paths and any secret the
#     session touched. Private only; unknown counts as public.
#   flags: --telemetry defaults true and push_sessions defaults on, so a bare
#     `entire enable` arms that leak. One repo is the proof: enabled
#     without --skip-push-sessions, its settings.json has no strategy_options at
#     all, and 182 checkpoints now sit in its remote.
#   re-run: measured 2026-09-19 in a scratch repo — a second enable prints
#     "already installed", leaves post-commit byte-identical, does not nest
#     post-commit.pre-entire, and leaves an existing pre-commit alone (so the
#     prek shim survives). So it is idempotent and re-running only repairs
#     settings that lack the flags.
if command -v entire >/dev/null; then
  ent_settings="$repo/.entire/settings.json"
  # same fallback as atlas-check.sh: some repos keep the settings untracked
  [[ -f $ent_settings || ! -f $repo/.entire/settings.local.json ]] || ent_settings="$repo/.entire/settings.local.json"
  # Both `entire enable` and `entire agent add` rewrite the git hooks in
  # core.hooksPath (entire 0.14.1). Snapshot the shared hooks before either runs
  # and put them back after.
  ent_hd="$(git -C "$repo" config core.hooksPath || true)"; ent_hd="${ent_hd:-$repo/.git/hooks}"
  ent_snap="$(mktemp -d)"; cp -p "$ent_hd"/* "$ent_snap"/ 2>/dev/null || true
  # claude-code is the main harness, so it is always wired (a repo with only
  # .opencode got an empty recap). Others where the repo has their dir; add a
  # case here when a new one shows up.
  ent_agents=" claude-code"
  for probe in opencode:.opencode pi:.pi; do
    if [[ -d "$repo/${probe#*:}" ]]; then ent_agents="$ent_agents ${probe%%:*}"; fi
  done
  if ! /usr/bin/grep -q '"push_sessions": *false' "$ent_settings" 2>/dev/null \
    || ! /usr/bin/grep -q '"telemetry": *false' "$ent_settings" 2>/dev/null; then
    is_private="$(cd "$repo" && gh repo view --json isPrivate -q .isPrivate 2>/dev/null || true)"
    if [[ "$is_private" != "true" ]]; then
      echo "onboard: entire skipped — repo is not private (checkpoints are session transcripts)"
    else
      for agent in $ent_agents; do
        # The env vars are not redundant with the flags. --telemetry writes the
        # setting but the 24h update check has NO settings key at all (verified
        # 2026-09-19: strings has ENTIRE_NO_AUTO_UPDATE, docs.entire.io documents
        # neither it nor the check), so the env is the only way to close it. And
        # -y is never passed: it "accepts telemetry" by design, which would undo
        # --telemetry=false.
        (cd "$repo" && ENTIRE_TELEMETRY_OPTOUT=1 ENTIRE_NO_AUTO_UPDATE=1 \
          entire enable --agent "$agent" --absolute-git-hook-path \
          --skip-push-sessions --telemetry=false) >/dev/null 2>&1 || true
      done
      if /usr/bin/grep -q '"push_sessions": *false' "$ent_settings" 2>/dev/null \
        && /usr/bin/grep -q '"telemetry": *false' "$ent_settings" 2>/dev/null; then
        echo "onboard: entire enabled (${ent_agents# }, local-only)"
      else
        echo "onboard: WARNING entire settings lack the local-only flags — session logs may be pushed" >&2
      fi
    fi
  fi
  # An already-enabled repo keeps the agents it had at enable time, and an entire
  # upgrade leaves their hooks outdated. So refresh on every onboard: the agents
  # above plus any status reports outdated.
  if /usr/bin/grep -q '"push_sessions": *false' "$ent_settings" 2>/dev/null \
    && /usr/bin/grep -q '"telemetry": *false' "$ent_settings" 2>/dev/null; then
    ent_outdated="$(cd "$repo" && entire status --json 2>/dev/null | jq -r '.hooks_outdated[]?' 2>/dev/null || true)"
    for agent in $(printf '%s\n' $ent_agents $ent_outdated | sort -u); do
      (cd "$repo" && ENTIRE_TELEMETRY_OPTOUT=1 ENTIRE_NO_AUTO_UPDATE=1 \
        entire agent add --force "$agent") >/dev/null 2>&1 || true
    done
    echo "onboard: entire agents refreshed ($(printf '%s ' $ent_agents $ent_outdated | xargs -n1 | sort -u | xargs))"
    # Clone-level policy: checkpoints never upload on git push, even if
    # push_sessions is bypassed.
    ent_pol_f="$repo/.git/entire/checkpoint-push-policy"
    if ! { [[ -f "$ent_pol_f" ]] && [[ "$(tr -d '[:space:]' < "$ent_pol_f")" == "manual" ]]; }; then
      (cd "$repo" && ENTIRE_TELEMETRY_OPTOUT=1 ENTIRE_NO_AUTO_UPDATE=1 \
        entire configure --checkpoint-push-policy manual) >/dev/null 2>&1 || true
      echo "onboard: entire checkpoint-push-policy set to manual"
    fi
  fi
  cp -p "$ent_snap"/* "$ent_hd"/ 2>/dev/null || true; rm -rf "$ent_snap"
else
  echo "onboard: entire not installed"
fi

# 2. gitnexus retired; codealmanac retired (replaced by docs/adr + docs/lessons)

# 5. entity doc + qmd
"$root/scripts/repo-atlas.sh"

# 6. verify (ADR freshness criterion: entity last-commit == repo HEAD)
f="$HOME/wiki/atlas/repos/$name.md"
if [[ ! -f $f ]]; then
  echo "onboard: FAIL no entity doc at $f (repo outside ~/dev? repo-atlas.sh only scans there)" >&2
  exit 1
fi
head_date="$(git -C "$repo" log -1 --format=%cs 2>/dev/null || echo unknown)"  # empty repo: matches repo-atlas's "unknown"
doc_date="$(awk -F': ' '/^last-commit:/{print $2; exit}' "$f")"
if [[ $doc_date != "$head_date" ]]; then
  echo "onboard: FAIL entity doc last-commit=$doc_date != HEAD $head_date" >&2
  exit 1
fi

# 7. repository baseline report (never seeds empty placeholder docs)
if baseline_gaps="$("$root/scripts/atlas-baseline-check.sh" "$repo" 2>&1)"; then
  echo "onboard: baseline OK (5 tracked root files)"
else
  echo "onboard: baseline gaps (write real docs and git add to complete baseline):"
  while IFS= read -r line; do
    [[ -n $line ]] && echo "  - $line"
  done <<<"$baseline_gaps"
fi

# 8. Frontend repos: suggest per-project UI subagents
fe_stack="$(python3 "$root/scripts/atlas-assets-check.py" --frontend "$repo" 2>/dev/null || true)"
if [[ -n $fe_stack ]]; then
  fe_missing=()
  for ua in accessibility-tester ux-microcopy-reviewer; do
    [[ -f "$repo/.claude/agents/$ua.md" ]] || fe_missing+=("$ua")
  done
  if (( ${#fe_missing[@]} )); then
    echo "onboard: frontend stack ($fe_stack) — consider scaffolding UI subagent(s) in .claude/agents/: ${fe_missing[*]}"
    echo "  note: remind agents in CLAUDE.md (or your UI skill) to run them after UI/copy changes so they do not sit unused"
  fi
fi

echo "onboard: OK — $name self-documents from now on (entity doc fresh: $doc_date)"
