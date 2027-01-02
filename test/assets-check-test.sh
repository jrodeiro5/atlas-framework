#!/bin/bash
# assets-check-test.sh — verify atlas-assets-check.py classes: duplicates, stale subagents,
# frontend UI subagent notes, exceptions, --json and --frontend.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
sandbox="$(mktemp -d)"
trap 'rc=$?; rm -rf "$sandbox" || true; exit $rc' EXIT
export HOME="$sandbox/home" ATLAS_ASSETS_TSV="$sandbox/assets.tsv" ATLAS_NIX_CONFIG="$sandbox/configuration.nix"
dev="$sandbox/dev"
fails=0
has() { if grep -qF -- "$2" <<<"$out"; then echo "ok   $1"; else echo "FAIL $1: no '$2' in: $out"; fails=$((fails + 1)); fi; }
hasnt() { if grep -qF -- "$2" <<<"$out"; then echo "FAIL $1: '$2' in: $out"; fails=$((fails + 1)); else echo "ok   $1"; fi; }
skill() { mkdir -p "$1"; echo "$2" >"$1/SKILL.md"; }

skill "$HOME/.claude/skills/shared" global
skill "$HOME/.claude/skills/other" global
mkdir -p "$HOME/.claude/agents"; echo global >"$HOME/.claude/agents/auditor.md"
echo '{"mcpServers":{"fff":{}}}' >"$HOME/.claude.json"

for r in linked copy differ own known excepted ignored; do mkdir -p "$dev/g/$r/.git" "$dev/g/$r/.claude/skills"; done
ln -s "$HOME/.claude/skills/shared" "$dev/g/linked/.claude/skills/shared"
skill "$dev/g/copy/.claude/skills/shared" global
skill "$dev/g/differ/.claude/skills/shared" mine
mkdir -p "$dev/g/differ/.claude/agents" "$dev/g/differ/.pi/agents"; printf -- '---\nmodel: opus\n---\nmine\n' >"$dev/g/differ/.claude/agents/auditor.md"
echo other >"$dev/g/differ/.pi/agents/auditor.md"
echo '{"mcpServers":{"fff":{},"local":{}}}' >"$dev/g/differ/.mcp.json"
echo '      Label = "com.x.job";' >"$ATLAS_NIX_CONFIG"
plist() { mkdir -p "$(dirname "$1")"; printf '<?xml version="1.0"?><plist version="1.0"><dict><key>Label</key><string>%s</string></dict></plist>' "$2" >"$1"; }
plist "$dev/g/differ/launchd/com.x.job.plist" com.x.job
plist "$dev/g/differ/docs/com.x.job.plist" com.x.job
plist "$dev/g/own/launchd/com.x.mine.plist" com.x.mine
skill "$dev/g/own/.claude/skills/only-here" a
skill "$dev/g/own/.agents/skills/only-here" b
skill "$dev/g/known/.claude/skills/other" mine
skill "$dev/g/excepted/.claude/skills/other" mine
skill "$dev/g/ignored/.claude/skills/shared" mine; touch "$dev/g/ignored/.atlas-ignore"
printf 'g/known\tskill\tother\tbaseline\told\ng/excepted\tskill\tother\texception\truns on remote\ng/gone\tskill\tx\tbaseline\told\n' >"$ATLAS_ASSETS_TSV"

rc=0; out="$(python3 "$root/scripts/atlas-assets-check.py" "$dev")" || rc=$?
[[ $rc == 1 ]] && echo "ok   exits 1 on a new repeat" || { echo "FAIL exit $rc"; fails=$((fails + 1)); }
hasnt "link to global is silent" "g/linked"
has "identical copy fails" "FAIL g/copy: skill shared copies the global one"
has "different skill fails" "FAIL g/differ: skill shared differs"
has "subagent override fails" "FAIL g/differ: subagent auditor"
has "mcp repeat fails" "FAIL g/differ: mcp fff"
has "override says the body differs" "subagent auditor overrides the global one (different body)"
has "untracked subagent is a note" "note g/differ: 1 subagent(s) untracked or git-ignored: auditor"
has "pinned model is a note" "note g/differ: subagent auditor pins model opus"
has "copy in another harness folder is a note" "note g/differ: subagent auditor differs between .claude/agents and .pi/agents"
hasnt "no transcripts, no use note" "used in 60 days"

