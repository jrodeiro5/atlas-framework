# Entity model

Generated files under `~/wiki/atlas/` use OKF v0.3 YAML frontmatter and plain markdown links.

```text
~/dev/<category>/<repo>   (source, read-only)
  -> scripts/repo-atlas.sh + adr-fold.sh
  -> ~/wiki/atlas/repos/<slug>.md + index.md + log.md
```

## Types

| `type:` | Examples | Scanner |
|---|---|---|
| `repo` | git repos under `~/dev` | `scripts/repo-atlas.sh` |
| `agent-harness` | `claude-code`, `codex`, `opencode`, `pi` | `scripts/repo-atlas.sh` |
| `mcp` | MCP servers | `scripts/repo-atlas.sh` |
| `service` | `launchd` agents and listening ports | `scripts/service-atlas.sh` |
| `job` | external cron or CI schedules | manual or custom script in `jobs/` |

## Frontmatter

```yaml
type: repo
title: payments-api
path: ~/dev/work/payments-api
remote: git@github.com:org/payments-api.git
category: work
stack: python
last-commit: 2026-12-24
branch: main
dirty: no
```

- Relations (`part-of`, `depends-on`, `used-by`, `source`) use `[[slug]]` links.
- `scripts/adr-fold.sh` appends `## Decisions` (`docs/adr/*.md`) and `## Lessons` (`docs/lessons/*.md`) as `file://` links.
- Text below `<!-- manual -->` is kept across scans; everything above is regenerated.

## Optional OpenWiki routing (`ATLAS_OPENWIKI=1`)

| Visibility | Proxy up | Proxy down |
|---|---|---|
| Public | `$ATLAS_MODEL_PUBLIC` via `$ATLAS_LLM_URL` | `ATLAS_FALLBACK_URL/_KEY/_MODEL` if all three are set, else refused |
| Private / unknown | `$ATLAS_MODEL_PRIVATE` via `$ATLAS_LLM_URL` | refused (`~/wiki/atlas/fallback.log`) |
