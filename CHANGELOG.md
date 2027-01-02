# Changelog

## Unreleased

- `atlas assets-check [--json] [dev_root]`: fails when a repo skill, subagent or MCP server repeats a global one (unless symlinked or listed in `docs/assets.tsv`), notes stale subagents (dead path references, unused in 60 days, untracked, pinned models, cross-harness drift) and notes frontend repos missing UI subagents (`accessibility-tester`, `ux-microcopy-reviewer`). Wired into `atlas check`.
- `atlas onboard` suggests scaffolding UI subagents (`accessibility-tester`, `ux-microcopy-reviewer`) for detected frontend repos.

## 0.7.1 — 2027-01-01

- `atlas github scan --help` no longer moves a database written by an older atlas.
- Reading such a database before the first scan (`atlas github diff` failed with
  `no such column: partial`) now also says to run `atlas github scan`.
- The test suite passes on a machine without GitHubGraph installed.
- README lists `uv` as a requirement.

## 0.7.0 — 2026-12-31

- **Breaking:** `atlas github` now runs [GitHubGraph](https://github.com/jrodeiro5/githubgraph)
  instead of a built-in copy of it. Install it once:
  `uv tool install 'githubgraph>=0.6.0'`. Without it `atlas github` exits 127 with that hint.
- The database stays at `~/.local/share/atlas/github-graph.db`. One written by an
  older atlas is moved to `github-graph.db.pre-githubgraph` on the first scan,
  so `atlas github diff` has no history before it.
- `atlas github audit` reports more (missing gh-secure controls, organization
  settings, apps with write access to every repo), and `impact`, `copies`,
  `hosts`, `stale`, `people` and `map` are available.

## 0.6.1 — 2026-12-31

- **Public repos:** `atlas pointer` no longer writes its block into a tracked
  `CLAUDE.md` of a public repo, and takes out one that is there. An untracked
  `CLAUDE.md` still gets the block and is added to `.git/info/exclude`. When
  `gh` cannot tell the visibility, the file is left as is. `atlas check` and
  `atlas publish-gate` accept both shapes.
- **Archived repos:** `atlas check` skips repos archived on GitHub, read from
  the last `atlas github scan`. They are read-only, so their gaps cannot be fixed.
- **`atlas github`:** an organization you administer counts as your own.
  `ADMIN` on a single repo of someone else's organization still counts as
  third party.
- **Retired tools:** `atlas check` finds an `almanac/` folder deleted on disk
  but still in the index or on the default branch.
- **Fixed:** commits in a linked worktree failed when `.pre-commit-config.yaml`
  was untracked. The hook now reads the one in the main checkout.
- **Fixed:** `atlas onboard` reads `.entire/settings.local.json` when it is the
  only Entire settings file.

## 0.6.0 — 2026-12-28

**Breaking:** OpenWiki and its claims checks are removed, along with the
`ATLAS_OPENWIKI`, `ATLAS_LLM_URL`, `ATLAS_LITELLM_KEY`, `ATLAS_MODEL_*` and
`ATLAS_FALLBACK_*` variables. Atlas makes no LLM calls now. Existing
`openwiki/` folders are left alone, but Atlas no longer updates or lists them.
If you scheduled `atlas-openwiki-nightly.sh`, remove that job.

- **Secret scan:** `atlas onboard` seeds a `betterleaks` hook instead of
  `gitleaks`. Existing `gitleaks` configs still pass `atlas check`.
- **Entire checkpoints:** `hooks/pre-push` refuses to push them to a GitHub
  repo unless `gh` confirms it is private right now. Deleting them always passes.
- **Hooks:** repo-local `post-checkout` and `post-merge` hooks run again in
  onboarded repos. The shared hooks path used to hide them.
- **`atlas publish-gate`:** lints `DESIGN.md` on every run and prints the
  findings. Errors now fail the gate; warnings do not.
- **`atlas check`:** expects the qmd collection `repo-adr` (ADRs and lessons)
  instead of `repo-almanac`, retired in 0.3.0.
- **Fixed:** `atlas publish-gate` asks GitHub for the repo's visibility first and
  uses the local snapshot only when `gh` fails. A repo made public after the
  last `atlas github scan` was checked with the private rules.

## 0.5.0 — 2026-12-26

**Breaking:** `atlas friction` and `atlas prompt-context` are removed. If you
wired `atlas prompt-context` as a `UserPromptSubmit` hook, delete that hook
before updating: an unknown command exits 2, which makes Claude Code block the
prompt.

- **PR-only repos:** `hooks/pre-push` refuses direct pushes to `main` or
  `master` in the repos listed in `~/.config/atlas/pr-only-repos`. Off until
  you create that file. `ATLAS_ALLOW_MAIN_PUSH=1` lets one push through.
- **`atlas pointer`:** the `CLAUDE.md` block now tells agents to check the
  commit's CI after a push, and to open a PR in PR-only repos.
- **`atlas scan`:** fetches GitHub Actions status 8 repos at a time. On a
  machine where those calls took 53 s of a 66 s scan, it now takes 22 s.
- **Fixed:** the `CLAUDE.md` block no longer describes `almanac/`, retired in
  0.3.0.

## 0.4.0 — 2026-12-25

- **`atlas adr`:** lists `docs/adr/` by status (`active`, `superseded`,
  `proposed`, `retired`, `all`, with `--json`). `atlas adr check` flags
  unknown statuses and broken "superseded by" links.
- **Stack linters in `atlas publish-gate`:** runs the linters you have installed
  for the repo's stack (Python, Node/TypeScript, Go, Docker, GitHub Actions,
  shell, `DESIGN.md`). Findings are warnings. Runs at most every 12 hours per
  repo; `--deep` forces it.
