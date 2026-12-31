#!/usr/bin/env bash
set -eu
source "$(dirname -- "${BASH_SOURCE[0]}")/../skills/maestro-qa-lead/scripts/post-release.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
git init -q
git -c user.name=test -c user.email=test commit -q --allow-empty -m init
git remote add origin "$tmp"
git worktree add -q --detach linked
cd linked
url="https://$(basename "$tmp")/health"
curl() {
	printf '%s\n' "$@" >> "$tmp/calls"
	printf '%s' "$status_code"
}
check() {
	local endpoint result
	endpoint=$(post_release_url)
	result=$(post_release_report "$endpoint" 2>&1)
	[[ $result == "$1" ]]
}
check ''
[[ ! -e $tmp/calls ]]
echo 'ok: unset post-release check makes no request'

echo 'Post-release check: invalid' > AGENTS.md
[[ -z $(post_release_url) ]]
printf -- '- Post-release check: `%s`\n' "$url" > ../CLAUDE.md
git -C .. add CLAUDE.md
git -C .. -c user.name=test -c user.email=test commit -qm notes
echo 'Post-release check: invalid' > ../CLAUDE.md
[[ $(post_release_url) == "$url" ]]
echo 'ok: post-release reads the remote base URL despite conflicting checkout notes'
status_code=204
check 'Post-release check: pass'
printf '%s\n' -q --globoff --proto '=http,https' --max-time 15 --silent --output /dev/null --write-out '%{http_code}' -- "$url" > "$tmp/expected"
cmp "$tmp/expected" "$tmp/calls"
echo 'ok: passing post-release check sends one bounded GET'

rm "$tmp/calls"
status_code=503
check 'Post-release check: fail (owner action required)'
cmp "$tmp/expected" "$tmp/calls"
echo 'ok: failing post-release check reports failure to the owner'

mkdir ../.maestro
echo 'Settings format: 1' > ../.maestro/project.conf
echo 'Post-release check: https://uncommitted.invalid/' > ../AGENTS.md
[[ $(post_release_url) == "$url" ]]
echo 'ok: with a settings file, post-release ignores an uncommitted URL'
