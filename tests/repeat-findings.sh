#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cat > "$tmp/gh" <<'MOCK'
#!/usr/bin/env bash
set -eu
case "$*" in
  "api user --jq .login") echo reviewer ;;
  "api --method GET --paginate repos/{owner}/{repo}/issues/comments -f since="*" -f per_page=100") cat "$fixture" ;;
  *) exit 2 ;;
esac
MOCK
chmod +x "$tmp/gh"
export PATH="$tmp:$PATH" fixture="$tmp/comments"
finding='- F1 [blocker, auto-fix] src/a:10 (save): retry lost key. Invariant: Keep retry keys. Sweep: checked saves. Fix: reuse key.'
comment() {
  jq -nc --arg url "repo/$1#issuecomment-1" --arg who "${3-MEMBER}" --arg body "$2" \
    --arg date "${4-$(date -u +%FT%TZ)}" \
    '[{html_url: $url, body: $body, created_at: $date, author_association: $who}]'
}
note() { printf '%s\n%s' "$1" "$finding"; }
{
  comment pull/1 "$(note 'Kickback: 1 blocker at abc')"
  comment pull/1 "$(note 'Rereview: 1 blocker at def')"
  comment pull/3 "$(note 'Kickback: QA fail at abc')"
  comment pull/4 "$(note 'Kickback: 1 blocker at abc')" CONTRIBUTOR
  comment issues/5 "$(note 'Review: blockers')"
  comment pull/6 "$(note 'Review: blockers')" OWNER 2000-01-01T00:00:00Z
} > "$fixture"
report=skills/maestro-code-review/scripts/repeat-findings.sh
[[ $(bash "$report") == 'No recurring blocker findings.' ]]
echo 'ok: no recurring blockers'
finding=${finding/src\/a:10/src\/b:20}
comment pull/2 "$(note 'Review: NO-GO')" >> "$fixture"
expected='2 PRs | keep retry keys
  Files: src/a, src/b
  PRs: repo/pull/1 repo/pull/2'
[[ $(bash "$report" 7) == "$expected" ]]
echo 'ok: recurring blockers grouped across PRs'
finding='- F3 [blocker] src/c:15 (load): skipped lock. Sweep: Shared writes. Fix: take lock.'
comment pull/2 "$(note 'Kickback: 1 blocker at abc')" > "$fixture"
finding=${finding/src\/c:15/src\/d:25}
comment pull/7 "$(note 'Rereview: 1 blocker at def')" >> "$fixture"
finding='- F8 [blocker] lib/io:40 (flush): drops errors.'
comment pull/8 "$(note 'NO-GO')" >> "$fixture"
finding='- F4 [blocker] lib/io:55 (flush): ignores return value.'
comment pull/9 "$(note 'Review: blockers')" >> "$fixture"
expected='2 PRs | lib/io | flush
  Files: lib/io
  PRs: repo/pull/8 repo/pull/9
2 PRs | shared writes
  Files: src/c, src/d
  PRs: repo/pull/2 repo/pull/7'
[[ $(bash "$report") == "$expected" ]]
echo 'ok: sweep and legacy file/function groups'
