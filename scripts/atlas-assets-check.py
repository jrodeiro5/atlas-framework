#!/usr/bin/env python3
"""atlas-assets-check.py [--json | --frontend <repo>] [dev_root] — one asset, one home.

A skill, subagent or MCP server in a repo must not share its name with a global one,
unless it is a symlink to the global one or a row in docs/assets.tsv:
  <repo>\t<kind>\t<name>\tbaseline|exception\t<reason>
baseline = known repeat, warns until resolved. exception = accepted, silent.
Anything else FAILs. Main clones only.

Also emits non-blocking notes for stale project subagents (dead path references,
unused in 60 days in Claude transcripts, untracked/ignored, pinned model, harness copy
drift) and frontend repos missing UI subagents (accessibility-tester, ux-microcopy-reviewer).
--json prints the per-repo inventory (stack, pieces, findings), exit 0.
--frontend <repo> prints detected frontend frameworks and exits 0 if found, 1 otherwise.
"""
import glob as globbing, hashlib, json, os, plistlib, re, subprocess, sys, time

FE_DEPS = {
    "react", "react-dom", "next", "astro", "vue", "nuxt", "svelte",
    "@sveltejs/kit", "expo", "react-native", "solid-js", "@angular/core", "preact",
}
UI_SUBAGENTS = ("accessibility-tester", "ux-microcopy-reviewer")
FE_SKIP = {"node_modules", ".git", "vendor", "dist", "build", ".next", ".astro", ".svelte-kit", ".nuxt"}


def frontend_stack(base):
    """Frontend frameworks found in package.json up to 2 levels deep (covers monorepos like apps/web)."""
    found = set()
    for root_dir, dirs, files in os.walk(base):
        depth = len(os.path.relpath(root_dir, base).split(os.sep)) if root_dir != base else 0
        dirs[:] = [d for d in dirs if not d.startswith(".") and d not in FE_SKIP] if depth < 2 else []
        if "package.json" not in files:
            continue
        try:
            data = json.load(open(os.path.join(root_dir, "package.json")))
        except (OSError, ValueError):
            continue
        if not isinstance(data, dict):
            continue
        deps = set(data.get("dependencies") or {}) | set(data.get("devDependencies") or {})
        found |= deps & FE_DEPS
    return sorted(found)


if len(sys.argv) >= 3 and sys.argv[1] == "--frontend":
    fe = frontend_stack(os.path.abspath(sys.argv[2]))
    if fe:
        print(" ".join(fe))
        sys.exit(0)
    sys.exit(1)

home = os.path.expanduser("~")
argv = [a for a in sys.argv[1:] if a != "--json"]
dev = os.path.abspath(argv[0]) if argv else os.path.join(home, "dev")
root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
table = os.environ.get("ATLAS_ASSETS_TSV", os.path.join(root, "docs", "assets.tsv"))
baseline_max_env = os.environ.get("ATLAS_ASSETS_BASELINE_MAX", "")
BASELINE_MAX = int(baseline_max_env) if baseline_max_env.isdigit() else None


def digest(path):
    """Hash of a file or of a whole directory, names included."""
    h = hashlib.sha256()
    if os.path.isfile(path):
        h.update(open(path, "rb").read())
    for base, dirs, files in os.walk(path):
        dirs.sort()
        for f in sorted(files):
            full = os.path.join(base, f)
            h.update(os.path.relpath(full, path).encode())
            h.update(open(full, "rb").read())
    return h.hexdigest()


def entries(folder, suffix=""):
    if not os.path.isdir(folder):
        return {}
    return {
        n[: len(n) - len(suffix)] if suffix else n: os.path.join(folder, n)
        for n in sorted(os.listdir(folder))
        if not n.startswith(".") and n.endswith(suffix) and (
            os.path.isfile(os.path.join(folder, n)) if suffix else os.path.isdir(os.path.join(folder, n))
        )
    }


def body(path):
    """A subagent file without its frontmatter."""
    return re.sub(r"\A---\n.*?\n---\n", "", open(path, errors="replace").read(), flags=re.S).strip()


EXT = "py|js|ts|tsx|jsx|cjs|mjs|md|json|ya?ml|toml|sh|sql|html|css|nix|go|rs|rb|txt|ini|cfg"
# lines that tell the agent to make the file, or that already say it is gone
MAKES = re.compile(r"\b(creat|writ|generat|sav|produc|output|add|new|no longer|gone|remov|delet|retir)", re.I)


