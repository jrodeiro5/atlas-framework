<div align="center">

<img src="assets/logo.svg" alt="atlas" height="112">

# atlas

**A self-documenting map of your machine for AI agents.**

Every repo, service, MCP server and accepted ADR becomes a markdown file in `~/wiki/atlas/`.<br>
Git hooks and `launchd` jobs keep it fresh; you write zero glue docs.

[![Release](https://img.shields.io/github/v/release/jrodeiro5/atlas-framework?color=0D9488)](https://github.com/jrodeiro5/atlas-framework/releases)
[![License: MIT](https://img.shields.io/badge/license-MIT-0D9488)](LICENSE)
![Platform: macOS](https://img.shields.io/badge/platform-macOS-334155)
![Stack: Bash + Python 3.11+](https://img.shields.io/badge/stack-Bash%20%2B%20Python%203.11%2B-334155)

[Quick start](#quick-start) · [What you get](#what-you-get) · [Commands](#commands) · [Publish gate](#public-vs-private-publish-gate) · [Architecture](ARCHITECTURE.md) · [Changelog](CHANGELOG.md)

<img src="assets/hero.svg" alt="Atlas maps local repos, ADRs, and GitHub posture into a searchable OKF graph and enforces public/private publish gates" width="100%">

</div>

> **Opinionated, macOS-only, zero LLM by default.** Atlas assumes repos live under
> `~/dev/<category>/<repo>`, writes generated entity docs to `~/wiki/atlas/`, and
> schedules periodic scans with `launchd`. This repo is code and design;
> `~/wiki/atlas/` is generated output.

## What you get

| | |
|---|---|
| **OKF v0.3 entity graph** | One markdown doc per repo, agent harness, MCP server and launchd service under `~/wiki/atlas/`, indexed by `qmd`. |
| **ADR & lesson folding** | Accepted ADRs (`docs/adr/*.md`) and repo lessons (`docs/lessons/*.md`) fold straight into each entity doc — no LLM, no external mining daemon. |
| **Worktree-safe git hooks** | Shared `pre-commit` (fail-closed `prek` + `gitleaks`), `pre-push` (chains repo-local hooks), and `post-commit` cascade that keeps linked worktrees strictly read-only. |
| **Repository baseline check** | Verifies the 5 tracked root files (`CLAUDE.md`, relative `AGENTS.md -> CLAUDE.md`, `README.md`, `ARCHITECTURE.md`, `.pre-commit-config.yaml`) without seeding empty placeholders. |
| **Public vs private publish gate** | `atlas publish-gate` blocks public pushes missing the baseline, leaking `$HOME` paths, or carrying `.entire/`, while keeping private repos low-friction. |
| **Local GitHub entity graph** | `atlas github` stores `gh api` + `gh secure status` snapshots in a local SQLite database for offline `audit`, `lose`, `diff` and `<50ms` posture lookups. |

## Quick start

```bash
# 1. Install
git clone https://github.com/jrodeiro5/atlas-framework ~/dev/infra/atlas
ln -s ~/dev/infra/atlas/bin/atlas ~/.local/bin/atlas

# 2. Run your first scan (no LLM required)
atlas scan
atlas status

# 3. Onboard a repo and check fleet drift
atlas onboard ~/dev/<category>/<repo>
atlas check
```

Onboarding is reversible at any time:

```bash
atlas onboard ~/dev/<category>/<repo> --undo
```

## How it fits together

```mermaid
flowchart LR
    src["Local repos & configs<br/>~/dev · docs/adr · docs/lessons"] --> scan["atlas scan<br/>OKF v0.3 entity docs"]
    gh["GitHub API + gh secure"] --> ghdb["atlas github<br/>local SQLite snapshots"]
    scan --> wiki["~/wiki/atlas/<br/>markdown graph"]
    wiki --> qmd["qmd search"]
    ghdb --> gate["atlas publish-gate<br/>public vs private rules"]
    hooks["Shared git hooks<br/>pre-commit · pre-push · cascade"] --> gate
    qmd --> agents["AI coding agents & humans"]
    gate --> agents
```

Full C4 design and invariants: [ARCHITECTURE.md](ARCHITECTURE.md) · Entity schema: [docs/entity-model.md](docs/entity-model.md).

## Commands

| Command | What it does |
|---|---|
| `atlas scan` / `atlas services` | Regenerate `~/wiki/atlas/` repo, harness, MCP and launchd entity docs (`qmd update`). |
| `atlas onboard <repo>` | Wire shared `hooksPath`, `CLAUDE.md`/`AGENTS.md` pointer, `.pre-commit-config.yaml`, and report baseline gaps. |
| `atlas check` | Read-only drift gate: wiring, freshness, markers, secret gates, entity graph, runs. Exit `1` on any FAIL. |
| `atlas publish-gate [repo]` | Pre-publish gate distinguishing public/unknown (strict) vs private (low-friction) repos. |
| `atlas github scan\|audit\|lose\|diff\|posture` | Local SQLite graph of GitHub repos, access permissions and `gh secure` posture. |
| `atlas spec list\|check\|impact` | Validate repository-owned behavior contracts (`docs/specs/*.md` + `REQUIREMENTS.md`). |
| `atlas pr-evidence [range]` | Read-only PR evidence combining `sem certify`, `ripwire --quality-delta` and `agent-strace` (Entire). |
| `atlas graph-check` / `atlas friction` | Audit OKF graph edges and recurring errors seen in `deja` sessions. |

Run `atlas help` for the full command list.

## Public vs private publish gate

`atlas publish-gate` resolves visibility from the local `github-graph.db` snapshot first (`<50ms`), falling back to `gh repo view`, and treats unknown visibility as **public** (fail-closed):

| Check | Public (or unknown) | Private |
|---|---|---|
| `prek run --all-files` (secrets + lint) | **Blocks** | **Blocks** |
| 5-file tracked repository baseline | **Blocks** | Advisory `WARN` (`--strict` blocks) |
| `.entire/` session capture | **Blocks** if present | **Blocks** unless `push_sessions: false` and `telemetry: false` |
| Local `$HOME` path in root docs | **Blocks** | — *(warns on third-party repos carrying local pointer)* |
| `gh secure` / branch protection posture | Advisory `WARN` | — |
| `ripwire . --quality-delta` | Advisory `WARN` | Advisory `WARN` |

<details>
<summary><b>Requirements &amp; optional integrations</b></summary>

Only the first four rows are required.

| Tool | Needed for |
|---|---|
| macOS + `launchd`, Python 3.11+, Bash 4+ (Homebrew) | Core scripts (`repo-atlas.sh` needs Bash 4+; hooks run on `/bin/bash` 3.2) |
| `git`, `jq` | Scans and hooks |
| [qmd](https://github.com/tobi/qmd) | Hybrid search index over `~/wiki/atlas/` |
| [gh](https://cli.github.com) | Visibility routing, CI workflows and `atlas github` |
| [gitleaks](https://github.com/gitleaks/gitleaks), [prek](https://github.com/j178/prek) | Fail-closed pre-commit secret gate |
| [gh-secure](https://github.com/GitHubSecurityLab/gh-secure) | Optional posture checks inside `atlas github scan --with-secure` |
| [Entire](https://github.com/entireio/cli) | Optional local-only session checkpoints in private repos |
| [sem](https://github.com/Ataraxy-Labs/sem), `ripwire`, `agent-strace` | Optional read-only PR evidence (`atlas pr-evidence`) |
| [OpenWiki](https://github.com/langchain-ai/openwiki) + LiteLLM proxy | Opt-in (`ATLAS_OPENWIKI=1`) narrative wiki generation |
| [deja](https://github.com/Giammarco-Ferranti/deja) | Optional `atlas friction` |

Pinned versions checked for drift: [.tool-pins/](.tool-pins).

</details>

<details>
<summary><b>Scheduled scans (launchd) &amp; optional OpenWiki LLM routing</b></summary>

### Scheduled scans

The plists under `launchd/` carry `__HOME__`/`__ATLAS__` placeholders:

```bash
for p in launchd/*.plist; do
  sed "s|__HOME__|$HOME|g; s|__ATLAS__|$PWD|g" "$p" > ~/Library/LaunchAgents/"$(basename "$p")"
  launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/"$(basename "$p")"
done
```

### Optional OpenWiki LLM routing

OpenWiki is **off by default** (`export ATLAS_OPENWIKI=1` to enable). Without it, nothing in the cascade calls an LLM.

| Variable | Default | Meaning |
|---|---|---|
| `ATLAS_LLM_URL` | `http://localhost:4000` | OpenAI-compatible proxy |
| `ATLAS_LITELLM_KEY` | — | Proxy key (export from `pass`, never literal) |
| `ATLAS_MODEL_PUBLIC` | `atlas-public` | Model for public repos |
| `ATLAS_MODEL_PRIVATE` | `atlas-private` | Local model for private repos (never falls back to cloud) |
| `ATLAS_HOST` | `hostname -s` | Host name used in service entity docs |

</details>

<details>
<summary><b>Where Atlas writes files</b></summary>

| Path | Written by | Committed? |
|---|---|---|
| `~/wiki/atlas/**` | `atlas scan`, `atlas services` | Generated output; hand-edits go below `<!-- manual -->` only |
| `<repo>/CLAUDE.md` (`<!-- atlas:start -->` block) | `atlas pointer` | Private main checkouts only (never linked worktrees); text outside markers untouched |
| `~/.local/share/atlas/github-graph.db` | `atlas github scan` | Local SQLite only, never committed |
| `~/.local/state/atlas/runs/` | Every run | JSON run ledger, never committed |

</details>

## Principles

1. **Crawl, don't register:** scanners discover entities; humans only annotate exceptions below `<!-- manual -->`.
2. **Frontmatter is the graph:** YAML frontmatter + plain markdown links. One entity per file, stable slug = node ID.
3. **Read fewer pages, not shorter ones:** concise facts and lists beat sprawling prose.
4. **Never mutate active feature branches:** linked worktrees stay read-only during cascades.

## Tests

```bash
test/run-tests.sh   # stubbed tools, fake $HOME, no network, no LLM
```

## License

MIT — see [LICENSE](LICENSE). Third-party tools keep their own licenses: [THIRD_PARTY.md](THIRD_PARTY.md).
