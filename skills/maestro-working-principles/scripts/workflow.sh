#!/usr/bin/env bash
set -euo pipefail
refuse() { echo "external workflow: refused: $*" >&2; exit 8; }

identity() {
	[[ $(git rev-parse --is-inside-work-tree 2>/dev/null) == true ]] || refuse 'run in the project worktree'
	{
		git rev-parse --path-format=absolute --git-common-dir &&
			git remote get-url --all origin &&
			git remote get-url --push --all origin
	} 2>/dev/null | git hash-object --stdin || refuse 'check the project and origin'
}

if [[ ${1-} == identity ]]; then identity; exit; fi
scripts=${0%/*}
[[ $scripts != "$0" ]] || scripts=.
project=$(<"$scripts/workflow") || refuse 'check the install'
if [[ ${1-} == github ]]; then
	[[ $project == default ]] && exit 0
	refuse 'no GitHub fallback or scripted or manual merges. Stop for human review'
fi
current=$(identity) || exit
[[ $project == "$current" ]] || refuse 'wrong project or origin. Check the external install'
case ${1-} in
check) echo 'workflow=external' ;;
manual-merge) refuse 'manual merges are forbidden. Stop for human review' ;;
start | handoff)
	[[ ${2-} =~ ^[[:alnum:]][[:alnum:]_.:/-]*$ ]] || refuse 'supply the external ticket ID'
	if [[ $1 == start ]]; then
		awk 'NF {found=1} END {exit !found}' || refuse 'supply the existing brief on stdin'
		home=$(cd "$scripts/../../.." && pwd -P)
		evidence=$(mktemp -d "$home/evidence.XXXXXXXX") || refuse 'cannot create evidence directory'
		printf 'ticket=%s\nevidence=%s\n' "$2" "$evidence"
	else
		[[ $# == 4 && $3 =~ ^https?://[^/[:space:]]+/[^[:space:]]+$ ]] || refuse 'supply the MR or PR URL and full head'
		head=$(git rev-parse --verify HEAD) || refuse 'cannot read HEAD'
		[[ $head == "$4" ]] || refuse 'review head differs from HEAD'
		printf 'Handoff: %s %s at %s ready for human review\nNext: none\n' "$2" "$3" "$head"
	fi ;;
*) refuse 'only check, start and handoff are allowed. No scripted or manual merges' ;;
esac
