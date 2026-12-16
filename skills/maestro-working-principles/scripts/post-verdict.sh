#!/usr/bin/env bash
# post-verdict.sh [--head-moved] <pr> <head-sha> <verdict-file | ->
# Posts a review or QA note on PR <pr> as a plain comment, never a PR
# review; - reads the note from stdin. Its first line must be bare (no
# fence, quote or markup) and open with one of the forms the skills read,
# naming <head-sha> in full, 40 hex:
#   Review: GO at <sha>            Kickback: <n> blocker(s) at <sha>
#   Escalation: review at <sha>    QA: pass at <sha>
#   Kickback: QA fail at <sha>     Escalation: QA at <sha>
#   Rereview: QA at <sha>          Rereview: pass at <sha>
#   Rereview: <n> blockers at <sha>
# An Escalation's second line is "Reason: round-cap|gate-starved|owner|other",
# round-cap with, and only with, a first line "Escalation: review at <sha>:
# round cap", and a round-cap note lists the blockers still standing
# under "Follow-ups:", as the build rules (references/build.md) say.
# The PR's head must be <head-sha>. --head-moved posts anyway after a
# later push, for a note the skill says to post at the sha it checked.
# Exit 0: posted, the comment id on stdout; 1: refused and nothing
# posted: the first line has no such form, names another sha, an
# Escalation breaks the rule above, or the PR's head isn't <head-sha>;
# 2: usage; 6: gh couldn't read the PR or post the comment, so read the
# PR's comments before trying again; 7: origin isn't
# on GitHub or gh is missing (on-github.sh), so post the note by hand.
# Each but 0 and 2 gives its reason in one stderr line. After a post, in
# a git repo whose maestro/stats.jsonl has no row for <pr> at <head-sha>,
# it warns on stderr that stat.sh didn't log the run; the exit stays 0.
set -euo pipefail
die() { echo "post-verdict: $2" >&2; exit "$1"; }
moved=
if [[ ${1-} == --head-moved ]]; then moved=1; shift; fi
[[ $# == 3 ]] || die 2 'usage: post-verdict.sh [--head-moved] <pr> <head-sha> <verdict-file | ->'
pr=$1 head=$2 src=$3
[[ $pr =~ ^[0-9]+$ && $head =~ ^[0-9a-f]{40}$ ]] || die 2 'bad argument: pr is a number, head-sha 40 hex'
bash "$(dirname -- "${BASH_SOURCE[0]}")/../../maestro-working-principles/scripts/on-github.sh" post-verdict || exit
source "$(dirname -- "${BASH_SOURCE[0]}")/../../maestro-working-principles/scripts/pr.sh"
tmp=$(mktemp) || die 6 "couldn't make a temp file"
trap 'rm -f "$tmp"' EXIT
if [[ $src == - ]]; then cat >"$tmp"; else [[ -f $src ]] || die 2 "no file $src"; cat -- "$src" >"$tmp"; fi
first=$(head -n 1 "$tmp")
first=${first%$'\r'}
re='^(Review: GO|Kickback: [0-9]+ blockers?|Kickback: QA fail|Escalation: review|Escalation: QA|QA: pass|Rereview: QA|Rereview: pass|Rereview: [0-9]+ blockers?) at ([0-9a-f]{40})([^[:alnum:]]|$)'
[[ $first =~ $re ]] || die 1 "first line isn't a bare verdict naming a full sha: ${first:0:80}"
[[ ${BASH_REMATCH[2]} == "$head" ]] || die 1 "first line names ${BASH_REMATCH[2]}, not $head"
if [[ ${BASH_REMATCH[1]} == Escalation:* ]]; then
	reason=$(sed -n 2p "$tmp")
	reason=${reason%$'\r'}
	re='^Reason: (round-cap|gate-starved|owner|other)[[:blank:]]*$'
	[[ $reason =~ $re ]] || die 1 "an Escalation's second line must be \"Reason: round-cap|gate-starved|owner|other\", not: ${reason:0:60}"
	reason=${BASH_REMATCH[1]} cap=no is=no
	[[ $first != "Escalation: review at $head: round cap"* ]] || cap=yes
	[[ $reason != round-cap ]] || is=yes
	[[ $cap == "$is" ]] ||
		die 1 "Reason: round-cap goes with, and only with, a first line \"Escalation: review at <sha>: round cap\""
	if [[ $reason == round-cap ]]; then
		fu=$(tr -d '\r' <"$tmp" | awk '/^[[:blank:]]*Follow-ups:/ { f = 1; sub(/^[[:blank:]]*Follow-ups:[[:blank:]]*/, ""); if ($0 != "") print; next }
			f && /^[[:blank:]]*- / { print; next } f { exit }' | grep -viE '^[[:blank:]]*(- )?none[[:blank:].]*$' || true)
		[[ -n $fu ]] || die 1 "Reason: round-cap needs \"Follow-ups:\" then each standing blocker, one \"- F<n> [blocker] ... Invariant: ... Sweep: ...\" line each"
	fi
fi
now=$(maestro_pr view "$pr" --json headRefOid --jq .headRefOid) || die 6 "gh couldn't read PR $pr"
[[ $now =~ ^[0-9a-f]{40}$ ]] || die 6 "gh gave PR $pr no head sha"
[[ $now == "$head" || -n $moved ]] || die 1 "PR $pr's head is $now, not $head"
id=$(maestro_comment "$pr" "$tmp") || die 6 "gh couldn't post on PR $pr"
[[ $id =~ ^[0-9]+$ ]] || die 6 "post on PR $pr gave no comment id: ${id:0:80}"
if common=$(git rev-parse --git-common-dir 2>/dev/null); then
	grep -qF "\"pr\":$((10#$pr)),\"head\":\"$head\"" "$common/maestro/stats.jsonl" 2>/dev/null ||
		echo "post-verdict: no stats row for $pr@${head:0:12}; run stat.sh" >&2
fi
echo "$id"
