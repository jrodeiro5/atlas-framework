#!/usr/bin/env python3
"""Read repository behavior specs. Never execute commands in a spec."""
import argparse
from datetime import date
from pathlib import Path
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
SECTIONS = ("Objective", "Requirements", "Acceptance criteria", "Out of scope", "Code")


def parse(path):
    body = path.read_text(encoding="utf-8")
    header = re.match(
        r"---\ncreated: (\d{4}-\d{2}-\d{2})\nupdated: (\d{4}-\d{2}-\d{2})\n"
        r"status: (accepted|proposed)\n---\n", body)
    if not header:
        raise ValueError("expected created, updated and status frontmatter")
    created, updated, status = header.groups()
    if date.fromisoformat(created) > date.fromisoformat(updated):
        raise ValueError("updated precedes created")
    parts = re.split(r"^## (.+)$", body, flags=re.M)
    if tuple(parts[1::2]) != SECTIONS or not all(p.strip() for p in parts[2::2]):
        raise ValueError("expected nonempty sections: " + ", ".join(SECTIONS))
    criteria = re.findall(r"^- (AC-\d+):[ \t]+\S", parts[6], re.M)
    if not criteria or len(criteria) != len(set(criteria)) or len(criteria) != len(parts[6].strip().splitlines()):
        raise ValueError("expected unique '- AC-01: outcome' lines")
    paths = set()
    for line in parts[-1].strip().splitlines():
        match = re.fullmatch(r"- `([^`]+)`", line)
        if not match:
            raise ValueError("expected '- `relative/path`' in Code")
        name = match[1]
        target = ROOT / name
        if (Path(name).is_absolute() or ".." in Path(name).parts or str(Path(name)) != name
                or ROOT not in target.resolve().parents or not target.is_file()):
            raise ValueError(f"missing or invalid code path: {name}")
        paths.add(name)
    return status, paths


def impact_paths(args):
    if args.action != "impact" or args.paths:
        return set(args.paths)
    diff = subprocess.check_output(
        ["git", "diff", "--no-renames", "--name-only", "-z", "HEAD", "--"], cwd=ROOT)
    return set(diff.decode(errors="surrogateescape").split("\0")) - {""}


def main():
    parser = argparse.ArgumentParser(prog="atlas spec")
    parser.add_argument("action", choices=("list", "check", "impact"))
    parser.add_argument("paths", nargs="*", help="repo-relative files; default: tracked changes vs HEAD")
    args = parser.parse_args()
    if args.paths and args.action != "impact":
        parser.error("only impact accepts paths")
    index = (ROOT / "REQUIREMENTS.md").read_text(encoding="utf-8")
    links = re.findall(r"\]\((docs/specs/[^)]+\.md)\)", index)
    specs = sorted((ROOT / "docs/specs").glob("*.md"))
    if not specs or sorted(links) != [str(p.relative_to(ROOT)) for p in specs]:
        raise ValueError("REQUIREMENTS.md must link every spec exactly once, with no dangling specs")
    changed = impact_paths(args)
    failed = False
    mapped = set()
    for path in specs:
        name = str(path.relative_to(ROOT))
        try:
            status, paths = parse(path)
        except (ValueError, OSError) as exc:
            print(f"{name}: {exc}", file=sys.stderr)
            failed = True
            continue
        hits = changed & (paths | {name})
        mapped.update(hits)
        if args.action == "list" or hits:
            print(name, status, *sorted(hits))
    if args.action == "impact":
        for name in sorted(changed - mapped):
            print("unmapped:", name)
    if args.action == "check" and not failed:
        print(f"{len(specs)} specs: index, structure and code paths valid")
    return int(failed)


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        sys.exit(str(error))
