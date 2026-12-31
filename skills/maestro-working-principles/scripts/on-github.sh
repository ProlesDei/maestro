#!/usr/bin/env bash
# on-github.sh <script name>
# Each script that calls gh runs this first, so a repo on GitLab or
# another forge, or a machine with no gh, stops before any step instead
# of failing midway. Exit 0: gh is on PATH and GH_REPO is set, or origin
# is on github.com, a *.ghe.com host, GH_HOST, or a host gh holds a login
# for, after ssh's config resolves an alias such as github-work, as gh
# does; a local or file:// origin, or none, passes too (a mirror or a
# test). Exit 7: else, with one stderr line,
#   <script name>: not on GitHub: <why>; do this step by hand
set -u
name=${1:-maestro}
no() { echo "$name: not on GitHub: $1; do this step by hand" >&2; exit 7; }
lower() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }

scripts=${BASH_SOURCE[0]%/*}
[[ $scripts != "${BASH_SOURCE[0]}" ]] || scripts=.
"$BASH" "$scripts/workflow.sh" github || exit
command -v gh >/dev/null 2>&1 || no "gh isn't installed"
base_remote=
source "$scripts/resolve-base.sh"
unverified() {
	[[ -z ${GH_REPO-} ]] || no "cannot verify GH_REPO against $base_remote"
	[[ $(git remote 2>/dev/null) != *$'\n'* ]] || no "cannot select a GitHub repository for $base_remote"
	exit 0
}
url=$(git remote get-url "$base_remote" 2>/dev/null) || {
	[ -z "$(git remote 2>/dev/null)" ] || no "no $base_remote remote"
	unverified
}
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
case $host in
ssh.github.com) host=github.com ;;
github.com | *.github.com | *.ghe.com) ;;
*) [ "$host" = "$(lower "${GH_HOST-}")" ] ||
	{ [[ ${3-} != --offline ]] && GH_PROMPT_DISABLED=1 gh auth token --hostname "$host" >/dev/null 2>&1; } ||
	no "$base_remote is on $host, and gh has no login there" ;;
esac
path=${path%/}
path=${path%.git}
[[ $path =~ ^[a-zA-Z0-9_.-]+/[a-zA-Z0-9_.-]+$ ]] || no "cannot identify $base_remote's repository"
if [[ -n ${GH_REPO-} ]]; then
	target=$GH_REPO
	[[ $target == */*/* ]] || target=${GH_HOST:-github.com}/$target
	[[ $(lower "$target") == "$(lower "$host/$path")" ]] || no "GH_REPO differs from $base_remote"
fi
if [[ ${2-} == --repo ]]; then printf '%s/%s\n' "$host" "$path"; fi
