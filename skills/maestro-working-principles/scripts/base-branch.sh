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
# A Base branch: line in the main checkout's .maestro/project.conf
# (setting.sh) comes first; one stderr line says when the notes differ, or
# when an error in the file leaves the choice to the main checkout's notes.
# Exit 0; 2 when the notes' name isn't a valid branch name; 9 when an
# error in the file may hide its base branch and those notes declare none.
# Bash 3.2 safe.
set -u

top=$(git rev-parse --show-toplevel 2>/dev/null) || top=$PWD
mainwt=$(git worktree list --porcelain 2>/dev/null | sed -n '1s/^worktree //p')
conf=$mainwt/.maestro/project.conf set='' broken=''
if [ -n "$mainwt" ] && [ -f "$conf" ]; then
	set=$(bash "$(dirname "$0")/setting.sh" get --file "$conf" 'Base branch' 2>/dev/null) || broken=1
fi
[ -z "$broken" ] || top=$mainwt
for f in "$mainwt/AGENTS.md" "$mainwt/CLAUDE.md" "$top/AGENTS.md" "$top/CLAUDE.md"; do
	[ -f "$f" ] || continue
	b=$(sed -n 's/^[[:space:]]*[-*]\{0,1\}[[:space:]]*Base branch:[[:space:]]*//p' "$f" | tr -d '`\r' | awk 'NF { print $1; exit }')
	[ -n "$b" ] || continue
	if [ -n "$set" ]; then
		[ "$b" = "$set" ] || echo "base-branch: using $set from .maestro/project.conf; ${f##*/} says $b" >&2
		break
	fi
	git check-ref-format "refs/heads/$b" || {
		echo "base-branch: $f declares an invalid branch: $b" >&2
		exit 2
	}
	[ -z "$broken" ] || echo "base-branch: using $b from ${f##*/}; the main checkout's .maestro/project.conf has an error" >&2
	echo "$b"
	exit 0
done
if [ -n "$broken" ]; then
	bash "$(dirname "$0")/setting.sh" get --file "$conf" 'Base branch' >/dev/null
	exit 9
fi
[ -z "$set" ] || echo "$set"
exit 0
