<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/logo-dark.svg">
  <img src="assets/logo-light.svg" alt="Atlas" height="108">
</picture>

**A local map of your machine for AI agents.**

Scans your repos, decisions and services into markdown files under `~/wiki/atlas/`.<br>
Git hooks and `launchd` keep them up to date with no LLM calls.

[![Release](https://img.shields.io/github/v/release/jrodeiro5/atlas-framework?color=0D9488)](https://github.com/jrodeiro5/atlas-framework/releases)
[![License: MIT](https://img.shields.io/badge/license-MIT-0D9488)](LICENSE)
![Platform: macOS](https://img.shields.io/badge/platform-macOS-0D9488)
![Stack: Bash + Python 3.11+](https://img.shields.io/badge/stack-Bash%20%2B%20Python%203.11%2B-0D9488)

[Quick start](#quick-start) · [What you get](#what-you-get) · [CLI](#cli-reference) · [Publish gate](#publish-gate) · [Architecture](ARCHITECTURE.md) · [Changelog](CHANGELOG.md)

<img src="assets/hero.svg" alt="Atlas maps local repos, decisions, GitHub posture and publish hooks into markdown entity files" width="100%">

</div>

## Demo

Running `atlas scan` and `atlas publish-gate` on a local workspace:

![atlas scan mapping two repos, showing payments-api.md and running publish-gate](assets/demo.gif)

## What you get

| | |
|---|---|
| **Wiki files** | One markdown doc per repo and service in `~/wiki/atlas/`, searched with `qmd`. |
| **ADRs & lessons** | Links your `docs/adr/` and `docs/lessons/` files from each repo page. |
| **Git hooks** | Runs `prek` on commit, chains local `pre-push`, `post-checkout` and `post-merge` hooks, ignores linked worktrees. Can refuse direct pushes to `main` in repos you list. Blocks Entire checkpoints from reaching public GitHub repos. |
| **Publish gate** | Catches missing root files, `$HOME` paths or `.entire/` before a public push. |
| **GitHub DB** | Stores `gh api` and `gh secure` snapshots in local SQLite for offline checks. Also a standalone tool: [GitHubGraph](https://github.com/jrodeiro5/githubgraph). |

## Quick start

```bash
# Requires macOS, Homebrew Bash 4+, Python 3.11+, git, jq, qmd, uv and githubgraph
uv tool install 'githubgraph>=0.6.0'
git clone https://github.com/jrodeiro5/atlas-framework ~/dev/infra/atlas
ln -s ~/dev/infra/atlas/bin/atlas ~/.local/bin/atlas

# Scan ~/dev/<category>/<repo> into ~/wiki/atlas/
atlas scan
atlas status

# Onboard a repo and check for drift
atlas onboard ~/dev/<category>/<repo>
atlas check
```

Undo onboarding at any time:

```bash
atlas onboard ~/dev/<category>/<repo> --undo
```

## How it fits together

```mermaid
flowchart LR
    src["Local repos & configs<br/>~/dev · docs/adr · docs/lessons"] --> scan["atlas scan<br/>markdown entities"]
    gh["GitHub API + gh secure"] --> ghdb["atlas github<br/>SQLite snapshots"]
    scan --> wiki["~/wiki/atlas/<br/>entity files"]
    wiki --> qmd["qmd search"]
    ghdb --> gate["atlas publish-gate<br/>public vs private checks"]
    hooks["Shared git hooks<br/>pre-commit · pre-push · cascade"] --> gate
    qmd --> agents["Agents & humans"]
    gate --> agents
```

See [ARCHITECTURE.md](ARCHITECTURE.md) and [docs/entity-model.md](docs/entity-model.md).
For the reasoning behind it, read [the article](https://javierrodeiro.com/blog/machine-map-for-ai-coding-agents/).

## CLI reference

```bash
# Scanning & status
atlas scan                                 # rebuild ~/wiki/atlas/ from ~/dev and reindex qmd
atlas services                             # scan launchd jobs and listening ports
atlas status                               # print entity counts
atlas check                                # drift check: hooks, markers, secret gates, links

# Onboarding & repo wiring
atlas onboard <repo>                       # set hooksPath, CLAUDE.md block, pre-commit config
atlas onboard <repo> --undo                # revert onboarding changes
atlas pointer <repo>                       # refresh the atlas block in CLAUDE.md
atlas cascade <repo>                       # run the post-commit refresh chain manually

# Publishing & GitHub posture
atlas publish-gate [repo]                  # run public/private pre-publish checks
atlas github scan [--with-secure]          # snapshot GitHub repos, rulesets and alerts to SQLite
atlas github audit                         # list public/third-party security gaps
atlas github posture <owner/repo>          # print cached visibility, ruleset and gh-secure score
atlas github lose <account>                # list repos affected if an account is compromised
atlas github diff                          # compare the last two GitHub snapshots

# Specs, PR evidence & graph checks
atlas spec list|check|impact [paths...]    # check docs/specs/*.md contracts
atlas adr active|superseded|all [repo]     # list docs/adr/ by status, no search ranking involved
atlas adr check [repo]                     # flag unknown statuses and broken "superseded by" links
atlas pr-evidence [range]                  # run sem certify, ripwire quality-delta, agent-strace
atlas graph-check [--strict]               # check broken links and orphan entity docs
```

Run `atlas help` for all options.

## PR-only repos

For repos where a push to `main` deploys production, list them one `owner/repo` per line in
`~/.config/atlas/pr-only-repos` (or the file in `$ATLAS_PR_ONLY_REPOS`). No file, no guard.

```bash
mkdir -p ~/.config/atlas && echo "acme/website" >> ~/.config/atlas/pr-only-repos
ATLAS_ALLOW_MAIN_PUSH=1 git push           # let one push through
```

`hooks/pre-push` then refuses pushes to `main` or `master` there, and `atlas pointer` tells agents to open a PR.
It is a local guard: `git push --no-verify` skips it, so keep branch protection on GitHub.

## Publish gate

```bash
atlas publish-gate .                       # asks gh for visibility, then github-graph.db
atlas publish-gate . --visibility public   # force public rules
atlas publish-gate . --deep                # run the stack linters now, not every 12 h
```

| Check | Public / unknown | Private |
|---|---|---|
| `prek run --all-files` | fail | fail |
| 5 root files (`CLAUDE.md`, `AGENTS.md`, `README.md`, `ARCHITECTURE.md`, `.pre-commit-config.yaml`) | fail | warn |
| `.entire/` | fail | fail when push or telemetry is on |
| `$HOME` in root docs | fail | warn (third-party) |
| `gh secure` & alerts | warn | skip |
| `ripwire --quality-delta` | warn | warn |
| `DESIGN.md` lint errors, if `design.md` is installed (warnings only warn) | fail | fail |
| Stack linters you have installed (`ruff`, `bandit`, `tsc`, `go vet`, `trivy`, `actionlint`, `shellcheck`…) | warn | warn |

<details>
<summary><b>Requirements and optional tools</b></summary>

Only the first four rows are required. `atlas github` runs GitHubGraph on atlas' own database, so every GitHubGraph command works: `atlas github impact`, `copies`, `hosts`, `stale`, `people`, `map`.

| Tool | Used for |
|---|---|
| macOS, `launchd`, Python 3.11+, Bash 4+ | Core scripts (hooks run on `/bin/bash` 3.2) |
| `git`, `jq` | Repo scans and hooks |
| [qmd](https://github.com/tobi/qmd) | Search over `~/wiki/atlas/` |
| [gh](https://cli.github.com), [GitHubGraph](https://github.com/jrodeiro5/githubgraph) 0.6.0 or later (installed with [uv](https://docs.astral.sh/uv/)) | Visibility lookup and `atlas github` |
| [betterleaks](https://github.com/betterleaks/betterleaks), [prek](https://github.com/j178/prek) | Pre-commit secret scanning (betterleaks 2.0 or later) |
| [gh-secure](https://github.com/GitHubSecurityLab/gh-secure) | Posture checks in `atlas github scan --with-secure` |
| [Entire](https://github.com/entireio/cli) | Local checkpoints in private repos |
| [sem](https://github.com/Ataraxy-Labs/sem), `ripwire`, `agent-strace` | Read-only output in `atlas pr-evidence` |
| [design.md](https://github.com/google-labs-code/design.md) | `DESIGN.md` lint in `atlas publish-gate` |

</details>

<details>
<summary><b>Scheduled scans</b></summary>

```bash
# Install weekly launchd scans
for p in launchd/*.plist; do
  sed "s|__HOME__|$HOME|g; s|__ATLAS__|$PWD|g" "$p" > ~/Library/LaunchAgents/"$(basename "$p")"
  launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/"$(basename "$p")"
done
```

| Variable | Default | Purpose |
|---|---|---|
| `ATLAS_HOST` | `hostname -s` | Host name in service docs |

</details>

<details>
<summary><b>Files Atlas writes</b></summary>

| Path | Writer | Notes |
|---|---|---|
| `~/wiki/atlas/**` | `atlas scan`, `atlas services` | Generated; put hand notes below `<!-- manual -->` |
| `<repo>/CLAUDE.md` | `atlas pointer` | Updates `<!-- atlas:start -->` on private main checkouts only |
| `~/.local/share/atlas/github-graph.db` | `atlas github scan` | Local SQLite, untracked |
| `~/.local/state/atlas/runs/` | Every run | JSON run logs, untracked |

</details>

## Tests

```bash
test/run-tests.sh   # stubbed tools, fake $HOME, no network, no LLM
```

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) and [SECURITY.md](SECURITY.md).
Re-record the demo with [VHS](https://github.com/charmbracelet/vhs): `vhs assets/demo.tape`.

## License

MIT ([LICENSE](LICENSE)). Third-party tools keep their own licenses ([THIRD_PARTY.md](THIRD_PARTY.md)).
