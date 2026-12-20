# Changelog

## 0.2.0 — 2026-12-20

**Breaking:** OpenWiki is now opt-in. Export `ATLAS_OPENWIKI=1` where you commit
and where you run `atlas onboard` / `atlas check` to keep the old behaviour.
The nightly script opts in by itself.

Why: it is the only stage that needs an LLM, so the rest of the cascade now runs
without one out of the box.

## 0.1.0 — 2026-11-17

First public release: repo/service/harness/MCP entity scans, post-commit
cascade (GitNexus → OpenWiki → scan → qmd), visibility-routed LLM config,
`atlas check` drift gate, run ledger, local wiki viewer, launchd jobs.