- **Onboarding:** `entire enable` can no longer overwrite the shared git hooks,
  and the Entire checkpoint push policy is set to `manual`.
- **Onboarding:** no more version drift warnings for GitNexus and CodeAlmanac,
  retired in 0.3.0. Only OpenWiki keeps a pin.
- **`atlas check`:** reports leftover `almanac/` folders.

## 0.3.0 — 2026-12-24

**Breaking:** GitNexus and CodeAlmanac are retired from `atlas onboard` and the
post-commit cascade. Repository decisions now fold directly from accepted ADRs
(`docs/adr/*.md`) and lessons (`docs/lessons/*.md`) via `scripts/adr-fold.sh`.

- **Linked-worktree safety:** `atlas-cascade.sh` detects linked worktrees via
  absolute `git-dir != git-common-dir`, resolves canonical repo identity, and
  keeps linked worktrees read-only (no `CLAUDE.md` rewrites, OpenWiki writes,
  or auto-commits on feature branches); `atlas-pointer.sh` also resolves
  canonical repo names from `git-common-dir`.
- **Fail-closed hooks & pre-push chaining:** `hooks/pre-commit` fails closed
  when `.pre-commit-config.yaml` or `prek` is missing; `hooks/pre-push` chains
  repo-local `.git/hooks/pre-push` via `--git-common-dir` preserving arguments
  and ref stdin.
- **Repository baseline check:** `scripts/atlas-baseline-check.sh` validates
  the 5 tracked root files (`CLAUDE.md`, relative `AGENTS.md -> CLAUDE.md`,
  `README.md`, `ARCHITECTURE.md`, `.pre-commit-config.yaml`), integrated into
  `atlas onboard`.
- **Public vs private publish gate (`atlas publish-gate`):** fail-closed
  pre-publish check enforcing stricter rules on public/unknown repos (5-file
  tracked baseline, no `.entire/`, no `$HOME` leaks) while keeping private
  baseline checks advisory and verifying local-only Entire settings.
- **Local GitHub entity graph (`atlas github`):** SQLite-backed `scan`,
  `audit`, `lose`, `diff`, and fast local `posture` lookups using `gh api`
  GraphQL and optional `gh secure status` (zero servers).
- **Behavior specs & PR evidence:** `atlas spec list|check|impact` for
  repository-owned behavior contracts (`docs/specs/*.md`), `atlas pr-evidence`
  combining non-overlapping `sem certify` + `ripwire --quality-delta` +
  `agent-strace`, and `scripts/atlas-retired-check.sh`.

## 0.2.0 — 2026-12-20

**Breaking:** OpenWiki is now opt-in. Export `ATLAS_OPENWIKI=1` where you commit
and where you run `atlas onboard` / `atlas check` to keep the old behaviour.
The nightly script opts in by itself.

Why: it is the only stage that needs an LLM, so the rest of the cascade now runs
without one out of the box.

- **OKF v0.3 conformance:** bundle upgraded to `okf_version: "0.3"`; relative
  links fixed in `services/index.md`; `almanac-fold.sh` emits `file://` URIs
  (resolved by `atlas-site.py`, recognized as external by `okf validate`).
- **Cleaner entity docs:** `repo-atlas.sh` skips indented HTML tags when lifting
  README descriptions and only freezes `manual-reviewed` when hand-written notes
  exist below `<!-- manual -->`; `almanac-fold.sh` skips `README.md`,
  `Superseded`, and `Historical` entries.
- **LLM call log:** `litellm-tag-inject.cjs` appends one JSONL line per call
  attempt (OTel GenAI field names, failures included) to
  `~/.local/state/atlas/llm-calls.jsonl` (`ATLAS_LLM_LOG` overrides), and tags
  proxy calls with `job:` and `run:<run_id>`; the cascade and `atlas-run-state.sh`
  export `ATLAS_RUN_ID` so the log and SpendLogs join to the run ledger.
- **Entire capture that actually captures:** `atlas onboard` always wires
  claude-code and refreshes outdated agent hooks with `entire agent add --force`,
  restoring the git hooks it rewrites; `atlas check` fails when an enabled repo
  lacks claude-code or has outdated hooks.
- **`mkdir` seeds no CLAUDE.md inside any git repo**, with or without a root
  CLAUDE.md.

## 0.1.0 — 2026-11-17

First public release: repo/service/harness/MCP entity scans, post-commit
cascade (GitNexus → OpenWiki → scan → qmd), visibility-routed LLM config,
`atlas check` drift gate, run ledger, local wiki viewer, launchd jobs.
