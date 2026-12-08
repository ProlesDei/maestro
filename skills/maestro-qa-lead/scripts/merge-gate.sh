#!/usr/bin/env bash
# merge-gate.sh [--dry-run] [--spec] <pr>
# For a person or the chief of staff only: no review, QA, engineer or
# other worker session runs it. QA merges a ticket's PR with
# merge-reviewed.sh; this merges a PR whose review and QA passed its head.
# It reads the PR's comments by the repo's owner, members and
# collaborators or the gh user it runs as, as review-prep.sh does, and
# requires all of:
#   - the PR is open, comes from this repo (no fork) and targets the
#     base branch the agent notes declare (base-branch.sh), else the
#     repo's default branch;
#   - review's latest verdict (a Review:, a Rereview: pass or Rereview:
#     <n> blockers, or a Kickback: that isn't a Kickback: QA fail) is
#     `Review: GO at <head>` or, after a round cap, `Rereview: pass at
#     <head>`; with --spec, a spec PR, which skips QA, a GO at tier 0;
#   - QA's latest verdict (a QA: pass or a Kickback: QA fail) is
#     `QA: pass at <head>`, unless --spec;
#   - no Kickback:, Escalation: or Rereview: but a Rereview: pass at
#     <head> came after either.
# <head> is the PR's headRefOid now. Then it runs
#   gh pr merge <pr> --merge --delete-branch --match-head-commit <head>
# and --dry-run prints that command instead. Before either, it prints on
# stderr the latest review or QA Escalation's Follow-ups: list, what stays
# open, and warns of an old Escalation with no Reason: line.
# Exit 0: merged, the merge commit on stdout (--dry-run: the command);
# 1: refused, a check above failed; 2: usage; 5: not merged (queued,
# auto-merge or refused), with gh's reason; 6: gh couldn't read the
# state, so reread the PR; 7: origin isn't on GitHub or gh is missing
# (on-github.sh). Each but 0 and 2 gives its reason in one stderr line.
set -euo pipefail
die() { echo "merge-gate: $2" >&2; exit "$1"; }
dry='' spec=''
while [[ ${1-} == --* ]]; do
	case $1 in
	--dry-run) dry=1 ;;
	--spec) spec=1 ;;
	*) die 2 "unknown flag $1" ;;
	esac
	shift
