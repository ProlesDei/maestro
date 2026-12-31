#!/usr/bin/env bash

merge_policy_key() (
	set -o pipefail
	{
		printf '%s\0' "$1" "$2"
		git rev-parse --absolute-git-dir && git remote -v
	} | git hash-object --stdin
)

marker_absent() {
	local path=$1
	[[ ! -e $path && ! -L $path ]] || return 1
	while [[ $path != / && $path != . ]]; do
		path=$(dirname -- "$path") || return 1
		[[ ! -e $path && ! -L $path ]] || break
	done
	[[ -d $path && -x $path && -r $path ]]
}

check_merge_policy() {
	local principles
	maestro_checked_pr=''
	principles=$(dirname -- "${BASH_SOURCE[0]}")/../../maestro-working-principles/scripts
	maestro_merge_rules=$(bash "$principles/setting.sh" lines "$@" 'Merged by') || exit 9
	enforce_merge_rules
}

enforce_merge_rules() {
	local rule marker
	while IFS= read -r rule; do
		case $rule in
		'Merged by: qa') ;;
		'Merged by: outside') die 8 'Merged by: outside, leave the PR open' ;;
		'Merged by: outside if '*)
			marker=${rule#Merged by: outside if }
			case $marker in
			\~/*) [[ -n ${HOME-} ]] || die 9 'no home for Merged by marker'
				marker=$HOME/${marker#*/} ;;
			/*) ;;
			*) die 9 'invalid Merged by marker' ;;
			esac
			marker_absent "$marker" || die 8 'Merged by: outside on this machine, leave the PR open' ;;
		'Merged by:'*) die 9 'invalid Merged by rule' ;;
		esac
	done <<<"$maestro_merge_rules"
}

merge_rules_valid() {
	local maestro_merge_rules
	while IFS= read -r maestro_merge_rules; do
		(enforce_merge_rules) 2>/dev/null
		[[ $? != 9 ]] || return 1
	done
}

check_gate_policy() {
	local key
	key=$(merge_policy_key "${pr:?}" "$1") || key=''
	check_merge_policy --commit "$2"
	maestro_checked_pr=$key
}

check_setup() {
	(
		branch=$1 oid=$2 head=$3
		source "$(dirname -- "${BASH_SOURCE[0]}")/../../maestro-working-principles/scripts/resolve-base.sh"
		holds_settings() { at "$1:" "${conf:?}"; [[ $? != 1 ]]; }
		git cat-file -e "$head^{commit}" 2>/dev/null ||
			GIT_TERMINAL_PROMPT=0 git fetch -q --no-tags --no-write-fetch-head --recurse-submodules=no --refmap= "${base_remote:?}" "$head" >/dev/null 2>&1 </dev/null ||
			die 6 "not merged: couldn't fetch head $head"
		holds_settings "$oid" || ! holds_settings "$head" ||
			die 8 "a person must merge the first $conf, leave the PR open"
		declared "$head:"
		new=${base:-$branch}
		[[ $new != "$branch" ]] || exit 0
		if tree=$(git merge-tree --write-tree "$oid" "$head" 2>/dev/null); then
			declared "$tree:"
			[[ -n $broken || ${base:-$branch} != "$branch" ]] || exit 0
		elif fork=$(git merge-base "$oid" "$head" 2>/dev/null); then
			declared "$fork:"
			[[ $base != "$new" ]] || exit 0
		fi
		! ask_default || [[ ${default:?} == "$branch" ]] || exit 0
		die 8 "a person must merge the change of base branch to $new, leave the PR open"
	) || exit
	check_first_outside "$@"
}

check_first_outside() {
	(
		branch=$1 oid=$2 head=$3 rules='' outside=''
		source "$(dirname -- "${BASH_SOURCE[0]}")/../../maestro-working-principles/scripts/resolve-base.sh"
		tree=$(git merge-tree --write-tree "$oid" "$head" 2>/dev/null) || tree=$head
		for f in "${conf:?}" AGENTS.md CLAUDE.md; do
			! at "$tree:" "$f" || rules+=$(noted 'Merged by')$'\n'
		done
		while IFS= read -r maestro_merge_rules; do
			(enforce_merge_rules) 2>/dev/null
			case $? in
			8) outside=1 ;;
			9) die 9 "the merge would add an invalid Merged by rule, leave the PR open" ;;
			esac
		done <<<"$rules"
		[[ -n $outside ]] || exit 0
		! ask_default || [[ ${default:?} == "$branch" ]] || exit 0
		die 8 "a person must merge the first Merged by: outside, leave the PR open"
	) || exit
}

check_pr_merge() {
	local trusted branch oid pr_view key checked=''
	if [[ -n ${maestro_checked_pr-} ]] && branch=$(jq -er '.baseRefName' <<<"${view-}") &&
		key=$(merge_policy_key "$1" "$branch") && [[ $key == "$maestro_checked_pr" ]]; then
		check_merge_policy --base "$branch"
	else
		pr_view=$(maestro_pr view "$1" --json state,baseRefName,isCrossRepository,headRefOid) || die 6 "couldn't read PR $1"
		trusted=$(bash "$2/resolve-base.sh" --merge) || return 9
		read -r branch oid _ <<<"$trusted"
		jq -e --arg base "$branch" '.state == "OPEN" and .baseRefName == $base and .isCrossRepository == false' <<<"$pr_view" >/dev/null ||
			die 1 "expected an open PR in this repository targeting $branch"
		check_merge_policy --commit "$oid"
		checked=$(jq -r .headRefOid <<<"$pr_view")
		check_setup "$branch" "$oid" "$checked"
		enforce_merge_rules
	fi
	printf '%s %s\n' "$branch" "$checked"
}
