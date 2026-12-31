#!/usr/bin/env python3
"""github-atlas.py — local SQLite entity graph of GitHub repos, access, and gh-secure posture.

Stores dated snapshots (nodes/edges/snapshots/diff/audit/lose) using only
Python stdlib (sqlite3 + gh CLI). Never stores tokens or secret values.
"""
from __future__ import annotations

import argparse
import datetime as dt
import json
import os
import re
import sqlite3
import subprocess
import sys
from pathlib import Path

DEFAULT_DB = "~/.local/share/atlas/github-graph.db"

GRAPHQL_QUERY = """
query($endCursor: String) {
  viewer {
    login
    repositories(first: 100, after: $endCursor, affiliations: [OWNER, COLLABORATOR, ORGANIZATION_MEMBER]) {
      pageInfo { hasNextPage endCursor }
      nodes {
        nameWithOwner
        owner { login ... on Organization { viewerCanAdminister } }
        isPrivate
        isArchived
        isFork
        viewerPermission
        defaultBranchRef { name }
        branchProtectionRules(first: 1) { totalCount }
        rulesets(first: 20, includeParents: true) {
          nodes { enforcement target }
        }
      }
    }
  }
}
"""

SCHEMA = """
CREATE TABLE IF NOT EXISTS snapshots (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  taken_at TEXT NOT NULL,
  viewer TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS nodes (
  snapshot_id INTEGER NOT NULL,
  id TEXT NOT NULL,
  kind TEXT NOT NULL,
  label TEXT NOT NULL,
  meta TEXT NOT NULL DEFAULT '{}',
  PRIMARY KEY (snapshot_id, id)
);
CREATE TABLE IF NOT EXISTS edges (
  snapshot_id INTEGER NOT NULL,
  src TEXT NOT NULL,
  rel TEXT NOT NULL,
  dst TEXT NOT NULL,
  meta TEXT NOT NULL DEFAULT '{}'
);
CREATE TABLE IF NOT EXISTS repo_posture (
  snapshot_id INTEGER NOT NULL,
  repo TEXT NOT NULL,
  visibility TEXT NOT NULL,
  archived INTEGER NOT NULL,
  fork INTEGER NOT NULL,
  default_branch TEXT NOT NULL,
  branch_protected INTEGER NOT NULL,
  secure_enabled INTEGER,
  secure_total INTEGER,
  secure_json TEXT NOT NULL DEFAULT '{}',
  code_scanning_open INTEGER,
  dependabot_open INTEGER,
  PRIMARY KEY (snapshot_id, repo)
);
CREATE INDEX IF NOT EXISTS idx_edges_snap ON edges(snapshot_id, src, rel, dst);
"""


def db_path(arg: str | None) -> Path:
    raw = arg or os.environ.get("ATLAS_GITHUB_DB") or DEFAULT_DB
    p = Path(os.path.expanduser(raw))
    p.parent.mkdir(parents=True, exist_ok=True)
    return p


def connect(path: Path) -> sqlite3.Connection:
    conn = sqlite3.connect(str(path))
    conn.row_factory = sqlite3.Row
    conn.executescript(SCHEMA)
    # Migrate existing DBs cleanly
    cols = {r["name"] for r in conn.execute("PRAGMA table_info(repo_posture)").fetchall()}
    for col in ("code_scanning_open", "dependabot_open"):
        if col not in cols:
            conn.execute(f"ALTER TABLE repo_posture ADD COLUMN {col} INTEGER")
    return conn


def run_gh(args: list[str]) -> tuple[int, str, str]:
    proc = subprocess.run(["gh", *args], capture_output=True, text=True)
    return proc.returncode, proc.stdout, proc.stderr


def fetch_repos_graphql() -> tuple[str, list[dict]]:
    rc, out, err = run_gh(["api", "graphql", "--paginate", "--slurp", "-f", f"query={GRAPHQL_QUERY}"])
    if rc != 0:
        raise RuntimeError(f"gh api graphql failed: {err.strip() or out.strip()}")
    pages = json.loads(out)
    if isinstance(pages, dict):
        pages = [pages]
    viewer = ""
    repos: list[dict] = []
    seen: set[str] = set()
    for page in pages:
        v = (page.get("data") or {}).get("viewer") or {}
        if v.get("login"):
            viewer = v["login"]
        for node in ((v.get("repositories") or {}).get("nodes") or []):
            if not node:
                continue
            nwo = node.get("nameWithOwner")
            if nwo and nwo not in seen:
                seen.add(nwo)
                repos.append(node)
    return viewer, repos


