#!/usr/bin/env bash
# Runs post-verdict.sh and merge-gate.sh in a throwaway repo with a fake gh.
set -u
repo=$(cd "$(dirname "$0")/.." && pwd -P)
post=$repo/skills/maestro-working-principles/scripts/post-verdict.sh
gate=$repo/skills/maestro-qa-lead/scripts/merge-gate.sh
s=$(mktemp -d)
trap 'rm -rf "$s"' EXIT
fail=0
ok() { echo "ok   $*"; }
bad() { echo "FAIL $*"; sed 's/^/     /' "$s/out" "$s/err"; fail=1; }

mkdir "$s/bin" "$s/t" && git init -q "$s/t"
cat >"$s/bin/gh" <<'EOF'
#!/usr/bin/env bash
d=$FAKE_GH jqf=. args=()
while [ $# -gt 0 ]; do
	case $1 in --jq) jqf=$2; shift 2 ;; *) args+=("$1"); shift ;; esac
done
set -- "${args[@]}"
echo "$*" >>"$d/calls"
[ ! -e "$d/down" ] || exit 1
case "$1 $2" in
"pr view") jq -r "$jqf" "$d/pr.json" ;;
"repo view") jq -r "$jqf" <<<'{"defaultBranchRef":{"name":"main"}}' ;;
"api user") jq -r "$jqf" <<<'{"login":"bot"}' ;;
"api --paginate") cat "$d/comments.json" ;;
"pr merge") jq '.state = "MERGED" | .mergeCommit = {oid: "'"$(printf m%.0s {1..40} | tr m e)"'"}' "$d/pr.json" >"$d/x" && mv "$d/x" "$d/pr.json" ;;
api*)
	for a; do case $a in body=@*) cp "${a#body=@}" "$d/posted" ;; esac; done
	jq -r "$jqf" <<<'{"id":4242}' ;;
*) exit 1 ;;
esac
EOF
chmod +x "$s/bin/gh"
export PATH="$s/bin:$PATH" FAKE_GH=$s/gh

H=$(printf a%.0s {1..40}) H2=$(printf b%.0s {1..40}) G=$(printf c%.0s {1..40})
# pr <head> [fork] [base]: reset the fake PR and its comments.
pr() {
	rm -rf "$s/gh" && mkdir "$s/gh" && echo '[]' >"$s/gh/comments.json"
	jq -n --arg h "$1" --argjson f "${2:-false}" --arg b "${3:-main}" \
		'{state: "OPEN", headRefOid: $h, baseRefName: $b, isCrossRepository: $f, mergeCommit: null}' >"$s/gh/pr.json"
}
# say <association> <login> <body>: add a PR comment.
say() {
	jq --arg a "$1" --arg l "$2" --arg b "$3" '. + [{author_association: $a, user: {login: $l}, body: $b}]' \
		"$s/gh/comments.json" >"$s/x" && mv "$s/x" "$s/gh/comments.json"
}
run() { (cd "$s/t" && "$@") >"$s/out" 2>"$s/err"; }
posted() { [ -e "$s/gh/posted" ]; }
merged() { grep -q '^pr merge' "$s/gh/calls" 2>/dev/null; }
go="Review: GO at $H (PR u), tier 1, gated on $G"
pass="QA: pass at $H (PR u), tier 1, on main at $G"

pr "$H"
printf '%s\nVerified: criteria 1\n' "$go" >"$s/note"
if run bash "$post" 7 "$H" - <"$s/note" && [ "$(cat "$s/out")" = 4242 ] && cmp -s "$s/note" "$s/gh/posted"; then
	ok "post: GO accepted, id printed, note posted whole"
else bad "post: GO accepted"; fi

fu=$'Follow-ups:\n- F4 [blocker] api/save.ts:41 (criterion 2): drops the key. Invariant: every retry sends the key. Sweep: api/'
capnote="Escalation: review at $H: round cap"$'\nReason: round-cap\n'"$fu"
for first in "$pass" "Kickback: 2 blockers at $H" "Kickback: 1 blocker at $H" "Kickback: QA fail at $H (PR u)" "$capnote" "Escalation: QA at $H"$'\nReason: other\nFollow-ups: none' "Rereview: QA at $H: needs review" "Rereview: pass at $H (PR u), gated on $G" "Rereview: 2 blockers at $H" "Rereview: 1 blocker at $H"; do
	pr "$H" && echo "$first" >"$s/note"
	if run bash "$post" 7 "$H" "$s/note" && posted; then ok "post: accepts ${first%% at *}"; else bad "post: accepts ${first%% at *}"; fi
done

# An Escalation's Reason: and Follow-ups:.
for r in gate-starved owner other; do
	pr "$H" && printf 'Escalation: review at %s: gate\nReason: %s\nFollow-ups: none\n' "$H" "$r" >"$s/note"
	if run bash "$post" 7 "$H" "$s/note" && posted; then ok "post: accepts Reason: $r"; else bad "post: accepts Reason: $r"; fi
