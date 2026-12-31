#!/usr/bin/env bash
# on-github.sh <script name>
# Each script that calls gh runs this first, so a repo on GitLab or
# another forge, or a machine with no gh, stops before any step instead
# of failing midway. Exit 0 allows the step. Exit 7 means gh is missing
# or the forge is unsupported. Exit 10 means GH_REPO conflicts with the
# settings remote or cannot be verified. Stop and fix GH_REPO.
if [[ ${BASH_SOURCE[0]} != "$0" ]]; then
	maestro_pin_github() {
		local target
		target=$(bash "${BASH_SOURCE[0]}" "$1" --repo "${2-}") || return
		if [[ -n $target ]]; then
			export GH_HOST=${target%%/*} GH_REPO=${target#*/}
		fi
	}
	return 0
fi

set -u
name=${1:-maestro}
refuse_repo() { echo "$name: refused: $1.${GH_REPO+ Unset or fix GH_REPO before retrying.}" >&2; exit 10; }
no() {
	[[ -z ${GH_REPO+x} ]] || refuse_repo "cannot verify GH_REPO ($1)"
	echo "$name: not on GitHub: $1; do this step by hand" >&2
	exit 7
}
lower() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }

scripts=${BASH_SOURCE[0]%/*}
[[ $scripts != "${BASH_SOURCE[0]}" ]] || scripts=.
"$BASH" "$scripts/workflow.sh" github || exit
[[ $(git rev-parse --is-inside-work-tree 2>/dev/null) == true ]] || refuse_repo "run inside a git worktree"
if [[ $(git remote 2>/dev/null) == *$'\n'* ]] && ! git remote get-url origin >/dev/null 2>&1; then
	refuse_repo "multiple remotes and no origin"
fi
command -v gh >/dev/null 2>&1 || no "gh isn't installed"
base_remote=
source "$scripts/resolve-base.sh"
unverified() {
	[[ -z ${GH_REPO+x} ]] || refuse_repo "cannot verify GH_REPO against $base_remote"
	[[ $(git remote 2>/dev/null) != *$'\n'* ]] || refuse_repo "cannot select a GitHub repository for $base_remote"
	if [[ -n $url ]]; then
		[[ $(git remote get-url --all "$base_remote" 2>/dev/null) == "$url" &&
			$(git remote get-url --push --all "$base_remote" 2>/dev/null) == "$url" ]] ||
			refuse_repo "cannot verify a single fetch and push target for $base_remote"
	fi
	exit 0
}
url=$(git remote get-url "$base_remote" 2>/dev/null) || unverified
if [[ $url == file://* || ${url%%:*} == */* || -d $url ]]; then
	[[ ${url#file://} != *@*:* ]] || refuse_repo "$base_remote is a local path with SSH syntax"
	unverified
fi
case $url in
*://*) host=${url#*://} path=${host#*/} host=${host%%/*} host=${host##*@} host=${host%%:*} ssh=
	case $url in ssh://* | git+ssh://* | ssh+git://*) ssh=1 ;; esac ;;
*:*) path=${url#*:} host=${url%%:*} host=${host##*@} ssh=1 ;;
*) unverified ;;
esac
if [ -n "$ssh" ] && real=$(ssh -G "$host" 2>/dev/null | awk '$1 == "hostname" {print $2; exit}') && [ -n "$real" ]; then
	host=$real
fi
host=$(lower "$host")
[[ $host != ssh.github.com ]] || host=github.com
while [[ $path == /* ]]; do path=${path#/}; done
path=${path%/}
path=${path%.git}
[[ $path =~ ^[a-zA-Z0-9_.-]+/[a-zA-Z0-9_.-]+$ ]] || no "cannot identify $base_remote's repository"
if [[ -n ${GH_REPO+x} ]]; then
	target=$GH_REPO
	[[ $target == */*/* ]] || target=${GH_HOST:-github.com}/$target
	[[ $(lower "$target") == "$(lower "$host/$path")" ]] || refuse_repo "GH_REPO differs from $base_remote"
fi
case $host in
github.com | *.github.com | *.ghe.com) ;;
*) [ "$host" = "$(lower "${GH_HOST-}")" ] ||
	{ [[ ${3-} != --offline ]] && GH_PROMPT_DISABLED=1 gh auth token --hostname "$host" >/dev/null 2>&1; } ||
	no "$base_remote is on $host, and gh has no login there" ;;
esac
if [[ ${2-} == --repo ]]; then printf '%s/%s\n' "$host" "$path"; fi
