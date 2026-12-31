#!/usr/bin/env bash

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
	set -euo pipefail
fi
maestro_scripts=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)
source "$maestro_scripts/on-github.sh" || exit
unset maestro_checked_pr

maestro_gh_mode=${MAESTRO_GH_MODE:-auto}
case $maestro_gh_mode in
auto)
	maestro_gh_mode=$(
		maestro_pin_github pr || exit
		if ! maestro_probe=$(GH_PROMPT_DISABLED=1 gh api graphql -f 'query=query { viewer { login } }' 2>&1) &&
			grep -Eiq '403|forbidden|permission|not accessible|access denied' <<<"$maestro_probe"; then
			echo rest
		else
			echo graphql
		fi
	) || exit ;;
graphql | rest) ;;
*) echo 'MAESTRO_GH_MODE must be auto, graphql or rest' >&2; exit 2 ;;
esac
maestro_repo='repos/{owner}/{repo}'

maestro_pr_command() {
	if [[ $maestro_gh_mode == graphql ]]; then echo "gh pr $*"; else echo "pr.sh $*"; fi
}

maestro_api() (
	maestro_pin_github pr || return
	gh api "$@"
)

maestro_repo_view() (
	maestro_pin_github pr || return
	if [[ $maestro_gh_mode == graphql ]]; then
		gh repo view --json "$1" --jq "$2"
	else
		gh api "$maestro_repo" | jq -r "{url:.html_url,defaultBranchRef:{name:.default_branch}} | $2"
	fi
)

maestro_comments() {
	maestro_api --paginate "$maestro_repo/issues/$1/comments"
}

maestro_comment() {
	maestro_api "$maestro_repo/issues/$1/comments" -F "body=@$2" --jq .id
}

maestro_find_pr() {
	maestro_api "$maestro_repo/pulls?head={owner}:$1&state=$2&per_page=1" --jq "$3"
}

maestro_rest_view() {
	local data attempt
	for attempt in 1 2 3 4; do
		data=$(gh api "$maestro_repo/pulls/$1") || return
		[[ ,$2, == *,mergeable,* && $attempt != 4 ]] || break
		jq -e '.mergeable == null' <<<"$data" >/dev/null || break
		sleep 1
	done
	printf '%s\n' "$data"
}

maestro_rest_list() {
	local page=1 data count=0 url="$maestro_repo/pulls?state=$1&per_page=100"
	if [[ -n $3 ]]; then url="$url&head={owner}:$(jq -rn --arg h "$3" '$h|@uri')"; fi
	while ((count < $2)); do
		data=$(gh api "$url&page=$page") || return
		printf '%s\n' "$data"
		[[ $(jq length <<<"$data") == 100 ]] || break
		count=$((count + 100))
		page=$((page + 1))
	done
}