def dead_refs(base, path, tracked):
    """Backticked file paths an agent cites that the repo no longer has."""
    gone = []
    for line in body(path).splitlines():
        if MAKES.search(line):
            continue
        for ref in re.findall(rf"`((?:\.{{0,2}}/)?[\w.@-]+(?:/[\w.@-]+)*\.(?:{EXT}))(?::\d+)?`", line):
            ref = ref[2:] if ref.startswith("./") else ref
            if ref.startswith(("/", "..")) or ref in gone or os.path.exists(os.path.join(base, ref)) or ("/" not in ref and not ref.endswith(".md")):
                continue
            if not any(t == ref or t.endswith("/" + ref) for t in tracked):
                gone.append(ref)
    return gone


def born(path):
    """When a file first existed: its first commit if tracked, else its mtime."""
    real = os.path.realpath(path)
    first = subprocess.run(
        ["git", "-C", os.path.dirname(real), "log", "--diff-filter=A", "--follow", "--format=%at", "--", real],
        capture_output=True, text=True,
    ).stdout.split()
    return int(first[-1]) if first else os.path.getmtime(real)


def claude_use(days=60):
    """(names of subagents spawned in Claude transcripts over the last `days`, days of history on disk).
    Reads names only, never prints transcript text."""
    now, seen, logs = time.time(), set(), {}
    for folder, _, files in os.walk(f"{home}/.claude/projects"):
        for f in files:
            if f.endswith(".jsonl"):
                try:
                    logs[os.path.join(folder, f)] = os.path.getmtime(os.path.join(folder, f))
                except OSError:
                    pass
    history = int((now - min(logs.values())) / 86400) if logs else -1
    if history >= days:
        for p in (p for p, m in logs.items() if m >= now - days * 86400):
            try:
                seen.update(x.decode() for x in re.findall(rb'subagent_type\\*"?\s*:\s*\\*["\']([\w:.-]+)', open(p, "rb").read()))
            except OSError:
                pass
    return seen, history


def idle(names_paths, used_names, days=60):
    return sorted(n for n, p in names_paths.items() if n not in used_names and time.time() - born(p) > days * 86400)


def servers(path):
    try:
        data = json.load(open(path))
        s = data.get("mcpServers") if isinstance(data, dict) else None
        return set(s) if isinstance(s, dict) else set()
    except (OSError, ValueError, AttributeError, TypeError):
        return set()


glob = {
    "skill": {**entries(f"{home}/.agents/skills"), **entries(f"{home}/.claude/skills")},
    "subagent": entries(f"{home}/.claude/agents", ".md"),
    "mcp": dict.fromkeys(servers(f"{home}/.claude.json")),
}
nix_cfg = os.environ.get("ATLAS_NIX_CONFIG", "")
try:
    nix = set(re.findall(r'Label = "([^"]+)"', open(nix_cfg).read())) if nix_cfg else set()
except OSError:
    nix = set()

listed = {}
if os.path.isfile(table):
    for line in open(table):
        f = line.rstrip("\n").split("\t")
        if len(f) >= 4 and not line.startswith("#"):
            listed[tuple(f[:3])] = f[3]

out, used, fails, inv = [], set(), 0, {}


def stack(repo):
    try:
        return re.search(r"^stack:\s*(.*)$", open(f"{home}/wiki/atlas/repos/{os.path.basename(repo)}.md").read(), re.M).group(1).split()
    except (OSError, AttributeError):
        return None


def report(repo, kind, name, what):
    global fails
    state = listed.get((repo, kind, name))
    used.add((repo, kind, name))
    if state == "exception":
        return
    if state != "baseline":
        fails += 1
    out.append(f"  {'warn' if state == 'baseline' else 'FAIL'} {repo}: {kind} {name} {what}")


used_agents, history = claude_use()
LIMIT = "Claude only, transcripts still on disk; review, do not delete on this alone"
if history < 60:
    if history >= 0:
        out.append(f"  note subagent use: unknown, Claude transcripts on disk go back {history} day(s), 60 needed")
elif idle(glob["subagent"], used_agents):
    out.append(f"  note global: subagent(s) no Claude session used in 60 days ({LIMIT}): {', '.join(idle(glob['subagent'], used_agents))}")

