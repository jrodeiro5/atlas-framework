#!/bin/bash
# atlas-pointer-test.sh — the pointer must never delete prose it did not write.
#
# The awk that swaps the block sets skip=1 at <!-- atlas:start --> and only clears
# it at <!-- atlas:end -->. Against a file missing the end marker that is a silent
# truncation to EOF. Not hypothetical: atlas's own CLAUDE.md was committed on
# 2026-08-16 carrying one start and two ends (fallout of the AGENTS.md symlink
# tear), and the pointer rewrote it into a clean block followed by an orphaned
# half-sentence tail. Checks 3-5 are the guard; 1-2 pin the happy paths.
set -uo pipefail
root="$(cd "$(dirname "$(realpath "${BASH_SOURCE[0]}")")/.." && pwd)"
pointer="$root/scripts/atlas-pointer.sh"

tmp="$(mktemp -d)"
trap 'rc=$?; rm -rf "$tmp" || true; exit $rc' EXIT
# gh stub: $VIS is what GitHub answers; "down" = gh fails. No snapshot either.
mkdir -p "$tmp/bin"
printf '#!/bin/bash\ncase "${VIS:-private}" in private) echo true ;; public) echo false ;; *) exit 1 ;; esac\n' >"$tmp/bin/gh"
chmod +x "$tmp/bin/gh"
export PATH="$tmp/bin:$PATH" ATLAS_GITHUB_DB="$tmp/none.db"
fails=0
pass() { printf '  ok   %s\n' "$*"; }
fail() { printf '  FAIL %s\n' "$*"; fails=$((fails + 1)); }

# a repo whose CLAUDE.md is exactly $1
mkrepo() {
  local d="$tmp/$1"; mkdir -p "$d"; shift
  printf '%s' "$1" > "$d/CLAUDE.md"
  printf '%s' "$d"
}

# --- 1. no block yet → appended, surrounding prose untouched -----------------
r="$(mkrepo append $'# Repo\n\nkeep me\n')"
if "$pointer" "$r" >/dev/null 2>&1 \
   && grep -q '<!-- atlas:start -->' "$r/CLAUDE.md" \
   && grep -q '<!-- atlas:end -->' "$r/CLAUDE.md" \
   && grep -q '^keep me$' "$r/CLAUDE.md"; then
  pass "no block: appends one clean pair and keeps existing prose"
else
  fail "no block: append path damaged the file"
fi

# --- 2. clean pair → replaced in place, idempotent ---------------------------
# Second run must leave the file byte-identical, or every cascade dirties the
# repo it just refreshed.
before="$(md5 -q "$r/CLAUDE.md")"
"$pointer" "$r" >/dev/null 2>&1
if [[ "$(md5 -q "$r/CLAUDE.md")" == "$before" ]]; then
  pass "clean pair: re-running is byte-identical (idempotent)"
else
  fail "clean pair: re-run changed the file"
fi

# --- 3. start with no end → refuse, change nothing ---------------------------
# This is the truncation case. The tail below is what a silent awk run eats.
torn=$'# Repo\n\n<!-- atlas:start -->\nold block\n\nIMPORTANT TAIL PROSE\n'
r="$(mkrepo torn "$torn")"
md5_before="$(md5 -q "$r/CLAUDE.md")"
"$pointer" "$r" >/dev/null 2>&1
rc=$?
if (( rc != 0 )) && [[ "$(md5 -q "$r/CLAUDE.md")" == "$md5_before" ]]; then
  pass "start without end: refuses and leaves the file untouched"
else
  fail "start without end: rc=$rc, tail prose present=$(grep -c 'IMPORTANT TAIL PROSE' "$r/CLAUDE.md")"
fi

# --- 4. one start, two ends → refuse (atlas's own real damage) ---------------
dup=$'# Repo\n\n<!-- atlas:start -->\nblock\n<!-- atlas:end -->\northaned half-sentence\n<!-- atlas:end -->\n'
r="$(mkrepo dup "$dup")"
md5_before="$(md5 -q "$r/CLAUDE.md")"
"$pointer" "$r" >/dev/null 2>&1
rc=$?
if (( rc != 0 )) && [[ "$(md5 -q "$r/CLAUDE.md")" == "$md5_before" ]]; then
  pass "duplicate end marker: refuses and leaves the file untouched"
else
  fail "duplicate end marker: rc=$rc, file was rewritten"
fi

