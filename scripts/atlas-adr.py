#!/usr/bin/env python3 -I
"""atlas-adr.py [active|superseded|proposed|all|check] [repo] [--json]

Deterministic symbolic query over a repo's docs/adr/[0-9]*.md files.
Covers the three questions top-k vector search misses (MOOSEDev, arXiv:2608.13662):
  - set-completeness: every active ADR (not just top-k)
  - supersession: exact replaced-by chains
  - negation/retirement: retired or superseded ADRs excluded from active set
"""
from __future__ import annotations

import glob
import json
import os
import re
import sys
from pathlib import Path

ADR_NUM_RE = re.compile(r"\bADR[- ]?(\d{4})\b", re.I)


def parse_adr(path: Path) -> dict:
    text = path.read_text(encoding="utf-8", errors="replace")
    lines = text.splitlines()
    stem = path.stem
    m_num = re.match(r"^(\d{4})", stem)
    num = m_num.group(1) if m_num else stem
    title = next((l.lstrip("# ").strip() for l in lines if l.startswith("# ")), stem)

    status_line = ""
    in_status = False
    for line in lines:
        if re.match(r"^##\s+Status\b", line, re.I):
            in_status = True
            continue
        if in_status:
            if line.startswith("## "):
                break
            s = line.strip()
            if s:
                status_line = s
                break

    low = status_line.lower()
    if re.match(r"^(superseded|sustituid|replaced)", low):
        state = "superseded"
    elif re.match(r"^(retired|retirad|deprecated|rejected|rechazad|abandoned|abandonad)", low):
        state = "retired"
    elif re.match(r"^(proposed|propuest|draft|borrador)", low):
        state = "proposed"
    elif re.match(r"^(accepted|aceptad|active|activ|partially accepted|parcialmente aceptad|split\b)", low):
        state = "active"
    else:
        state = "unknown"

    refs = sorted({f"ADR-{n}" for n in ADR_NUM_RE.findall(status_line) if n != num})
    return {
        "id": f"ADR-{num}",
        "num": num,
        "state": state,
        "status": status_line,
        "refs": refs,
        "title": title,
        "path": str(path),
    }


def load_adrs(repo: Path) -> list[dict]:
    adr_dir = repo / "docs" / "adr"
    if not adr_dir.is_dir():
        return []
    files = sorted(Path(p) for p in glob.glob(str(adr_dir / "[0-9]*.md")))
    return [parse_adr(p) for p in files]


def main(argv: list[str]) -> int:
    as_json = "--json" in argv
    args = [a for a in argv if a != "--json"]
    cmd = args[0] if args else "active"
    if cmd not in ("active", "superseded", "proposed", "retired", "all", "check"):
        print("usage: atlas adr [active|superseded|proposed|retired|all|check] [repo] [--json]", file=sys.stderr)
        return 2
    repo = Path(args[1]).resolve() if len(args) > 1 else Path.cwd()
    if not (repo / "docs" / "adr").is_dir():
        atlas_root = Path(__file__).resolve().parent.parent
        if len(args) <= 1 and (atlas_root / "docs" / "adr").is_dir():
            repo = atlas_root
    adrs = load_adrs(repo)

    if cmd == "check":
        known = {a["id"] for a in adrs}
        issues = []
        for a in adrs:
            if a["state"] == "unknown":
                issues.append(f"{a['id']}: unrecognized status ({a['status'] or 'missing'})")
            if a["state"] == "superseded":
                missing = [r for r in a["refs"] if r not in known]
                if missing:
                    issues.append(f"{a['id']}: superseded target not found: {', '.join(missing)}")
        if as_json:
            print(json.dumps({"repo": str(repo), "total": len(adrs), "ok": not issues, "issues": issues}))
        elif issues:
            for i in issues:
                print(f"FAIL {i}")
        else:
            print(f"ok: {len(adrs)} ADRs checked in {repo.name} (0 broken supersession refs, 0 unknown statuses)")
        return 1 if issues else 0

    rows = adrs if cmd == "all" else [a for a in adrs if a["state"] == cmd]
    if as_json:
        print(json.dumps({"repo": str(repo), "filter": cmd, "count": len(rows), "adrs": rows}, ensure_ascii=False))
        return 0
    for a in rows:
        extra = f" -> {', '.join(a['refs'])}" if a["state"] == "superseded" and a["refs"] else ""
        print(f"{a['id']}  [{a['state']:10s}]  {a['title']}{extra}")
    print(f"({len(rows)}/{len(adrs)} ADRs matching '{cmd}' in {repo.name})")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