maestro_rest_checks() {
	local view sha runs statuses required=null branch rules
	view=$(gh api "$maestro_repo/pulls/$1") || return
	sha=$(jq -er .head.sha <<<"$view") || return
	runs=$(gh api --paginate "$maestro_repo/commits/$sha/check-runs?per_page=100") || return
	statuses=$(gh api --paginate "$maestro_repo/commits/$sha/status?per_page=100") || return
	if [[ -n $2 ]]; then
		branch=$(jq -er '.base.ref|@uri' <<<"$view") || return
		rules=$(gh api --paginate "$maestro_repo/rules/branches/$branch" 2>/dev/null | jq -sc 'add // []') || rules='[]'
		required=$(gh api "$maestro_repo/branches/$branch" | jq -c --argjson rules "$rules" '
			(.protection.required_status_checks.contexts // []) +
			[$rules[] | select(.type == "required_status_checks") | .parameters.required_status_checks[].context]') || return
	fi
	jq -s --argjson required "$required" '
		def bucket:
			if . == "success" then "pass"
			elif . == "neutral" or . == "skipped" then "skipping"
			elif . == "cancelled" then "cancel"
			elif . == null or . == "pending" then "pending"
			else "fail" end;
		[.[] | (.check_runs[]? | {name,bucket:(.conclusion|bucket)}),
			(.statuses[]? | {name:.context,bucket:(.state|bucket)})] |
		if $required == null then . else
			map(select(.name as $n | $required | index($n))) +
			[($required - map(.name)) | unique[] | {name:., bucket:"pending"}]
		end' <<<"$runs
$statuses"
}

maestro_rest_merge() {
	local n=$1 sha=$2 delete=$3 branch result ref
	[[ $sha =~ ^[0-9a-f]{40}$ ]] || return 2
	if [[ -n $delete ]]; then
		branch=$(gh api "$maestro_repo/pulls/$n" | jq -er '
			select(.head.repo.id != null and .head.repo.id == .base.repo.id and .head.ref != .base.ref)
			| .head.ref | split("/") | map(@uri) | join("/")') || return
		check_merge_policy --base "$4"
	fi
	result=$(gh api -X PUT "$maestro_repo/pulls/$n/merge" -f "sha=$sha" -f merge_method=merge) || return
	jq -e '.merged == true' <<<"$result" >/dev/null || { echo "$result" >&2; return 1; }
	if [[ -n $delete ]]; then
		ref=$(gh api "$maestro_repo/git/ref/heads/$branch") || return
		[[ $(jq -r .object.sha <<<"$ref") == "$sha" ]] || return 1
		gh api -X DELETE "$maestro_repo/git/refs/heads/$branch"
	fi
}

maestro_pr_flag() {
	local takes='' switches=''
	case "$1 $2" in
	'review --comment') echo switch; return ;;
	*' --'*)
		case ${2#--} in
		add-assignee | add-label | add-project | add-reviewer | app | assignee | attach | author | author-email | \
		base | body | body-file | branch | color | comment | exclude | head | interval | jq | json | label | limit | \
		match-head-commit | milestone | project | reason | recover | remove-assignee | remove-label | \
		remove-project | remove-reviewer | reviewer | search | state | subject | template | title | worktree)
			echo value ;;
		admin | allow-escape-sequences | approve | auto | comments | conflict-status | create-if-none | \
		delete-branch | delete-last | detach | disable-auto | draft | dry-run | edit-last | editor | fail-fast | \
		fill | fill-first | fill-verbose | force | help | merge | name-only | no-maintainer-edit | patch | rebase | \
		recurse-submodules | remove-milestone | request-changes | required | squash | undo | watch | web | yes)
			echo switch ;;
		esac
		return ;;
	esac
	case $1 in
	create | new) takes=aBbFHlmprTt switches=defw ;;
	list | ls) takes=aABHlLqsSt switches=dw ;;
	status) takes=qt switches=c ;;
	checkout | co) takes=b switches=f ;;
	checks) takes=iqt switches=w ;;
	close) takes=c switches=d ;;
	reopen) takes=c ;;
	comment) takes=bF switches=ew ;;
	diff) takes=e switches=w ;;
	edit) takes=BbFmt ;;
	lock) takes=r ;;
	merge) takes=AbFt switches=dmrs ;;
	revert) takes=bFt switches=d ;;
	review) takes=bF switches=acr ;;
	view) takes=qt switches=cw ;;
	esac
	case $2 in
	-[$takes]) echo value ;;
	-[h$switches]) echo switch ;;
	esac
}

