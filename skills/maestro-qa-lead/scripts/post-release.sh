#!/usr/bin/env bash

post_release_dir=$(cd "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)

# post_release_url [<what resolve-base.sh printed>]: asks it when not given.
# While a settings file is in use, only the base branch's own files count.
# shellcheck disable=SC2120
post_release_url() (
	trusted=${1-} set='' url=''
	# shellcheck source=skills/maestro-working-principles/scripts/resolve-base.sh
	source "$post_release_dir/../../maestro-working-principles/scripts/resolve-base.sh"
	if [[ -z $trusted ]]; then
		if ! trusted=$(bash "$base_scripts/resolve-base.sh"); then
			echo 'post-release: no Post-release check: no trusted base branch to read it from' >&2
			return 0
		fi
	fi
	mainwt=$(git worktree list --porcelain | sed -n '1s/^worktree //p')
	first() {
		awk '/^[[:space:]]*[-*]?[[:space:]]*Post-release check:/ {
			sub(/^[[:space:]]*[-*]?[[:space:]]*Post-release check:[[:space:]]*/, "")
			gsub(/[`\r]/, "")
			sub(/[[:space:]]+$/, "")
			if (length && !n++) print
		}'
	}
	if [[ $trusted == *' settings' ]]; then
		trusted=${trusted%% *}
		set=$(bash "$base_scripts/setting.sh" get --base "$trusted" 'Post-release check') || set=
		for file in AGENTS.md CLAUDE.md; do
			at "$(tip_of "$trusted"):" "$file" || continue
			url=$(first <<<"$text")
			[[ -z $url ]] || break
		done
	else
		read -r branch tip _ <<<"$trusted"
		if [[ ! $tip =~ ^[0-9a-f]{40}$ ]]; then
			(fetch_tip "$branch") || return 0
			tip=$(tip_of "$branch") || return 0
		fi
		for file in AGENTS.md CLAUDE.md; do
			at "$tip:" "$file" || continue
			url=$(first <<<"$text")
			[[ -z $url ]] || break
		done
	fi
	[[ -z $set || -z $url || $set == "$url" ]] ||
		echo "post-release: using .maestro/project.conf's Post-release check; ${file##*/} has another" >&2
	url=${set:-$url}
	[[ -z $url ]] || printf '%s\n' "$url"
)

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
