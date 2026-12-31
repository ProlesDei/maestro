#!/usr/bin/env bash
# qa-gate.sh <pr> <head-sha> <final_round>
# maestro-qa-lead runs this before it tests a PR, with review prep's
# final_round (yes or no). It takes one look at review's verdicts at
# <head-sha>, read by wait-review.sh, so it accepts every form that
# script does, and at the agent notes. It prints one line,
#   qa_start=<state>: <why>
# and exits:
#   0 go        review's GO at the head: test.
#   0 final     no verdict at the head yet, on the final round: test.
#   0 parallel  no verdict at the head yet, and the agent notes hold the
#               line "Parallel QA: yes", or .maestro/project.conf does
#               (setting.sh): test.
#   1 rejected  review's Kickback, NO-GO or Escalation at the head: the
#               line reads "QA not needed: review rejected <sha>: <verdict>";
#               test nothing and post nothing.
#   3 wait      no verdict at the head yet: wait with wait-review.sh.
#   4 moved     the PR's head moved off <head-sha>.
# 2: usage; 6: gh failed; 7: origin isn't on GitHub or gh is missing
# (on-github.sh). A verdict at another sha never counts.
# The notes line ("- " or "* " bullet and backticks allowed) is read like
# the Base branch: line: the main checkout's AGENTS.md, then its
# CLAUDE.md, then the same files at this checkout's root; the first that
# has one decides. With a settings file, the base branch's notes decide in
# their place, so a stale checkout's don't. When file and notes differ, or
# an error in the file may hide its line, QA waits, and a stderr line says
# why. Bash 3.2 safe.
set -u
die() { echo "qa-gate: $2" >&2; exit "$1"; }
usage='usage: qa-gate.sh <pr> <head-sha> <final_round: yes|no>'
[ $# = 3 ] || die 2 "$usage"
pr=$1 head=$2 final=$3
[[ $pr =~ ^[0-9]+$ && $head =~ ^[0-9a-f]{40}$ ]] || die 2 "bad argument; $usage"
case $final in yes | no) ;; *) die 2 "final_round must be yes or no; $usage" ;; esac
here=$(dirname -- "${BASH_SOURCE[0]}")
bash "$here/../../maestro-working-principles/scripts/on-github.sh" qa-gate || exit

settings_error='' parallel=no from='the agent notes say'
top=$(git rev-parse --show-toplevel 2>/dev/null) || top=$PWD
mainwt=$(git worktree list --porcelain 2>/dev/null | sed -n '1s/^worktree //p')
for f in "$mainwt/AGENTS.md" "$mainwt/CLAUDE.md" "$top/AGENTS.md" "$top/CLAUDE.md"; do
	[ -f "$f" ] || continue
	v=$(sed -n 's/^[[:space:]]*[-*]\{0,1\}[[:space:]]*`\{0,1\}Parallel QA:[`[:space:]]*//p' "$f" |
		tr -d '`\r' | awk 'NF { print tolower($1); exit }')
	[ -n "$v" ] || continue
	parallel=$v
	break
done
if ! found=$(bash "$here/../../maestro-working-principles/scripts/setting.sh" lines 'Parallel QA'); then
	settings_error=1 parallel=no
	final=no
elif [ -n "$found" ]; then
	values() { sed -n 's/^Parallel QA: //p' | awk '{ print tolower($1) }' | sort -u; }
	file=$(printf '%s\n' "${found%%"# agent notes"*}" | values)
	noted=$(printf '%s\n' "${found#*"# agent notes"}" | values)
	parallel=no
	case $file:$noted in
	yes:yes | :yes) parallel=yes ;;
	yes:) parallel=yes from='.maestro/project.conf says' ;;
	no:no | no: | :*) ;;
	*) echo "qa-gate: no parallel QA: .maestro/project.conf and the base branch's agent notes differ on Parallel QA" >&2 ;;
	esac
fi

out=$(WAIT_REVIEW_INTERVAL=0 bash "$here/wait-review.sh" "$pr" "$head" --timeout-min 0 2>&1)
rc=$?
case $rc:$out in
"0:wait-review: GO at $head: "*)
	if [ -n "$settings_error" ]; then
		echo "qa_start=wait: fix the settings error before QA"
		exit 3
	fi
	echo "qa_start=go: ${out#"wait-review: GO at $head: "}"
	exit 0
	;;
"1:wait-review: NO-GO at $head: "*)
	echo "qa_start=rejected: QA not needed: review rejected $head: ${out#"wait-review: NO-GO at $head: "}"
	exit 1
	;;
"4:wait-review: head moved"*)
	echo "qa_start=moved: ${out#wait-review: }"
	exit 4
	;;
"3:wait-review: no review verdict"*)
	if [ "$final" = yes ]; then
		echo "qa_start=final: the final round; no review verdict at $head yet"
		exit 0
	elif [ "$parallel" = yes ]; then
		echo "qa_start=parallel: $from Parallel QA: yes; no review verdict at $head yet"
		exit 0
	fi
	echo "qa_start=wait: no review verdict at $head yet"
	exit 3
	;;
esac
echo "$out" >&2
case $rc in 2 | 7) exit "$rc" ;; *) exit 6 ;; esac