done
pr "$H" && printf 'Escalation: review at %s: round cap\r\nReason: round-cap\r\nFollow-ups: - F1 [blocker] a.sh:1 (f): x\r\n' "$H" >"$s/note"
if run bash "$post" 7 "$H" "$s/note" && posted; then ok "post: accepts a round cap with CRLF and an inline follow-up"; else bad "post: round cap CRLF inline"; fi
# esc <name> <stderr text> <note>: post refuses the Escalation with exit 1.
esc() {
	pr "$H" && printf '%s\n' "$3" >"$s/note"
	if run bash "$post" 7 "$H" "$s/note"; [ $? = 1 ] && ! posted && grep -q "$2" "$s/err"; then ok "post: refuses $1"; else bad "post: refuses $1"; fi
}
esc "an Escalation with no Reason:" "second line must be \"Reason: round-cap|gate-starved|owner|other\"" "Escalation: QA at $H: merge"$'\nFollow-ups: none'
esc "an invalid Reason:" "second line must be" "Escalation: QA at $H: merge"$'\nReason: flaky\nFollow-ups: none'
esc "two Reasons on one line" "second line must be" "Escalation: QA at $H: merge"$'\nReason: owner, other'
esc "a Reason: off the second line" "second line must be" "Escalation: QA at $H: merge"$'\nWhat: x\nReason: other'
esc "a round cap with no Follow-ups:" 'round-cap needs "Follow-ups:"' "Escalation: review at $H: round cap"$'\nReason: round-cap\nOptions: x'
esc "a round cap with Follow-ups: none" 'round-cap needs "Follow-ups:"' "Escalation: review at $H: round cap"$'\nReason: round-cap\nFollow-ups: none'
esc "a round cap with an empty Follow-ups: list" 'round-cap needs "Follow-ups:"' "Escalation: review at $H: round cap"$'\nReason: round-cap\nFollow-ups:\nQuestion: which?'
esc "Reason: round-cap on another escalation" "goes with, and only with" "Escalation: QA at $H: merge"$'\nReason: round-cap\n'"$fu"
esc "a round cap with another Reason:" "goes with, and only with" "Escalation: review at $H: round cap"$'\nReason: other\n'"$fu"
pr "$H" && printf '%s\nReason: other\n' "$go" >"$s/note"
if run bash "$post" 7 "$H" "$s/note" && posted; then ok "post: other verdicts need no Reason:"; else bad "post: other verdicts need no Reason:"; fi

pr "$H2" && echo "$go" >"$s/note"
if run bash "$post" 7 "$H" "$s/note"; [ $? = 1 ] && ! posted; then ok "post: refuses a sha that isn't the PR head"; else bad "post: stale head"; fi
if run bash "$post" --head-moved 7 "$H" "$s/note" && posted; then ok "post: --head-moved posts at the checked sha"; else bad "post: --head-moved"; fi

pr "$H"
for first in '```text' "**$go**" "  $go" "Review: GO at ${H:0:12}" "Review: GO at $H2" "Review: pass $H" ""; do
	printf '%s\n%s\n' "$first" "$go" >"$s/note"
	if run bash "$post" 7 "$H" "$s/note"; [ $? = 1 ] && ! posted; then ok "post: refuses first line '${first:0:20}'"; else bad "post: refuses first line '$first'"; fi
done

pr "$H" && echo "$go" >"$s/note" && touch "$s/gh/down"
if run bash "$post" 7 "$H" "$s/note"; [ $? = 6 ] && ! posted; then ok "post: exit 6 when gh can't read"; else bad "post: gh down"; fi
if run bash "$post" 7 "$H"; [ $? = 2 ]; then ok "post: usage"; else bad "post: usage"; fi

# The stats row check only warns: no row, a row, no git repo.
warn="post-verdict: no stats row for 7@${H:0:12}; run stat.sh"
pr "$H" && echo "$go" >"$s/note"
if run bash "$post" 7 "$H" "$s/note" && posted && [ "$(cat "$s/err")" = "$warn" ]; then
	ok "post: warns, exit 0, with no stats row for the PR and head"
else bad "post: warns with no stats row"; fi
printf '%s\n' pr=7 "H=$H" mode=full "S=$(date +%s)" >"$s/prep.txt"
(cd "$s/t" && bash "$repo/skills/maestro-working-principles/scripts/stat.sh" review "$s/prep.txt" verdict=GO tier=1 route=none effort=high blockers=0) >/dev/null
pr "$H" && echo "$go" >"$s/note"
if run bash "$post" 7 "$H" "$s/note" && posted && [ ! -s "$s/err" ]; then
	ok "post: no warning once stat.sh logged the PR and head"
