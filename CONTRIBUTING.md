# Contributing

Open an issue first if you plan a change larger than a bug fix.

## Rules

1. Keep `bin/atlas` as a thin dispatcher: put new logic in `scripts/` and add one `case` entry.
2. Any script with `#!/bin/bash` has to run on macOS Bash 3.2 (no `mapfile`, no associative arrays, guard empty arrays under `set -u`). Only `scripts/repo-atlas.sh` uses Homebrew Bash 4+.
3. Do not commit secrets, tokens or personal paths.

## Tests

```bash
test/run-tests.sh              # stubbed tools, fake $HOME, no network
test/<name>-test.sh            # single test file
prek run --all-files           # pre-commit checks
```

Tests must never touch your real `~/wiki`.

## Demo recording

```bash
vhs assets/demo.tape           # regenerates assets/demo.gif from repo root
```

See [CLAUDE.md](CLAUDE.md) for the rest of the repo notes.
