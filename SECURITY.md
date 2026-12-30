# Security

## Reporting

Report vulnerabilities privately through GitHub (**Security -> Report a vulnerability**). Please do not open a public issue.

## Network access

| Command | Network calls |
|---|---|
| `atlas scan` | `gh run list` for CI status |
| `atlas services`, `atlas check`, `atlas spec`, `test/run-tests.sh` | None |
| `atlas github` | GitHub API via `gh` and optional `gh secure` |
| `atlas publish-gate` | `gh repo view` for visibility; `github-graph.db` is the fallback |
| `hooks/pre-push`, `hooks/post-commit` | `gh repo view` for visibility |

## Secrets and public pushes

- Load credentials from environment variables (`pass` or similar), never from files in the repo.
- `hooks/pre-commit` runs `prek` before every commit; `atlas onboard` seeds a `betterleaks` hook in repos without a config.
- `hooks/pre-push` refuses Entire checkpoints (session transcripts) to GitHub repos not known to be private. `git push --no-verify` skips it.
- `atlas publish-gate` treats unknown visibility as public and rejects `.entire/`, missing root files or `$HOME` paths in root docs.
