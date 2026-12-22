#!/bin/bash
# Owner-run setup for the public Free repository. Never run this from CI.
set -euo pipefail
repo=repos/ivnad95/HK
name='Protect Housekeeper Free main'
api() { gh api --hostname github.com "$@"; }
if [[ -n "${CI:-}" || -n "${GITHUB_ACTIONS:-}" ]]; then
  echo "Run locally as the repository owner." >&2
  exit 1
fi
if [[ $# -gt 1 || ( $# -eq 1 && $1 != --apply ) ]]; then
  echo "Usage: bash protect.sh [--apply]" >&2
  exit 2
fi
[[ "$(api user --jq .login)" == ivnad95 ]] || { echo "Expected owner ivnad95." >&2; exit 1; }
info=$(api "$repo")
jq -e '.id == 1479913560 and .full_name == "ivnad95/HK" and .permissions.admin and .visibility == "public" and .default_branch == "main"' <<<"$info" >/dev/null || {
  echo "Repository identity, visibility, branch or admin permission mismatch." >&2
  exit 1
}
rules() { api "$repo/rulesets?per_page=100" --paginate --slurp | jq 'add // []'; }
current=$(rules)
jq '{repository: .full_name, protections: .security_and_analysis}' <<<"$info"
jq 'map({name, enforcement})' <<<"$current"
if [[ $# -eq 0 ]]; then
  echo "Use --apply to enable private reporting, dependency alerts, secret scanning, push protection and main deletion/force-push protection."
  exit 0
fi
# Add a narrow ruleset. Never replace or weaken existing rules or require self-review.
if ! jq -e --arg n "$name" 'any(.[]; .name == $n)' <<<"$current" >/dev/null; then
  api "$repo/rulesets" --method POST --input - >/dev/null <<'JSON'
{"name":"Protect Housekeeper Free main","target":"branch","enforcement":"active","conditions":{"ref_name":{"include":["refs/heads/main"],"exclude":[]}},"rules":[{"type":"deletion"},{"type":"non_fast_forward"}]}
JSON
fi
api "$repo/rules/branches/main" --paginate --slurp | jq -e 'add | map(.type) | contains(["deletion","non_fast_forward"])' >/dev/null || {
  echo "Check the active main rules in GitHub settings." >&2
  exit 1
}
echo "Verified main protection against deletion and force pushes."
api "$repo/private-vulnerability-reporting" --method PUT --silent
api "$repo/private-vulnerability-reporting" | jq -e '.enabled == true' >/dev/null
echo "Verified private vulnerability reporting."
api "$repo/vulnerability-alerts" --method PUT --silent
api "$repo/vulnerability-alerts" --method GET --silent
echo "Verified Dependabot alerts."
api "$repo" --method PATCH --input - >/dev/null <<'JSON'
{"security_and_analysis":{"secret_scanning":{"status":"enabled"},"secret_scanning_push_protection":{"status":"enabled"}}}
JSON
api "$repo" | jq -e '.security_and_analysis | .secret_scanning.status == "enabled" and .secret_scanning_push_protection.status == "enabled"' >/dev/null
echo "Verified secret scanning and push protection."
