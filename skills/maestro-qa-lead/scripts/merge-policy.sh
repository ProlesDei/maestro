#!/usr/bin/env bash

merge_policy_key() (
	set -o pipefail
	{
		printf '%s\0' "$1"
		git rev-parse --absolute-git-dir && git remote -v
	} | git hash-object --stdin
)

check_merge_policy() {
	local principles rules rule marker key
	key=$(merge_policy_key "${pr-}") || key=''
	principles=$(dirname -- "${BASH_SOURCE[0]}")/../../maestro-working-principles/scripts
	rules=$(bash "$principles/setting.sh" lines "$@" 'Merged by') || exit 9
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
			[[ ! -e $marker ]] || die 8 'Merged by: outside on this machine, leave the PR open' ;;
		'Merged by:'*) die 9 'invalid Merged by rule' ;;
		esac
	done <<<"$rules"
	maestro_checked_pr=$key
}

check_pr_merge() {
	local trusted branch oid view key
	if [[ -n ${maestro_checked_pr-} ]] && key=$(merge_policy_key "$1") && [[ $key == "$maestro_checked_pr" ]]; then
		return 0
	fi
	trusted=$(bash "$2/resolve-base.sh" --merge) || return 9
	read -r branch oid _ <<<"$trusted"
	view=$(maestro_pr view "$1" --json state,baseRefName,isCrossRepository) || die 6 "couldn't read PR $1"
	jq -e --arg base "$branch" '.state == "OPEN" and .baseRefName == $base and .isCrossRepository == false' <<<"$view" >/dev/null ||
		die 1 "expected an open PR in this repository targeting $branch"
	check_merge_policy --commit "$oid"
}
