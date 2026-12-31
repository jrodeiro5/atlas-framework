#!/bin/bash
# pre-push-chain-test.sh — hooks/pre-push chains repo-local .git/hooks/pre-push
# preserving args and stdin refs, in both main checkouts and linked worktrees.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
sandbox="$(mktemp -d)"
trap 'rc=$?; rm -rf "$sandbox" || true; exit $rc' EXIT

repo="$sandbox/repo"
wt="$sandbox/wt-linked"
mkdir -p "$repo"
git -C "$repo" init -q
git -C "$repo" config user.email t@t
git -C "$repo" config user.name t
echo hi >"$repo/README.md"
git -C "$repo" add README.md
git -C "$repo" commit -qm init

cat >"$repo/.git/hooks/pre-push" <<'HOOK'
#!/bin/sh
printf 'args=%s\n' "$*" >"$HOOK_OUT"
cat >>"$HOOK_OUT"
[ "${FAIL_LOCAL:-0}" = "1" ] && exit 1
exit 0
HOOK
chmod +x "$repo/.git/hooks/pre-push"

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

out1="$sandbox/out1"
( cd "$repo" && HOOK_OUT="$out1" "$root/hooks/pre-push" origin https://example.invalid/r.git <<< "refs/heads/main 1111 refs/heads/main 2222" )
check "main checkout: local pre-push received args" \
  "args=origin https://example.invalid/r.git" "$(head -1 "$out1")"
check "main checkout: local pre-push received stdin refs" \
  "refs/heads/main 1111 refs/heads/main 2222" "$(tail -1 "$out1")"

rc=0
( cd "$repo" && HOOK_OUT="$sandbox/out2" FAIL_LOCAL=1 "$root/hooks/pre-push" origin https://example.invalid/r.git <<< "refs/heads/main 1111 refs/heads/main 2222" ) || rc=$?
check "failing local pre-push exits non-zero" "1" "$rc"

git -C "$repo" worktree add -q -b feat/wt "$wt"
out3="$sandbox/out3"
( cd "$wt" && HOOK_OUT="$out3" "$root/hooks/pre-push" origin https://example.invalid/r.git <<< "refs/heads/feat/wt 3333 refs/heads/feat/wt 4444" )
check "linked worktree: local pre-push received stdin refs" \
  "refs/heads/feat/wt 3333 refs/heads/feat/wt 4444" "$(tail -1 "$out3")"

# PR-only repos: main is refused, branches and the explicit override pass with stdin intact
printf 'acme/site.example\n' >"$sandbox/pr-only"
push_to() { # <repo> <remote ref> <allow> [list]
  local rc=0; rm -f "$sandbox/out4"
  ( cd "$repo" && ATLAS_PR_ONLY_REPOS="${4:-$sandbox/pr-only}" ATLAS_ALLOW_MAIN_PUSH="$3" HOOK_OUT="$sandbox/out4" \
    "$root/hooks/pre-push" origin "$1" <<< "refs/heads/x 7777 $2 8888" 2>/dev/null ) || rc=$?
  printf '%s %s' "$rc" "$(tail -1 "$sandbox/out4" 2>/dev/null || true)"
}
site=https://github.com/acme/site.example.git
main="0 refs/heads/x 7777 refs/heads/main 8888"
check "PR-only repo: push to main blocked" "1 " "$(push_to "$site" refs/heads/main 0)"
check "PR-only repo: push to master blocked over ssh" "1 " "$(push_to git@github.com:acme/site.example.git refs/heads/master 0)"
check "PR-only repo: push to main blocked over ssh port 443" "1 " "$(push_to ssh://git@ssh.github.com:443/acme/site.example.git refs/heads/main 0)"
( cd "$repo" && ATLAS_PR_ONLY_REPOS="$sandbox/pr-only" HOOK_OUT="$sandbox/out5" "$root/hooks/pre-push" origin "$site" </dev/null )
check "PR-only repo: empty stdin stays empty" "1" "$(wc -l <"$sandbox/out5" | tr -d ' ')"
check "PR-only repo: branch push passes" "0 refs/heads/x 7777 refs/heads/feat 8888" "$(push_to "$site" refs/heads/feat 0)"
check "PR-only repo: override passes" "$main" "$(push_to "$site" refs/heads/main 1)"
check "unlisted repo: push to main passes" "$main" "$(push_to https://github.com/acme/demo.git refs/heads/main 0)"
check "no list file: push to main passes" "$main" "$(push_to "$site" refs/heads/main 0 "$sandbox/none")"

# Entire checkpoints only reach repos known to be private; deleting them always passes
mkdir "$sandbox/bin"
printf '#!/bin/sh\ncase "$*" in *acme/priv*) echo true ;; *acme/pub*) echo false ;; *) exit 1 ;; esac\n' >"$sandbox/bin/gh"
chmod +x "$sandbox/bin/gh"
push_line() { # <repo> <ref line> [url]
  local rc=0
  ( cd "$repo" && PATH="$sandbox/bin:$PATH" ATLAS_GITHUB_DB="$sandbox/none" ATLAS_PR_ONLY_REPOS="$sandbox/none" HOOK_OUT="$sandbox/out6" \
    "$root/hooks/pre-push" origin "${3:-https://github.com/acme/$1.git}" <<<"$2" 2>/dev/null ) || rc=$?
  echo "$rc"
}
z=0000000000000000000000000000000000000000
ck=refs/entire/checkpoints/aa/x
check "public repo: Entire checkpoint blocked" "1" "$(push_line pub "$ck 7777 $ck $z")"
check "public repo: entire/ branch blocked" "1" "$(push_line pub "refs/heads/entire/x 7777 refs/heads/entire/x $z")"
check "public repo: checkpoint under another name blocked" "1" "$(push_line pub "$ck 7777 refs/heads/x $z")"
check "unknown visibility: Entire checkpoint blocked" "1" "$(push_line other "$ck 7777 $ck $z")"
check "trailing slash: Entire checkpoint blocked" "1" "$(push_line pub "$ck 7777 $ck $z" https://github.com/acme/pub.git/)"
check "uppercase host: Entire checkpoint blocked" "1" "$(push_line pub "$ck 7777 $ck $z" https://GITHUB.COM/acme/pub.git)"
check "public repo: refs/entire/ inside a branch name passes" "0" "$(push_line pub "refs/heads/feature/refs/entire/x 7777 refs/heads/feature/refs/entire/x $z")"
check "public repo: deleting a checkpoint passes" "0" "$(push_line pub "(delete) $z $ck 7777")"
check "public repo: normal branch passes" "0" "$(push_line pub "refs/heads/x 7777 refs/heads/x $z")"
check "private repo: Entire checkpoint passes" "0" "$(push_line priv "$ck 7777 $ck $z")"

# gh fails and the snapshot says private: --live must not trust it
printf '#!/bin/sh\necho \047{"visibility":"private"}\047\n' >"$sandbox/bin/githubgraph"; chmod +x "$sandbox/bin/githubgraph"; : >"$sandbox/db"
vis() { PATH="$sandbox/bin:$PATH" ATLAS_GITHUB_DB="$sandbox/db" "$root/scripts/atlas-visibility.sh" "$@"; }
check "snapshot fallback without --live" "private" "$(vis acme/other)"
check "--live ignores the snapshot" "public" "$(vis --live acme/other)"

(( fails == 0 )) || { echo "FAILED: $fails"; exit 1; }
echo "ALL OK"