# stale subagents: dead path references and no Claude use (notes, never FAIL)
old=202601010000
mkdir -p "$dev/g/stale/.git" "$dev/g/stale/.claude/agents" "$dev/g/stale/src" "$HOME/.claude/projects/p"
touch "$dev/g/stale/src/live.py"
printf -- '---\nname: refs\n---\nRead `src/live.py`, `src/dead.py`, `BACKLOG.md`.\nExamples: `main.js`, `src/*.py`. Create `docs/new.md`. `OLD.md` no longer exists.\n' >"$dev/g/stale/.claude/agents/refs.md"
echo body >"$dev/g/stale/.claude/agents/idle.md"; touch -t $old "$dev/g/stale/.claude/agents/idle.md"
echo body >"$dev/g/stale/.claude/agents/busy.md"; touch -t $old "$dev/g/stale/.claude/agents/busy.md"
echo '{"name":"Agent","input":{"subagent_type":"busy"}}' >"$HOME/.claude/projects/p/new.jsonl"
out="$(python3 "$root/scripts/atlas-assets-check.py" "$dev" || true)"
has "young history says unknown" "note subagent use: unknown"
hasnt "young history never says unused" "used in 60 days"
echo '{}' >"$HOME/.claude/projects/p/old.jsonl"; touch -t $old "$HOME/.claude/projects/p/old.jsonl"
out="$(python3 "$root/scripts/atlas-assets-check.py" "$dev" || true)"
has "dead references are a note" "note g/stale: subagent refs cites path(s) the repo no longer has: src/dead.py, BACKLOG.md"
has "idle old subagent is a note" "note g/stale: subagent(s) no Claude session used in 60 days (Claude only, transcripts still on disk; review, do not delete on this alone): idle"
hasnt "a used subagent is not idle" "alone): busy"
hasnt "a young subagent is not idle" "alone): idle, refs"
hasnt "a young global subagent is not idle" "note global"
hasnt "notes never fail" "FAIL g/stale"
hasnt "own mcp server is silent" "mcp local"
has "plist of a nix job fails" "FAIL g/differ: launchd com.x.job is declared in nix config, launchd/com.x.job.plist"
hasnt "plist under docs is silent" "docs/com.x.job.plist"
hasnt "plist nix does not declare is silent" "com.x.mine"
has "copies differing inside a repo are a note" "note g/own: skill only-here differs between"
has "baseline row warns" "warn g/known: skill other"
hasnt "exception is silent" "g/excepted"
hasnt "ignored repo is skipped" "g/ignored"
has "resolved row is named" "note g/gone: skill x is resolved"

mkdir -p "$HOME/wiki/atlas/repos"; printf -- '---\nstack: node python\n---\n' >"$HOME/wiki/atlas/repos/differ.md"
rc=0; out="$(python3 "$root/scripts/atlas-assets-check.py" --json "$dev" | python3 -c 'import json,sys; d=json.load(sys.stdin); r=d["repos"]["g/differ"]; print(r["stack"], r["skills"], r["subagents"], r["mcp"], [f["level"] for f in r["findings"]].count("FAIL"), d["repos"]["g/own"]["stack"], "g/ignored" in d["repos"], d["global"]["mcp"])')" || rc=$?
[[ $rc == 0 ]] && echo "ok   --json exits 0 with repeats" || { echo "FAIL --json exit $rc"; fails=$((fails + 1)); }
has "--json lists stack, pieces and findings per repo" "['node', 'python'] ['shared'] ['auditor'] ['fff', 'local'] 4 None False ['fff']"

