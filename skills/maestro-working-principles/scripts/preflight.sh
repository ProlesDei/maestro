#!/usr/bin/env bash
set -u
warn() { printf 'warning: %s\n' "$*"; }
warn_lines() { while IFS= read -r line; do [[ -z $line ]] || warn "$line"; done; }
scripts=$(cd "$(dirname "$0")" && pwd -P)
if [[ $(<"$scripts/workflow") != default ]]; then exec bash "$scripts/workflow.sh" check; fi
export GIT_NO_LAZY_FETCH=1 GIT_OPTIONAL_LOCKS=0
top=$(git rev-parse --show-toplevel 2>/dev/null) || {
	echo 'preflight: run inside a Git worktree' >&2
	exit 1
}
cd "$top" || exit 1

probe() {
	gh "$@" >/dev/null 2>&1 &
	pid=$!
	for ((i=0; i<40; i++)); do
		kill -0 "$pid" 2>/dev/null || { wait "$pid"; return; }
		sleep 0.1
	done
	kill "$pid" 2>/dev/null || true
	wait "$pid" 2>/dev/null
}

if forge=$(bash "$scripts/on-github.sh" preflight 2>&1); then
	export GH_PROMPT_DISABLED=1 GH_NO_UPDATE_NOTIFIER=1
	probe auth status &
	auth=$!
	probe api 'repos/{owner}/{repo}' &
	rest=$!
	probe api graphql -f 'query=query { viewer { login } }' &
	graphql=$!
	wait "$auth" || warn 'gh auth failed. Check gh auth status.'
	fallback='REST fallback for design and review PR lookup, review and QA comments, and posting verdicts.'
	if ! wait "$rest"; then
		warn 'GitHub REST unavailable.'
		fallback='Check GitHub access before PR work.'
	fi
	wait "$graphql" || warn "GitHub GraphQL unavailable. $fallback"
else
	warn "$forge"
fi

found=$(bash "$scripts/resolve-base.sh" 2>&1)
rc=$? base=''
if [[ $rc == 0 ]]; then
	base=${found##*$'\n'}
	warn_lines <<<"${found%"$base"}"
	base=${base%% *}
	bash "$scripts/setting.sh" check --base "$base" 2>&1 >/dev/null | warn_lines
elif [[ $rc == 9 ]] && ! git remote get-url origin >/dev/null 2>&1 &&
	in_use=$(bash "$scripts/resolve-base.sh" --settings 2>/dev/null) && [[ -z $in_use ]]; then
	base=main
else
	warn_lines <<<"$found"
fi
if [[ -n $base ]]; then
	printf 'base=%s\n' "$base"
	printf -v quoted %q "$base"
	if ! sha=$(git rev-parse --verify -q "refs/remotes/origin/$base^{commit}" ||
		git rev-parse --verify -q "refs/heads/$base^{commit}"); then
		warn "Base missing locally. Run git fetch origin $quoted:refs/remotes/origin/$quoted."
	elif ! issue=$(bash "$scripts/check-main.sh" "$base" "$sha"); then
		warn "${issue:-Cannot verify branch history. Check for a shallow clone.}"
	elif ! git merge-base --is-ancestor "$sha" HEAD 2>/dev/null; then
		warn "HEAD lacks the latest $base. On a ticket branch run sync-main.sh $quoted."
	fi
fi

if ! command -v playwright-cli >/dev/null 2>&1; then
	found='not found'
	if command -v playwright >/dev/null || command -v chromium >/dev/null ||
		command -v chromium-browser >/dev/null || [[ -x node_modules/.bin/playwright ||
			-d node_modules/playwright || -d node_modules/@playwright/test ]]; then
		found=found
	fi
	warn "playwright-cli missing. Plain Playwright/Chromium $found."
fi
if [[ -f package.json && ! -d node_modules && ! -f .pnp.cjs ]]; then
	warn "node_modules missing. Run the project's install command."
fi
exit 0
