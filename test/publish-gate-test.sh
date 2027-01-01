#!/bin/bash
# publish-gate-test.sh — verify public vs private pre-publish rules.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
sandbox="$(mktemp -d)"
trap 'rc=$?; rm -rf "$sandbox" || true; exit $rc' EXIT

fails=0
check() {
  local label="$1" expected="$2" actual="$3"
  if [[ "$expected" == "$actual" ]]; then
    printf 'ok   %s\n' "$label"
  else
    printf 'FAIL %s\n       expected: %s\n       actual:   %s\n' "$label" "$expected" "$actual"
    fails=$((fails + 1))
  fi
}

make_repo() {
  local r="$1"
  mkdir -p "$r"
  git -C "$r" init -q
  git -C "$r" config user.email t@t
  git -C "$r" config user.name t
  printf '# Demo\n\nInstructions.\n' >"$r/CLAUDE.md"
  ln -s CLAUDE.md "$r/AGENTS.md"
  printf '# Demo\n\nREADME.\n' >"$r/README.md"
  printf '# Arch\n\nC4.\n' >"$r/ARCHITECTURE.md"
  printf 'repos: []\n' >"$r/.pre-commit-config.yaml"
  git -C "$r" add -A
  git -C "$r" commit -qm init
}

# 1. Clean public repo passes
r_pub="$sandbox/pub-clean"
make_repo "$r_pub"
rc=0
"$root/bin/atlas" publish-gate "$r_pub" --visibility public --skip-prek >/dev/null 2>&1 || rc=$?
check "clean public repo passes" "0" "$rc"

# 2. Public repo missing ARCHITECTURE.md is BLOCKED
r_pub_bad="$sandbox/pub-missing"
make_repo "$r_pub_bad"
git -C "$r_pub_bad" rm -q ARCHITECTURE.md
rc=0
"$root/bin/atlas" publish-gate "$r_pub_bad" --visibility public --skip-prek >/dev/null 2>&1 || rc=$?
check "public repo missing ARCHITECTURE.md fails" "1" "$rc"

# 2b. Public repo may keep CLAUDE.md/AGENTS.md local, only if git ignores them
r_loc="$sandbox/pub-local"
make_repo "$r_loc"
git -C "$r_loc" rm -q --cached CLAUDE.md AGENTS.md
gate_rc() { local rc=0; "$root/bin/atlas" publish-gate "$r_loc" --skip-prek "$@" >/dev/null 2>&1 || rc=$?; echo "$rc"; }
check "public: untracked, not ignored agent docs fail" "1" "$(gate_rc --visibility public)"
printf 'CLAUDE.md\nAGENTS.md\n' >>"$r_loc/.git/info/exclude"
check "public: git-ignored agent docs pass" "0" "$(gate_rc --visibility public)"
check "private --strict: git-ignored agent docs still fail" "1" "$(gate_rc --visibility private --strict)"
printf 'TODO\n' >"$r_loc/CLAUDE.md"
check "public: ignored placeholder CLAUDE.md still fails" "1" "$(gate_rc --visibility public)"
printf '# Demo\n' >"$r_loc/CLAUDE.md"
git -C "$r_loc" rm -q --cached .pre-commit-config.yaml
check "public: any other gap still fails" "1" "$(gate_rc --visibility public)"

# 3. Public repo with .entire/ or $HOME leak is BLOCKED
r_pub_leak="$sandbox/pub-leak"
make_repo "$r_pub_leak"
mkdir -p "$r_pub_leak/.entire"
printf 'path: %s/secret\n' "$HOME" >>"$r_pub_leak/README.md"
rc=0
out_leak="$("$root/bin/atlas" publish-gate "$r_pub_leak" --visibility public --skip-prek 2>&1)" || rc=$?
check "public repo with .entire and HOME leak fails" "1" "$rc"
check "flags .entire in public repo" "yes" "$(grep -q '\.entire/ present in public repo' <<<"$out_leak" && echo yes || echo no)"
check "flags HOME path leak" "yes" "$(grep -q 'local \$HOME path leaked' <<<"$out_leak" && echo yes || echo no)"

# 4. Private repo missing ARCHITECTURE.md WARNS and PASSES (advisory)
r_priv="$sandbox/priv-warn"
make_repo "$r_priv"
git -C "$r_priv" rm -q ARCHITECTURE.md
rc=0
out_priv="$("$root/bin/atlas" publish-gate "$r_priv" --visibility private --skip-prek 2>&1)" || rc=$?
check "private repo missing ARCHITECTURE.md still passes (advisory)" "0" "$rc"
check "private repo prints advisory WARN" "yes" "$(grep -q 'WARN private repository baseline gaps' <<<"$out_priv" && echo yes || echo no)"

