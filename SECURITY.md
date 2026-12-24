# Security

## Reporting

Report vulnerabilities privately through GitHub (**Security -> Report a vulnerability**). Please do not open a public issue.

## Network access

| Command | Network calls |
|---|---|
| `atlas scan`, `atlas services`, `atlas check`, `atlas spec`, `test/run-tests.sh` | None |
| `atlas github` | GitHub API via `gh` and optional `gh secure` |
| `atlas publish-gate` | `gh repo view` only if the repo is not in `github-graph.db` |
| `ATLAS_OPENWIKI=1` | `$ATLAS_LLM_URL` (default `http://localhost:4000`), plus `ATLAS_FALLBACK_*` for public repos only |

Private and unknown-visibility repos never use a cloud fallback.

## Secrets and public pushes

- Load credentials from environment variables (`pass` or similar), never from files in the repo.
- `hooks/pre-commit` runs `prek` and `gitleaks` before every commit.
- `atlas publish-gate` treats unknown visibility as public and rejects `.entire/`, missing root files or `$HOME` paths in root docs.
