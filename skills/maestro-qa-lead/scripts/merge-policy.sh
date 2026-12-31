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

check_gate_policy() {
	local key
	key=$(merge_policy_key "${pr:?}" "$1") || key=''
	if [[ $# == 2 ]]; then
		check_merge_policy --commit "$2"
	else
		check_merge_policy --base "$1"
	fi
	maestro_checked_pr=$key
}

check_pr_merge() {
	local trusted branch oid pr_view key
	if [[ -n ${maestro_checked_pr-} ]] && branch=$(jq -er '.baseRefName' <<<"${view-}") &&
		key=$(merge_policy_key "$1" "$branch") && [[ $key == "$maestro_checked_pr" ]]; then
		enforce_merge_rules
		return
	fi
	trusted=$(bash "$2/resolve-base.sh" --merge) || return 9
	read -r branch oid _ <<<"$trusted"
	pr_view=$(maestro_pr view "$1" --json state,baseRefName,isCrossRepository) || die 6 "couldn't read PR $1"
	jq -e --arg base "$branch" '.state == "OPEN" and .baseRefName == $base and .isCrossRepository == false' <<<"$pr_view" >/dev/null ||
		die 1 "expected an open PR in this repository targeting $branch"
	check_merge_policy --commit "$oid"
}
