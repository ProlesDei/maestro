#!/usr/bin/env bash
# base-branch.sh: print the base branch the project declares, or nothing.
#
# A project whose PRs target an integration branch, not the remote's
# default, declares it in its agent notes with one line:
#   Base branch: development
# (a "- " or "* " bullet and backticks allowed). Reads the main checkout's
# AGENTS.md, then its CLAUDE.md, then the same files at this checkout's
# root, and prints the first such line's branch. Prints nothing when no
# notes declare one: the caller then uses the remote's default branch.
# When a settings file is in use (setting.sh), the base it trusts comes
# first, so every script agrees: a base only the main checkout names, or
# this checkout's notes, may be a PR's. One stderr line says when the main
# checkout's notes differ.
# Exit 0; 2 when the notes' name isn't a valid branch name; 9 when no base
# can be trusted, as when an error in the file may hide it.
# Bash 3.2 safe.
set -u

top=$(git rev-parse --show-toplevel 2>/dev/null) || top=$PWD
mainwt=$(git worktree list --porcelain 2>/dev/null | sed -n '1s/^worktree //p')
trusted=$(bash "$(dirname "$0")/setting.sh" base) || exit 9
base=${trusted%% *} named=${trusted#* } b=''
[ -z "$trusted" ] || top=$mainwt
for f in "$mainwt/AGENTS.md" "$mainwt/CLAUDE.md" "$top/AGENTS.md" "$top/CLAUDE.md"; do
	[ -f "$f" ] || continue
	b=$(sed -n 's/^[[:space:]]*[-*]\{0,1\}[[:space:]]*Base branch:[[:space:]]*//p' "$f" | tr -d '`\r' | awk 'NF { print $1; exit }')
	[ -n "$b" ] || continue
	[ -z "$named" ] || break
	git check-ref-format "refs/heads/$b" || {
		echo "base-branch: $f declares an invalid branch: $b" >&2
		exit 2
	}
	[ -z "$trusted" ] || break
	echo "$b"
	exit 0
done
if [ -n "$named" ]; then
	[ "${b:-$base}" = "$base" ] || echo "base-branch: using $base from $named; ${f##*/} says $b" >&2
	echo "$base"
elif [ -n "$b" ]; then
	echo "$base"
fi
exit 0