# 5. Private repo with unsafe .entire/settings.json is BLOCKED
mkdir -p "$r_priv/.entire"
echo '{"enabled":true}' >"$r_priv/.entire/settings.json"
rc=0
"$root/bin/atlas" publish-gate "$r_priv" --visibility private --skip-prek >/dev/null 2>&1 || rc=$?
check "private repo with unsafe .entire/settings.json fails" "1" "$rc"

# 6. Stack-aware 12h quality sweep checks .nvmrc + DESIGN.md and caches for 12h
r_node="$sandbox/node-app"
make_repo "$r_node"
echo '{"name":"demo"}' >"$r_node/package.json"
echo '# Design' >"$r_node/DESIGN.md"
mkdir -p "$sandbox/bin-design"
cat >"$sandbox/bin-design/design.md" <<'STUB'
#!/bin/sh
echo "design.md $*" >>"$SANDBOX_LOG"
printf '%s\n' "${DESIGN_JSON-}"
exit "${DESIGN_RC:-0}"
STUB
chmod +x "$sandbox/bin-design/design.md"
stamps="$sandbox/stamps"
logf="$sandbox/design.log"
: >"$logf"
out_s1="$(PATH="$sandbox/bin-design:$PATH" SANDBOX_LOG="$logf" ATLAS_QUALITY_STAMP_DIR="$stamps" \
  "$root/bin/atlas" publish-gate "$r_node" --visibility private --skip-prek 2>&1)"
check "stack sweep warns missing .nvmrc" "yes" "$(grep -q 'stack(node): missing \.nvmrc' <<<"$out_s1" && echo yes || echo no)"
check "stack sweep runs @google/design.md lint on DESIGN.md" "yes" "$(grep -q '^design\.md lint DESIGN\.md$' "$logf" && echo yes || echo no)"
out_s2="$(PATH="$sandbox/bin-design:$PATH" SANDBOX_LOG="$logf" ATLAS_QUALITY_STAMP_DIR="$stamps" \
  "$root/bin/atlas" publish-gate "$r_node" --visibility private --skip-prek 2>&1)"
check "second run within 12h uses cache stamp" "yes" "$(grep -q 'stack quality sweep fresh (<12h' <<<"$out_s2" && echo yes || echo no)"

# 6b. DESIGN.md lint runs on every gate (stamp is fresh here) and shows its findings
design_out() { # <json> <linter exit code>
  PATH="$sandbox/bin-design:$PATH" SANDBOX_LOG="$logf" ATLAS_QUALITY_STAMP_DIR="$stamps" DESIGN_JSON="$1" DESIGN_RC="$2" \
    "$root/bin/atlas" publish-gate "$r_node" --visibility private --skip-prek 2>&1
}
out_d="$(design_out '{"summary":{"errors":0,"warnings":0},"findings":[]}' 0)"
check "clean DESIGN.md passes" "yes" "$(grep -q 'ok   design: DESIGN.md passes' <<<"$out_d" && echo yes || echo no)"
out_d="$(design_out '{"summary":{"errors":1,"warnings":1},"findings":[{"severity":"error","path":"typography.x.fontSize","message":"bad size"},{"severity":"warning","path":"colors","message":"no primary"},{"severity":"info","message":"noise"}]}' 1)" && rc=0 || rc=$?
check "DESIGN.md error blocks" "1" "$rc"
check "DESIGN.md findings are counted" "yes" "$(grep -q 'FAIL design: DESIGN.md lint: 1 error(s), 1 warning(s)' <<<"$out_d" && echo yes || echo no)"
check "DESIGN.md error shown" "1" "$(grep -c 'typography.x.fontSize: bad size' <<<"$out_d" || true)"
check "DESIGN.md warning shown" "1" "$(grep -c 'colors: no primary' <<<"$out_d" || true)"
check "DESIGN.md info hidden" "0" "$(grep -c noise <<<"$out_d" || true)"
out_d="$(design_out '{"summary":{"errors":0,"warnings":1},"findings":[{"severity":"warning","path":"colors","message":"no primary"}]}' 0)" && rc=0 || rc=$?
check "DESIGN.md warnings do not block" "0" "$rc"
check "warnings with exit 0 are not a pass" "yes" "$(grep -q 'WARN design: DESIGN.md lint: 0 error(s), 1 warning(s)' <<<"$out_d" && echo yes || echo no)"
out_d="$(design_out '' 2)"
check "linter crash is not a pass" "yes" "$(grep -q 'no readable result' <<<"$out_d" && echo yes || echo no)"
out_d="$(design_out '{}' 2)" && rc=0 || rc=$?
check "summary without counts warns, does not block" "0 yes" "$rc $(grep -q 'no readable result' <<<"$out_d" && echo yes || echo no)"

