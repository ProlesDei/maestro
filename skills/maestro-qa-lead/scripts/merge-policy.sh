#!/usr/bin/env bash

check_merge_policy() {
	local principles rules rule marker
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
}