done
[[ $# == 1 && $1 =~ ^[0-9]+$ ]] || die 2 'usage: merge-gate.sh [--dry-run] [--spec] <pr>'
pr=$1
bash "$(dirname -- "${BASH_SOURCE[0]}")/../../maestro-working-principles/scripts/on-github.sh" merge-gate || exit
fields=state,headRefOid,baseRefName,isCrossRepository,mergeCommit
view=$(gh pr view "$pr" --json "$fields") || die 6 "gh couldn't read PR $pr"
main=$(bash "$(dirname -- "${BASH_SOURCE[0]}")/../../maestro-working-principles/scripts/base-branch.sh") ||
	die 2 "the agent notes' Base branch: line names no valid branch"
[[ -n $main ]] || { main=$(gh repo view --json defaultBranchRef --jq .defaultBranchRef.name) && [[ -n $main ]]; } ||
	die 6 "gh couldn't read the repo's default branch"
head=$(jq -r .headRefOid <<<"$view")
[[ $head =~ ^[0-9a-f]{40}$ ]] || die 6 "gh gave PR $pr no head sha"
why=$(jq -r --arg main "$main" '[
	if .state != "OPEN" then "state \(.state)" else empty end,
	if .baseRefName != $main then "base \(.baseRefName) isn'"'"'t \($main)" else empty end,
	if .isCrossRepository then "fork" else empty end] | join(", ")' <<<"$view")
[[ -z $why ]] || die 1 "PR $pr: $why"
me=$(gh api user --jq .login) && [[ -n $me ]] || die 6 "gh couldn't read its own login"
comments=$(gh api --paginate "repos/{owner}/{repo}/issues/$pr/comments") || die 6 "gh couldn't read PR $pr's comments"
firsts=$(jq -r --arg me "$me" \
	'.[] | select(.author_association == "OWNER" or .author_association == "MEMBER" or .author_association == "COLLABORATOR" or ($me != "" and .user.login == $me)) | .body | split("\n") | map(select(test("\\S") and (test("^\\s*```") | not))) | (.[0] // "") | sub("^[\\s*_#`]+"; "")' <<<"$comments") ||
	die 6 "gh couldn't read PR $pr's comments"
# sha_after <line> <text>: the full sha right after the first <text>.
sha_after() {
	[[ $1 == *"$2"* ]] || return 0
	[[ ${1#*"$2"} =~ ^([0-9a-f]{40})([^[:alnum:]]|$) ]] && echo "${BASH_REMATCH[1]}"
	return 0
}
n=0 rv='' rv_n=0 qa='' qa_n=0 stop='' stop_n=0
while IFS= read -r l; do
	n=$((n + 1))
	case $l in
	"QA: pass"* | "Kickback: QA fail"*) qa=$l qa_n=$n ;;
	"Review:"* | "Kickback:"* | "Rereview: pass"* | "Rereview: "[0-9]*) rv=$l rv_n=$n ;;
	esac
	case $l in
	"Rereview: pass"*) ;;
	"Kickback:"* | "Escalation:"* | "Rereview:"*)
		[[ $(sha_after "$l" " at ") != "$head" ]] || stop=$l stop_n=$n
		;;
	esac
done <<<"$firsts"
[[ $(sha_after "$rv" "Review: GO at ") == "$head" || $(sha_after "$rv" "Rereview: pass at ") == "$head" ]] ||
	die 1 "no review GO at head $head; review's latest verdict: ${rv:-none}"
if [[ -n $spec ]]; then
	re='\), tier 0(,|$)'
	[[ $rv =~ $re ]] || die 1 "--spec needs review's GO at tier 0: ${rv:0:80}"
else
	[[ $(sha_after "$qa" "QA: pass at ") == "$head" ]] ||
		die 1 "no QA pass at head $head; QA's latest verdict: ${qa:-none}"
fi
((stop_n < rv_n)) && { [[ -n $spec ]] || ((stop_n < qa_n)); } ||
	die 1 "a later note at head $head stops the merge: ${stop:0:80}"
# Each review or QA Escalation: an old one with no Reason: line warns;
# the latest one that lists Follow-ups prints them for whoever merges.
jq -rs --arg me "$me" '[.[][] | select(.author_association == "OWNER" or .author_association == "MEMBER" or .author_association == "COLLABORATOR" or ($me != "" and .user.login == $me))
	| .body | split("\n") | map(sub("\r$"; ""))
	| (map(select(test("\\S") and (test("^\\s*```") | not))) | (.[0] // "") | sub("^[\\s*_#`]+"; "")) as $f
	| select($f | test("^Escalation: (review|QA) at "))
	| ([to_entries[] | select(.value | test("^\\s*Follow-ups:")) | .key] | .[0]) as $i
	| {f: $f, old: (any(.[]; test("^Reason: ")) | not),
		fu: (if $i == null then [] else [.[$i] | sub("^\\s*Follow-ups:\\s*"; "") | select(test("\\S"))]
			+ (.[$i + 1:] | ([to_entries[] | select(.value | test("^\\s*- ") | not) | .key] | .[0]) as $e | if $e == null then . else .[:$e] end) end
			| map(select(test("^\\s*(- )?none[\\s.]*$"; "i") | not)))}]
	| (map(select(.old)) | length | select(. > 0) | "merge-gate: warning: \(.) old Escalation(s) without Reason: treated as other"),
	(map(select(.fu != [])) | last // empty | "merge-gate: open follow-ups from \(.f[0:80]):", (.fu[] | "  \(.)"))' <<<"$comments" >&2 ||
	die 6 "jq couldn't read PR $pr's escalations"
cmd=(gh pr merge "$pr" --merge --delete-branch --match-head-commit "$head")
if [[ -n $dry ]]; then
	echo "${cmd[*]}"
	exit 0
fi
out=$("${cmd[@]}" 2>&1) || true
out=${out//$'\n'/ }
view=$(gh pr view "$pr" --json "$fields") || die 6 "merge state unknown: gh couldn't read PR $pr: $out"
[[ $(jq -r .state <<<"$view") == MERGED ]] || die 5 "not merged: ${out:-gh said nothing}"
merge=$(jq -r '.mergeCommit.oid // ""' <<<"$view")
[[ $merge =~ ^[0-9a-f]{40}$ ]] || die 6 "merge state unknown: PR $pr merged with no merge commit"
echo "$merge"
