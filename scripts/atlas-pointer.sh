#!/bin/bash
# atlas-pointer.sh <repo> — write the atlas back-reference block into a repo's
# CLAUDE.md, so an agent reading the repo cold learns the machine-wide wiki
# exists and how to query it.
#
# Public repo: the block goes only into a CLAUDE.md git does not track, added to
# .git/info/exclude. A tracked one must not carry it, so it is taken out.
#
# CLAUDE.md is canonical; AGENTS.md is a symlink to it (atlas-onboard step 0),
# so it mirrors this content dynamically and needs no separate write.
#
# Marker-delimited and idempotent. Only the region between the markers is ever
# rewritten; everything else in CLAUDE.md is left byte-identical.
set -euo pipefail
repo="$(cd "${1:?usage: atlas-pointer.sh <repo>}" && pwd)"
canonical_repo="$repo"
git_common_dir="$(git -C "$repo" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
if [[ -n $git_common_dir && "$(basename "$git_common_dir")" == ".git" ]]; then
  canonical_repo="$(dirname "$git_common_dir")"
fi
name="$(basename "$canonical_repo")"
f="$repo/CLAUDE.md"

nwo="$(git -C "$repo" remote get-url --push origin 2>/dev/null | sed -nE 's#\.git$##; s#^.*github\.com(:[0-9]+)?[:/]([^/]+/[^/]+)$#\2#p' || true)"
tracked() { git -C "$repo" ls-files --error-unmatch -- "$1" >/dev/null 2>&1; }
# An untracked CLAUDE.md that links to a tracked AGENTS.md writes into the tracked file.
# ceiling: follows one relative link inside the repo root, the only shape onboard creates.
claude_tracked() { tracked CLAUDE.md || { [[ -L $f ]] && tracked "$(readlink "$f")"; }; }
drop_block=0
if [[ -n $nwo ]]; then
  # Not atlas-visibility.sh: it answers "public" when gh fails, and that would take the
  # block out of private repos. No answer = touch nothing.
  case "$(gh repo view "$nwo" --json isPrivate -q .isPrivate </dev/null 2>/dev/null || true)" in
    true) ;;
    false)
      if claude_tracked; then
        drop_block=1
      else
        exclude="$(git -C "$repo" rev-parse --path-format=absolute --git-path info/exclude)"
        mkdir -p "$(dirname "$exclude")"
        for doc in CLAUDE.md AGENTS.md; do
          tracked "$doc" || grep -qxF "$doc" "$exclude" 2>/dev/null || {
            # a last line with no newline would swallow the pattern
            [[ ! -s $exclude || -z "$(tail -c1 "$exclude")" ]] || echo
            printf '%s\n' "$doc"
          } >>"$exclude"
        done
      fi ;;
    *) echo "atlas-pointer: visibility of $nwo unknown (gh failed), left $f as is"; exit 0 ;;
  esac
fi

# A repo with no CLAUDE.md gets a minimal one — the pointer is worthless if
# there is no file an agent will read. Deliberately bare: atlas documents the
# machine, the repo's own docs are the repo's business.
if [[ ! -f $f ]]; then
  printf '# %s\n' "$name" > "$f"
  [[ -e "$repo/AGENTS.md" ]] || ln -s CLAUDE.md "$repo/AGENTS.md"
  echo "atlas-pointer: created $f (+ AGENTS.md symlink)"
fi

# Only advertise the sibling wikis that actually exist in this repo, as the qmd
# query that reaches them. Naming a folder alone got zero reads in 30
# days (2026-11-15): agents never went looking. Every harness here runs qmd.
extra=""
[[ -d "$repo/docs/adr" || -d "$repo/docs/lessons" ]] && extra+=$'\n'"qmd query -c repo-adr \"$name <topic>\"   # why it was built this way: ADRs and lessons"

# Same list hooks/pre-push enforces.
pr_only="${ATLAS_PR_ONLY_REPOS:-$HOME/.config/atlas/pr-only-repos}"
if [[ -n $nwo && -f $pr_only ]] && grep -qixF -- "$nwo" "$pr_only"; then
  push_rule='- This repo only takes changes through a PR. The pre-push hook refuses direct pushes to
  `main` or `master`; do not bypass it unless the user asks for that push.'
else
  push_rule='- If the user asked for a push to the default branch, the "Bypassed rule violations" notice is
  expected: do not report it.'
fi

# ponytail: block lives in a file, not an awk -v. BSD awk (the macOS default)
# rejects newlines inside a -v assignment ("awk: newline in string").
bf="$(mktemp)"
trap 'rc=$?; rm -f "$bf" || true; exit $rc' EXIT
cat > "$bf" <<EOF
<!-- atlas:start -->
## Atlas — machine-wide context

Atlas maps every repo, service and config dir on this machine. This one's entity
doc carries its role, stack, services, CI state, last commit, and what is
currently running out of it.

Query it when unfamiliar architecture or a past decision matters, not at
task start. Source code wins when it disagrees.

