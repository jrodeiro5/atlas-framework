# Third-party tools

No third-party code is vendored in this repo. Atlas shells out to the tools below when installed; each keeps its own license.

| Tool | License | Role | Needed |
|---|---|---|---|
| [qmd](https://github.com/tobi/qmd) | MIT | Search index for `~/wiki/atlas/` | yes |
| [GitHub CLI](https://cli.github.com) | MIT | `gh api` and visibility lookup | yes |
| [jq](https://github.com/jqlang/jq) | MIT | JSON parsing | yes |
| [gitleaks](https://github.com/gitleaks/gitleaks) | MIT | Pre-commit secret scan | recommended |
| [prek](https://github.com/j178/prek) | MIT | Pre-commit runner | recommended |
| [skill-check](https://github.com/thedaviddias/skill-check) | MIT | Agent skill check | recommended |
| [gh-secure](https://github.com/GitHubSecurityLab/gh-secure) | MIT | `atlas github scan --with-secure` | optional |
| [Entire](https://github.com/entireio/cli) | MIT | Local session checkpoints | optional |
| [sem](https://github.com/Ataraxy-Labs/sem) | MIT | `atlas pr-evidence` | optional |
| `ripwire` | MIT | `ripwire --quality-delta` | optional |
| [deja](https://github.com/Giammarco-Ferranti/deja) | MIT | `atlas friction` | optional |
| [OpenWiki](https://github.com/langchain-ai/openwiki) | MIT | Opt-in repo wiki (`ATLAS_OPENWIKI=1`) | optional |
| [LiteLLM](https://github.com/BerriAI/litellm) | MIT | Local proxy for OpenWiki | optional |
| [pass](https://www.passwordstore.org) | GPL-2.0-or-later | Env secret store | optional |
| [VHS](https://github.com/charmbracelet/vhs) | MIT | `assets/demo.gif` recording | dev |
| [Node.js](https://github.com/nodejs/node) | MIT | Runs OpenWiki | optional |

The entity layout was inspired by Karpathy's [LLM Wiki notes](https://gist.github.com/karpathy/442a6bf555914893e9891c11519de94f) and Backstage's catalog YAML.
