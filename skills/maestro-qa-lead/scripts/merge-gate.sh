#!/usr/bin/env bash
# merge-gate.sh [--dry-run] [--spec] <pr>
# For a person or the chief of staff only: no review, QA, engineer or
# other worker session runs it. QA merges a ticket's PR with
# merge-reviewed.sh; this merges a PR whose review and QA passed its head.
# It reads the PR's comments by the repo's owner, members and
# collaborators or the gh user it runs as, as review-prep.sh does, and
# requires all of:
#   - the PR is open, comes from this repo (no fork) and targets the
#     project's base branch (resolve-base.sh);
#   - review's latest verdict (a Review:, a Rereview: pass or Rereview:
#     <n> blockers, or a Kickback: that isn't a Kickback: QA fail) is
#     `Review: GO at <head>` or, after a round cap, `Rereview: pass at
#     <head>`; with --spec, a spec PR, which skips QA, a GO at tier 0;
#   - QA's latest verdict (a QA: pass or a Kickback: QA fail) is
#     `QA: pass at <head>`, unless --spec;
#   - no Kickback:, Escalation: or Rereview: but a Rereview: pass at
#     <head>, and no failure-looking first line (QA: FAIL, NO-GO, ...)
#     naming <head>, a prefix of it or no sha, came after either, except
#     a Kickback: QA fail at <head> that a later QA: pass at <head> cites
#     by comment id.
# It reads each first line without case or leading markdown (#, >, *, _,
# backticks). A pass-looking first line in no form post-verdict.sh posts
# never counts: it's skipped with an "off-format verdict ignored" line.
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
# Exit 10 stops the merge until GH_REPO matches the settings remote or is unset.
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
source "$(dirname -- "${BASH_SOURCE[0]}")/../../maestro-working-principles/scripts/pr.sh"
fields=state,headRefOid,baseRefName,isCrossRepository,mergeCommit
view=$(maestro_pr view "$pr" --json "$fields") || die 6 "gh couldn't read PR $pr"
head=$(jq -r .headRefOid <<<"$view")
[[ $head =~ ^[0-9a-f]{40}$ ]] || die 6 "gh gave PR $pr no head sha"
target=$(jq -r 'select(.state == "OPEN" and .isCrossRepository == false) | .baseRefName' <<<"$view")
me=$(maestro_api user --jq .login) && [[ -n $me ]] || die 6 "gh couldn't read its own login"
comments=$(maestro_comments "$pr") || die 6 "gh couldn't read PR $pr's comments"
source "$(dirname -- "${BASH_SOURCE[0]}")/../../maestro-working-principles/scripts/resolve-base.sh"
incomplete=''
trusted=$(resolve_base --merge "$target") || case $? in
	2) die 2 "the agent notes' Base branch: line names no valid branch" ;;
	3) incomplete=1 ;;
	*) die 6 "no trusted base branch" ;;
esac
read -r main oid _ <<<"$trusted"
why=$(jq -r --arg main "$main" '[
	if .state != "OPEN" then "state \(.state)" else empty end,
	if .baseRefName != $main then "base \(.baseRefName) isn'"'"'t \($main)" else empty end,
	if .isCrossRepository then "fork" else empty end] | join(", ")' <<<"$view")
[[ -z $why ]] || die 1 "action=stop: PR $pr: $why"
firsts=$(jq -r --arg me "$me" \
	'.[] | select(.author_association == "OWNER" or .author_association == "MEMBER" or .author_association == "COLLABORATOR" or ($me != "" and .user.login == $me)) | ([.id, (.body | scan("(?<![0-9A-Za-z])[0-9]{6,}(?![0-9A-Za-z])"))] | join(" ")) + "|" + (.body | split("\n") | map(select(test("\\S") and (test("^\\s*```") | not))) | (.[0] // "") | sub("^[\\s*_#`>]+"; ""))' <<<"$comments") ||
	die 6 "gh couldn't read PR $pr's comments"
