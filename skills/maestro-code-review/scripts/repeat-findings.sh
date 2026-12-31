#!/usr/bin/env bash
set -euo pipefail

days=${1-30}
if [ "$#" -gt 1 ] || ! [[ $days =~ ^[1-9][0-9]{0,3}$ ]]; then
  echo "usage: repeat-findings.sh [days: 1-9999]" >&2
  exit 2
fi
source "$(dirname "${BASH_SOURCE[0]}")/../../maestro-working-principles/scripts/on-github.sh"
maestro_pin_github repeat-findings
since=$(jq -nr --argjson days "$days" 'now - $days * 86400 | todateiso8601')
me=$(gh api user --jq .login)
filter=$(dirname "${BASH_SOURCE[0]}")/repeat-findings.jq
report=$(gh api --method GET --paginate 'repos/{owner}/{repo}/issues/comments' \
  -f since="$since" -f per_page=100 |
  jq -c --arg since "$since" --arg me "$me" -f "$filter" |
  jq -rs '
    group_by(.pattern)
    | map({pattern: .[0].pattern, prs: (map(.pr) | unique), files: (map(.file) | unique)})
    | map(select(.prs | length >= 2))
    | sort_by(-(.prs | length), .pattern) | .[:10]
    | if length == 0 then "No recurring blocker findings."
      else .[] | "\(.prs | length) PRs | \(.pattern)\n  Files: \(.files | join(", "))\n  PRs: \(.prs | join(" "))"
      end')
printf '%s\n' "$report"
