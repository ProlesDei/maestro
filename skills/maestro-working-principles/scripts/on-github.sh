#!/usr/bin/env bash
# on-github.sh <script name>
# Each script that calls gh runs this first, so a repo on GitLab or
# another forge, or a machine with no gh, stops before any step instead
# of failing midway. Exit 0 allows the step. Exit 7 means gh is missing
# or the forge is unsupported. Exit 10 means GH_REPO conflicts with the
# settings remote or cannot be verified. Stop and fix GH_REPO.
set -u
name=${1:-maestro}
no() { echo "$name: not on GitHub: $1; do this step by hand" >&2; exit 7; }
refuse_repo() { echo "$name: refused: $1. Unset or fix GH_REPO before retrying." >&2; exit 10; }
require_gh() { command -v gh >/dev/null 2>&1 || no "gh isn't installed"; }
lower() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }

scripts=${BASH_SOURCE[0]%/*}
[[ $scripts != "${BASH_SOURCE[0]}" ]] || scripts=.
"$BASH" "$scripts/workflow.sh" github || exit
[[ -n ${GH_REPO-} ]] || require_gh
base_remote=
source "$scripts/resolve-base.sh"
unverified() {
	[[ -z ${GH_REPO-} ]] || refuse_repo "cannot verify GH_REPO against $base_remote"
	[[ $(git remote 2>/dev/null) != *$'\n'* ]] || no "cannot select a GitHub repository for $base_remote"
	exit 0
}
url=$(git remote get-url "$base_remote" 2>/dev/null) || unverified
case $url in
file://*) unverified ;;
*://*) host=${url#*://} path=${host#*/} host=${host%%/*} host=${host##*@} host=${host%%:*} ssh=
	case $url in ssh://* | git+ssh://* | ssh+git://*) ssh=1 ;; esac ;;
*:*) path=${url#*:} host=${url%%:*} host=${host##*@} ssh=1
	case $host in */*) unverified ;; esac ;;
*) unverified ;;
esac
if [ -n "$ssh" ] && real=$(ssh -G "$host" 2>/dev/null | awk '$1 == "hostname" {print $2; exit}') && [ -n "$real" ]; then
	host=$real
fi
host=$(lower "$host")
[[ $host != ssh.github.com ]] || host=github.com
path=${path%/}
path=${path%.git}
if [[ -n ${GH_REPO-} ]]; then
	target=$GH_REPO
	[[ $target == */*/* ]] || target=${GH_HOST:-github.com}/$target
	[[ $(lower "$target") == "$(lower "$host/$path")" ]] || refuse_repo "GH_REPO differs from $base_remote"
	require_gh
fi
[[ $path =~ ^[a-zA-Z0-9_.-]+/[a-zA-Z0-9_.-]+$ ]] || no "cannot identify $base_remote's repository"
case $host in
github.com | *.github.com | *.ghe.com) ;;
*) [ "$host" = "$(lower "${GH_HOST-}")" ] ||
	{ [[ ${3-} != --offline ]] && GH_PROMPT_DISABLED=1 gh auth token --hostname "$host" >/dev/null 2>&1; } ||
	no "$base_remote is on $host, and gh has no login there" ;;
esac
if [[ ${2-} == --repo ]]; then printf '%s/%s\n' "$host" "$path"; fi
