#!/usr/bin/env bash
# wait-review.sh <pr> <head-sha> [--timeout-min N]
# QA started before review posted its verdict at <head-sha>. Poll the PR's
# comments every 60 seconds, 90 minutes at most, and print one line.
# Exit 0: review's GO at that head (Review: GO at <sha>, Rereview: pass
# at <sha>, or Review: pass <sha>); 1: review's NO-GO at that head (a
# Kickback: that isn't a Kickback: QA fail, Rereview: <n> blockers,
# Review: NO-GO, Review: blockers, a bare NO-GO, or Escalation: review),
# so QA stops and posts nothing; 2: usage; 3: timed out; 4: the PR's
# head moved off <head-sha>; 6: gh failed three polls in a row, or the
# last one before the time ran out; 7: origin isn't on GitHub or gh is
# missing (on-github.sh). qa-gate.sh runs it for one look.
# Like review-prep.sh, it trusts a comment only from the repo's owner,
# members or collaborators or the gh user it runs as.
set -euo pipefail
die() { echo "wait-review: $2" >&2; exit "$1"; }
usage='usage: wait-review.sh <pr> <head-sha> [--timeout-min N]'
[ $# = 2 ] || [ $# = 4 ] || die 2 "$usage"
pr=$1 head=$2 timeout=90
if [ $# = 4 ]; then
	[ "$3" = --timeout-min ] || die 2 "$usage"
	timeout=$4
fi
[[ $pr =~ ^[0-9]+$ && $head =~ ^[0-9a-f]{40}$ && $timeout =~ ^[0-9]+$ ]] || die 2 "bad argument; $usage"
interval=${WAIT_REVIEW_INTERVAL:-60}
[[ $interval =~ ^[0-9]+$ ]] || die 2 'WAIT_REVIEW_INTERVAL must be whole seconds'
bash "$(dirname -- "${BASH_SOURCE[0]}")/../../maestro-working-principles/scripts/on-github.sh" wait-review || exit
source "$(dirname -- "${BASH_SOURCE[0]}")/../../maestro-working-principles/scripts/pr.sh"

# at <line>: whether the line's first sha, of 7 to 40 hex digits, is the
# start of head.
at() {
	[[ $1 =~ (^|[^[:alnum:]])([0-9a-f]{7,40})([^[:alnum:]]|$) ]] && [[ $head == "${BASH_REMATCH[2]}"* ]]
}

# poll: one look. Sets state to go, nogo, moved or wait and line to why;
# returns 1 when gh failed.
poll() {
	local now firsts l
	now=$(maestro_pr view "$pr" --json headRefOid --jq .headRefOid 2>/dev/null) && [ -n "$now" ] || return 1
	if [ "$now" != "$head" ]; then
		state=moved line=$now
		return 0
	fi
	[ -n "${me-}" ] || { me=$(maestro_api user --jq .login 2>/dev/null) && [ -n "$me" ]; } || return 1
	firsts=$(maestro_comments "$pr" 2>/dev/null | jq -r --arg me "$me" \
		'.[] | select(.author_association == "OWNER" or .author_association == "MEMBER" or .author_association == "COLLABORATOR" or .user.login == $me) | .body | split("\n") | map(select(test("\\S") and (test("^\\s*```") | not))) | (.[0] // "") | sub("^[\\s*_#`]+"; "")') ||
		return 1
	state=wait line=
	while IFS= read -r l; do
		case $l in
		"Review: GO at "* | "Review: pass "* | "Rereview: pass at "*) at "$l" && state=go line=$l ;;
		"Kickback: QA fail"*) ;;
		"Kickback:"* | "Rereview: "[0-9]* | "Review: NO-GO"* | "Review: blockers"* | "Escalation: review at "* | NO-GO | NO-GO[!A-Za-z0-9_-]*)
			at "$l" && state=nogo line=$l ;;
		esac
	done <<<"$firsts"
	return 0
}

start=$SECONDS fails=0 me=
while :; do
	if poll; then
		fails=0
		case $state in
		go) echo "wait-review: GO at $head: $line"; exit 0 ;;
		nogo) echo "wait-review: NO-GO at $head: $line"; exit 1 ;;
		moved) echo "wait-review: head moved off $head to $line"; exit 4 ;;
		esac
	else
		fails=$((fails + 1))
		[ "$fails" -lt 3 ] || die 6 "gh couldn't read PR $pr three times in a row"
	fi
	if [ $((SECONDS - start + interval)) -ge $((timeout * 60)) ]; then
		[ "$fails" = 0 ] || die 6 "gh couldn't read PR $pr on the last poll"
		echo "wait-review: no review verdict at $head after $timeout min"
		exit 3
	fi
	sleep "$interval"
done
