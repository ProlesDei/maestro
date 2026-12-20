#!/usr/bin/env bash
set -euo pipefail
refuse() { echo "external workflow: refused: $*" >&2; exit 8; }

origin_list() {
	local url path
	git remote get-url --all "$@" origin | while IFS= read -r url; do
		if [[ ${url%%/*} != *:* || $url == file:///* ]]; then
			path=${url#file://}
			[[ $path == /* ]] || path=$PWD/$path
			if [[ -d $path ]]; then
				path=$(cd -P -- "$path" && pwd -P) || return 1
			fi
			if [[ $url == file:///* ]]; then url=file://$path; else url=$path; fi
		fi
		printf '%s\0' "$url"
	done | git hash-object --stdin
}

identity() {
	local top
	top=$(git rev-parse --show-toplevel 2>/dev/null) && cd -P -- "$top" || refuse 'run in the project worktree'
	{
		git rev-parse --path-format=absolute --git-common-dir &&
			origin_list &&
			origin_list --push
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
home=$(cd "$scripts/../../.." && pwd -P)
case ${1-} in
state) printf '%s/state\n' "$home" ;;
check) echo 'workflow=external' ;;
manual-merge) refuse 'manual merges are forbidden. Stop for human review' ;;
start | handoff)
	[[ ${2-} =~ ^[[:alnum:]][[:alnum:]_.:/-]*$ ]] || refuse 'supply the external ticket ID'
	if [[ $1 == start ]]; then
		awk 'NF {found=1} END {exit !found}' || refuse 'supply the existing brief on stdin'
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