def parse_gh_secure(output: str) -> tuple[int | None, int | None, dict[str, bool]]:
    features: dict[str, bool] = {}
    for line in output.splitlines():
        s = line.strip()
        if s.startswith("✓ "):
            name = s[2:].split("—")[0].strip()
            features[name] = True
        elif s.startswith("✗ "):
            name = s[2:].split("—")[0].strip()
            features[name] = False
    m = re.search(r"(\d+)/(\d+)\s+features enabled", output)
    if m:
        return int(m.group(1)), int(m.group(2)), features
    if features:
        return sum(1 for v in features.values() if v), len(features), features
    return None, None, features


def probe_gh_secure(nwo: str) -> tuple[int | None, int | None, dict[str, bool]]:
    rc, out, _ = run_gh(["secure", "status", "--repo", nwo])
    if rc != 0 and not out.strip():
        return None, None, {}
    return parse_gh_secure(out)


def probe_alert_counts(nwo: str) -> tuple[int | None, int | None]:
    cs_open = dep_open = None
    rc, out, _ = run_gh(["api", f"repos/{nwo}/code-scanning/alerts?state=open&per_page=100", "--jq", "length"])
    if rc == 0 and out.strip().isdigit():
        cs_open = int(out.strip())
    rc2, out2, _ = run_gh(["api", f"repos/{nwo}/dependabot/alerts?state=open&per_page=100", "--jq", "length"])
    if rc2 == 0 and out2.strip().isdigit():
        dep_open = int(out2.strip())
    return cs_open, dep_open


def cmd_scan(args: argparse.Namespace) -> int:
    viewer, repos = fetch_repos_graphql()
    if args.limit and args.limit > 0:
        repos = repos[: args.limit]
    conn = connect(db_path(args.db))
    taken_at = dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    cur = conn.execute("INSERT INTO snapshots (taken_at, viewer) VALUES (?, ?)", (taken_at, viewer or "unknown"))
    snap_id = cur.lastrowid

    nodes: dict[str, tuple[str, str, dict]] = {}
    edges: list[tuple[str, str, str, dict]] = []
    if viewer:
        nodes[f"account:{viewer}"] = ("account", viewer, {"viewer": True})

    secure_checked = 0
    for r in repos:
        nwo = r["nameWithOwner"]
        owner = (r.get("owner") or {}).get("login") or nwo.split("/")[0]
        is_private = bool(r.get("isPrivate"))
        is_archived = bool(r.get("isArchived"))
        is_fork = bool(r.get("isFork"))
        perm = r.get("viewerPermission") or "UNKNOWN"
        default_branch = ((r.get("defaultBranchRef") or {}).get("name")) or ""
        bp_count = int(((r.get("branchProtectionRules") or {}).get("totalCount")) or 0)
        rs_nodes = ((r.get("rulesets") or {}).get("nodes")) or []
        has_active_branch_ruleset = any(
            isinstance(rs, dict)
            and rs.get("enforcement") == "ACTIVE"
            and rs.get("target") == "BRANCH"
            for rs in rs_nodes
        )
        is_branch_protected = (bp_count > 0) or has_active_branch_ruleset
        vis = "private" if is_private else "public"

        # own = the viewer, or an org the viewer administers. Repo permission is not enough:
        # a client can grant ADMIN on a single repo.
        own = owner == viewer or bool((r.get("owner") or {}).get("viewerCanAdminister"))
        nodes[f"account:{owner}"] = ("account", owner, {"viewer": owner == viewer, "own": own})
        nodes[f"repo:{nwo}"] = ("repo", nwo, {"visibility": vis, "archived": is_archived, "fork": is_fork})
        edges.append((f"account:{owner}", "OWNS", f"repo:{nwo}", {}))
        if viewer:
            edges.append((f"account:{viewer}", "ACCESSES", f"repo:{nwo}", {"permission": perm}))

        sec_en = sec_tot = None
        sec_map: dict[str, bool] = {}
        cs_open = dep_open = None
        if args.with_secure and not is_archived and (args.all_secure or not is_private):
            sec_en, sec_tot, sec_map = probe_gh_secure(nwo)
            # gh secure status checks classic branch protection only; count active branch rulesets too.
            if has_active_branch_ruleset and sec_map.get("Branch Protection") is False:
                sec_map["Branch Protection"] = True
                if sec_en is not None and sec_tot is not None and sec_en < sec_tot:
                    sec_en = sum(1 for v in sec_map.values() if v)
            cs_open, dep_open = probe_alert_counts(nwo)
            secure_checked += 1

        conn.execute(
            """INSERT INTO repo_posture
               (snapshot_id, repo, visibility, archived, fork, default_branch,
                branch_protected, secure_enabled, secure_total, secure_json,
                code_scanning_open, dependabot_open)
               VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)""",
            (
                snap_id, nwo, vis, int(is_archived), int(is_fork), default_branch,
                int(is_branch_protected), sec_en, sec_tot, json.dumps(sec_map, sort_keys=True),
                cs_open, dep_open,
            ),
        )

    conn.executemany(
        "INSERT OR REPLACE INTO nodes (snapshot_id, id, kind, label, meta) VALUES (?, ?, ?, ?, ?)",
        [(snap_id, nid, kind, label, json.dumps(meta, sort_keys=True)) for nid, (kind, label, meta) in nodes.items()],
    )
    conn.executemany(
        "INSERT INTO edges (snapshot_id, src, rel, dst, meta) VALUES (?, ?, ?, ?, ?)",
        [(snap_id, src, rel, dst, json.dumps(meta, sort_keys=True)) for src, rel, dst, meta in edges],
    )
    conn.commit()
    print(f"github-atlas: snapshot #{snap_id} ({taken_at}) — viewer={viewer} repos={len(repos)} nodes={len(nodes)} edges={len(edges)} gh-secure={secure_checked}")
    return 0