# --- 5. end with no start → refuse ------------------------------------------
# The append path would happily add a second end here, compounding the damage.
stray=$'# Repo\n\nprose\n<!-- atlas:end -->\n'
r="$(mkrepo stray "$stray")"
md5_before="$(md5 -q "$r/CLAUDE.md")"
"$pointer" "$r" >/dev/null 2>&1
rc=$?
if (( rc != 0 )) && [[ "$(md5 -q "$r/CLAUDE.md")" == "$md5_before" ]]; then
  pass "stray end marker: refuses and leaves the file untouched"
else
  fail "stray end marker: rc=$rc, file was rewritten"
fi

# --- 6. no CLAUDE.md at all → creates one plus the AGENTS.md symlink ----------
r="$tmp/fresh"; mkdir -p "$r"
"$pointer" "$r" >/dev/null 2>&1
if [[ -f "$r/CLAUDE.md" ]] && grep -q '<!-- atlas:start -->' "$r/CLAUDE.md" \
   && [[ -L "$r/AGENTS.md" && "$(readlink "$r/AGENTS.md")" == CLAUDE.md ]]; then
  pass "bare repo: creates CLAUDE.md and the AGENTS.md symlink"
else
  fail "bare repo: scaffold incomplete"
fi

# --- 7. the inode survives, so an AGENTS.md symlink stays wired --------------
# atlas-pointer writes with `cat >` for exactly this reason; an mv would swap the
# inode and quietly orphan every hardlink and symlink pointing at the old one.
ino_before="$(stat -f %i "$r/CLAUDE.md")"
"$pointer" "$r" >/dev/null 2>&1
if [[ "$(stat -f %i "$r/CLAUDE.md")" == "$ino_before" ]]; then
  pass "rewrite preserves the CLAUDE.md inode"
else
  fail "rewrite replaced the inode — AGENTS.md symlinks would break"
fi

# --- 8. a lossless AGENTS.md is adopted even when the tree is dirty ----------
# A tracked, modified, lossless copy of CLAUDE.md: requiring a clean tree left
# those repos divergent forever (2026-09-18: 21 of 34). Losing content still refuses.
r="$tmp/dirty"; mkdir -p "$r"
"$pointer" "$r" >/dev/null 2>&1
git -C "$r" init -q
printf '# extra agent note\n' > "$r/AGENTS.md"
git -C "$r" add -A
git -C "$r" -c user.email=t@t -c user.name=t commit -qm init
rm -f "$r/AGENTS.md" && cp "$r/CLAUDE.md" "$r/AGENTS.md"   # lossless copy
git -C "$r" add -A && git -C "$r" -c user.email=t@t -c user.name=t commit -qm copy
printf '\nhand-written only in AGENTS.md\n' >> "$r/AGENTS.md"
"$pointer" "$r" >/dev/null 2>&1
if [[ -L "$r/AGENTS.md" ]]; then
  fail "dirty lossless: adopted despite the unique line it now carries"
else
  pass "dirty lossless: unique line still refuses the conversion"
fi
sed -i '' '$d' "$r/AGENTS.md"
"$pointer" "$r" >/dev/null 2>&1
if [[ -L "$r/AGENTS.md" && "$(readlink "$r/AGENTS.md")" == CLAUDE.md ]]; then
  pass "dirty lossless: adopted once nothing is unique"
else
  fail "dirty lossless: a modified tracked copy was not adopted"
fi

# --- 9. inverted convention: CLAUDE.md -> AGENTS.md is left alone -------------
# Both paths then read the same bytes, so a loss check alone says "adopt", and
# adopting points AGENTS.md back at CLAUDE.md: a symlink loop (one repo,
# 2026-09-18, "too many levels of symbolic links").
r="$tmp/inverted"; mkdir -p "$r"
printf '# agents\n\nReal content.\n' > "$r/AGENTS.md"
ln -s AGENTS.md "$r/CLAUDE.md"
git -C "$r" init -q && git -C "$r" add -A
git -C "$r" -c user.email=t@t -c user.name=t commit -qm init
"$pointer" "$r" >/dev/null 2>&1
if [[ ! -L "$r/AGENTS.md" ]] && [[ -r "$r/CLAUDE.md" ]] && grep -q 'Real content' "$r/CLAUDE.md"; then
  pass "inverted convention: no symlink loop created"
else
  fail "inverted convention: AGENTS.md was pointed back at CLAUDE.md"
fi

