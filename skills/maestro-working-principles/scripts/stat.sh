#!/usr/bin/env bash
# stat.sh <review|qa> <prep.txt> verdict=<v> tier=<0-2|none> route=<r> effort=<e> blockers=<n> [new=<file>:<line>]...
#   [blockers_new=<n>] [blockers_carried=<n>] [tokens=<n>] [tool_calls=<n>] [subagents=<n>] [phases=<name>:<s>,...] [model=<id>]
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
# Optional; each one left out is written as null:
#   blockers_new, blockers_carried
#             the blockers (or failed items) whose class no earlier
#             round raised, and those an earlier round did (prep's kicked=)
#   tokens, tool_calls, subagents
#             the run's counts; default $MAESTRO_TOKENS, $MAESTRO_TOOL_CALLS
#             and $MAESTRO_SUBAGENTS when the harness exports them
#   phases    seconds per phase, as prep:<s>,passes:<s>,gates:<s>,post:<s>,
#             any of them. The phases, the one place they're defined:
#               prep    from S, prep's start, to the first pass or test
#               passes  review's passes, or QA's tests in the running app
#               gates   the repo's checks
#               post    deciding and writing the verdict, up to this run
#             Written as phase_seconds {prep, passes, gates, post}.
#   model     the run's model id: lower-case letters, digits, dots, dashes
# From the environment: harness, codex or claude, or null in neither.
# Rows from before these fields have none of their keys; readers take a
# missing key as null.
# Every value must match its form above, so no free text, secret or
# code reaches the file. Exit 0: written, the file's path on stdout;
# 2: usage or a bad value, nothing written; 1: can't write.
#
# Rounds per PR, with the blockers missed at an earlier review:
#   jq -sc 'map(select(.role == "review")) | group_by(.pr)[] | {pr: .[0].pr, rounds: (map(.rounds) | max), missed: ([.[].tags[] | select(startswith("missed"))] | length)}' "$(git rev-parse --git-common-dir)/maestro/stats.jsonl"
# stats-summary.sh reads the file per PR and per tier.
set -eu
die() { echo "stat: $2" >&2; exit "$1"; }

[ $# -ge 2 ] || die 2 'usage: stat.sh <review|qa> <prep.txt> verdict=<v> tier=<t> route=<r> effort=<e> blockers=<n> [new=<file>:<line>]... [blockers_new=<n>] [blockers_carried=<n>] [tokens=<n>] [tool_calls=<n>] [subagents=<n>] [phases=<name>:<s>,...] [model=<id>]'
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

verdict='' tier='' route='' effort='' blockers='' new=() phases='' bnew='' bcarried='' model=''
tokens=${MAESTRO_TOKENS-} tool_calls=${MAESTRO_TOOL_CALLS-} subagents=${MAESTRO_SUBAGENTS-}
for v in tokens tool_calls subagents; do
	[[ ${!v} =~ ^[0-9]{0,12}$ ]] || { echo "stat: ignoring a $v from the environment that isn't a count" >&2; printf -v "$v" ''; }
done
for a; do
	case $a in
	blockers_new=*) bnew=${a#*=} ;;
	blockers_carried=*) bcarried=${a#*=} ;;
	tokens=*) tokens=${a#*=} ;;
	tool_calls=*) tool_calls=${a#*=} ;;
	subagents=*) subagents=${a#*=} ;;
	phases=*) phases=${a#*=} ;;
	model=*) model=${a#*=} ;;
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
if [ -z "${CODEX_THREAD_ID-}" ] && [[ ${CLAUDE_EFFORT-} =~ ^[a-z]{1,10}$ ]]; then effort=$CLAUDE_EFFORT; fi
harness=''
if [ -n "${CODEX_THREAD_ID-}" ]; then harness=codex; elif [ -n "${CLAUDECODE-}" ]; then harness=claude; fi
[[ -z $model || $model =~ ^[a-z0-9][a-z0-9.-]{0,39}$ ]] || die 2 "model must be a lower-case model id"
[[ $blockers =~ ^[0-9]{1,4}$ ]] || die 2 "blockers must be a count"
[[ $bnew =~ ^[0-9]{0,4}$ && $bcarried =~ ^[0-9]{0,4}$ ]] || die 2 "blockers_new and blockers_carried must be counts"
[[ $tokens =~ ^[0-9]{0,12}$ && $tool_calls =~ ^[0-9]{0,12}$ && $subagents =~ ^[0-9]{0,12}$ ]] || die 2 "tokens, tool_calls and subagents must be counts"
p_prep='' p_passes='' p_gates='' p_post=''
if [ -n "$phases" ]; then
	IFS=, read -ra ps <<<"$phases"
	for p in "${ps[@]}"; do
		[[ $p =~ ^(prep|passes|gates|post):([0-9]{1,7})$ ]] || die 2 "phases must be prep, passes, gates or post, each :<seconds>, comma apart"
		v=p_${BASH_REMATCH[1]}
		[ -z "${!v}" ] || die 2 "phases names ${BASH_REMATCH[1]} twice"
		printf -v "$v" '%s' "${BASH_REMATCH[2]}"
	done
fi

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
	--argjson blockers_new "$(num "$bnew")" --argjson blockers_carried "$(num "$bcarried")" \
	--argjson tokens "$(num "$tokens")" --argjson tool_calls "$(num "$tool_calls")" --argjson subagents "$(num "$subagents")" \
	--arg harness "$harness" --arg model "$model" --arg phases "$phases" --argjson pp "$(num "$p_prep")" --argjson pa "$(num "$p_passes")" \
	--argjson pg "$(num "$p_gates")" --argjson po "$(num "$p_post")" \
	'{ts: $ts, role: $role, pr: $pr, head: $head, tier: (if $tier == "none" then null else ($tier | tonumber) end),
	mode: $mode, route: $route, rounds: $rounds, rounds_left: $rounds_left, blockers: $blockers,
	blockers_seen: $blockers_seen, tags: ($tags | split(" ") | map(select(. != ""))), verdict: $verdict, wall_seconds: $wall_seconds, effort: $effort,
	blockers_new: $blockers_new, blockers_carried: $blockers_carried, tokens: $tokens, tool_calls: $tool_calls, subagents: $subagents,
	harness: (if $harness == "" then null else $harness end), model: (if $model == "" then null else $model end),
	phase_seconds: (if $phases == "" then null else {prep: $pp, passes: $pa, gates: $pg, post: $po} end)}') || die 1 "jq couldn't build the line"
# One write of one short line, so lines from runs at once never interleave.
printf '%s\n' "$line" >>"$out" || die 1 "can't write $out"
echo "$out"
