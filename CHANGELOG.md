# Changelog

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