rm -rf "$dev/g/copy" "$dev/g/differ"
rc=0; out="$(python3 "$root/scripts/atlas-assets-check.py" "$dev")" || rc=$?
[[ $rc == 0 ]] && echo "ok   baseline alone does not fail" || { echo "FAIL exit $rc: $out"; fails=$((fails + 1)); }

# frontend UI subagent detection: non-blocking note, honors exceptions, ignores backend-only Node
mkdir -p "$dev/g/fe-missing/.git" "$dev/g/fe-covered/.git" "$dev/g/fe-covered/.claude/agents" "$dev/g/be-node/.git"
echo '{"dependencies":{"react":"^19.0.0","next":"^15.0.0"}}' >"$dev/g/fe-missing/package.json"
echo '{"dependencies":{"astro":"^5.0.0"}}' >"$dev/g/fe-covered/package.json"
echo body >"$dev/g/fe-covered/.claude/agents/accessibility-tester.md"
printf 'g/fe-covered\tsubagent\tux-microcopy-reviewer\texception\tminimal landing\n' >>"$ATLAS_ASSETS_TSV"
echo '{"dependencies":{"express":"^5.0.0"}}' >"$dev/g/be-node/package.json"
rc=0; out="$(python3 "$root/scripts/atlas-assets-check.py" "$dev")" || rc=$?
[[ $rc == 0 ]] && echo "ok   missing UI subagents are non-blocking" || { echo "FAIL exit $rc: $out"; fails=$((fails + 1)); }
has "frontend repo missing UI subagents gets note" "note g/fe-missing: frontend stack (next, react) missing UI subagent(s): accessibility-tester, ux-microcopy-reviewer"
hasnt "frontend repo with agent + exception is silent" "g/fe-covered: frontend stack"
hasnt "backend-only node repo is silent" "g/be-node"
fe_out="$(python3 "$root/scripts/atlas-assets-check.py" --frontend "$dev/g/fe-missing")"
[[ "$fe_out" == "next react" ]] && echo "ok   --frontend prints frameworks" || { echo "FAIL --frontend: $fe_out"; fails=$((fails + 1)); }
rc=0; python3 "$root/scripts/atlas-assets-check.py" --frontend "$dev/g/be-node" >/dev/null 2>&1 || rc=$?
[[ $rc == 1 ]] && echo "ok   --frontend exits 1 on backend-only repo" || { echo "FAIL --frontend rc=$rc"; fails=$((fails + 1)); }

# depth limit (3 levels deep ignored), dangling agent symlink, null mcpServers
mkdir -p "$dev/g/deep-fe/.git" "$dev/g/deep-fe/apps/web/example" "$dev/g/edge/.git" "$dev/g/edge/.claude/agents"
echo '{"dependencies":{"react":"^19.0.0"}}' >"$dev/g/deep-fe/apps/web/example/package.json"
rc=0; python3 "$root/scripts/atlas-assets-check.py" --frontend "$dev/g/deep-fe" >/dev/null 2>&1 || rc=$?
[[ $rc == 1 ]] && echo "ok   --frontend ignores 3-level nested package.json" || { echo "FAIL deep --frontend rc=$rc"; fails=$((fails + 1)); }
ln -s "$dev/g/edge/missing.md" "$dev/g/edge/.claude/agents/broken.md"
echo '{"mcpServers":null}' >"$dev/g/edge/.mcp.json"
rc=0; out="$(python3 "$root/scripts/atlas-assets-check.py" "$dev")" || rc=$?
[[ $rc == 0 ]] && echo "ok   dangling agent symlink and null mcpServers do not crash" || { echo "FAIL edge rc=$rc: $out"; fails=$((fails + 1)); }

out="$(ATLAS_ASSETS_BASELINE_MAX=1 python3 "$root/scripts/atlas-assets-check.py" "$dev" || true)"
has "a grown baseline fails when max is set" "the baseline only shrinks"

((fails == 0)) && echo "assets-check: all passed" || { echo "assets-check: $fails failed"; exit 1; }
