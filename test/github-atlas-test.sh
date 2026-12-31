#!/bin/bash
# github-atlas-test.sh — stubbed test for scripts/github-atlas.py (no network).
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
sandbox="$(mktemp -d)"
trap 'rc=$?; rm -rf "$sandbox" || true; exit $rc' EXIT

mkdir -p "$sandbox/bin"
db="$sandbox/github-graph.db"

cat >"$sandbox/bin/gh" <<'STUB'
#!/bin/bash
if [[ "$1" == "api" && "$2" == "graphql" ]]; then
  if [[ "${GH_STAGE:-1}" == "1" ]]; then
    cat <<'JSON'
[{
  "data": {
    "viewer": {
      "login": "octocat",
      "repositories": {
        "pageInfo": {"hasNextPage": false, "endCursor": null},
        "nodes": [
          {
            "nameWithOwner": "octocat/demo-framework",
            "owner": {"login": "octocat"},
            "isPrivate": false,
            "isArchived": false,
            "isFork": false,
            "viewerPermission": "ADMIN",
            "defaultBranchRef": {"name": "main"},
            "branchProtectionRules": {"totalCount": 0}
          },
          {
            "nameWithOwner": "partner/shared-repo",
            "owner": {"login": "partner"},
            "isPrivate": true,
            "isArchived": false,
            "isFork": false,
            "viewerPermission": "WRITE",
            "defaultBranchRef": {"name": "main"},
            "branchProtectionRules": {"totalCount": 1}
          },
          {
            "nameWithOwner": "own-org/app",
            "owner": {"login": "own-org", "viewerCanAdminister": true},
            "isPrivate": true,
            "isArchived": false,
            "isFork": false,
            "viewerPermission": "ADMIN",
            "defaultBranchRef": {"name": "main"},
            "branchProtectionRules": {"totalCount": 0}
          },
          {
            "nameWithOwner": "client-org/site",
            "owner": {"login": "client-org", "viewerCanAdminister": false},
            "isPrivate": true,
            "isArchived": false,
            "isFork": false,
            "viewerPermission": "ADMIN",
            "defaultBranchRef": {"name": "main"},
            "branchProtectionRules": {"totalCount": 0}
          }
        ]
      }
    }
  }
}]
JSON
  else
    cat <<'JSON'
[{
  "data": {
    "viewer": {
      "login": "octocat",
      "repositories": {
        "pageInfo": {"hasNextPage": false, "endCursor": null},
        "nodes": [
          {
            "nameWithOwner": "octocat/demo-framework",
            "owner": {"login": "octocat"},
            "isPrivate": false,
            "isArchived": false,
            "isFork": false,
            "viewerPermission": "ADMIN",
            "defaultBranchRef": {"name": "main"},
            "branchProtectionRules": {"totalCount": 1}
          }
        ]
      }
    }
  }
}]
JSON
  fi
  exit 0
fi
if [[ "$1" == "secure" && "$2" == "status" ]]; then
  cat <<'TXT'
  ✗ Branch Protection — not enabled
  ✓ Private Vulnerability Reporting
  ✓ Secret Scanning Push Protection
  ✓ Dependabot Alerts
  ✓ Dependabot Security Updates
  ✗ Code Scanning (CodeQL) — not enabled

  4/6 features enabled
TXT
  exit 0
fi
exit 1
STUB
chmod +x "$sandbox/bin/gh"

fails=0
check() {
  local label="$1" expected="$2" actual="$3"
  if [[ "$expected" == "$actual" ]]; then
    printf 'ok   %s\n' "$label"
  else
    printf 'FAIL %s\n       expected: %s\n       actual:   %s\n' "$label" "$expected" "$actual"
    fails=$((fails + 1))
  fi
}

out1="$(PATH="$sandbox/bin:$PATH" "$root/bin/atlas" github --db "$db" scan --with-secure)"
check "scan records 4 repos and 1 gh-secure check" "yes" \
  "$(grep -q 'repos=4 .* gh-secure=1' <<<"$out1" && echo yes || echo no)"

rc=0
audit_out="$(PATH="$sandbox/bin:$PATH" "$root/bin/atlas" github --db "$db" audit)" || rc=$?
check "audit exits 1 when warnings exist" "1" "$rc"
check "audit flags public repo without branch protection" "yes" \
  "$(grep -q 'public-no-branch-protection: octocat/demo-framework' <<<"$audit_out" && echo yes || echo no)"
check "audit flags third-party write repo" "yes" \
  "$(grep -q 'third-party-write:write: partner/shared-repo' <<<"$audit_out" && echo yes || echo no)"

pos_json="$(PATH="$sandbox/bin:$PATH" "$root/bin/atlas" github --db "$db" posture octocat/demo-framework --json)"
check "posture returns secure_enabled=4" "4" "$(jq -r '.secure_enabled' <<<"$pos_json")"
pos_tp="$(PATH="$sandbox/bin:$PATH" "$root/bin/atlas" github --db "$db" posture partner/shared-repo --json)"
check "posture marks partner/shared-repo as third_party=true" "true" "$(jq -r '.third_party' <<<"$pos_tp")"

# An org the viewer administers is own; repo ADMIN in someone else's org is not
posture_tp() { "$root/bin/atlas" github --db "$db" posture "$1" --json | jq -r '.third_party'; }
check "posture marks an administered org as own" "false" "$(posture_tp own-org/app)"
check "posture keeps repo-admin in a client org as third party" "true" "$(posture_tp client-org/site)"
check "audit skips own org, flags client org" "third-party-write:admin: client-org/site" \
  "$(grep -oE 'third-party-write:admin: .*' <<<"$audit_out")"

lose_out="$(PATH="$sandbox/bin:$PATH" "$root/bin/atlas" github --db "$db" lose partner)"
check "lose lists partner/shared-repo" "yes" "$(grep -q 'OWNS -> repo:partner/shared-repo' <<<"$lose_out" && echo yes || echo no)"

GH_STAGE=2 PATH="$sandbox/bin:$PATH" "$root/bin/atlas" github --db "$db" scan >/dev/null
rc=0
diff_out="$(PATH="$sandbox/bin:$PATH" "$root/bin/atlas" github --db "$db" diff)" || rc=$?
check "diff exits 1 on changes" "1" "$rc"
check "diff reports removed partner/shared-repo edge" "yes" \
  "$(grep -q -- '- account:partner -\[OWNS\]-> repo:partner/shared-repo' <<<"$diff_out" && echo yes || echo no)"

(( fails == 0 )) || { echo "FAILED: $fails"; exit 1; }
echo "ALL OK"
