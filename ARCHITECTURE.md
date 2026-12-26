# Architecture

How Atlas scans `~/dev` and `launchd` into `~/wiki/atlas/`, wires shared git hooks and checks public pushes without calling an LLM.

## System context

```mermaid
C4Context
    title Atlas — system context
    Person(dev, "Developer", "Commits code and runs atlas commands")
    Person(agent, "AI Agent", "Queries ~/wiki/atlas/ via qmd or reads entity files")
    System(atlas, "Atlas", "Local scanners, git hooks, publish gate and GitHub SQLite graph")
    System_Ext(github, "GitHub API", "Repo visibility, rulesets, alerts and gh secure status")
    System_Ext(localLLM, "Optional LLM proxy :4000", "Used only when ATLAS_OPENWIKI=1")
    Rel(dev, atlas, "git commit / push / atlas CLI")
    Rel(agent, atlas, "qmd search, entity docs, atlas github posture")
    Rel(atlas, github, "gh api GraphQL + gh secure")
    Rel(atlas, localLLM, "opt-in OpenWiki pages (openwiki-llm-env.sh)")
```

## Components

```mermaid
flowchart TB
    subgraph sources["Local sources"]
        repos["~/dev repos<br/>git · docs/adr · docs/lessons"]
        configs["Harnesses & MCPs<br/>claude-code · codex · opencode · pi"]
        plists["~/Library/LaunchAgents<br/>launchd plists + ports"]
    end

    subgraph scanners["Deterministic capture (no LLM)"]
        ra["scripts/repo-atlas.sh<br/>OKF v0.3 entity scan"]
        af["scripts/adr-fold.sh<br/>accepted ADRs & lessons"]
        sa["scripts/service-atlas.sh<br/>launchd + listening ports"]
        gh["scripts/github-atlas.py<br/>gh api + gh secure -> SQLite"]
    end

    subgraph store["Local output"]
        wiki["~/wiki/atlas/<br/>markdown entity graph"]
        ghdb["~/.local/share/atlas/github-graph.db<br/>offline snapshots"]
        runs["~/.local/state/atlas/runs/<br/>JSON run logs"]
    end

    subgraph gates["Hooks & gates"]
        hooks["hooks/pre-commit · pre-push · post-commit"]
        gate["scripts/atlas-publish-gate.sh<br/>public vs private checks"]
        check["scripts/atlas-check.sh<br/>read-only drift check"]
    end

    subgraph consume["Consumption"]
        qmd["qmd search"]
        agents["Agents & humans"]
    end

    repos --> ra --> wiki
    repos --> af --> wiki
    configs --> ra
    plists --> sa --> wiki
    gh --> ghdb
    wiki --> qmd --> agents
    ghdb --> gate
    hooks --> gate --> agents
    hooks --> ra
    ra --> runs
    check --> wiki
```

## Post-commit cascade

```mermaid
flowchart LR
    commit["git commit"] --> hook["hooks/post-commit<br/>background"]
    hook --> wt{"linked worktree?"}
    wt -->|yes| ro["read-only: skip CLAUDE.md<br/>and repo writes"]
    wt -->|no| ptr["atlas-pointer.sh<br/>refresh CLAUDE.md block"]
    ptr --> ra["repo-atlas.sh + adr-fold.sh<br/>refresh entity file"]
    ro --> ra
    ra --> qmd["qmd update"]
```

Worktree detection compares `--git-dir` and `--git-common-dir`. Linked worktrees stay read-only so feature branches are never edited by hooks.

OpenWiki runs only with `ATLAS_OPENWIKI=1`, serialized by `scripts/with-wiki-lock.sh` and routed by `scripts/openwiki-llm-env.sh` (`$ATLAS_MODEL_PUBLIC` for public repos, `$ATLAS_MODEL_PRIVATE` for private repos, refused if the proxy is down).

## Hooks and gates

```text
hooks/pre-commit          fails if prek or .pre-commit-config.yaml is missing, then runs prek
hooks/pre-push            refuses main/master pushes in PR-only repos, then chains the local pre-push
scripts/atlas-publish-gate.sh   public/unknown: strict 5-file + no .entire/ + no $HOME; private: warns
scripts/github-atlas.py   snapshots repos, rulesets, alerts and gh secure to ~/.local/share/atlas/github-graph.db
scripts/atlas-check.sh    read-only drift check (exit 1 on failure, never edits files)
```

## Cadence

| Layer | Script | LLM | Schedule |
|---|---|---|---|
| Repos & harnesses | `scripts/repo-atlas.sh` | none | post-commit + weekly `launchd` (Sun 04:30) |
| ADRs & lessons | `scripts/adr-fold.sh` | none | inside `repo-atlas.sh` |
| Services | `scripts/service-atlas.sh` | none | weekly `launchd` (Sun 05:00) |
| GitHub graph | `scripts/github-atlas.py` | none | `atlas github scan --with-secure` |
| Publish gate | `scripts/atlas-publish-gate.sh` | none | pre-publish / manual |
| Run manifests | `scripts/atlas-run-state.sh` | none | every run (`~/.local/state/atlas/runs/`) |
| Narrative wiki | OpenWiki | proxy | opt-in (`ATLAS_OPENWIKI=1`) |

## Recursion boundary

`repo-atlas.sh` reads `~/dev`, never `~/wiki/atlas/`. `.openwikiignore` excludes `openwiki/`, build artifacts, lockfiles and `.env*` when OpenWiki is enabled.

See [docs/entity-model.md](docs/entity-model.md) for the frontmatter format and [THIRD_PARTY.md](THIRD_PARTY.md) for external tools.
