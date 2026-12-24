# AGENTS.md — atlas

Repo notes for agents and contributors.

## Layout

```text
bin/atlas        CLI dispatcher (new command = script in scripts/ + one case branch)
scripts/         repo-atlas.sh, adr-fold.sh, atlas-cascade.sh, atlas-check.sh,
                 atlas-publish-gate.sh, github-atlas.py, atlas-spec.py, atlas-site.py
hooks/           shared pre-commit, pre-push and post-commit hooks
launchd/         weekly LaunchAgent plist templates
test/            bash test suite using stubbed tools and a fake $HOME
~/wiki/atlas/    generated output bundle (not in this repo)
```

## Checks

```bash
test/run-tests.sh              # full suite: stubbed tools, fake $HOME, no network, no LLM
test/<name>-test.sh            # single test file
atlas check                    # read-only drift gate
prek run --all-files           # pre-commit secret and lint checks
```

Run `test/run-tests.sh` before committing. Never pipe `atlas check` if you need its exit code (`${pipestatus[1]}` in zsh). Never report a timed-out or interrupted run as passing.

## Rules and gotchas

Files under `~/wiki/atlas/**` are generated; put manual edits below `<!-- manual -->`. In onboarded repos, `atlas pointer` only touches text between `<!-- atlas:start -->` and `<!-- atlas:end -->` in `CLAUDE.md`.

Never hardcode keys or tokens; export them from `pass` or the environment.

`/bin/bash` on macOS is Bash 3.2 (no `mapfile`, no associative arrays, guard empty arrays under `set -u`). Only `scripts/repo-atlas.sh` uses Bash 4+.

`scripts/openwiki-pinned.sh` pins Node 22 for OpenWiki's native `better-sqlite3` ABI, so leave that pin alone. Non-login `launchd` jobs do not inherit Homebrew's `PATH`; set `PATH` in the plist. Keep `stream: true` on LLM proxy calls so client disconnects are visible.
