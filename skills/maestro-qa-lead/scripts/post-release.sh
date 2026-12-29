#!/usr/bin/env bash

post_release_dir=$(cd "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)

post_release_url() {
	local top mainwt file url set
	set=$(bash "$post_release_dir/../../maestro-working-principles/scripts/setting.sh" get 'Post-release check') || set=
	top=$(git rev-parse --show-toplevel 2>/dev/null) || top=$PWD
	mainwt=$(git worktree list --porcelain | sed -n '1s/^worktree //p')
	for file in "$mainwt/AGENTS.md" "$mainwt/CLAUDE.md" "$top/AGENTS.md" "$top/CLAUDE.md"; do
		[[ -f $file ]] || continue
		url=$(awk '/^[[:space:]]*[-*]?[[:space:]]*Post-release check:/ {
			sub(/^[[:space:]]*[-*]?[[:space:]]*Post-release check:[[:space:]]*/, "")
			gsub(/[`\r]/, "")
			sub(/[[:space:]]+$/, "")
			if (length) { print; exit }
		}' "$file")
		[[ -n $url ]] || continue
		[[ -z $set || $set == "$url" ]] ||
			echo "post-release: using .maestro/project.conf's Post-release check; ${file##*/} has another" >&2
		printf '%s\n' "${set:-$url}"
		return
	done
	[[ -z $set ]] || printf '%s\n' "$set"
}

post_release_report() {
	local url=$1 status
	[[ -n $url ]] || return 0
	case $url in
	http://*|https://*)
		if status=$(curl -q --globoff --proto '=http,https' --max-time 15 --silent \
			--output /dev/null --write-out '%{http_code}' -- "$url") && [[ $status == 2[0-9][0-9] ]]; then
			echo 'Post-release check: pass' >&2
			return
		fi
		;;
	esac
	echo 'Post-release check: fail (owner action required)' >&2
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
	post_release_report "$(post_release_url)"
fi