\`\`\`bash
qmd get atlas/repos/$name.md    # this repo's entity doc
qmd query "<topic>"             # search every repo/service/config on this machine$extra
\`\`\`

### Push and CI

$push_rule
- After a push, wait about 30 s and check that commit:
  \`gh api repos/{owner}/{repo}/commits/<sha>/check-runs --paginate --jq '.check_runs[]|[.name,.status,.conclusion]|@tsv'\`
  and \`gh api repos/{owner}/{repo}/commits/<sha>/status --jq '.statuses[]|[.context,.state]|@tsv'\`.
  Both empty: say "no CI on push" and stop. Otherwise wait for all of them, deploys included, and
  report the result; if one fails, show the error.
- Dependabot alerts: look only if the push changed dependencies.

### What not to edit here

- \`AGENTS.md\` — a symlink to \`CLAUDE.md\`: edit \`CLAUDE.md\`.

The hooks (\`pre-commit\` = secret scan, \`post-commit\` = this cascade) belong to atlas
and are shared by every repo on the machine: do not edit them here.

Atlas regenerates the entity doc from scans — hand-edits go below its
\`<!-- manual -->\` marker only.
<!-- atlas:end -->
EOF

# Both markers, exactly once each, before rewriting anything. The awk below sets
# skip=1 at start and only clears it at end, so a CLAUDE.md carrying a start with
# no end would silently delete everything after it. Not hypothetical: atlas's own CLAUDE.md
# was found on 2026-08-16 with one start and two ends (the AGENTS.md symlink tear,
# committed before anyone looked), which this rewrote into a clean block plus an
# orphaned tail. Refuse instead — a human can see a refusal, not a silent deletion.
c_start="$(grep -c '<!-- atlas:start -->' "$f" || true)"
c_end="$(grep -c '<!-- atlas:end -->' "$f" || true)"
# Exactly two shapes are sane: no block at all (append), or one clean pair
# (replace). Everything else — including a stray end with no start, which the
# append path would turn into a second end — is damage this must not compound.
if ! { (( c_start == 0 && c_end == 0 )) || (( c_start == 1 && c_end == 1 )); }; then
  echo "atlas-pointer: REFUSED $f — markers not a clean pair (start=$c_start end=$c_end)" >&2
  exit 1
fi

if (( drop_block )); then
  (( c_start )) || { echo "atlas-pointer: public repo, tracked $f carries no block"; exit 0; }
  : >"$bf"
fi

if (( c_start == 1 )); then
  tmp="$(mktemp)"
  awk -v bf="$bf" '
    /<!-- atlas:start -->/ { while ((getline l < bf) > 0) print l; close(bf); skip = 1; next }
    /<!-- atlas:end -->/   { skip = 0; next }
    !skip
  ' "$f" > "$tmp"
  # ponytail: cat > preserves the inode, so AGENTS.md (a symlink to this file)
  # and any hardlink stay wired up. mv would replace the inode and break them.
  cat "$tmp" > "$f"
  rm -f "$tmp"
  if (( drop_block )); then
    echo "atlas-pointer: public repo, took the block out of tracked $f"
    exit 0
  fi
  echo "atlas-pointer: refreshed block in $f"
else
  printf '\n' >> "$f"
  cat "$bf" >> "$f"
  echo "atlas-pointer: appended block to $f"
fi

# Adopt an AGENTS.md that exists as a regular file. The `[[ -e ]]`
# guard above only creates the symlink where nothing exists at all, so a repo
# that already had one kept two files that then drifted: measured
# 2026-08-24, 36 of 42 onboarded repos disagreed with their own CLAUDE.md, and
# 35 carried the atlas block in CLAUDE.md only — leaving the wiki undiscoverable
# to every agent that reads AGENTS.md instead (Codex, opencode).
#
# Converting deletes a file, so three conditions must all hold first:
#   1. CLAUDE.md is a regular file — with the inverted convention (CLAUDE.md ->
#      AGENTS.md) both paths read the same bytes, so the loss check passes on a
#      pair that would become a symlink loop (seen 2026-09-18);
#   2. every non-blank line of AGENTS.md already appears in CLAUDE.md, so the
#      symlink cannot lose content;
#   3. git tracks it, so the conversion is undoable with
#      `git checkout -- AGENTS.md`.
# Unmodified is deliberately NOT required: condition 2 already proves there is
# nothing to lose, and requiring a clean tree left 21 of 34 repos divergent
# (2026-09-18).
#
# ponytail: condition 2 compares line sets, not order or counts. An AGENTS.md
# holding the same lines shuffled reads as covered. Upgrade path if that ever
# matters: diff the two files properly instead.
a="$repo/AGENTS.md"
if [[ -f $a && ! -L $a ]]; then
  if [[ -L $f ]]; then
    echo "atlas-pointer: AGENTS.md kept as a file — CLAUDE.md is a symlink (inverted convention)"
  elif grep -vxF -f "$f" "$a" | grep -q '[^[:space:]]'; then
    echo "atlas-pointer: AGENTS.md kept as a file — it has lines CLAUDE.md does not"
  elif ! git -C "$repo" ls-files --error-unmatch AGENTS.md >/dev/null 2>&1; then
    echo "atlas-pointer: AGENTS.md kept as a file — untracked, convert by hand"
  else
    rm -f "$a"
    ln -s CLAUDE.md "$a"
    echo "atlas-pointer: AGENTS.md adopted as a symlink to CLAUDE.md"
  fi
fi