# sha_after <line> <text>: the full sha right after the first <text>.
sha_after() {
	[[ $1 == *"$2"* ]] || return 0
	[[ ${1#*"$2"} =~ ^([0-9a-f]{40})([^[:alnum:]]|$) ]] && echo "${BASH_REMATCH[1]}"
	return 0
}
# fail: a failure-looking first line. pass: the pass forms post-verdict.sh
# posts. pass_like: any other line that reads as a pass.
fail='^((qa|review|rereview|code review)[[:space:]]*:?[[:space:]]*)?(fail|fails|failed|failure|no-go|nogo|no go|kickback|rejected|changes requested|[0-9]+ blockers?)([^[:alnum:]]|$)'
pass='^(review: go|qa: pass|rereview: pass) at [0-9a-f]{40}([^[:alnum:]]|$)'
pass_like='^((qa|review|rereview|code review)[^[:alnum:]]*)?(pass|passes|passed|go|lgtm|approved?|ship it)([^[:alnum:]-]|$)'
sha='(^|[^[:alnum:]])([0-9a-f]{7,40})([^[:alnum:]]|$)'
n=0 rv='' rv_n=0 qa='' qa_n=0 stop='' stop_n=0
open='' qstop='' qstop_n=0
while IFS= read -r row; do
	n=$((n + 1)) l=${row#*|} cites=" ${row%%|*} "
	id=${row%%[ |]*}
	v=$(tr '[:upper:]' '[:lower:]' <<<"$l")
	if [[ $v == "kickback: qa fail at "* && $(sha_after "$v" "qa fail at ") == "$head" ]]; then
		qa=$v qa_n=$n open="$open $id:$n"
		continue
	elif [[ $v == "qa: pass at "* && $(sha_after "$v" "qa: pass at ") == "$head" ]]; then
		left=''
		for q in $open; do [[ $cites == *" ${q%:*} "* ]] || left="$left $q"; done
		open=$left
	fi
	if [[ $v =~ $fail ]]; then
		if [[ $v =~ $sha ]]; then [[ $head != "${BASH_REMATCH[2]}"* ]] || stop=$l stop_n=$n; else stop=$l stop_n=$n; fi
	elif [[ ! $v =~ $pass && $v =~ $pass_like ]]; then
		echo "merge-gate: off-format verdict ignored: ${l:0:80}; repost with post-verdict.sh" >&2
		continue
	fi
	case $v in
	"qa: pass"* | "kickback: qa fail"*) qa=$v qa_n=$n ;;
	"review:"* | "kickback:"* | "rereview: pass"* | "rereview: "[0-9]*) rv=$v rv_n=$n ;;
	esac
	case $v in
	"rereview: pass"*) ;;
	"kickback:"* | "escalation:"* | "rereview:"*)
		[[ $(sha_after "$v" " at ") != "$head" ]] || stop=$l stop_n=$n
		;;
	esac
done <<<"$firsts"
# A stop counts unless review's latest verdict and QA's (review's alone
# with --spec) both came after it, as the latest verdict of each kind is
# the one that counts: a failure is undone only by a newer pass.
((stop_n == 0 || (stop_n < rv_n && (spec || stop_n < qa_n)))) ||
	die 1 "action=stop: a later note at head $head stops the merge: ${stop:0:80}"