# 7. Extended stack checks: TS (tsc --noEmit), Go (go vet), Docker (trivy config), GHA (actionlint)
r_multi="$sandbox/multi-stack"
make_repo "$r_multi"
mkdir -p "$r_multi/node_modules/.bin" "$r_multi/.github/workflows" "$sandbox/bin-multi"
echo '{"name":"ts"}' >"$r_multi/package.json"
echo '22' >"$r_multi/.nvmrc"
echo '{}' >"$r_multi/tsconfig.json"
echo 'module demo' >"$r_multi/go.mod"
echo 'FROM scratch' >"$r_multi/Dockerfile"
echo 'on: push' >"$r_multi/.github/workflows/ci.yml"
for tool in go trivy actionlint; do
  printf '#!/bin/sh\necho "%s $*" >>"$SANDBOX_LOG"\nexit 0\n' "$tool" >"$sandbox/bin-multi/$tool"
  chmod +x "$sandbox/bin-multi/$tool"
done
printf '#!/bin/sh\necho "tsc $*" >>"$SANDBOX_LOG"\nexit 0\n' >"$r_multi/node_modules/.bin/tsc"
chmod +x "$r_multi/node_modules/.bin/tsc"
mlog="$sandbox/multi.log"
: >"$mlog"
PATH="$sandbox/bin-multi:$PATH" SANDBOX_LOG="$mlog" ATLAS_QUALITY_STAMP_DIR="$stamps" \
  "$root/bin/atlas" publish-gate "$r_multi" --visibility private --skip-prek --deep >/dev/null 2>&1
check "stack sweep runs tsc --noEmit" "yes" "$(grep -q '^tsc --noEmit$' "$mlog" && echo yes || echo no)"
check "stack sweep runs go vet" "yes" "$(grep -q '^go vet \./\.\.\.$' "$mlog" && echo yes || echo no)"
check "stack sweep runs trivy config on Dockerfile" "yes" "$(grep -q '^trivy config ' "$mlog" && echo yes || echo no)"
check "stack sweep runs actionlint on workflows" "yes" "$(grep -q '^actionlint ' "$mlog" && echo yes || echo no)"

# 8. Visibility: gh live beats the snapshot; the snapshot answers when gh fails; neither = public
r_vis="$sandbox/vis"
make_repo "$r_vis"
git -C "$r_vis" remote add origin https://github.com/acme/site.example.git
mkdir -p "$sandbox/bin-gh"
printf '#!/bin/sh\n[ -n "$GH_PRIVATE" ] || exit 1\necho "$GH_PRIVATE"\n' >"$sandbox/bin-gh/gh"
# githubgraph stub (called as: --db <db> posture <owner/repo> --json), so the suite needs no install
cat >"$sandbox/bin-gh/githubgraph" <<'STUB'
#!/bin/sh
v="$(sqlite3 "$2" "SELECT visibility FROM repo_posture WHERE repo='$4'")"
[ -n "$v" ] && echo "{\"visibility\":\"$v\"}"
STUB
chmod +x "$sandbox/bin-gh/gh" "$sandbox/bin-gh/githubgraph"
vis_db="$sandbox/vis.db"
sqlite3 "$vis_db" "CREATE TABLE snapshots (id INTEGER PRIMARY KEY AUTOINCREMENT, taken_at TEXT NOT NULL, viewer TEXT NOT NULL);
CREATE TABLE repo_posture (snapshot_id INTEGER NOT NULL, repo TEXT NOT NULL, visibility TEXT NOT NULL, archived INTEGER NOT NULL, fork INTEGER NOT NULL, default_branch TEXT, branch_protected INTEGER, secure_enabled INTEGER, secure_total INTEGER, secure_json TEXT, code_scanning_open INT, dependabot_open INT, PRIMARY KEY (snapshot_id, repo));
INSERT INTO snapshots (id, taken_at, viewer) VALUES (1, '2026-01-01T00:00:00Z', 'acme');
INSERT INTO repo_posture (snapshot_id, repo, visibility, archived, fork, default_branch, branch_protected) VALUES (1, 'acme/site.example', 'private', 0, 0, 'main', 0);"
vis_of() { # <gh isPrivate answer, empty = gh fails> <db>
  PATH="$sandbox/bin-gh:$PATH" GH_PRIVATE="$1" ATLAS_GITHUB_DB="$2" ATLAS_QUALITY_STAMP_DIR="$stamps" \
    "$root/bin/atlas" publish-gate "$r_vis" --skip-prek 2>/dev/null | sed -nE 's/.*visibility=([a-z]+).*/\1/p' || true
}
check "stale private snapshot: gh says public" "public" "$(vis_of false "$vis_db")"
check "gh says private" "private" "$(vis_of true "$sandbox/none.db")"
check "gh fails: snapshot answers" "private" "$(vis_of '' "$vis_db")"
check "gh fails, no snapshot: public" "public" "$(vis_of '' "$sandbox/none.db")"

(( fails == 0 )) || { echo "FAILED: $fails"; exit 1; }
echo "ALL OK"