for base, dirs, _ in os.walk(dev):
    depth = base[len(dev):].count(os.sep)
    if ".git" not in dirs:
        if depth >= 2:
            dirs[:] = []
        continue
    dirs[:] = []
    if not os.path.isdir(os.path.join(base, ".git")) or os.path.exists(os.path.join(base, ".atlas-ignore")):
        continue
    repo = os.path.relpath(base, dev)
    copies = {}
    for folder in (".claude/skills", ".agents/skills"):
        for name, path in entries(os.path.join(base, folder)).items():
            copies.setdefault(name, []).append(path)
    for name, paths in copies.items():
        g = glob["skill"].get(name)
        real = {os.path.realpath(p) for p in paths}
        if g and real != {os.path.realpath(g)}:
            same = all(digest(p) == digest(g) for p in paths)
            report(repo, "skill", name, "copies the global one" if same else "differs from the global one of the same name")
        elif not g and len(real) > 1 and len({digest(p) for p in paths}) > 1:
            out.append(f"  note {repo}: skill {name} differs between .claude/skills and .agents/skills")
    loose = []
    agents = entries(os.path.join(base, ".claude/agents"), ".md")
    tracked = subprocess.run(["git", "-C", base, "ls-files"], capture_output=True, text=True).stdout.split("\n") if agents else []
    if history >= 60 and idle(agents, used_agents):
        out.append(f"  note {repo}: subagent(s) no Claude session used in 60 days ({LIMIT}): {', '.join(idle(agents, used_agents))}")
    for name, path in agents.items():
        if dead_refs(base, path, tracked):
            out.append(f"  note {repo}: subagent {name} cites path(s) the repo no longer has: {', '.join(dead_refs(base, path, tracked))}")
        g = glob["subagent"].get(name)
        if g and os.path.realpath(path) != os.path.realpath(g):
            report(repo, "subagent", name, f"overrides the global one ({'same' if body(path) == body(g) else 'different'} body)")
        if subprocess.run(["git", "-C", base, "ls-files", "--error-unmatch", "--", path], capture_output=True).returncode:
            loose.append(name)
        model = re.search(r"\A---\n.*?^model:\s*(\S+)", open(path, errors="replace").read(), re.S | re.M)
        if model and model.group(1) not in ("sonnet", "haiku"):
            out.append(f"  note {repo}: subagent {name} pins model {model.group(1)}, which beats CLAUDE_CODE_SUBAGENT_MODEL")
        for other in (".omp", ".opencode", ".pi", ".agents", ".codex"):
            copy = os.path.join(base, other, "agents", name + ".md")
            if os.path.isfile(copy) and body(copy) != body(path):
                out.append(f"  note {repo}: subagent {name} differs between .claude/agents and {other}/agents")
    inv[repo] = {
        "stack": stack(repo),
        "skills": sorted(copies),
        "subagents": sorted(agents),
        "mcp": sorted(servers(os.path.join(base, ".mcp.json"))),
        "subagents_unused_60d": idle(agents, used_agents) if history >= 60 else None,
        "findings": [],
    }
    if loose:
        out.append(f"  note {repo}: {len(loose)} subagent(s) untracked or git-ignored: {', '.join(loose[:3])}{' ...' if len(loose) > 3 else ''}")
    fe = frontend_stack(base)
    if fe:
        missing_ui = []
        for name in UI_SUBAGENTS:
            if name in agents:
                continue
            key = (repo, "subagent", name)
            if key in listed:
                used.add(key)
                if listed[key] == "exception":
                    continue
            missing_ui.append(name)
        if missing_ui:
            out.append(f"  note {repo}: frontend stack ({', '.join(fe)}) missing UI subagent(s): {', '.join(missing_ui)} (scaffold in .claude/agents/ or add exception in docs/assets.tsv)")
    for name in sorted(servers(os.path.join(base, ".mcp.json")) & set(glob["mcp"])):
        report(repo, "mcp", name, "repeats the global server")
    if nix:
        for path in sorted(globbing.glob(os.path.join(base, "*", "*.plist"))):
            try:
                label = plistlib.load(open(path, "rb")).get("Label")
            except Exception:
                continue
            if label in nix and not path.startswith(os.path.join(base, "docs", "")):
                report(repo, "launchd", label, f"is declared in nix config, {os.path.relpath(path, base)} is a dead copy")

for key in sorted(set(listed) - used):
    out.append(f"  note {key[0]}: {key[1]} {key[2]} is resolved, remove its row from docs/assets.tsv")
base_rows = sum(1 for v in listed.values() if v == "baseline")
if BASELINE_MAX is not None and base_rows > BASELINE_MAX:
    fails += 1
    out.append(f"  FAIL docs/assets.tsv: {base_rows} baseline rows, the limit is {BASELINE_MAX}: the baseline only shrinks")

if "--json" in sys.argv:
    rest = []
    for line in out:
        m = re.match(r"  (warn|FAIL|note) (.+?): (.*)", line)
        (inv[m.group(2)]["findings"] if m and m.group(2) in inv else rest).append(
            {"level": m.group(1), "text": m.group(3)} if m and m.group(2) in inv else line.strip()
        )
    print(json.dumps({"version": 1, "global": {k: sorted(v) for k, v in glob.items()}, "history_days": history,
                      "repos": inv, "other": rest}, indent=1, ensure_ascii=False))
    sys.exit(0)
print("\n".join(out) if out else "  ok   no repo asset repeats a global one")
sys.exit(1 if fails else 0)
