#!/usr/bin/env bash
# stats-summary.sh [stats.jsonl]
# Reads the rows stat.sh writes, by default maestro/stats.jsonl under the
# git common dir, and prints tab-separated tables. It writes nothing.
#   per PR:   tier (review's last), review runs, rounds to the first GO,
#             review and QA wall seconds, tokens, blockers new and carried
#             and the new share
#   per tier: PRs, first-pass GO (the first review row is a GO), median
#             rounds to GO, median wall and phase seconds per review run,
#             tokens, blockers new and carried and the new share
# Then one line: the new share of blockers at review round 2 or later,
# against 56%, the share an audit counted before these fields existed.
# New and carried count review rows only. A sum or median over no values,
# such as tokens on rows from before stat.sh logged them, prints n/a;
# lines that aren't JSON objects are skipped and counted.
# Exit 0: printed; 1: no such file; 2: usage, or no path and no git repo.
#
# The share alone, in one line:
#   jq -rs '[.[] | select(.role == "review" and (.rounds // 0) >= 2 and .blockers_new != null)] | (map(.blockers_new) | add // 0) as $n | (map(.blockers_carried // 0) | add // 0) as $c | "round 2+ new share \(if $n + $c > 0 then 100 * $n / ($n + $c) | round else "n/a" end)% (\($n)/\($n + $c)) vs 56%"' "$(git rev-parse --git-common-dir)/maestro/stats.jsonl"
set -eu
die() { echo "stats-summary: $2" >&2; exit "$1"; }

[ $# -le 1 ] || die 2 'usage: stats-summary.sh [stats.jsonl]'
if [ $# = 1 ]; then
	f=$1
else
	common=$(git rev-parse --git-common-dir 2>/dev/null) || die 2 'not in a git repo; name the stats.jsonl'
	f=$common/maestro/stats.jsonl
fi
[ -f "$f" ] || die 1 "no file $f"

jq -Rnr --arg f "$f" '
def na: if . == null then "n/a" else tostring end;
def sum: map(select(. != null)) | if length == 0 then null else add end;
def med: map(select(. != null)) | sort | if length == 0 then null else .[(length - 1) / 2 | floor] end;
def share($n; $c): if $n == null or ($n + ($c // 0)) == 0 then "n/a" else "\(100 * $n / ($n + ($c // 0)) | round)%" end;
def rtg: (map(select(.verdict == "GO")) | first | .rounds) // null;
[inputs | select(test("\\S")) | (fromjson? // "bad")] as $all
| [$all[] | select(type == "object")] as $rows
| ($rows | map(select(.role == "review"))) as $rev
| ($rows | group_by(.pr) | map(
	(map(select(.role == "review")) | sort_by(.ts // "")) as $r
	| {pr: .[0].pr,
	   tier: ((($r | map(.tier) | map(select(. != null)) | last) // (map(.tier) | map(select(. != null)) | last)) // "none"),
	   runs: ($r | length), rtg: ($r | rtg), first_go: (if ($r | length) > 0 then $r[0].verdict == "GO" else null end),
	   rs: ($r | map(.wall_seconds) | sum), qs: (map(select(.role == "qa") | .wall_seconds) | sum),
	   tok: (map(.tokens) | sum), n: ($r | map(.blockers_new) | sum), c: ($r | map(.blockers_carried) | sum)})) as $prs
| "stats: \($f), \($rows | length) rows, \(($all | length) - ($rows | length)) skipped",
  "",
  "pr\ttier\treviews\trounds_to_go\treview_s\tqa_s\ttokens\tnew\tcarried\tnew_share",
  ($prs[] | [.pr, .tier, .runs, .rtg, .rs, .qs, .tok, .n, .c] | map(na) + [share(.[7]; .[8])] | join("\t")),
  "",
  "tier\tprs\tfirst_pass_go\tmed_rounds_to_go\tmed_review_s\tmed_prep_s\tmed_passes_s\tmed_gates_s\tmed_post_s\ttokens\tnew\tcarried\tnew_share",
  ($prs | group_by(.tier | tostring)[] | .[0].tier as $t
	| ($rev | map(select((.tier // "none") == $t))) as $tr
	| (map(.n) | sum) as $n | (map(.c) | sum) as $c
	| [$t, length,
	   (map(.first_go | select(. != null)) | if length == 0 then null else "\(100 * (map(select(.)) | length) / length | round)%" end),
	   (map(.rtg) | med), ($tr | map(.wall_seconds) | med),
	   ($tr | map(.phase_seconds.prep?) | med), ($tr | map(.phase_seconds.passes?) | med),
	   ($tr | map(.phase_seconds.gates?) | med), ($tr | map(.phase_seconds.post?) | med),
	   (map(.tok) | sum), $n, $c] | map(na) + [share($n; $c)] | join("\t")),
  "",
  ([$rev[] | select((.rounds // 0) >= 2 and .blockers_new != null)] | (map(.blockers_new) | add // 0) as $n
	| (map(.blockers_carried // 0) | add // 0) as $c
	| "round 2+ new-blocker share: \(share($n; $c)) (\($n)/\($n + $c)) vs baseline 56%")
' "$f"