maestro_pr() (
	set -o pipefail
	maestro_pin_github pr || return
	[[ $# -gt 0 ]] || { echo 'usage: pr.sh view|list|create|edit|diff|checks|merge ...' >&2; return 2; }
	local arg url number repo value='' ambiguous='' merge_base='' flags kind disarm=''
	[[ $1 != -* ]] || { echo 'pr.sh: specify the operation first' >&2; return 10; }
	for arg in "${@:2}"; do
		if [[ -n $value ]]; then value=; continue; fi
		flags=
		case $arg in
		--repo | --repo=*) flags=R ;;
		--disable-auto=*) ambiguous='' disarm=no ;;
		--*=*) ambiguous= ;;
		--*)
			case $(maestro_pr_flag "$1" "$arg") in
			value) [[ -n $ambiguous ]] || value=1 ;;
			switch)
				[[ $arg != --disable-auto || -n $ambiguous$disarm ]] || disarm=yes
				ambiguous= ;;
			*) ambiguous=1 ;;
			esac ;;
		-?*) flags=${arg#-} ;;
		*)
			ambiguous=
			if [[ $1 != create && $1 != new && $arg =~ ^[[:alpha:]]+:// ]]; then
				url=$(printf '%s' "${arg%/}" | tr '[:upper:]' '[:lower:]')
				repo=$(printf '%s/%s' "${GH_HOST-}" "${GH_REPO-}" | tr '[:upper:]' '[:lower:]')
				number=${url##*/}
				if [[ -z ${GH_REPO-} || $arg != "${2-}" || ! $number =~ ^[0-9]+$ || $url != "https://$repo/pull/$number" ]]; then
					echo 'pr.sh: PR URL must match the settings remote' >&2
					return 10
				fi
				set -- "$1" "$number" "${@:3}"
			fi ;;
		esac
		while [[ -n $flags ]]; do
			kind=$(maestro_pr_flag "$1" "-${flags:0:1}")
			if [[ $flags == R* || ( -z $kind && $flags == *R* ) ]]; then
				echo 'pr.sh: repository overrides are not allowed' >&2
				return 10
			fi
			flags=${flags:1}
			if [[ $kind == switch ]]; then ambiguous=; continue; fi
			if [[ -z $kind ]]; then ambiguous=1
			elif [[ -n $flags ]]; then ambiguous=
			elif [[ -z $ambiguous ]]; then value=1
			fi
			break
		done
	done
	if [[ $1 == merge ]]; then
		[[ ${2-} =~ ^[0-9]+$ ]] || return 2
	fi
	if [[ $1 == merge && $disarm != yes ]]; then
		die() { echo "pr.sh: $2" >&2; exit "$1"; }
		source "$maestro_scripts/../../maestro-qa-lead/scripts/merge-policy.sh" || return
		local maestro_checked_head=''
		merge_base=$(check_pr_merge "$2" "$maestro_scripts") || return
		read -r merge_base maestro_checked_head <<<"$merge_base"
		if [[ -n $maestro_checked_head ]]; then
			value=''
			for arg in "$@"; do
				if [[ $arg == --match-head-commit=* ]]; then
					value=--match-head-commit arg=${arg#*=}
				fi
				[[ $value != --match-head-commit || $arg == "$maestro_checked_head" ]] ||
					die 1 "$arg isn't the checked head $maestro_checked_head"
				value=$arg
			done
			set -- "$1" "$2" --match-head-commit "$maestro_checked_head" "${@:3}"
		fi
	fi
	if [[ $maestro_gh_mode == graphql ]]; then
		gh pr "$@"
		return
	fi
	local op=$1 n='' fields='' filter=. state=open limit=30 head='' base='' title='' body='' draft=false
	local names='' required='' delete='' sha='' label='' remove=''
	shift
	case $op in
	create | list) ;;
	*)
		[[ $# -gt 0 ]] || return 2
		n=$1
		[[ $n =~ ^[0-9]+$ ]] || return 2
		shift ;;
	esac
	while [[ $# -gt 0 ]]; do
		case $1 in
		--draft) draft=true ;;
		--required) required=1 ;;
		--delete-branch) delete=1 ;;
		--merge) ;;
		--name-only) names=1 ;;
		--disable-auto) echo "pr.sh: REST cannot disable auto-merge" >&2; return 1 ;;
		--json) fields=$2; shift ;;
		--jq | -q) filter=$2; shift ;;
		--state) state=$2; shift ;;
		--limit) limit=$2; shift ;;
		--head) head=$2; shift ;;
		--base) base=$2; shift ;;
		--title) title=$2; shift ;;
		--body-file) body=$2; shift ;;
		--add-label) label=$2; shift ;;
		--remove-label) remove=$2; shift ;;
		--match-head-commit) sha=$2; shift ;;
		*) echo "pr.sh: unsupported option $1" >&2; return 2 ;;
		esac
		shift
	done
	case $op in
	view | list)
		[[ $limit =~ ^[1-9][0-9]*$ ]] || return 2
		if [[ $op == view ]]; then
			maestro_rest_view "$n" "$fields"
		else
			maestro_rest_list "$state" "$limit" "$head"
		fi | jq -s --arg fields "$fields" --arg op "$op" --argjson limit "$limit" '
			($fields | split(",")) as $keys |
			(if $op == "list" then add[:$limit] else . end) |
			map({
				number,title,body:(.body // ""),url:.html_url,isDraft:.draft,
				state:(if .merged or .merged_at then "MERGED" else .state|ascii_upcase end),
				headRefName:.head.ref,headRefOid:.head.sha,baseRefName:.base.ref,
				isCrossRepository:(.head.repo.id == null or .head.repo.id != .base.repo.id),
				mergeCommit:(if .merged or .merged_at then {oid:.merge_commit_sha} else null end),
				mergeable:(if .mergeable == null then "UNKNOWN" elif .mergeable then "MERGEABLE" else "CONFLICTING" end),
				autoMergeRequest:.auto_merge,labels:[.labels[]? | {id:.node_id,name,description,color}],
				author:(.user | {id:.node_id,login,name,is_bot:(.type == "Bot")})
			} | with_entries(select(.key as $k | $keys | index($k)))) |
			if $op == "view" then .[0] else . end' | jq -r "$filter" ;;
	create)
		[[ -n $base && -n $head && -n $title && -n $body ]] || return 2
		gh api -X POST "$maestro_repo/pulls" -f "base=$base" -f "head=$head" -f "title=$title" -F "body=@$body" -F "draft=$draft" | jq -er .html_url ;;
	edit)
		if [[ -n $body ]]; then gh api -X PATCH "$maestro_repo/pulls/$n" -F "body=@$body" >/dev/null || return; fi
		if [[ -n $label ]]; then gh api -X POST "$maestro_repo/issues/$n/labels" -f "labels[]=$label" >/dev/null || return; fi
		if [[ -n $remove ]]; then gh api -X DELETE "$maestro_repo/issues/$n/labels/$(jq -rn --arg l "$remove" '$l|@uri')" >/dev/null || return; fi
		gh api "$maestro_repo/pulls/$n" | jq -er .html_url ;;
	diff)
		if [[ -n $names ]]; then
			gh api --paginate "$maestro_repo/pulls/$n/files?per_page=100" | jq -r '.[].filename'
		else
			gh api "$maestro_repo/pulls/$n" -H 'Accept: application/vnd.github.diff'
		fi ;;
	checks) maestro_rest_checks "$n" "$required" ;;
	merge) maestro_rest_merge "$n" "$sha" "$delete" "$merge_base" ;;
	*) return 2 ;;
	esac
)

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
	maestro_pr "$@"
fi