else bad "post: no warning once stat.sh logged"; fi
pr "$H2" && echo "$go" >"$s/note"
if run bash "$post" 7 "$H" "$s/note"; [ $? = 1 ] && ! posted && ! grep -q 'stats row' "$s/err"; then
	ok "post: a refusal keeps exit 1 and no stats warning"
else bad "post: a refusal keeps exit 1"; fi
mkdir "$s/nogit" && pr "$H" && echo "$go" >"$s/note"
if (cd "$s/nogit" && GIT_CEILING_DIRECTORIES=$s bash "$post" 7 "$H" "$s/note") >"$s/out" 2>"$s/err" && posted && [ ! -s "$s/err" ]; then
	ok "post: no stats warning outside a git repo"
else bad "post: no stats warning outside a git repo"; fi

want="gh pr merge 7 --merge --delete-branch --match-head-commit $H"
pr "$H" && say MEMBER x "$go" && say NONE bot "$pass"
if run bash "$gate" --dry-run 7 && [ "$(cat "$s/out")" = "$want" ] && ! merged; then
	ok "gate: dry run prints the merge command"
else bad "gate: dry run"; fi
if run bash "$gate" 7 && [ "$(cat "$s/out")" = "$(printf e%.0s {1..40})" ] && merged; then
	ok "gate: merges and prints the merge commit"
else bad "gate: merges"; fi

# refuse <name> <head> [fork] [base] -- <comment bodies>: gate exits 1, merges nothing.
refuse() {
	local name=$1; shift; pr "$1" "${2:-false}" "${3:-main}"; shift 3; shift
	local b; for b; do say OWNER x "$b"; done
	if run bash "$gate" 7; [ $? = 1 ] && ! merged; then ok "gate: refuses $name"; else bad "gate: refuses $name"; fi
}
gate_action() {
	if grep -q "^merge-gate: action=$1: " "$s/err"; then ok "gate: $2 -> $1"; else bad "gate: $2 action"; fi
}
refuse "a moved head" "$H2" false main -- "$go" "$pass"
refuse "a missing QA pass" "$H" false main -- "$go"
refuse "a stale review" "$H" false main -- "Review: GO at $H2 (PR u), tier 1" "$pass"
gate_action review "a stale review"
refuse "a stale QA pass" "$H" false main -- "$go" "QA: pass at $H2 (PR u)"
gate_action qa "a stale QA pass"
refuse "a later review kickback" "$H" false main -- "$go" "$pass" "Kickback: 1 blockers at $H"
refuse "a later QA fail" "$H" false main -- "$go" "$pass" "Kickback: QA fail at $H (PR u)"
refuse "a later escalation" "$H" false main -- "$go" "$pass" "Escalation: QA at $H: merge"
gate_action stop "a later escalation"
refuse "a fork" "$H" true main -- "$go" "$pass"
gate_action stop "a fork"
rr="Rereview: pass at $H (PR u), gated on $G"
refuse "a Rereview: pass at an old sha" "$H" false main -- "Kickback: 1 blockers at $H2" "Rereview: pass at $H2 (PR u), gated on $G" "$pass"
refuse "a Rereview with blockers after a GO" "$H" false main -- "$go" "$pass" "Rereview: 1 blockers at $H"
refuse "a Kickback after a Rereview: pass" "$H" false main -- "$rr" "$pass" "Kickback: 1 blockers at $H"
refuse "another base" "$H" false dev -- "$go" "$pass"
pr "$H" && say OWNER x "Kickback: 1 blockers at $H2" && say OWNER x "Escalation: review at $H2: round cap" && say OWNER x "$rr" && say NONE bot "$pass"
if run bash "$gate" --dry-run 7 && [ "$(cat "$s/out")" = "$want" ]; then ok "gate: a Rereview: pass at the head stands for review's GO"; else bad "gate: Rereview: pass at the head"; fi
echo 'Base branch: dev' >"$s/t/AGENTS.md"
pr "$H" false dev && say MEMBER x "$go" && say NONE bot "$pass"
if run bash "$gate" --dry-run 7 && [ "$(cat "$s/out")" = "$want" ]; then ok "gate: takes the base the notes declare"; else bad "gate: notes' base"; fi
refuse "main when the notes declare another base" "$H" false main -- "$go" "$pass"
rm "$s/t/AGENTS.md"
pr "$H" && say OWNER x "$go"
if run bash "$gate" --spec 7; [ $? = 1 ] && ! merged; then ok "gate: refuses --spec without a tier 0 GO"; else bad "gate: --spec tier 1"; fi
gate_action review "spec without a tier 0 GO"
pr "$H" && say OWNER x "$go" && say NONE stranger "$pass"
if run bash "$gate" 7; [ $? = 1 ]; then ok "gate: ignores a stranger's QA pass"; else bad "gate: stranger's pass"; fi
pr "$H" && say OWNER x "Escalation: review at $H: owner's yes" && say OWNER x "Review: GO at $H (PR u), tier 0, gated on $G"
if run bash "$gate" --dry-run --spec 7 && [ "$(cat "$s/out")" = "$want" ]; then ok "gate: --spec merges a tier 0 GO with no QA"; else bad "gate: --spec"; fi
# stops <name> -- <comment bodies>: gate exits 1 with the stop message, merges nothing.
stops() {
	local name=$1; shift 2; pr "$H"
	local b; for b; do say OWNER x "$b"; done
	if run bash "$gate" --dry-run 7; [ $? = 1 ] && grep -q 'stops the merge' "$s/err" && ! merged; then
		ok "gate: stops on $name"
	else bad "gate: stops on $name"; fi
}
stops "QA: FAIL after a QA pass" -- "$go" "$pass" "QA: FAIL at $H"
for f in "QA: FAIL" "QA fail" "## QA: FAIL at $H" "**QA: FAIL**" "Review: NO-GO" "NO-GO at $H" "Review: Kickback" "> qa: fail at ${H:0:12}"; do
	stops "'${f:0:24}'" -- "$go" "$pass" "$f"