def latest_snapshot(conn: sqlite3.Connection) -> sqlite3.Row | None:
    return conn.execute("SELECT id, taken_at, viewer FROM snapshots ORDER BY id DESC LIMIT 1").fetchone()


def own_accounts(conn: sqlite3.Connection, snap: sqlite3.Row) -> set[str]:
    """Viewer plus the orgs they administer; older snapshots only know the viewer."""
    rows = conn.execute("SELECT label, meta FROM nodes WHERE snapshot_id = ? AND kind = 'account'", (snap["id"],))
    return {snap["viewer"]} | {r["label"] for r in rows if json.loads(r["meta"] or "{}").get("own")}


def cmd_audit(args: argparse.Namespace) -> int:
    conn = connect(db_path(args.db))
    snap = latest_snapshot(conn)
    if not snap:
        print("github-atlas: no snapshots yet (run: atlas github scan)", file=sys.stderr)
        return 2
    sid = snap["id"]
    viewer = snap["viewer"]
    own = own_accounts(conn, snap)
    findings: list[dict] = []

    rows = conn.execute("SELECT * FROM repo_posture WHERE snapshot_id = ? ORDER BY repo", (sid,)).fetchall()
    for row in rows:
        repo = row["repo"]
        owner = repo.split("/")[0]
        if row["visibility"] == "public" and not row["archived"]:
            if not row["branch_protected"]:
                findings.append({"severity": "warn", "kind": "public-no-branch-protection", "repo": repo})
            sec = json.loads(row["secure_json"] or "{}")
            for feat, enabled in sorted(sec.items()):
                if not enabled:
                    findings.append({"severity": "warn", "kind": f"gh-secure-missing:{feat}", "repo": repo})
            if row["code_scanning_open"] and row["code_scanning_open"] > 0:
                findings.append({"severity": "warn", "kind": f"code-scanning-open:{row['code_scanning_open']}", "repo": repo})
            if row["dependabot_open"] and row["dependabot_open"] > 0:
                findings.append({"severity": "warn", "kind": f"dependabot-open:{row['dependabot_open']}", "repo": repo})
        if viewer and owner not in own and not row["archived"]:
            edge = conn.execute(
                "SELECT meta FROM edges WHERE snapshot_id = ? AND src = ? AND rel = 'ACCESSES' AND dst = ?",
                (sid, f"account:{viewer}", f"repo:{repo}"),
            ).fetchone()
            perm = json.loads(edge["meta"]).get("permission", "UNKNOWN") if edge else "UNKNOWN"
            if perm in ("ADMIN", "WRITE", "MAINTAIN"):
                findings.append({"severity": "info", "kind": f"third-party-write:{perm.lower()}", "repo": repo})

    if args.json:
        print(json.dumps({"snapshot": sid, "taken_at": snap["taken_at"], "findings": findings}, indent=2))
    else:
        print(f"github-atlas audit: snapshot #{sid} ({snap['taken_at']}) — {len(findings)} finding(s)")
        for f in findings:
            print(f"  [{f['severity']}] {f['kind']}: {f['repo']}")
    return 1 if any(f["severity"] == "warn" for f in findings) else 0


def cmd_lose(args: argparse.Namespace) -> int:
    conn = connect(db_path(args.db))
    snap = latest_snapshot(conn)
    if not snap:
        print("github-atlas: no snapshots yet", file=sys.stderr)
        return 2
    target = args.account if args.account.startswith("account:") else f"account:{args.account}"
    rows = conn.execute(
        "SELECT rel, dst, meta FROM edges WHERE snapshot_id = ? AND src = ? ORDER BY rel, dst",
        (snap["id"], target),
    ).fetchall()
    if not rows:
        print(f"github-atlas lose: no edges for {target} in snapshot #{snap['id']}")
        return 0
    print(f"github-atlas lose {target} (snapshot #{snap['id']}): {len(rows)} edge(s)")
    for r in rows:
        meta = json.loads(r["meta"] or "{}")
        extra = f" ({meta['permission']})" if "permission" in meta else ""
        print(f"  {r['rel']} -> {r['dst']}{extra}")
    return 0


