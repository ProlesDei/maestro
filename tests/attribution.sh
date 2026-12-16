#!/usr/bin/env bash
set -eu
cd "$(dirname "${BASH_SOURCE[0]}")/.."

check_attribution() {
  local names='claude|anthropic|openai|codex|gpt|copilot|grok'
  local pattern="Co-Authored-By:.*($names)|Generated (with|by) \[?($names)|🤖[[:space:]]+Generated"
  if git -C "$1" grep --untracked --no-color -nIiE "$pattern" -- .; then
    return 1
  else
    [ "$?" = 1 ]
  fi
}

check_attribution . || exit 1

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
git init -q "$tmp"
printf '%s%s\n' 'Co-Authored-' 'By: A Person' >"$tmp/template"
git -C "$tmp" add template
check_attribution "$tmp"
printf '%s%s\n' 'co-authored-' 'by: Example <noreply@anthropic>' \
  'Generated ' 'with [Claude]' '🤖' ' Generated' >>"$tmp/template"
if matches=$(check_attribution "$tmp"); then
  exit 1
fi
[ "$(printf '%s\n' "$matches" | cut -d: -f2)" = "$(printf '2\n3\n4')" ]
echo 'ok: attribution check rejects injected trailers and signatures'
