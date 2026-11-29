#!/usr/bin/env bash
# stat.sh <review|qa> <prep.txt> verdict=<v> tier=<0-2|none> route=<r> effort=<e> blockers=<n> [new=<file>:<line>]...
# Appends one JSON line for a review or QA run to maestro/stats.jsonl
# under the git common dir, for later audits. It only measures: no
# verdict, round count or severity reads it.
#
# From <prep.txt>, the file review-prep.sh wrote: pr, H (as head), mode,
# rounds, rounds_left, blockers_seen, and S, the start time that sets
# wall_seconds. From the arguments:
#   verdict   GO | NO-GO | ESCALATE (review); pass | fail | blocked | refused (QA)
#   tier      0, 1, 2 or none
#   route     the ticket's route, or none with no ticket: lower-case word
#   effort    the run's reasoning effort: lower-case word
#   blockers  the count of surviving blockers or failed items
#   new       one per blocker no earlier Kickback raised. When prep found
#             a K and wrote delta.patch beside prep.txt, each gets a tag:
#             in-delta when the delta since K adds or changes that line,
#             else missed-at-<first 12 of K>. The file and line are never
#             written, only the tag.
# Every value must match its form above, so no free text, secret or
# code reaches the file. Exit 0: written, the file's path on stdout;
# 2: usage or a bad value, nothing written; 1: can't write.
#
# Rounds per PR, with the blockers missed at an earlier review:
#   jq -sc 'map(select(.role == "review")) | group_by(.pr)[] | {pr: .[0].pr, rounds: (map(.rounds) | max), missed: ([.[].tags[] | select(startswith("missed"))] | length)}' "$(git rev-parse --git-common-dir)/maestro/stats.jsonl"
set -eu
die() { echo "stat: $2" >&2; exit "$1"; }

[ $# -ge 2 ] || die 2 'usage: stat.sh <review|qa> <prep.txt> verdict=<v> tier=<t> route=<r> effort=<e> blockers=<n> [new=<file>:<line>]...'
role=$1 prep=$2
shift 2
case $role in review | qa) ;; *) die 2 "role must be review or qa, not $role" ;; esac
[ -f "$prep" ] || die 2 "no file $prep"

key() { sed -n "s/^$1=//p" "$prep" | head -n 1; }
pr=$(key pr) head=$(key H) mode=$(key mode) K=$(key K) S=$(key S)
rounds=$(key rounds) rounds_left=$(key rounds_left) seen=$(key blockers_seen)
[[ $pr =~ ^[0-9]+$ ]] || die 2 "$prep has no pr="
[[ $head =~ ^[0-9a-f]{40}$ ]] || die 2 "$prep has no 40-hex H="
[[ $mode =~ ^[a-z]+$ ]] || die 2 "$prep has no mode="
[[ $S =~ ^[0-9]+$ ]] || die 2 "$prep has no S="
for v in "$rounds" "$rounds_left" "$seen"; do
	[[ -z $v || $v =~ ^[0-9]+$ ]] || die 2 "$prep has a rounds, rounds_left or blockers_seen that isn't a number"
done

verdict='' tier='' route='' effort='' blockers='' new=()
for a; do
	case $a in
	verdict=*) verdict=${a#*=} ;;
	tier=*) tier=${a#*=} ;;
	route=*) route=${a#*=} ;;
	effort=*) effort=${a#*=} ;;
	blockers=*) blockers=${a#*=} ;;
	new=*)
		[[ $a =~ ^new=.+:[0-9]+$ ]] || die 2 "new must be <file>:<line>"
		new+=("${a#*=}")
		;;
	*) die 2 "unknown argument: ${a%%=*}" ;;
	esac
done
case $role:$verdict in
review:GO | review:NO-GO | review:ESCALATE | qa:pass | qa:fail | qa:blocked | qa:refused) ;;
*) die 2 "verdict for $role must be GO, NO-GO or ESCALATE (review) or pass, fail, blocked or refused (qa)" ;;
esac
[[ $tier =~ ^([0-2]|none)$ ]] || die 2 "tier must be 0, 1, 2 or none"
[[ $route =~ ^[a-z][a-z-]{0,19}$ ]] || die 2 "route must be a lower-case word"
[[ $effort =~ ^[a-z]{1,10}$ ]] || die 2 "effort must be a lower-case word"
[[ $blockers =~ ^[0-9]{1,4}$ ]] || die 2 "blockers must be a count"

# The lines the delta since K adds or changes, as <file>:<line> at H.
tags=()
delta=$(dirname "$prep")/delta.patch
if [ ${#new[@]} -gt 0 ] && [[ $K =~ ^[0-9a-f]{40}$ ]] && [ -f "$delta" ]; then
	added=$(awk '
		/^diff --git / { inh = 0; f = ""; next }
		!inh && /^\+\+\+ / { f = substr($0, 5); sub(/\t$/, "", f); if (f == "/dev/null") f = ""; else sub(/^b\//, "", f); next }
		/^@@ / { inh = 1; match($0, /\+[0-9]+/); n = substr($0, RSTART + 1, RLENGTH - 1) + 0; next }
		inh && /^\+/ { if (f != "") print f ":" n; n++; next }
		inh && /^ / { n++ }
	' "$delta")
	for loc in "${new[@]}"; do
		loc=${loc#./}
		case $'\n'$added$'\n' in
		*$'\n'"$loc"$'\n'*) tags+=(in-delta) ;;
		*) tags+=("missed-at-${K:0:12}") ;;
		esac
	done
fi

common=$(git rev-parse --git-common-dir 2>/dev/null) && common=$(cd "$common" && pwd -P) || die 1 "not in a git repo"
out=$common/maestro/stats.jsonl
mkdir -p "$common/maestro" || die 1 "can't make $common/maestro"
num() { if [ -n "$1" ]; then echo $((10#$1)); else echo null; fi; }
line=$(jq -nc --arg ts "$(date -u +%Y-%m-%dT%H:%M:%SZ)" --arg role "$role" --argjson pr "$((10#$pr))" --arg head "$head" \
	--arg tier "$tier" --arg mode "$mode" --arg route "$route" --argjson rounds "$(num "$rounds")" \
	--argjson rounds_left "$(num "$rounds_left")" --argjson blockers "$((10#$blockers))" \
	--argjson blockers_seen "$(num "$seen")" --arg verdict "$verdict" \
	--argjson wall_seconds "$(($(date +%s) - S))" --arg effort "$effort" --arg tags "${tags[*]-}" \
	'{ts: $ts, role: $role, pr: $pr, head: $head, tier: (if $tier == "none" then null else ($tier | tonumber) end),
	mode: $mode, route: $route, rounds: $rounds, rounds_left: $rounds_left, blockers: $blockers,
	blockers_seen: $blockers_seen, tags: ($tags | split(" ") | map(select(. != ""))), verdict: $verdict, wall_seconds: $wall_seconds, effort: $effort}') || die 1 "jq couldn't build the line"
# One write of one short line, so lines from runs at once never interleave.
printf '%s\n' "$line" >>"$out" || die 1 "can't write $out"
echo "$out"