# --- 10. push rule: PR-only for listed repos, direct push for the rest ---------
printf 'acme/site.example\n' > "$tmp/pr-only"
for c in "https://github.com/acme/site.example.git|only takes changes through a PR" \
         "https://github.com/acme/demo.git|Bypassed rule violations"; do
  r="$tmp/push-${#c}"; mkdir -p "$r"
  git -C "$r" init -q && git -C "$r" remote add origin "${c%%|*}"
  ATLAS_PR_ONLY_REPOS="$tmp/pr-only" "$pointer" "$r" >/dev/null 2>&1
  n="$(grep -cE 'only takes changes through a PR|Bypassed rule violations' "$r/CLAUDE.md")"
  if [[ $n == 1 ]] && grep -q "${c##*|}" "$r/CLAUDE.md" && grep -qF '`gh api repos/{owner}/{repo}/commits/<sha>/check-runs' "$r/AGENTS.md"; then
    pass "push rule: ${c##*|}"
  else
    fail "push rule: wrong wording for ${c%%|*}"
  fi
done

# --- public repos: never in a tracked CLAUDE.md, a local one is excluded ---------------
ghrepo() { # <name> <CLAUDE.md text>: tracked, GitHub remote
  local d; d="$(mkrepo "$1" "$2")"
  git -C "$d" init -q && git -C "$d" remote add origin https://github.com/me/demo.git && git -C "$d" add -A
  git -C "$d" -c user.email=t@t -c user.name=t commit -qm init
  printf '%s' "$d"
}
has_block() { grep -q '<!-- atlas:start -->' "$1/CLAUDE.md"; }
r="$(ghrepo pubclean $'# Repo\n\nkeep me\n')"
VIS=public "$pointer" "$r" >/dev/null 2>&1
[[ -z "$(git -C "$r" status --porcelain)" ]] && pass "public, tracked: untouched" || fail "public, tracked: file changed"

r="$(ghrepo pubblock $'# Repo\n\nkeep me\n\n<!-- atlas:start -->\nold\n<!-- atlas:end -->\n\ntail\n')"
VIS=down "$pointer" "$r" >/dev/null 2>&1
[[ -z "$(git -C "$r" status --porcelain)" ]] && pass "gh down: file left as is" || fail "gh down: file changed"
VIS=public "$pointer" "$r" >/dev/null 2>&1
if ! has_block "$r" && grep -q '^keep me$' "$r/CLAUDE.md" && grep -q '^tail$' "$r/CLAUDE.md"; then
  pass "public, tracked: block taken out, prose kept"
else
  fail "public, tracked: block still there or prose lost"
fi

r="$tmp/publocal"; mkdir -p "$r"
git -C "$r" init -q && git -C "$r" remote add origin https://github.com/me/demo.git
VIS=public "$pointer" "$r" >/dev/null 2>&1; VIS=public "$pointer" "$r" >/dev/null 2>&1
if has_block "$r" && [[ -z "$(git -C "$r" status --porcelain)" && "$(grep -cE '^(CLAUDE|AGENTS)\.md$' "$r/.git/info/exclude")" == 2 ]]; then
  pass "public, no CLAUDE.md: written, excluded once"
else
  fail "public, no CLAUDE.md: not excluded or excluded twice"
fi

r="$tmp/pubnonl"; mkdir -p "$r"
git -C "$r" init -q && git -C "$r" remote add origin https://github.com/me/demo.git
printf 'foo' >"$r/.git/info/exclude"
VIS=public "$pointer" "$r" >/dev/null 2>&1
if git -C "$r" check-ignore -q CLAUDE.md && grep -qx foo "$r/.git/info/exclude"; then
  pass "public: exclude with no final newline keeps both patterns"
else
  fail "public: pattern glued to the last line of exclude"
fi

r="$tmp/publink"; mkdir -p "$r"
git -C "$r" init -q && git -C "$r" remote add origin https://github.com/me/demo.git
printf '# Repo\n' >"$r/AGENTS.md"; git -C "$r" add AGENTS.md
git -C "$r" -c user.email=t@t -c user.name=t commit -qm init
ln -s AGENTS.md "$r/CLAUDE.md"
VIS=public "$pointer" "$r" >/dev/null 2>&1
git -C "$r" diff --quiet && pass "public, CLAUDE.md links to tracked AGENTS.md: untouched" || fail "public: block written through the link into tracked AGENTS.md"

((fails)) && { printf '\n%d FAIL\n' "$fails"; exit 1; }
printf '\nall checks passed\n'