done
pr "$H" && say OWNER x "$go" && say OWNER x "QA: FAIL at $H" && say OWNER x "**Review: GO at $H**" && say OWNER x "## QA: PASS at $H"
if run bash "$gate" --dry-run 7 && [ "$(cat "$s/out")" = "$want" ]; then
	ok "gate: takes markdown passes and a newer pass over an older fail"
else bad "gate: markdown passes"; fi
pr "$H" && say OWNER x "$go" && say OWNER x "$pass" && say OWNER x "QA: FAIL at $H2" && say OWNER x "NO-GO at ${H2:0:7}"
if run bash "$gate" --dry-run 7 && [ "$(cat "$s/out")" = "$want" ]; then ok "gate: an old-sha failure doesn't block a new head"; else bad "gate: old-sha failure"; fi
for p in "QA passed" "LGTM at $H" "QA: pass" "QA: pass at ${H:0:12}"; do
	pr "$H" && say OWNER x "$go" && say OWNER x "$p"
	if run bash "$gate" --dry-run 7; [ $? = 1 ] && grep -q "off-format verdict ignored: $p; repost with post-verdict.sh" "$s/err"; then
		ok "gate: refuses off-format pass '$p'"
	else bad "gate: off-format pass '$p'"; fi
done
# The gate prints the latest Escalation's Follow-ups and warns on an old one.
k="Kickback: 1 blockers at $H2"
pr "$H" && say OWNER x "$k" && say OWNER x "$capnote" && say OWNER x "$rr" && say NONE bot "$pass"
if run bash "$gate" --dry-run 7 && [ "$(cat "$s/out")" = "$want" ] && grep -qx "merge-gate: open follow-ups from Escalation: review at $H: round cap:" "$s/err" &&
	grep -qx "  - F4 \[blocker\] api/save.ts:41 (criterion 2): drops the key. Invariant: every retry sends the key. Sweep: api/" "$s/err" &&
	[ "$(wc -l <"$s/err")" = 2 ]; then
	ok "gate: --dry-run on a round-cap PR prints the standing blockers"
else bad "gate: --dry-run prints follow-ups"; fi
pr "$H" && say OWNER x "$k" && say OWNER x "Escalation: review at $H2: round cap" && say OWNER x "$rr" && say NONE bot "$pass"
if run bash "$gate" --dry-run 7 && [ "$(cat "$s/out")" = "$want" ] &&
	[ "$(cat "$s/err")" = "merge-gate: warning: 1 old Escalation(s) without Reason: treated as other" ]; then
	ok "gate: accepts an old Escalation without Reason: and warns"
else bad "gate: old Escalation without Reason:"; fi
pr "$H" && say OWNER x "$k" && say OWNER x "$capnote" && say OWNER x "Escalation: QA at $H2: x"$'\nReason: owner\nFollow-ups: none' && say OWNER x "$rr" && say NONE bot "$pass"
if run bash "$gate" 7 && merged && grep -q "^  - F4 " "$s/err"; then ok "gate: a later Follow-ups: none keeps the earlier list in view"; else bad "gate: later Follow-ups: none"; fi
refuse "an Escalation with Reason: at the head" "$H" false main -- "$go" "$pass" "Escalation: QA at $H: merge"$'\nReason: other\nFollow-ups: none'

pr "$H" && touch "$s/gh/down"
if run bash "$gate" 7; [ $? = 6 ]; then ok "gate: exit 6 when gh can't read"; else bad "gate: gh down"; fi

exit "$fail"
