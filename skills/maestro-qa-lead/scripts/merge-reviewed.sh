#!/usr/bin/env bash
# QA has posted its verdict. Merge the tested head and check the base.
# Exit 0: merged on the tested base, M on stdout; 1: the PR's head, base,
# state or fork changed since QA; 2: usage; 3: the base moved since QA's
# pass and its new commits touch a file the PR changes; 4: merged onto
# an untested base (main moved, touching none of the PR's files), M on
# stdout; 5: not merged (queued, auto-merge or refused), with gh's reason
# and the auto-merge state; 6: gh or git couldn't read the state, so reread the PR;
# 7: origin isn't on GitHub or gh is missing (on-github.sh).
# Exit 8 leaves the PR open for an outside merger named in the base's
# settings or notes. Exit 9 stops before merge on a settings error.
# Exit 10 stops the merge until GH_REPO matches the settings remote or is unset.
set -euo pipefail
die() { printf 'merge-reviewed: %s\n' "${2//$'\n'/ }" >&2; exit "$1"; }
[[ $# == 4 ]] || die 2 'usage: merge-reviewed.sh pr head base tested_base'
pr=$1 head=$2 base=$3 tested_base=$4
[[ $pr =~ ^[0-9]+$ && $head =~ ^[a-f0-9]{40}$ && $tested_base =~ ^[a-f0-9]{40}$ && -n $base ]] || die 2 'bad argument'
bash "$(dirname -- "${BASH_SOURCE[0]}")/../../maestro-working-principles/scripts/on-github.sh" merge-reviewed || exit
source "$(dirname -- "${BASH_SOURCE[0]}")/../../maestro-working-principles/scripts/pr.sh"
# changed <state>: what differs from what QA tested, comma apart.
changed() {
	jq -er --arg head "$head" --arg base "$base" --arg state "$1" '[
		if .headRefOid != $head then "head \(.headRefOid)" else empty end,
		if .baseRefName != $base then "base \(.baseRefName)" else empty end,
		if .state != $state then "state \(.state)" else empty end,
		if .isCrossRepository then "fork" else empty end] as $why |
		if $why == [] then ""
		else (if .state == "MERGED" then "escalate-merged"
			elif .headRefOid != $head then "rereview"
			else "refuse" end) as $action |
			"action=\($action): PR changed since QA: \($why | join(", "))"
		end' <<<"$view"
}
check_pr() {
	local why
	why=$(changed "$1" 2>/dev/null) || die 6 "couldn't read PR $pr"
	[[ -z $why ]] || die 1 "$why${2-}"
}
fields=headRefOid,baseRefName,isCrossRepository,state,mergeCommit,autoMergeRequest
check_open_pr() {
	view=$(maestro_pr view "$pr" --json "$fields" 2>/dev/null) || die 6 "not merged: gh couldn't read PR $pr"
	check_pr OPEN
}
check_open_pr
principles=$(dirname -- "${BASH_SOURCE[0]}")/../../maestro-working-principles/scripts
source "$principles/resolve-base.sh"
git ls-remote --exit-code "${base_remote:?}" "refs/heads/$base" >/dev/null 2>&1 || {
	[[ $? != 2 ]] || die 3 "base $base moved since QA pass: gone"
	die 6 "not merged: git ls-remote $base_remote failed"
}
trusted=$(resolve_base --merge) || die 9 'no trusted base branch, no Post-release check'
[[ ${trusted%% *} == "$base" ]] || die 1 "action=refuse: $base isn't the project's base branch; ${trusted%% *} is"
read -r _ remote _ <<<"$trusted"
if [[ $remote != "$tested_base" ]]; then
	gd() { git -c diff.relative=false -c diff.external= diff --no-ext-diff --no-renames --name-only "$@" 2>/dev/null; }
	git merge-base --is-ancestor "$tested_base" "$remote" 2>/dev/null &&
		ours=$(gd "$tested_base...$head") && theirs=$(gd "$tested_base" "$remote") ||
		die 3 "base $base moved since QA pass: $remote, and git couldn't compare it"
	both=$(LC_ALL=C comm -12 <(LC_ALL=C sort <<<"$ours") <(LC_ALL=C sort <<<"$theirs") | sed -n 1,3p | paste -sd, -)
	[[ -z $both ]] || die 3 "base $base moved since QA pass: $remote changes $both"
fi
source "$(dirname -- "${BASH_SOURCE[0]}")/merge-policy.sh"
check_merge_policy --commit "$remote"
if ! has "$remote"; then
	git cat-file -e "$head^{commit}" 2>/dev/null ||
		GIT_TERMINAL_PROMPT=0 git fetch -q --no-tags --no-write-fetch-head --recurse-submodules=no --refmap= "$base_remote" "$head" >/dev/null 2>&1 </dev/null ||
		die 6 "not merged: couldn't fetch head $head"
	! has "$head" || die 8 "a person must merge the first ${conf:?}, leave the PR open"
fi
source "$(dirname -- "${BASH_SOURCE[0]}")/post-release.sh"
release_url=$(post_release_url "$trusted")
merge_at_base() {
	local base=$1
	check_open_pr
	out=$(maestro_pr merge "$pr" --merge --match-head-commit "$head" 2>&1) || true
}
merge_at_base "$base"
view=$(maestro_pr view "$pr" --json "$fields" 2>/dev/null) || die 6 "merge state unknown: gh couldn't read PR $pr: $out"
if [[ $(jq -r .state <<<"$view") != MERGED ]]; then
	check_pr OPEN ": $out"
	# A queued or auto-merge PR would merge a later push no one tested.
	maestro_pr merge "$pr" --disable-auto >/dev/null 2>&1 || true
	view=$(maestro_pr view "$pr" --json "$fields" 2>/dev/null) || view='{"autoMergeRequest":"unknown"}'
	checks=$(maestro_pr checks "$pr" --required --json name,bucket 2>/dev/null) || true
	red=$(jq -r '[.[]? | select(.bucket == "fail" or .bucket == "cancel") | .name] | join(", ")' <<<"${checks:-[]}" 2>/dev/null) || red=''
	wait=$(jq -r '[.[]? | select(.bucket == "pending") | .name] | join(", ")' <<<"${checks:-[]}" 2>/dev/null) || wait=''
	action=retry
	if [[ -n $red ]]; then action=red
	elif [[ -n $wait ]]; then action='wait'
	fi
	die 5 "action=$action: not merged: ${out:-gh said nothing}; auto-merge off: $(jq '.autoMergeRequest == null' <<<"$view")${red:+; required checks red: $red}${wait:+; required checks pending: $wait}"
fi
check_pr MERGED
merge=$(jq -r '.mergeCommit.oid // ""' <<<"$view")
[[ $merge =~ ^[0-9a-f]{40}$ ]] || die 6 "merge state unknown: PR $pr merged with no merge commit"
echo "$merge"
post_release_report "$release_url"
parent=$(git fetch -q "$base_remote" "$merge" 2>/dev/null && git rev-parse --verify "$merge^1" 2>/dev/null) || parent=unknown
[[ $parent != unknown ]] || die 6 "merged $merge; couldn't read its parent"
[[ $parent == "$tested_base" ]] || die 4 "merged $merge onto an untested base $parent"
