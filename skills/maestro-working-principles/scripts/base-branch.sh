#!/usr/bin/env bash
# base-branch.sh: print the base branch the agent notes declare, or nothing.
#
# A project whose PRs target an integration branch, not the remote's
# default, declares it in its agent notes with one line:
#   Base branch: development
# (a "- " or "* " bullet and backticks allowed). Reads the main checkout's
# AGENTS.md, then its CLAUDE.md, then the same files at this checkout's
# root, and prints the first such line's branch. Prints nothing when no
# notes declare one: the caller then uses the remote's default branch.
# Exit 0; 2 when the declared name isn't a valid branch name. Bash 3.2 safe.
set -u

top=$(git rev-parse --show-toplevel 2>/dev/null) || top=$PWD
mainwt=$(git worktree list --porcelain 2>/dev/null | sed -n '1s/^worktree //p')
for f in "$mainwt/AGENTS.md" "$mainwt/CLAUDE.md" "$top/AGENTS.md" "$top/CLAUDE.md"; do
	[ -f "$f" ] || continue
	b=$(sed -n 's/^[[:space:]]*[-*]\{0,1\}[[:space:]]*Base branch:[[:space:]]*//p' "$f" | tr -d '`\r' | awk 'NF { print $1; exit }')
	[ -n "$b" ] || continue
	git check-ref-format "refs/heads/$b" || {
		echo "base-branch: $f declares an invalid branch: $b" >&2
		exit 2
	}
	echo "$b"
	exit 0
done
exit 0
