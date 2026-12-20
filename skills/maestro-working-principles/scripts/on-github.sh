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
[ -z "${GH_REPO-}" ] || exit 0
url=$(git remote get-url origin 2>/dev/null) || exit 0
case $url in
file://*) exit 0 ;;
*://*) host=${url#*://} host=${host%%/*} host=${host##*@} host=${host%%:*} ssh=
	case $url in ssh://* | git+ssh://* | ssh+git://*) ssh=1 ;; esac ;;
*:*) host=${url%%:*} host=${host##*@} ssh=1
	case $host in */*) exit 0 ;; esac ;;
*) exit 0 ;;
esac
if [ -n "$ssh" ] && real=$(ssh -G "$host" 2>/dev/null | awk '$1 == "hostname" {print $2; exit}') && [ -n "$real" ]; then
	host=$real
fi
host=$(lower "$host")
case $host in github.com | *.github.com | *.ghe.com) exit 0 ;; esac
[ "$host" != "$(lower "${GH_HOST-}")" ] || exit 0
GH_PROMPT_DISABLED=1 gh auth token --hostname "$host" >/dev/null 2>&1 && exit 0
no "origin is on $host, and gh has no login there"