def cmd_diff(args: argparse.Namespace) -> int:
    conn = connect(db_path(args.db))
    snaps = conn.execute("SELECT id, taken_at FROM snapshots ORDER BY id DESC LIMIT 2").fetchall()
    if len(snaps) < 2:
        print("github-atlas diff: need at least 2 snapshots", file=sys.stderr)
        return 2
    new_id, old_id = snaps[0]["id"], snaps[1]["id"]
    old_e = set(conn.execute("SELECT src, rel, dst FROM edges WHERE snapshot_id = ?", (old_id,)).fetchall())
    new_e = set(conn.execute("SELECT src, rel, dst FROM edges WHERE snapshot_id = ?", (new_id,)).fetchall())
    added = sorted((r["src"], r["rel"], r["dst"]) for r in (new_e - old_e))
    removed = sorted((r["src"], r["rel"], r["dst"]) for r in (old_e - new_e))
    print(f"github-atlas diff: #{old_id} -> #{new_id} (+{len(added)} / -{len(removed)} edges)")
    for s, rel, d in added:
        print(f"  + {s} -[{rel}]-> {d}")
    for s, rel, d in removed:
        print(f"  - {s} -[{rel}]-> {d}")
    return 1 if (added or removed) else 0


def cmd_posture(args: argparse.Namespace) -> int:
    conn = connect(db_path(args.db))
    snap = latest_snapshot(conn)
    if not snap:
        print("github-atlas: no snapshots yet", file=sys.stderr)
        return 2
    row = conn.execute(
        "SELECT * FROM repo_posture WHERE snapshot_id = ? AND repo = ?",
        (snap["id"], args.repo),
    ).fetchone()
    if not row:
        print(f"github-atlas: repo not in snapshot #{snap['id']}: {args.repo}", file=sys.stderr)
        return 1
    data = {
        "snapshot": snap["id"],
        "taken_at": snap["taken_at"],
        "repo": row["repo"],
        "owner": row["repo"].split("/")[0],
        "third_party": row["repo"].split("/")[0] not in own_accounts(conn, snap),
        "visibility": row["visibility"],
        "archived": bool(row["archived"]),
        "fork": bool(row["fork"]),
        "default_branch": row["default_branch"],
        "branch_protected": bool(row["branch_protected"]),
        "secure_enabled": row["secure_enabled"],
        "secure_total": row["secure_total"],
        "secure": json.loads(row["secure_json"] or "{}"),
        "code_scanning_open": row["code_scanning_open"],
        "dependabot_open": row["dependabot_open"],
    }
    if args.json:
        print(json.dumps(data))
    else:
        sec_str = f"{data['secure_enabled']}/{data['secure_total']}" if data["secure_total"] is not None else "n/a"
        print(f"{data['repo']}: visibility={data['visibility']} third_party={data['third_party']} branch_protected={data['branch_protected']} gh_secure={sec_str}")
    return 0


def main() -> int:
    ap = argparse.ArgumentParser(prog="atlas github")
    ap.add_argument("--db", help=f"SQLite path (default: {DEFAULT_DB})")
    sub = ap.add_subparsers(dest="cmd", required=True)

    p_scan = sub.add_parser("scan", help="Harvest GitHub repos/access into local SQLite snapshot")
    p_scan.add_argument("--with-secure", action="store_true", help="Run `gh secure status` on active public repos")
    p_scan.add_argument("--all-secure", action="store_true", help="Include private repos when --with-secure is set")
    p_scan.add_argument("--limit", type=int, default=0, help="Limit repos scanned (0 = all)")
    p_scan.set_defaults(func=cmd_scan)

    p_audit = sub.add_parser("audit", help="Audit latest snapshot for security/access findings")
    p_audit.add_argument("--json", action="store_true")
    p_audit.set_defaults(func=cmd_audit)

    p_lose = sub.add_parser("lose", help="Show repos owned/accessed by an account")
    p_lose.add_argument("account")
    p_lose.set_defaults(func=cmd_lose)

    p_diff = sub.add_parser("diff", help="Diff edges between the last two snapshots")
    p_diff.set_defaults(func=cmd_diff)

    p_pos = sub.add_parser("posture", help="Fast local posture lookup for a single owner/repo")
    p_pos.add_argument("repo")
    p_pos.add_argument("--json", action="store_true")
    p_pos.set_defaults(func=cmd_posture)

    args = ap.parse_args()
    return args.func(args)


if __name__ == "__main__":
    raise SystemExit(main())
