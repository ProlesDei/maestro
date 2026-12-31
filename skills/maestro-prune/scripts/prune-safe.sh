#!/usr/bin/env bash
# shellcheck disable=SC2254
set -euo pipefail

rebuildable=(node_modules .venv venv target dist build out .next .turbo __pycache__
	.pytest_cache .mypy_cache .ruff_cache .tox coverage htmlcov '*.egg-info' .coverage
	'*.tsbuildinfo' next-env.d.ts test-results playwright-report blob-report .svelte-kit .nuxt .output
	.gradle .parcel-cache .angular .eslintcache)

die() {
	printf 'prune-safe: %s\n' "$2" >&2
	exit "$1"
}
usage='usage: prune-safe.sh [--dry-run] [--main <branch>] [--prefix <branch prefix>]... [<rebuildable path>...]'
dry='' main='' prefixes=(maestro/)
while [[ $# -gt 0 ]]; do
	case $1 in
		--dry-run) dry=1 ;;
		--main)
			[[ $# -ge 2 && -n $2 ]] || die 2 "$usage"
			main=$2
			shift
			;;
		--prefix)
			[[ $# -ge 2 && -n $2 ]] || die 2 "$usage"
			git check-ref-format "refs/heads/${2}x" || die 2 "bad branch prefix: $2"
			prefixes+=("$2")
			shift
			;;
		-*) die 2 "$usage" ;;
		*) rebuildable+=("$1") ;;
	esac
	shift
done

top=$(git rev-parse --show-toplevel 2>/dev/null) || die 1 'not inside a git worktree'
own=$(cd -- "$top" && pwd -P)
common=$(git rev-parse --path-format=absolute --git-common-dir) || die 1 'no git common dir'

scripts=$(dirname -- "${BASH_SOURCE[0]}")/../../maestro-working-principles/scripts
git_only=--git-only
if [[ $(<"$scripts/workflow") != default ]]; then
	bash "$scripts/workflow.sh" check >/dev/null || exit
elif target=$(bash "$scripts/on-github.sh" prune --repo --offline 2>/dev/null) && [[ -n $target ]]; then
	git_only=''
fi

fetch() { GIT_TERMINAL_PROMPT=0 git fetch --quiet --prune --no-prune-tags origin "$@" 2>&1; }
err=$(fetch) || { sleep 2 && err=$(fetch); } || die 1 "git fetch origin failed: $(head -n 1 <<<"$err")"

[[ -z $main ]] || git check-ref-format "refs/heads/$main" || die 2 "bad main branch: $main"
base=$(bash "$scripts/resolve-base.sh" ${git_only:+"$git_only"}) || {
	[[ $? != 2 ]] || die 2 "the agent notes' Base branch: line names no valid branch"
	die 1 "no trusted base branch"
}
base=${base%% *}
[[ -z $main || $main == "$base" ]] || die 1 "$main isn't the project's base branch; $base is"
main=$base
err=$(fetch "+refs/heads/$main:refs/remotes/origin/$main") || die 1 "can't fetch origin/$main: $(head -n 1 <<<"$err")"
tip=$(git rev-parse -q --verify "refs/remotes/origin/$main^{commit}") ||
	die 1 "no origin/$main after the fetch"
(source "$scripts/resolve-base.sh" && at "$tip:" "${conf:?}"; [[ $? != 2 ]]) || die 1 "can't read origin/$main's .maestro/project.conf"

ours() {
	local name=${1#refs/heads/} p
	[[ $1 == refs/heads/* && $name != "$main" ]] || return 1
	for p in "${prefixes[@]}"; do
		[[ $name != "$p"* ]] || return 0
	done
	return 1
}

removed=0 kept_n=0 gone_n=0
remove_line() {
	if [[ -n $dry ]]; then echo "would_remove=$1 $2"; else echo "removed=$1 $2"; fi
	removed=$((removed + 1))
}
kept() {
	echo "kept=$1 $2"
	kept_n=$((kept_n + 1))
}
gone() {
	echo "gone=$1 $2"
	gone_n=$((gone_n + 1))
}

cwds=''
if command -v lsof >/dev/null 2>&1; then
	cwds=$(lsof -w -d cwd -Fn 2>/dev/null | grep '^n/' || true)
fi
in_use() {
	awk -v p="n$1" '$0 == p || index($0, p "/") == 1 { found = 1; exit } END { exit !found }' <<<"$cwds"
}

is_rebuildable() {
	local path=${1%/} pat
	for pat in "${rebuildable[@]}"; do
		pat=${pat%/} pat=${pat#./} pat=${pat#/}
		case $path in $pat | $pat/*) return 0 ;; esac
		case ${path##*/} in $pat) return 0 ;; esac
	done
	return 1
}

files_label() {
	local entry
	while IFS= read -r -d '' entry; do
		[[ $entry != XX ]] || { echo unverified; return; }
		[[ ${entry:0:3} == '!! ' ]] || { echo dirty; return; }
		is_rebuildable "${entry:3}" || { echo "ignored:${entry:3}"; return; }
	done < <(git -C "$1" --no-optional-locks status --porcelain -z --ignored=matching 2>/dev/null || printf 'XX\0')
}

if [[ -z $git_only ]]; then source "$scripts/pr.sh"; fi

pr_done() {
	[[ -z $git_only ]] || return 1
	case $(maestro_pr view "$1" --json state -q .state 2>/dev/null) in MERGED | CLOSED) return 0 ;; esac
	return 1
}

closed_pushed() {
	[[ -z $git_only ]] && git merge-base --is-ancestor "$2" "refs/remotes/origin/$1" 2>/dev/null &&
		[[ $(maestro_pr list --head "$1" --state all --json state --jq '.[0].state // ""' 2>/dev/null) == CLOSED ]]
}

freed=''
check_worktree() {
	local wt=$1 branch=$2 flags=$3 real head gd label err pr=''
	if [[ -z $branch && ${wt##*/} =~ ^(qa|review)-pr-([1-9][0-9]*)- ]]; then
		pr=${BASH_REMATCH[2]}
	elif ! ours "$branch"; then
		return 0
	fi
	[[ $flags != *' locked'* ]] || { kept "$wt" locked; return; }
	[[ $flags != *' prunable'* ]] || { kept "$wt" prunable; return; }
	real=$(cd -- "$wt" 2>/dev/null && pwd -P) || { kept "$wt" missing; return; }
	[[ $real != "$own" ]] || { kept "$wt" own; return; }
	head=$(git -C "$wt" rev-parse -q --verify 'HEAD^{commit}' 2>/dev/null) || { kept "$wt" unverified; return; }
	if [[ -n $pr ]]; then
		pr_done "$pr" || { kept "$wt" pr-open-or-unknown; return; }
		[[ -n $(git for-each-ref --count=1 --contains "$head" refs/heads refs/remotes 2>/dev/null) ]] || { kept "$wt" unpushed; return; }
	else
		git merge-base --is-ancestor "$head" "$tip" || closed_pushed "${branch#refs/heads/}" "$head" || { kept "$wt" unmerged; return; }
	fi
	[[ -n $cwds ]] || { kept "$wt" in-use-unknown; return; }
	! in_use "$real" || { kept "$wt" in-use; return; }
	gd=$(git -C "$wt" rev-parse --absolute-git-dir 2>/dev/null) || { kept "$wt" unverified; return; }
	[[ ! -s $gd/maestro/servers ]] || { kept "$wt" servers; return; }
	! compgen -G "$gd/maestro/saved.*" >/dev/null || { kept "$wt" saved; return; }
	[[ -z $(find "$gd/maestro" -maxdepth 1 -name holder -mmin -10080 -print -quit 2>/dev/null) ]] || { kept "$wt" claimed; return; }
	[[ -z $(find "$gd" -maxdepth 1 -type f -mmin -1440 -print -quit 2>/dev/null) ]] || { kept "$wt" recent; return; }
	label=$(files_label "$wt")
	[[ -z $label ]] || { kept "$wt" "$label"; return; }
	if [[ -n $dry ]]; then
		remove_line worktree "$wt"
		freed+="$branch"$'\n'
	elif err=$(git worktree remove "$wt" 2>&1); then
		remove_line worktree "$wt"
		[[ -z $pr ]] || rmdir -- "${wt%/*}" 2>/dev/null || true
	elif ! grep -qxF "worktree $wt" <<<"$(git worktree list --porcelain)"; then
		gone worktree "$wt"
	else
		kept "$wt" "refused: $(head -n 1 <<<"$err")"
	fi
}

first=1 wt='' branch='' flags=''
while IFS= read -r line <&3; do
	case $line in
		'worktree '*) wt=${line#worktree } ;;
		'branch '*) branch=${line#branch } ;;
		locked*) flags+=' locked' ;;
		prunable*) flags+=' prunable' ;;
		'')
			if [[ -n $wt ]]; then
				[[ -n $first ]] || check_worktree "$wt" "$branch" "$flags"
				first=''
			fi
			wt='' branch='' flags=''
			;;
	esac
done 3< <(git worktree list --porcelain && echo)

checked=$(git worktree list --porcelain | sed -n 's/^branch //p')
while read -r ref sha <&3; do
	ours "$ref" || continue
	name=${ref#refs/heads/}
	if grep -qxF "$ref" <<<"$checked" && ! grep -qxF "$ref" <<<"$freed"; then continue; fi
	git merge-base --is-ancestor "$sha" "$tip" || { kept "$name" unmerged; continue; }
	if [[ -n $dry ]]; then
		remove_line branch "$name $sha"
	elif err=$(git -c "branch.$name.remote=." -c "branch.$name.merge=refs/remotes/origin/$main" branch -d "$name" 2>&1); then
		remove_line branch "$name $sha"
	elif ! git show-ref -q --verify "$ref"; then
		gone branch "$name"
	else
		kept "$name" "refused: $(head -n 1 <<<"$err")"
	fi
done 3< <(git for-each-ref --format='%(refname) %(objectname)' refs/heads/)

ev=$common/maestro/evidence
if [[ -d $ev && ! -L $common/maestro && ! -L $ev ]] && compgen -G "$ev/pr-*" >/dev/null; then
	if ! command -v gh >/dev/null 2>&1; then
		kept "$ev" gh-missing
	elif [[ -n $git_only ]]; then
		kept "$ev" unverified
	else
		for dir in "$ev"/pr-*; do
			n=${dir##*/pr-}
			[[ $n =~ ^[1-9][0-9]*$ && -d $dir && ! -L $dir ]] || { kept "$dir" not-a-pr-folder; continue; }
			state=$(maestro_pr view "$n" --json state -q .state 2>/dev/null) || { kept "$dir" unverified; continue; }
			case $state in
				MERGED | CLOSED) ;;
				*) kept "$dir" "pr-$state"; continue ;;
			esac
			recent=$(find "$dir" -mmin -10080 -print -quit 2>/dev/null) || { kept "$dir" unverified; continue; }
			[[ -z $recent ]] || { kept "$dir" recent; continue; }
			if [[ -n $dry ]]; then
				remove_line evidence "$dir"
			elif rm -r -- "$dir" 2>/dev/null; then
				remove_line evidence "$dir"
			elif [[ ! -e $dir ]]; then
				gone evidence "$dir"
			else
				kept "$dir" refused
			fi
		done
	fi
fi

if [[ -n $dry ]]; then
	echo "summary=$removed would go, $kept_n kept, $gone_n gone, main origin/$main"
else
	echo "summary=$removed removed, $kept_n kept, $gone_n gone, main origin/$main"
fi
