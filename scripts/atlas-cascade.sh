#!/bin/bash
# atlas-cascade.sh <repo> — post-commit refresh chain:
#   atlas-pointer.sh → repo-atlas.sh (ends in qmd update) → auto-commit of the CLAUDE.md block
# Runs in background from hooks/post-commit. No set -e: one failed stage must not
# kill the rest — every stage logs and the chain continues.
set -uo pipefail

# Bash reads a script by byte offset and re-reads it as it goes, so editing this
# file while a cascade is running makes the running shell resume at a stale
# offset and execute garbage (2026-09-05: three cascades died with syntax errors
# when this file was committed under them). The whole body therefore lives in a
# function: bash parses a function definition to its closing brace before running
# a single line of it, so a mid-run edit cannot reach it.
# Body deliberately left unindented.
main() {
# git exports GIT_DIR to hooks in linked worktrees; every stage names its repo itself.
unset $(git rev-parse --local-env-vars)
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
repo="${1:?usage: atlas-cascade.sh <repo>}"
git_dir="$(git -C "$repo" rev-parse --path-format=absolute --git-dir 2>/dev/null || true)"
git_common_dir="$(git -C "$repo" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
is_linked_worktree=0
canonical_repo="$repo"
if [[ -n $git_dir && -n $git_common_dir && "$git_dir" != "$git_common_dir" ]]; then
  is_linked_worktree=1
  if [[ "$(basename "$git_common_dir")" == ".git" ]]; then
    canonical_repo="$(dirname "$git_common_dir")"
  fi
fi
name="$(basename "$canonical_repo")"
log() { printf '%s %s %s\n' "$(date +%FT%T)" "$name" "$*"; }
fails=0
logfail() { fails=$((fails + 1)); log "$@"; }
helper="$root/scripts/atlas-run-state.sh"
run_id=""

# Opportunistic run-manifest maintenance: reconcile marks runs whose
# owner died as abandoned, prune drops 30-day-old terminal manifests. Best-effort
# only — bookkeeping must never block a cascade.
"$helper" reconcile >/dev/null 2>&1 || true
"$helper" prune >/dev/null 2>&1 || true

# ponytail: mkdir spinlock, one cascade per repo; queueing adds nothing — the next
# commit re-fires it anyway
lock="/tmp/atlas-cascade-$name.lock.d"
if ! mkdir "$lock" 2>/dev/null; then
  # A holder that dies without running its EXIT trap (killed, reboot, session
  # teardown) leaves the lock behind forever, and every later commit logs
  # "already running" and does nothing — the cascade is silently dead for that
  # repo. Observed 2026-07-26: a run started 17:45 never finished, and ~6h of
  # commits refreshed nothing. Liveness-check the holder instead of trusting
  # the directory's existence.
  holder="$(cat "$lock/pid" 2>/dev/null || true)"
  if [[ -n $holder ]] && kill -0 "$holder" 2>/dev/null; then
    log "skip: cascade already running (pid $holder)"
    exit 0
  fi
  log "WARN: stale lock (pid ${holder:-unknown} gone), taking over"
  # The dead holder's run (if any) never finished — close it as abandoned so the
  # ledger is terminal instead of lingering as "running" until reconcile finds it.
  old_run_id="$(cat "$lock/run_id" 2>/dev/null || true)"
  if [[ -n $old_run_id ]]; then
    "$helper" finish "$old_run_id" --status abandoned --exit-code 1 --error 'cascade owner PID gone' >/dev/null 2>&1 || true
  fi
  rm -rf "$lock"
  mkdir "$lock" 2>/dev/null || { log "skip: lost the race for a stale lock"; exit 0; }
fi
echo $$ > "$lock/pid"
# Track this cascade as a cascade/cascade run manifest; the run_id in
# the lock ties the spinlock to the ledger. Bookkeeping failure never blocks the
# cascade — run_id stays empty and the run goes untracked.
run_id="$( "$helper" begin "cascade-$name" --kind cascade --operation cascade --repo "$repo" --trigger "${ATLAS_CASCADE_TRIGGER:-post-commit}" --pid $$ 2>/dev/null )" || true
echo "$run_id" > "$lock/run_id"

# EXIT trap cleans the spinlock AND finishes the manifest, preserving the final
# status/exit code: failed (exit 1) when any stage failed, else succeeded.
cleanup() {
  local rc=$?
  rm -rf "$lock"
  if [[ -n $run_id ]]; then
    if (( fails )); then
      "$helper" finish "$run_id" --status failed --exit-code 1 --error "$name: $fails stage(s) failed" >/dev/null 2>&1 || true
      rc=1
    else
      "$helper" finish "$run_id" --status succeeded --exit-code 0 >/dev/null 2>&1 || true
    fi
  fi
  exit "$rc"
}
trap cleanup EXIT

log "start"

if (( is_linked_worktree )); then
  # Linked worktrees belong to in-flight branches: keep the
  # checkout read-only so cascade never rewrites CLAUDE.md/AGENTS.md or
  # creates auto-commits on a feature branch.
  log "linked worktree: skipping checkout writes (atlas-pointer, auto-commit)"
  "$root/scripts/repo-atlas.sh" >/dev/null 2>&1 && log "repo-atlas+qmd: ok" || logfail "repo-atlas: FAILED"
else
# The atlas back-reference block: without it a repo's CLAUDE.md never tells a
# cold agent that the machine-wide wiki exists. atlas-pointer.sh was only ever
# called by new-folder-claude-md.sh, so 2 of 41 onboarded repos carried it.
# Idempotent — only the region between
# <!-- atlas:start --> and <!-- atlas:end --> is ever touched, so an unchanged
# block leaves the file byte-identical and the repo undirtied.
if [[ -f "$repo/.atlas-ignore" ]]; then
  log "atlas-pointer: .atlas-ignore present, skipped"
else
  # Keep stderr: the pointer refuses to rewrite a CLAUDE.md whose atlas markers
  # are not a clean pair, and that refusal is the only warning a torn file gets.
  # Swallowing it turns a diagnosis into a bare "FAILED".
  if pointer_err="$("$root/scripts/atlas-pointer.sh" "$repo" 2>&1 >/dev/null)"; then
    log "atlas-pointer: ok"
  else
    logfail "atlas-pointer: FAILED"
    [[ -n $pointer_err ]] && printf '%s\n' "$pointer_err" | while IFS= read -r l; do log "atlas-pointer: | $l"; done
  fi
fi

"$root/scripts/repo-atlas.sh" >/dev/null 2>&1 && log "repo-atlas+qmd: ok" || logfail "repo-atlas: FAILED"

# Public remote: never auto-commit, a later push would publish it unreviewed.
# Private/unknown: commit instead of leaving the tree dirty.
if command -v gh >/dev/null; then
  is_private="$(cd "$repo" && gh repo view --json isPrivate -q .isPrivate 2>/dev/null)"
  if [[ "$is_private" != "false" ]]; then
    # The atlas block used to live in no commit: a corrected warning reached nine
    # repos on 2026-09-19 and was committed in none. CLAUDE.md is mixed, so commit
    # only when nothing outside the markers moved.
    # Pathspec: whatever the user has staged stays staged and out of this commit.
    # Trailer: hooks/post-commit.pre-entire skips a commit carrying it.
    if [[ -f "$repo/CLAUDE.md" ]] && ! git -C "$repo" diff --quiet -- CLAUDE.md 2>/dev/null; then
      if "$root/scripts/atlas-generated-only.sh" "$repo" CLAUDE.md; then
        git -C "$repo" add -- CLAUDE.md 2>/dev/null || true
        if ! git -C "$repo" diff --cached --quiet -- CLAUDE.md 2>/dev/null; then
          if git -C "$repo" -c user.name=atlas-cascade -c user.email=atlas-cascade@localhost \
               commit -q -m "chore(atlas): generated block in CLAUDE.md" \
               -m "Atlas-Cascade: claude-md" -- CLAUDE.md 2>/dev/null; then
            log "auto-commit: CLAUDE.md (generated blocks only)"
          else
            log "auto-commit: CLAUDE.md commit failed, left dirty"
          fi
        fi
      else
        log "auto-commit: CLAUDE.md skipped, changes outside the markers"
      fi
    fi
  fi
fi
fi

# loud failure (mirrors the cloud-fallback rule): background chain must not fail silently
if ((fails)); then
  osascript -e "display notification \"$name: $fails stage(s) FAILED — see ~/wiki/atlas/cascade.log\" with title \"atlas cascade\"" 2>/dev/null || true
fi

log "done (${SECONDS}s)"
}

# `; exit $?` on the same line, not the next one: bash reads the whole list before
# running it, so once main returns there is no further read from a file that may
# have changed underneath. A bare `main "$@"` still leaves that one read exposed.
main "$@"; exit $?