[[ -z $open ]] || qstop=${open##* } qstop_n=${open##*:}
((qstop_n == 0 || (qstop_n < rv_n && (spec || qstop_n < qa_n)))) ||
	die 1 "action=stop: a QA fail at head $head stops the merge: no later QA: pass there cites comment ${qstop%:*}"
[[ $(sha_after "$rv" "review: go at ") == "$head" || $(sha_after "$rv" "rereview: pass at ") == "$head" ]] ||
	die 1 "action=review: no review GO at head $head; review's latest verdict: ${rv:-none}"
if [[ -n $spec ]]; then
	re='\), tier 0(,|$)'
	[[ $rv =~ $re ]] || die 1 "action=review: --spec needs review's GO at tier 0: ${rv:0:80}"
else
	[[ $(sha_after "$qa" "qa: pass at ") == "$head" ]] ||
		die 1 "action=qa: no QA pass at head $head; QA's latest verdict: ${qa:-none}"
fi
# Each review or QA Escalation: an old one with no Reason: line warns;
# the latest one that lists Follow-ups prints them for whoever merges.
jq -rs --arg me "$me" '[.[][] | select(.author_association == "OWNER" or .author_association == "MEMBER" or .author_association == "COLLABORATOR" or ($me != "" and .user.login == $me))
	| .body | split("\n") | map(sub("\r$"; ""))
	| (map(select(test("\\S") and (test("^\\s*```") | not))) | (.[0] // "") | sub("^[\\s*_#`>]+"; "")) as $f
	| select($f | test("^Escalation: (review|QA) at "; "i"))
	| ([to_entries[] | select(.value | test("^\\s*Follow-ups:")) | .key] | .[0]) as $i
	| {f: $f, old: (any(.[]; test("^Reason: ")) | not),
		fu: (if $i == null then [] else [.[$i] | sub("^\\s*Follow-ups:\\s*"; "") | select(test("\\S"))]
			+ (.[$i + 1:] | ([to_entries[] | select(.value | test("^\\s*- ") | not) | .key] | .[0]) as $e | if $e == null then . else .[:$e] end) end
			| map(select(test("^\\s*(- )?none[\\s.]*$"; "i") | not)))}]
	| (map(select(.old)) | length | select(. > 0) | "merge-gate: warning: \(.) old Escalation(s) without Reason: treated as other"),
	(map(select(.fu != [])) | last // empty | "merge-gate: open follow-ups from \(.f[0:80]):", (.fu[] | "  \(.)"))' <<<"$comments" >&2 ||
	die 6 "jq couldn't read PR $pr's escalations"
source "$(dirname -- "${BASH_SOURCE[0]}")/merge-policy.sh"
[[ $oid != - ]] || die 9 "couldn't read $main"
check_gate_policy "$main" "$oid"
check_setup "$main" "$oid" "$head"
[[ -z $incomplete ]] || die 6 "no trusted base branch"
cmd=(merge "$pr" --merge --delete-branch --match-head-commit "$head")
if [[ -n $dry ]]; then
	maestro_pr_command "${cmd[@]}"
	exit 0
fi
source "$(dirname -- "${BASH_SOURCE[0]}")/post-release.sh"
release_url=$(post_release_url "$trusted")
rest_branch=''
merge_at_base() {
	local expected=$1 target fields=$fields
	if [[ ${maestro_gh_mode:?} == rest ]]; then
		fields+=,headRefName
	fi
	view=$(maestro_pr view "$pr" --json "$fields") || die 6 "not merged: gh couldn't read PR $pr"
	target=$(jq -er .baseRefName <<<"$view") || die 6 "not merged: couldn't read PR $pr's base"
	[[ $target == "$expected" ]] || die 1 "action=stop: PR $pr: base $target isn't $expected"
	jq -e --arg head "$head" '.state == "OPEN" and .isCrossRepository == false and .headRefOid == $head' <<<"$view" >/dev/null ||
		die 1 "action=stop: PR $pr changed before merge"
	if [[ $maestro_gh_mode == rest ]]; then
		rest_branch=$(jq -er 'select(.headRefName != .baseRefName) | .headRefName | split("/") | map(@uri) | join("/")' <<<"$view") ||
			die 1 "action=stop: invalid head branch for PR $pr"
		cmd=(merge "$pr" --merge --match-head-commit "$head")
	fi
	out=$(maestro_pr "${cmd[@]}" 2>&1) || {
		[[ $? != 8 ]] || die 8 "$out"
		rest_branch=''
	}
}
merge_at_base "$main"
out=${out//$'\n'/ }
view=$(maestro_pr view "$pr" --json "$fields") || die 6 "merge state unknown: gh couldn't read PR $pr: $out"
[[ $(jq -r .state <<<"$view") == MERGED ]] || die 5 "not merged: ${out:-gh said nothing}"
[[ $(jq -r .baseRefName <<<"$view") == "$main" ]] || die 1 "action=stop: PR $pr merged outside $main"
merge=$(jq -r '.mergeCommit.oid // ""' <<<"$view")
[[ $merge =~ ^[0-9a-f]{40}$ ]] || die 6 "merge state unknown: PR $pr merged with no merge commit"
if [[ -n $rest_branch ]] && ref=$(maestro_api "${maestro_repo:?}/git/ref/heads/$rest_branch" 2>/dev/null) &&
	[[ $(jq -r .object.sha <<<"$ref") == "$head" ]]; then
	maestro_api -X DELETE "$maestro_repo/git/refs/heads/$rest_branch" >/dev/null 2>&1 || true
fi
echo "$merge"
post_release_report "$release_url"
