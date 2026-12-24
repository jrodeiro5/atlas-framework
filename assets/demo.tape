# Regenerate from the repository root: vhs assets/demo.tape
Output assets/demo.gif
Set Shell bash
Set FontFamily "Menlo"
Set FontSize 18
Set Width 1100
Set Height 560
Set Padding 24
Set Framerate 24
Set Theme { "background": "#0d1117", "foreground": "#e6edf3", "cursor": "#14b8a6", "black": "#30363d", "red": "#ff7b72", "green": "#3fb950", "yellow": "#d29922", "blue": "#58a6ff", "magenta": "#bc8cff", "cyan": "#2dd4bf", "white": "#e6edf3", "brightBlack": "#6e7681", "brightRed": "#ffa198", "brightGreen": "#56d364", "brightYellow": "#e3b341", "brightBlue": "#79c0ff", "brightMagenta": "#d2a8ff", "brightCyan": "#5eead4", "brightWhite": "#ffffff" }

Hide
Type `export ATLAS_ROOT=$PWD` Enter
Type `rm -rf /tmp/atlas-demo && mkdir -p /tmp/atlas-demo/dev/work/payments-api/docs/adr /tmp/atlas-demo/dev/work/payments-api/docs/lessons /tmp/atlas-demo/dev/infra/web-gateway /tmp/atlas-demo/wiki/atlas /tmp/atlas-demo/bin` Enter
Type `cd /tmp/atlas-demo/dev/work/payments-api && git init -q && git config user.email dev@example.com && git config user.name dev` Enter
Type `printf '# payments-api\nWebhook processor and ledger service.\n' > README.md` Enter
Type `printf '[project]\nname = "payments-api"\n' > pyproject.toml` Enter
Type `printf -- '---\nstatus: accepted\ndate: 2026-11-04\n---\n# 0001. Idempotent webhook processing\n' > docs/adr/0001-idempotent-webhooks.md` Enter
Type `printf -- '---\norigin: incident\nreviewed: 2026-12-01\nreview_by: 2027-03-01\n---\n# Stripe retry backoff\n' > docs/lessons/stripe-retries.md` Enter
Type `git add -A && git commit -q -m 'init payments-api'` Enter
Type `cd /tmp/atlas-demo/dev/infra/web-gateway && git init -q && git config user.email dev@example.com && git config user.name dev && printf '# web-gateway\n' > README.md && printf '{"name":"web-gateway"}\n' > package.json && git add -A && git commit -q -m 'init web-gateway'` Enter
Type `printf '#!/bin/sh\necho "qmd: indexed 2 documents"\n' > /tmp/atlas-demo/bin/qmd && chmod +x /tmp/atlas-demo/bin/qmd` Enter
Type `export HOME=/tmp/atlas-demo PATH=/tmp/atlas-demo/bin:$ATLAS_ROOT/bin:$PATH PS1='$ '` Enter
Type `cd /tmp/atlas-demo && clear` Enter
Sleep 1s
Show

Type@55ms `atlas scan`
Enter
Sleep 2s

Type@50ms `sed -n '1,10p;19,29p' ~/wiki/atlas/repos/payments-api.md`
Enter
Sleep 3.2s

Type@50ms `atlas publish-gate ~/dev/work/payments-api --visibility public`
Enter
Sleep 3.5s
