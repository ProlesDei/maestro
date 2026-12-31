#!/usr/bin/env bash
# Runs the skills' scripts in throwaway repos: gate.sh, and review-prep.sh
# against a stand-in gh.
set -u
unset CLAUDE_EFFORT CODEX_THREAD_ID

repo=$(cd "$(dirname "$0")/.." && pwd -P)
gate=$repo/skills/maestro-working-principles/scripts/gate.sh
prep=$repo/skills/maestro-code-review/scripts/review-prep.sh
s=$(mktemp -d)
s=$(cd "$s" && pwd -P)
trap 'rm -rf "$s"' EXIT
export HOME=$s GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
export TMPDIR=$s/tmp
mkdir -p "$TMPDIR"
unset MAESTRO_GATE_SLOTS MAESTRO_GATE_WAIT MAESTRO_GATE_LOADAVG
fail=0
ok() { echo "ok   $*"; }
bad() { echo "FAIL $*"; for f in "$s"/out "$s"/err; do [ -f "$f" ] && sed 's/^/     /' "$f"; done; fail=1; }

# gate.sh
git init -q "$s/g"
gd=$s/g/.git/maestro/gate
g() { (cd "$s/g" && bash "$gate" "$@") >"$s/out" 2>"$s/err"; }
last() { [ "$(tail -n 1 "$s/err")" = "$1" ]; }
nq() { set -- "$gd"/q-*; if [ -L "$1" ]; then echo $#; else echo 0; fi; }

g -- sh -c 'echo hi; echo oops >&2; exit 3'
if [ $? = 3 ] && grep -qx hi "$s/out" && grep -qx oops "$s/out" && grep -qE '^gate: slot 1/[1-4] waited [0-9]+s$' "$s/err" &&
	last "gate: fail" && [ -z "$(ls -A "$gd" 2>/dev/null)" ]; then
	ok "gate: exit code, output and fail label pass through; slot released"
else bad "gate: exit code, output and fail label pass through; slot released"; fi

if g -- true && last "gate: pass"; then ok "gate: pass"; else bad "gate: pass"; fi

g true
if [ $? = 2 ]; then ok "gate: usage needs --"; else bad "gate: usage needs --"; fi

# Two runs, one slot: the second waits, and the two never overlap.
busy='mkdir "$1" || echo OVERLAP; sleep 2; rmdir "$1"'
(cd "$s/g" && MAESTRO_GATE_SLOTS=1 bash "$gate" -- sh -c "$busy" _ "$s/busy") >"$s/a.out" 2>"$s/a.err" &
a=$!
(cd "$s/g" && MAESTRO_GATE_SLOTS=1 bash "$gate" -- sh -c "$busy" _ "$s/busy") >"$s/b.out" 2>"$s/b.err" &
b=$!
wait "$a"; ra=$?
wait "$b"; rb=$?
cat "$s"/a.out "$s"/a.err "$s"/b.out "$s"/b.err >"$s/out"
waits=$(sed -n 's/^gate: slot 1\/1 waited \([0-9]*\)s$/\1/p' "$s/a.err" "$s/b.err" | sort -n | tr '\n' ' ')
if [ "$ra$rb" = 00 ] && ! grep -q OVERLAP "$s/out" && [[ $waits =~ ^[0-9]+\ [1-9][0-9]*\ $ ]]; then
	ok "gate: one slot runs two gates one after the other"
else bad "gate: one slot runs two gates one after the other (waits: $waits)"; fi

# A slot whose holder died is taken; a live one makes a run give up.
sh -c 'exit 0' &
dead=$!
wait "$dead"
mkdir -p "$gd" && ln -s "$dead" "$gd/slot-1"
if MAESTRO_GATE_SLOTS=1 MAESTRO_GATE_WAIT=5 g -- true && last "gate: pass" && [ ! -L "$gd/slot-1" ]; then
	ok "gate: takes a dead holder's slot"
else bad "gate: takes a dead holder's slot"; fi
ln -s "$$" "$gd/slot-1"
MAESTRO_GATE_SLOTS=1 MAESTRO_GATE_WAIT=1 g -- sh -c 'echo RAN'
if [ $? = 75 ] && ! grep -q RAN "$s/out" && grep -qE '^gate: no-slot waited [0-9]+s$' "$s/err" && [ "$(readlink "$gd/slot-1")" = "$$" ] &&
	[ "$(nq)" = 0 ]; then
	ok "gate: an explicit MAESTRO_GATE_WAIT gives up with 75, leaves the live slot and its own place"
else bad "gate: an explicit MAESTRO_GATE_WAIT gives up with 75, leaves the live slot and its own place"; fi
rm -f "$gd/slot-1"

# A dead waiter's place is freed; with no MAESTRO_GATE_WAIT a run outlasts
# a live holder, printing its place, and takes the slot once it dies.
sh -c 'exit 0' &
dead=$!
wait "$dead"
ln -s "$dead" "$gd/q-0000000001"
ln -s "$dead" "$gd/slot-1"
if MAESTRO_GATE_SLOTS=1 MAESTRO_GATE_WAIT=5 g -- true && last "gate: pass" && [ ! -L "$gd/slot-1" ] && [ "$(nq)" = 0 ]; then
	ok "gate: frees a dead holder's slot and a dead waiter's place"
else bad "gate: frees a dead holder's slot and a dead waiter's place"; fi
sleep 3 &
h=$!
ln -s "$h" "$gd/slot-1"
MAESTRO_GATE_SLOTS=1 MAESTRO_GATE_PROGRESS=1 g -- true
if [ $? = 0 ] && last "gate: pass" && grep -qE '^gate: queued 1/1, holder [0-9]+s, waited [0-9]+s$' "$s/err" &&
	[ "$(grep -c '^gate: queued' "$s/err")" -ge 2 ]; then
	ok "gate: with no cap, waits out a live holder and prints its place"
else bad "gate: with no cap, waits out a live holder and prints its place"; fi
wait "$h"

# Three runs, one slot: they run in the order they queued, none gives up.
# The first holds the slot until the other two are queued.
rm -f "$s/order" "$s/go"
until1() { local i=0; until eval "$1"; do i=$((i + 1)); [ "$i" -lt 100 ] || return 1; sleep 0.1; done; }
queued() { [ "$(nq)" = "$1" ]; }
hold='echo 1 >>"$1"; i=0; until [ -e "$2" ] || [ $i -ge 100 ]; do i=$((i + 1)); sleep 0.1; done'
(cd "$s/g" && MAESTRO_GATE_SLOTS=1 bash "$gate" -- sh -c "$hold" _ "$s/order" "$s/go") >"$s/1.out" 2>"$s/1.err" &
p1=$!
until1 '[ -L "$gd/slot-1" ]'
(cd "$s/g" && MAESTRO_GATE_SLOTS=1 bash "$gate" -- sh -c 'echo 2 >>"$1"' _ "$s/order") >"$s/2.out" 2>"$s/2.err" &
p2=$!
until1 'queued 1'
(cd "$s/g" && MAESTRO_GATE_SLOTS=1 bash "$gate" -- sh -c 'echo 3 >>"$1"' _ "$s/order") >"$s/3.out" 2>"$s/3.err" &
p3=$!
until1 'queued 2'
touch "$s/go"
wait "$p1"; r1=$?
wait "$p2"; r2=$?
wait "$p3"; r3=$?
cat "$s"/[123].out "$s"/[123].err >"$s/out"
if [ "$r1$r2$r3" = 000 ] && [ "$(tr -d '\n' <"$s/order")" = 123 ] && ! grep -q no-slot "$s/out" && grep -q '^gate: queued 2/2' "$s/3.err"; then
	ok "gate: three runs on one slot finish in the order they queued"
else bad "gate: three runs on one slot finish in the order they queued (order: $(tr '\n' ' ' <"$s/order"))"; fi

# Every skill file that sends a gate through gate.sh says exit 75 is no verdict.
miss=$(grep -rlE '(^|[^-])gate\.sh' "$repo/skills" --include='*.md' | while IFS= read -r f; do
	grep -q 'exit 75) is not a verdict' "$f" || echo "$f"
done)
if [ -z "$miss" ]; then ok "gate: every skill file naming gate.sh says exit 75 is not a verdict"
else echo "$miss" >"$s/err"; bad "gate: every skill file naming gate.sh says exit 75 is not a verdict"; fi

# load-timeout: a signature or exit 124, only above twice the cpus.
printf '# load signatures\n\ncode_graph\n' >"$gd/load-signatures"
echo "100000.00 1.00 1.00 1/1 1" >"$s/high"
echo "0.00 0.00 0.00 1/1 1" >"$s/low"
sig='echo "code_graph test timed out"; exit 1'
MAESTRO_GATE_LOADAVG=$s/high g -- sh -c "$sig"
if [ $? = 1 ] && last "gate: load-timeout code_graph"; then ok "gate: load-timeout from a signature"; else bad "gate: load-timeout from a signature"; fi
MAESTRO_GATE_LOADAVG=$s/high g -- sh -c 'exit 124'
if [ $? = 124 ] && last "gate: load-timeout timeout"; then ok "gate: load-timeout from exit 124"; else bad "gate: load-timeout from exit 124"; fi
MAESTRO_GATE_LOADAVG=$s/low g -- sh -c "$sig"
if [ $? = 1 ] && last "gate: fail"; then ok "gate: a signature at low load is a fail"; else bad "gate: a signature at low load is a fail"; fi
MAESTRO_GATE_LOADAVG=$s/high g -- sh -c 'echo other; exit 1'
if [ $? = 1 ] && last "gate: fail"; then ok "gate: other output at high load is a fail"; else bad "gate: other output at high load is a fail"; fi

# review-prep.sh: rounds_left from review's Kickbacks.
mkdir -p "$s/bin" "$s/fx"
cat >"$s/bin/gh" <<'EOF'
#!/usr/bin/env bash
case "$1 $2" in
"api user") echo me ;;
"pr view") cat "$FX/pr.json" ;;
"api --paginate") cat "$FX/comments.json" ;;
*) echo "gh stand-in: $*" >&2; exit 9 ;;
esac
EOF
chmod +x "$s/bin/gh"
git init -q --bare "$s/origin.git"
git -C "$s/origin.git" symbolic-ref HEAD refs/heads/main
git clone -q "$s/origin.git" "$s/w" 2>/dev/null
(cd "$s/w" && git checkout -q -b main && echo one >a.txt && git add a.txt && git commit -qm base && git push -q origin main &&
	git checkout -q -b maestro/x && echo two >>a.txt && git commit -qam change && git push -q origin maestro/x)
H=$(git -C "$s/w" rev-parse HEAD)
jq -n --arg h "$H" '{number: 1, url: "https://example.invalid/pull/1", title: "t", body: "", state: "OPEN", isDraft: false,
	headRefName: "maestro/x", headRefOid: $h, baseRefName: "main", isCrossRepository: false, mergeCommit: null}' >"$s/fx/pr.json"
rounds() { # rounds <want> <name> <comment body>...
	local want=$1 name=$2 got
	shift 2
	jq -n '[$ARGS.positional[] | {author_association: "OWNER", user: {login: "me"}, body: .}]' --args "$@" >"$s/fx/comments.json"
	(cd "$s/w" && PATH=$s/bin:$PATH FX=$s/fx bash "$prep" 1 main) >"$s/out" 2>"$s/err"
	got=$(sed -n 's/^rounds_left=//p' "$s/out")
	if [ "$got" = "$want" ]; then ok "review-prep: $name"; else bad "review-prep: $name (rounds_left=$got, want $want)"; fi
	git -C "$s/w" worktree prune
}
sha=0123456789abcdef0123456789abcdef01234567
rounds 2 "no Kickback leaves two rounds"
rounds 1 "sha-less Kickbacks count as one round together" "Kickback: 2 blockers" "Kickback: 1 blocker" "Kickback: 1 blocker"
rounds 0 "a sha-less Kickback and one at a sha count as two" "Kickback: 2 blockers" "Kickback: 1 blocker at $sha"
rounds 1 "one sha kicked back twice counts once" "Kickback: 1 blocker at $sha" "Kickback: 1 blocker at $sha"
rounds 0 "after a round cap, a sha-less Kickback counts again" "Kickback: x" "Escalation: review at $sha: round cap" "Kickback: y"
rounds 2 "QA's Kickbacks don't count" "Kickback: QA fail at $sha: broke"
rounds 0 "a Review: NO-GO and a bare NO-GO count as Kickbacks" "Review: NO-GO at $sha" "NO-GO at 89abcdef0123456789abcdef0123456789abcdef"
rounds 1 "a bare NO-GO in bold counts; NO-GOOD doesn't" "**NO-GO** at $sha" "NO-GOOD at 89abcdef0123456789abcdef0123456789abcdef"

# rounds and blockers_seen: review's round, 1-based, and the blockers its
# earlier Kickbacks raised. They count only; no verdict reads them.
seen() { # seen <want rounds> <want blockers_seen> <name> <comment body>...
	local want="$1 $2" name=$3 got
	shift 3
	jq -n '[$ARGS.positional[] | {author_association: "OWNER", user: {login: "me"}, body: .}]' --args "$@" >"$s/fx/comments.json"
	(cd "$s/w" && PATH=$s/bin:$PATH FX=$s/fx bash "$prep" 1 main) >"$s/out" 2>"$s/err"
	got="$(sed -n 's/^rounds=//p' "$s/out") $(sed -n 's/^blockers_seen=//p' "$s/out")"
	if [ "$got" = "$want" ]; then ok "review-prep: $name"; else bad "review-prep: $name (got $got, want $want)"; fi
	git -C "$s/w" worktree prune
}
sha2=89abcdef0123456789abcdef0123456789abcdef
seen 1 0 "no Kickback is round 1 with no blockers seen"
seen 3 5 "two Kickbacks at two shas make round 3" "Kickback: 3 blockers at $sha" "Kickback: 2 blockers at $sha2"
seen 2 3 "a Kickback posted again at one sha counts once" "Kickback: 3 blockers at $sha" "Kickback: 3 blockers at $sha"
seen 3 3 "a round cap doesn't reset the count" "Kickback: 3 blockers at $sha" "Escalation: review at $sha: round cap" "Kickback: x"
seen 2 1 "QA's Kickbacks and a Kickback at the head itself don't count" "Kickback: QA fail at $sha: broke" "Kickback: 1 blockers at $sha2" "Kickback: 4 blockers at $H"
if grep -qx 'rounds_left=0' "$s/out" && grep -qx 'mode=incremental' "$s/out"; then ok "review-prep: the old keys still print"; else bad "review-prep: the old keys still print"; fi
sha3=fedcba9876543210fedcba9876543210fedcba98
seen 4 3 "every NO-GO form counts a round, singular blocker too" "Kickback: 1 blocker at $sha" "**NO-GO** at $sha2" "Review: NO-GO, 2 blockers at $sha3"
if grep -qx 'maestro_version=none' "$s/out" && ! grep -q '^maestro_version_warn=' "$s/out"; then
	ok "review-prep: prints maestro_version=none for a repo with no install"
else bad "review-prep: prints maestro_version=none for a repo with no install"; fi

# keys <name> <want key=value>... -- <comment body>...: prep prints each.
keys() {
	local name=$1 want=() k miss=
	shift
	while [ "$1" != -- ]; do want+=("$1"); shift; done
	shift
	jq -n '[$ARGS.positional[] | {author_association: "OWNER", user: {login: "me"}, body: .}]' --args "$@" >"$s/fx/comments.json"
	(cd "$s/w" && PATH=$s/bin:$PATH FX=$s/fx bash "$prep" 1 main) >"$s/out" 2>"$s/err"
	for k in "${want[@]}"; do grep -qxF "$k" "$s/out" || miss+=" $k"; done
	if [ -z "$miss" ]; then ok "review-prep: $name"; else bad "review-prep: $name (missing$miss)"; fi
	git -C "$s/w" worktree prune
}
# round_cap: 2, or the agent notes' `Round cap:` line.
keys "the round cap is 2 by default" round_cap=2 rounds_left=2 kicked=none verify_only=no --
echo '- `Round cap:` 3' >"$s/w/AGENTS.md"
keys "the agent notes' Round cap: line sets the cap" round_cap=3 rounds_left=3 --
k1="Kickback: 1 blockers at $sha"$'\n'"- F1 [blocker, auto-fix] src/a.ts:4 (criterion 2): empty name passes. Invariant: x. Sweep: y. Fix: z"
k2="Kickback: 1 blockers at $sha2"$'\n'"- F3 [blocker, auto-fix] src/b.ts:9 (criterion 2): a space-only name passes. Invariant: x. Sweep: y. Fix: z"
k3="Kickback: 1 blockers at $sha2"$'\n'"- F3 [blocker, auto-fix] src/b.ts:9 (save): drops the key. Invariant: x. Sweep: y. Fix: z"
keys "two Kickbacks on one criterion with different finding ids leave no round" round_cap=3 rounds_left=0 "kicked=criterion 2" -- "$k1" "$k2"
keys "two Kickbacks on different classes leave one round of three" rounds_left=1 "kicked=criterion 2; src/b.ts:save" -- "$k1" "$k3"
keys "old-form blocker lines key on the finding id" rounds_left=0 kicked=F1 -- \
	"Kickback: 1 blockers at $sha"$'\n'"- F1 [blocker, auto-fix] src/a.ts:4: x" "Kickback: 1 blockers at $sha2"$'\n'"- F1 [blocker] src/a.ts:5: x"
keys "a round cap clears the repeat" rounds_left=1 kicked=none -- "$k1" "$k2" "Escalation: review at $sha2: round cap"
keys "a Rereview with blockers counts as a Kickback" rounds_left=0 "kicked=criterion 2" -- "$k1" "$k2" "Escalation: review at $sha2: round cap" \
	"Rereview: 1 blockers at $H"$'\n'"- F3 [blocker, auto-fix] src/b.ts:9 (criterion 2): x"
echo 'Round cap: lots' >"$s/w/AGENTS.md"
keys "a Round cap: that isn't 1 to 9 stops prep" --
if grep -q "Round cap: lots isn't 1 to 9" "$s/err"; then ok "review-prep: a bad Round cap: names itself"; else bad "review-prep: a bad Round cap: names itself"; fi
rm "$s/w/AGENTS.md"
base=$(git -C "$s/w" rev-parse main)
keys "after a round cap, a small delta is verify-only" verify_only=yes mode=incremental "K=$base" -- \
	"Kickback: 1 blockers at $base" "Escalation: review at $base: round cap"
keys "a re-plan after a round cap gets a full review" verify_only=no mode=incremental "K=$base" -- \
	"Kickback: 1 blockers at $base" "Escalation: review at $base: round cap" "Answer: re-plan: new approach"
keys "a round cap after a re-plan is verify-only again" verify_only=yes -- \
	"Kickback: 1 blockers at $base" "Escalation: review at $base: round cap" "Answer: re-plan: x" "Escalation: review at $base: round cap"
cap=("Kickback: 1 blockers at $base" "Escalation: review at $base: round cap")
capr=("Kickback: 1 blockers at $base" "Escalation: review at $base: round cap"$'\nReason: round-cap\nFollow-ups:\n- F1 [blocker] a.txt:1 (f): x')
keys "a round cap with Reason: counts as the old form does" rounds_left=1 verify_only=yes rounds=2 -- "${capr[@]}"
if [ ! -s "$s/err" ]; then ok "review-prep: no warning for a round cap with Reason:"; else bad "review-prep: no warning for a round cap with Reason:"; fi
keys "an old round cap with no Reason: counts as before" rounds_left=1 verify_only=yes rounds=2 -- "${cap[@]}" "Escalation: QA at $base: merge"
if grep -qx "review-prep: warning: 2 old Escalation(s) without Reason: treated as other; rounds count as before" "$s/err"; then
	ok "review-prep: warns of each old Escalation without Reason:"
else bad "review-prep: warns of each old Escalation without Reason:"; fi
keys "a sha-less Kickback after a round cap with Reason: counts again" rounds_left=0 -- "Kickback: x" "${capr[1]}" "Kickback: y"
keys "a Rereview with blockers keeps verify-only" verify_only=yes -- "${cap[@]}" "Rereview: 1 blockers at $base"
keys "a Review: NO-GO or bare NO-GO keeps verify-only" verify_only=yes -- "${cap[@]}" "Review: NO-GO at $base" "NO-GO at $base"
keys "a Rereview: pass ends the round cap" verify_only=no mode=incremental -- "${cap[@]}" "Rereview: pass at $base (PR u), gated on $base"
keys "a GO after --drop ends the round cap" verify_only=no mode=incremental -- "${cap[@]}" "Review: GO at $base (PR u), tier 1, gated on $base"
keys "a QA fail after the round cap gets a normal review" verify_only=no mode=incremental -- "${cap[@]}" "Rereview: pass at $base (PR u)" "Kickback: QA fail at $base: broke"
keys "a QA fail during the round cap ends it" verify_only=no mode=incremental -- "${cap[@]}" "Kickback: QA fail at $base: broke"
keys "a Rereview: pass is review's verdict, the base for the next delta" verify_only=no "K=$base" -- "Rereview: pass at $base (PR u), gated on $base"
(cd "$s/w" && PATH=$s/bin:$PATH FX=$s/fx bash "$prep" --qa 1 main) >"$s/out" 2>"$s/err"
if grep -qx "review_go=$base" "$s/out"; then ok "review-prep: QA reads a Rereview: pass as review's GO"; else bad "review-prep: QA reads a Rereview: pass as review's GO"; fi
git -C "$s/w" worktree prune

# ticket_branch and phases: a maestro/ branch may name a ticket; any
# other branch has none. Both print on a stop too.
route() { # route <branch> <mode flag or ""> <want ticket_branch> <want phases>
	local got
	jq --arg b "$1" '.headRefName = $b' "$s/fx/pr.json" >"$s/fx/pr.tmp" && mv "$s/fx/pr.tmp" "$s/fx/pr.json"
	echo '[]' >"$s/fx/comments.json"
	(cd "$s/w" && PATH=$s/bin:$PATH FX=$s/fx bash "$prep" $2 1 main) >"$s/out" 2>"$s/err"
	got="$(grep -c '^ticket_branch=' "$s/out") $(grep -c '^phases=' "$s/out") $(sed -n 's/^ticket_branch=//p' "$s/out") $(sed -n 's/^phases=//p' "$s/out")"
	if [ "$got" = "1 1 $3 $4" ]; then ok "review-prep: $1 ${2:-review} prints ticket_branch=$3"; else bad "review-prep: $1 ${2:-review} (got $got, want 1 1 $3 $4)"; fi
	git -C "$s/w" worktree prune
}
route t3/x "" no "A B1 B2 B3 B4 C D E F G"
route t3/x --qa no "A B1 B3 B4 C D E F5"
route maestro/x "" yes "A B C D E F G"
route maestro/x --qa yes "A B C D E F"
# A stop prints both too: a fork has no ticket.
jq '.headRefName = "maestro/x" | .isCrossRepository = true' "$s/fx/pr.json" >"$s/fx/pr.tmp" && mv "$s/fx/pr.tmp" "$s/fx/pr.json"
(cd "$s/w" && PATH=$s/bin:$PATH FX=$s/fx bash "$prep" 1 main) >"$s/out" 2>"$s/err"
if grep -qx 'stop=fork' "$s/out" && grep -qx 'ticket_branch=no' "$s/out" && grep -qx 'phases=A B1 B2 B3 B4 C D E F G' "$s/out"; then
	ok "review-prep: a fork's stop prints ticket_branch=no"
else bad "review-prep: a fork's stop prints ticket_branch=no"; fi
(cd "$s/w" && PATH=$s/bin:$PATH FX=$s/fx bash "$prep" --check-conflicts 1 main) >"$s/out" 2>"$s/err"
if [ $? = 5 ] && grep -qx 'stop=fork' "$s/out" && ! grep -q '^merges=' "$s/out"; then
	ok "review-prep: pre-check skips forks without a merge result"
else bad "review-prep: pre-check skips forks without a merge result"; fi

# Base branch: notes that declare an integration branch make it main;
# without them, the stop says how to declare it.
(cd "$s/w" && git push -q origin main:development)
jq '.headRefName = "maestro/x" | .isCrossRepository = false | .baseRefName = "development"' "$s/fx/pr.json" >"$s/fx/pr.tmp" && mv "$s/fx/pr.tmp" "$s/fx/pr.json"
echo '[]' >"$s/fx/comments.json"
printf '# Notes\n\n- Base branch: `development`\n' >"$s/w/AGENTS.md"
git -C "$s/w" worktree add -q "$s/base" main
publish_notes() {
	rm -f "$s/base/AGENTS.md" "$s/base/CLAUDE.md"
	[ -z "${1-}" ] || cp "$s/w/$1" "$s/base/"
	git -C "$s/base" add -A && git -C "$s/base" commit -qm notes && git -C "$s/base" push -q origin main
}
publish_notes AGENTS.md
(cd "$s/w" && PATH=$s/bin:$PATH FX=$s/fx bash "$prep" 1) >"$s/out" 2>"$s/err"
if grep -qx 'stop=none' "$s/out" && grep -qx 'main=development' "$s/out" && grep -qx 'base=development' "$s/out"; then
	ok "review-prep: a Base branch: line in the notes makes development main"
else bad "review-prep: a Base branch: line in the notes makes development main"; fi
git -C "$s/w" worktree prune
rm "$s/w/AGENTS.md"
publish_notes
(cd "$s/w" && PATH=$s/bin:$PATH FX=$s/fx bash "$prep" 1) >"$s/out" 2>"$s/err"
if grep -q "^stop=base development isn't main; .*\"Base branch: development\"" "$s/out"; then
	ok "review-prep: with no Base branch: line, the base stop says how to declare it"
else bad "review-prep: with no Base branch: line, the base stop says how to declare it"; fi
(cd "$s/w" && PATH=$s/bin:$PATH FX=$s/fx bash "$prep" 1 main) >"$s/out" 2>"$s/err"
if grep -qx "stop=base development isn't main" "$s/out"; then ok "review-prep: a base given as an argument stops with no hint"; else bad "review-prep: a base given as an argument stops with no hint"; fi
echo 'Base branch: bad..name' >"$s/w/CLAUDE.md"
publish_notes CLAUDE.md
(cd "$s/w" && PATH=$s/bin:$PATH FX=$s/fx bash "$prep" 1) >"$s/out" 2>"$s/err"
if [ $? = 2 ] && grep -q 'invalid branch' "$s/err"; then ok "review-prep: an invalid Base branch: line exits 2"; else bad "review-prep: an invalid Base branch: line exits 2"; fi
rm "$s/w/CLAUDE.md"
publish_notes
git -C "$s/w" worktree remove "$s/base"

# maestro_version: main's .maestro/VERSION, with a warning, never a stop,
# when the install the script runs from names another.
mkdir -p "$s/inst/.maestro/skills"
cp -R "$repo/skills/maestro-code-review" "$repo/skills/maestro-working-principles" "$s/inst/.maestro/skills/"
echo x >"$s/inst/.maestro/manifest" && echo old0 >"$s/inst/.maestro/VERSION"
(cd "$s/w" && git checkout -q main && mkdir .maestro && echo new1 >.maestro/VERSION && git add .maestro &&
	git commit -qm install && git push -q origin main && git checkout -q maestro/x)
jq '.baseRefName = "main"' "$s/fx/pr.json" >"$s/fx/pr.tmp" && mv "$s/fx/pr.tmp" "$s/fx/pr.json"
(cd "$s/w" && PATH=$s/bin:$PATH FX=$s/fx bash "$s/inst/.maestro/skills/maestro-code-review/scripts/review-prep.sh" 1 main) >"$s/out" 2>"$s/err"
if grep -qx 'stop=none' "$s/out" && grep -qx 'maestro_version=new1' "$s/out" && grep -q '^maestro_version_warn=main has Maestro new1, but this script is old0' "$s/out"; then
	ok "review-prep: warns, without stopping, when main's Maestro install differs from the script's"
else bad "review-prep: warns, without stopping, when main's Maestro install differs from the script's"; fi
git -C "$s/w" worktree prune

precheck() {
	local code=0 before
	before=$(git -C "$s/w" worktree list --porcelain)
	(cd "$s/w" && PATH=$s/bin:$PATH FX=$s/fx bash "$prep" --check-conflicts 1 main) >"$s/out" 2>"$s/err" || code=$?
	if [ "$code" = "$1" ] && grep -qx "H=$H" "$s/out" && grep -qx 'base=main' "$s/out" &&
		grep -qx "G=$(git -C "$s/origin.git" rev-parse main)" "$s/out" && grep -qx "merges=$2" "$s/out" &&
		[ "$(git -C "$s/w" worktree list --porcelain)" = "$before" ]; then
		ok "review-prep: $3"
	else bad "review-prep: $3 (exit $code, want $1)"; fi
}
precheck 0 yes "pre-check reports a clean merge without review prep"
git clone -q -b main "$s/origin.git" "$s/other"
(cd "$s/other" && echo three >>a.txt && git commit -qam conflict && git push -q origin main)
precheck 4 conflict "pre-check finds a conflict after only the remote base moves"
(cd "$s/w" && PATH=$s/bin:$PATH FX=$s/fx bash "$prep" 1 main) >"$s/out" 2>"$s/err"
if [ $? = 0 ] && grep -qx 'merges=conflict' "$s/out"; then
	ok "review-prep: full review still checks for conflicts"
else bad "review-prep: full review still checks for conflicts"; fi
(cd "$s/other" && git revert --no-edit HEAD >/dev/null && git push -q origin main)
precheck 0 yes "pre-check clears the conflict when the base moves again"

# stat.sh: one JSON line per run in the git common dir's stats.jsonl.
st=$repo/skills/maestro-working-principles/scripts/stat.sh
git init -q "$s/st" && mkdir "$s/st/C"
stats=$s/st/.git/maestro/stats.jsonl
K=$sha
printf '%s\n' pr=7 "H=$H" mode=incremental "K=$K" rounds=2 rounds_left=1 blockers_seen=3 "S=$(($(date +%s) - 5))" >"$s/st/C/prep.txt"
cat >"$s/st/C/delta.patch" <<'END_DELTA'
diff --git a/src/a.ts b/src/a.ts
--- a/src/a.ts
+++ b/src/a.ts
@@ -10,3 +10,4 @@ fn
 keep
-old
+new one
+new two
 keep
END_DELTA
sr() { (cd "$s/st" && bash "$st" "$@") >"$s/out" 2>"$s/err"; }
if sr review C/prep.txt verdict=NO-GO tier=2 route=none effort=high blockers=2 new=src/a.ts:12 new=src/a.ts:20 &&
	[ "$(wc -l <"$stats")" -eq 1 ] && [ "$(cat "$s/out")" = "$(cd "$s/st/.git" && pwd -P)/maestro/stats.jsonl" ] &&
	jq -e --arg h "$H" '.role == "review" and .pr == 7 and .head == $h and .tier == 2 and .mode == "incremental"
		and .route == "none" and .rounds == 2 and .rounds_left == 1 and .blockers == 2 and .blockers_seen == 3
		and .tags == ["in-delta", "missed-at-0123456789ab"] and .verdict == "NO-GO" and .effort == "high"
		and .wall_seconds >= 5 and (.ts | test("^[0-9-]{10}T[0-9:]{8}Z$"))' "$stats" >/dev/null; then
	ok "stat: writes one valid line, tagging new blockers in-delta or missed-at-K"
else bad "stat: writes one valid line"; fi
if ! grep -q 'src/a.ts' "$stats"; then ok "stat: logs no file or line"; else bad "stat: logs no file or line"; fi
if sr qa C/prep.txt verdict=pass tier=none route=qa effort=medium blockers=0 && [ "$(wc -l <"$stats")" -eq 2 ] &&
	tail -n 1 "$stats" | jq -e '.role == "qa" and .tier == null and .tags == [] and .verdict == "pass"' >/dev/null; then
	ok "stat: appends a QA line"
else bad "stat: appends a QA line"; fi
for bad_arg in "verdict=GO because it looks fine" "verdict=pass" "route=Fixes the token" "blockers=x" "effort=HIGH" "new=nowhere" "secret=1"; do
	set -- verdict=GO tier=1 route=none effort=high blockers=0 "$bad_arg"
	sr review C/prep.txt "$@"
	if [ $? = 2 ] && [ "$(wc -l <"$stats")" -eq 2 ]; then ok "stat: refuses ${bad_arg%%=*} '${bad_arg#*=}'"; else bad "stat: refuses $bad_arg"; fi
done

# stat.sh's optional fields: null when left out, args over env.
new_keys='["blockers_carried","blockers_new","model","phase_seconds","subagents","tokens","tool_calls"]'
if jq -e --argjson k "$new_keys" '. as $r | $k | all(. as $x | $r | has($x) and .[$x] == null)' <(sed -n 1p "$stats") >/dev/null; then
	ok "stat: the old call form writes each new field as null"
else bad "stat: the old call form writes each new field as null"; fi
: >"$stats"
if (cd "$s/st" && MAESTRO_TOKENS=900 MAESTRO_TOOL_CALLS=12 bash "$st" review C/prep.txt verdict=NO-GO tier=1 route=none effort=high blockers=3 \
	blockers_new=1 blockers_carried=2 tool_calls=40 subagents=2 phases=passes:600,prep:30,post:9) >"$s/out" 2>"$s/err" &&
	jq -e '.tokens == 900 and .tool_calls == 40 and .subagents == 2 and .blockers_new == 1 and .blockers_carried == 2
		and .phase_seconds == {prep: 30, passes: 600, gates: null, post: 9}' "$stats" >/dev/null; then
	ok "stat: writes tokens, tool_calls, subagents, phases and new and carried blockers, args over env"
else bad "stat: writes the new fields"; fi
if (cd "$s/st" && MAESTRO_TOKENS=lots bash "$st" qa C/prep.txt verdict=pass tier=none route=qa effort=medium blockers=0) >"$s/out" 2>"$s/err" &&
	grep -q 'ignoring a tokens' "$s/err" && tail -n 1 "$stats" | jq -e '.tokens == null and .phase_seconds == null' >/dev/null; then
	ok "stat: a bad count in the env warns and writes null"
else bad "stat: a bad count in the env warns and writes null"; fi
for bad_arg in "tokens=1k" "blockers_new=-1" "phases=prep:30,prep:31" "phases=build:5" "phases=prep=30"; do
	sr review C/prep.txt verdict=GO tier=1 route=none effort=high blockers=0 "$bad_arg"
	if [ $? = 2 ] && [ "$(wc -l <"$stats")" -eq 2 ]; then ok "stat: refuses $bad_arg"; else bad "stat: refuses $bad_arg"; fi
done

git init -q "$s/ef"
estats=$s/ef/.git/maestro/stats.jsonl
mkdir -p "${estats%/*}"
eff() {
	effort_want=$1 name=$2
	shift 2
	: >"$estats"
	if (cd "$s/ef" && env "$@" bash "$st" review ../st/C/prep.txt verdict=GO tier=1 route=none effort=low blockers=0) >"$s/out" 2>"$s/err" &&
		jq -e --arg e "$effort_want" '.effort == $e' "$estats" >/dev/null; then
		ok "stat: $name logs $effort_want"
	else bad "stat: $name logs $effort_want"; fi
}
eff high "CLAUDE_EFFORT=high over effort=low" CLAUDE_EFFORT=high
eff low "effort=low with no CLAUDE_EFFORT" -u CLAUDE_EFFORT
eff low "effort=low in a Codex session with CLAUDE_EFFORT=high" CLAUDE_EFFORT=high CODEX_THREAD_ID=1
eff low "effort=low with an invalid CLAUDE_EFFORT" CLAUDE_EFFORT="BAD VALUE"
: >"$estats"
(cd "$s/ef" && CLAUDE_EFFORT=high bash "$st" review ../st/C/prep.txt verdict=GO tier=1 route=none effort=HIGH blockers=0) >"$s/out" 2>"$s/err"
if [ $? = 2 ] && [ ! -s "$estats" ]; then ok "stat: refuses effort=HIGH with a valid CLAUDE_EFFORT"; else bad "stat: refuses effort=HIGH with a valid CLAUDE_EFFORT"; fi

# hm <harness> <model> <name> <env arg>... -- [model=<id>]: the logged harness and model, null as "null".
: >"$estats"
hm() {
	hw=$1 mw=$2 name=$3 envs=()
	shift 3
	while [ "$1" != -- ]; do envs+=("$1"); shift; done
	shift
	if (cd "$s/ef" && env -u CLAUDECODE -u CODEX_THREAD_ID "${envs[@]}" bash "$st" review ../st/C/prep.txt verdict=GO tier=1 route=none effort=low blockers=0 "$@") >"$s/out" 2>"$s/err" &&
		tail -n 1 "$estats" | jq -e --arg h "$hw" --arg m "$mw" 'has("harness") and has("model") and "\(.harness)" == $h and "\(.model)" == $m' >/dev/null; then
		ok "stat: $name logs harness $hw, model $mw"
	else bad "stat: $name logs harness $hw, model $mw"; fi
}
hm claude null "CLAUDECODE" CLAUDECODE=1 --
hm codex null "CODEX_THREAD_ID" CODEX_THREAD_ID=1 --
hm codex null "CODEX_THREAD_ID over CLAUDECODE" CLAUDECODE=1 CODEX_THREAD_ID=1 --
hm null null "neither" CLAUDECODE= --
hm claude claude-opus-5-6 "model=claude-opus-5-6" CLAUDECODE=1 -- model=claude-opus-5-6
hm codex astra-6.3 "model=astra-6.3" CODEX_THREAD_ID=1 -- model=astra-6.3
rows=$(wc -l <"$estats")
for bad_arg in "model=Opus 5.6" "model=Claude-Opus" "model=-x" "model=a/b" "model=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"; do
	(cd "$s/ef" && bash "$st" review ../st/C/prep.txt verdict=GO tier=1 route=none effort=low blockers=0 "$bad_arg") >"$s/out" 2>"$s/err"
	if [ $? = 2 ] && grep -qx 'stat: model must be a lower-case model id' "$s/err" && [ "$(wc -l <"$estats")" -eq "$rows" ]; then
		ok "stat: refuses $bad_arg"
	else bad "stat: refuses $bad_arg"; fi
done
if bash "$repo/skills/maestro-working-principles/scripts/stats-summary.sh" "$estats" >"$s/out" 2>"$s/err" && [ ! -s "$s/err" ] &&
	grep -qx "stats: $estats, 6 rows, 0 skipped" "$s/out"; then
	ok "stats-summary: reads rows with harness and model"
else bad "stats-summary: reads rows with harness and model"; fi

# stats-summary.sh: per PR and per tier from old and new rows; writes nothing.
sum=$repo/skills/maestro-working-principles/scripts/stats-summary.sh
cat >"$s/sum.jsonl" <<'END_ROWS'
{"ts":"2026-12-01T00:00:00Z","role":"review","pr":5,"head":"a","tier":1,"mode":"full","route":"none","rounds":1,"rounds_left":3,"blockers":2,"blockers_seen":0,"tags":[],"verdict":"NO-GO","wall_seconds":1200,"effort":"high"}
not json
{"ts":"2026-12-02T00:00:00Z","role":"review","pr":5,"head":"b","tier":1,"mode":"incremental","route":"none","rounds":2,"rounds_left":2,"blockers":3,"blockers_seen":2,"tags":[],"verdict":"NO-GO","wall_seconds":900,"effort":"high","blockers_new":1,"blockers_carried":2,"tokens":null,"tool_calls":40,"subagents":2,"phase_seconds":{"prep":30,"passes":600,"gates":200,"post":70}}
{"ts":"2026-12-03T00:00:00Z","role":"review","pr":5,"head":"c","tier":1,"mode":"incremental","route":"none","rounds":3,"rounds_left":1,"blockers":0,"blockers_seen":5,"tags":[],"verdict":"GO","wall_seconds":600,"effort":"high","blockers_new":0,"blockers_carried":0,"tokens":5000,"tool_calls":null,"subagents":null,"phase_seconds":null}
{"ts":"2026-12-03T01:00:00Z","role":"qa","pr":5,"head":"c","tier":1,"mode":"full","route":"none","rounds":3,"rounds_left":1,"blockers":0,"blockers_seen":5,"tags":[],"verdict":"pass","wall_seconds":800,"effort":"high"}
{"ts":"2026-12-04T00:00:00Z","role":"review","pr":6,"head":"d","tier":null,"mode":"full","route":"none","rounds":1,"rounds_left":3,"blockers":0,"blockers_seen":0,"tags":[],"verdict":"GO","wall_seconds":300,"effort":"medium"}
END_ROWS
cp "$s/sum.jsonl" "$s/sum.before"
tab=$(printf '\t')
if bash "$sum" "$s/sum.jsonl" >"$s/out" 2>"$s/err" && cmp -s "$s/sum.jsonl" "$s/sum.before" &&
	grep -qx "stats: $s/sum.jsonl, 5 rows, 1 skipped" "$s/out" &&
	grep -qx "5${tab}1${tab}3${tab}3${tab}2700${tab}800${tab}5000${tab}1${tab}2${tab}33%" "$s/out" &&
	grep -qx "6${tab}none${tab}1${tab}1${tab}300${tab}n/a${tab}n/a${tab}n/a${tab}n/a${tab}n/a" "$s/out" &&
	grep -qx "1${tab}1${tab}0%${tab}3${tab}900${tab}30${tab}600${tab}200${tab}70${tab}5000${tab}1${tab}2${tab}33%" "$s/out" &&
	grep -qx 'round 2+ new-blocker share: 33% (1/3) vs baseline 56%' "$s/out"; then
	ok "stats-summary: per PR and per tier over old rows, a null token and a bad line; writes nothing"
else bad "stats-summary: per PR and per tier over old rows, a null token and a bad line; writes nothing"; fi
: >"$s/empty.jsonl"
if bash "$sum" "$s/empty.jsonl" >"$s/out" 2>"$s/err" && grep -q ', 0 rows, 0 skipped$' "$s/out" &&
	grep -qx 'round 2+ new-blocker share: n/a (0/0) vs baseline 56%' "$s/out"; then
	ok "stats-summary: an empty file prints n/a"
else bad "stats-summary: an empty file prints n/a"; fi
(cd "$s/st" && bash "$sum") >"$s/out" 2>"$s/err"
if [ $? = 0 ] && grep -q "^stats: .*/maestro/stats.jsonl, 2 rows, 0 skipped$" "$s/out"; then
	ok "stats-summary: finds stats.jsonl as stat.sh does"
else bad "stats-summary: finds stats.jsonl as stat.sh does"; fi
bash "$sum" "$s/nofile" >"$s/out" 2>"$s/err"
if [ $? = 1 ] && grep -q 'no file' "$s/err"; then ok "stats-summary: exit 1 with no file"; else bad "stats-summary: exit 1 with no file"; fi

# sandbox-guard.sh: a run reaches no declared production data.
sg=$repo/skills/maestro-working-principles/scripts/sandbox-guard.sh
git init -q "$s/sg" && mkdir -p "$s/prod/db" "$s/sg/sub" && ln -s "$s/prod" "$s/plink"
: >"$s/prod/live"
ln -s "$s/prod/live" "$s/alias"
ln -s ../../alias "$s/sg/sub/chain"
ln -s ../../prod/db "$s/sg/sub/link"
ln -s "$s/sg/sub" "$s/prod/away"
mkdir "$s/sg/sub/daily"
ln -s "$s/prod/live" "$s/sg/sub/daily/db:latest"
ln -s "$s/sg" "$s/sg/sub/daily/away"
ln -s "$s/prod/live" "$s/sg/sub/db:latest"
ln -s ../prod/future "$s/sg/future"
ln -s loop "$s/sg/sub/loop"
ln -s "$s/sg/sub" "$s/safe"
mkdir -p "$s/sg/base/work"
ln -s base/work "$s/sg/cwd"
ln -s ../sub/daily "$s/sg/base/away"
ln -s "$s/prod/live" "$s/sg/base/live"
ln -s "$s/prod/live" "$s/sg/side"
ln -s "$s/prod/live" "$s/sg/sub/file:live"
ln -s "$s/prod/live" "$s/sg/sub/daily/live"
git -C "$s/sg" remote add origin .
save_lists() { git -C "$s/sg" add -A && git -C "$s/sg" commit -qm lists; }
printf -- '- Sandbox env: `APP_DATA` DB_URL\nProduction data: %s/prod db.example.invalid/app s3://prod-bucket\n' "$s" >"$s/sg/AGENTS.md"
save_lists
sgr() { (cd "$s/sg/sub" && env "$@") >"$s/out" 2>"$s/err"; }
unset APP_DATA DB_URL DATA_DIR
tmpd=$(mktemp -d)
for case in "a path inside production|$s/prod/new|zz9" "the production path|$s/prod|zz9" "a relative path into production|../../prod/db|zz9" \
	"a symlink into production|$s/plink/x|zz9" "a path holding production|$s|zz9" "~ holding production|~|zz9" \
	"a file symlink|$s/alias|zz9" "a relative symlink chain|chain|zz9" "a dangling file symlink|../future|zz9" \
	"a directory symlink followed by ..|link/../live|zz9" "a symlink loop|./loop|zz9" \
	"a path that enters production when .. collapses first|../../prod/away/../live|zz9" \
	"a file URI that enters production when .. collapses first|file://$s/%70rod/away/%2e%2E/live|zz9" \
	"a file URI inside production before following links|file://$s/%70rod/away/test|zz9" \
	"a relative symlink with a colon|daily/db:latest|zz9" "a bare symlink with a colon|db:latest|zz9" \
	"a file symlink after collapsing ..|daily/away/../db:latest|zz9" \
	"a file URI through a symlink|file://$s/alias|zz9" "an encoded file URI|file://$s/%70rod/live|zz9" \
	"a file URI with a host|FILE://localhost$s/pr%6Fd%2Flive?mode=ro#x|zz9" \
	"a file URI with an empty segment before ..|file://$s/sg/sub//../chain|zz9" \
	"a file URI with an empty segment before an encoded ..|file://$s/sg/sub//%2e%2E/chain|zz9" \
	"a file URI with a backslash before ..|file://$s/sg/sub/x\\..\\chain|zz9" \
	"a relative file URI|file:chain?mode=ro|zz9" "a relative file URI in a directory|file:daily/db%3Alatest?mode=ro|zz9" \
	"a relative file URI with ..|file:../../alias?mode=ro|zz9" "a symlink whose name starts with file:|file:live|zz9" \
	"a relative file URI with an empty segment before an encoded ..|file:daily//%2e%2e/live?mode=ro|zz9" \
	"a relative file URI with a backslash|file:daily\\live?mode=ro|zz9" \
	"a file URI after a space|  file://$s/alias|zz9" "a file URI before a space|file://$s/alias |zz9" \
	"a relative SQLite URL|sqlite:///../../prod/db/app.db|zz9" "an absolute SQLite URL|sqlite:///$s/alias|zz9" \
	"a relative SQLite URL with a query|sqlite:///chain?mode=ro|zz9" "a SQLite URL with a driver|sqlite+aiosqlite:///chain|zz9" \
	"an encoded SQLite URL|sqlite3:%63hain|zz9" "a relative JDBC SQLite URL|jdbc:sqlite:../../alias|zz9" \
	"a SQLite URL with a host and a relative path|sqlite://localhost/chain|zz9" \
	"an absolute JDBC SQLite URL|jdbc:sqlite:$s/alias|zz9" "a JDBC SQLite file URI|JDBC:SQLite:file:chain?mode=ro|zz9" \
	"a production database URL|$tmpd|postgres://u@db.example.invalid/app?ssl=1" \
	"a production database URL with a port|$tmpd|postgresql://u:pw@DB.example.invalid:5432/app?sslmode=require" \
	"a production database URL with a port and no scheme|$tmpd|db.example.invalid:5432/app" "a production bucket|$tmpd|s3://prod-bucket/k"; do
	IFS='|' read -r name a d <<<"$case"
	sgr HOME="$s" APP_DATA="$a" DB_URL="$d" bash "$sg" -- sh -c 'echo RAN'
	if [ $? = 1 ] && ! grep -q RAN "$s/out" && last "sandbox: refused" && grep -q 'Production data entry' "$s/err" &&
		! grep -qF -e "$a" -e "$d" "$s/err"; then ok "sandbox-guard: refuses $name"; else bad "sandbox-guard: refuses $name"; fi
done
for case in "enters production from the physical directory|cwd|../away/../live|1" "enters production from the physical directory when it starts there|base/work|../away/../live|1" \
	"enters production from the logical directory|cwd|../side|1" "stays safe from both directories|cwd|../away/../test|0"; do
	IFS='|' read -r name dir a want <<<"$case"
	(cd "$s/sg/$dir" && env PWD="$s/sg/$dir" APP_DATA="$a" DB_URL=zz9 bash "$sg" -- echo RAN) >"$s/out" 2>"$s/err"
	code=$?
	if [ "$want" = 1 ]; then ran='' end='sandbox: refused'; else ran=RAN end='sandbox: ok APP_DATA DB_URL'; fi
	if [ "$code" = "$want" ] && [ "$(cat "$s/out")" = "$ran" ] && last "$end"; then
		ok "sandbox-guard: exit $want when a relative path $name"
	else bad "sandbox-guard: exit $want when a relative path $name"; fi
done
sgr APP_DATA="file://$s/safe/new%20file" DB_URL=zz9 bash "$sg" -- echo RAN
if [ $? = 0 ] && grep -qx RAN "$s/out" && last "sandbox: ok APP_DATA DB_URL"; then
	ok "sandbox-guard: passes a file URI through a safe symlink"
else bad "sandbox-guard: passes a file URI through a safe symlink"; fi
for a in "file:new.db?mode=rwc" "file://$s/sg/sub//../new" "sqlite:///new.db?mode=rwc" "sqlite:///$s/safe/new.db" \
	"jdbc:sqlite:new.db" "jdbc:sqlite:file:new.db?mode=rwc" "sqlite://" "sqlite:///:memory:" \
	"sqlite://new.db" "sqlite://localhost" "sqlite://localhost/" "sqlite://localhost$s/safe/new.db" "file:link/../../new "; do
	sgr APP_DATA="$a" DB_URL=zz9 bash "$sg" -- echo RAN
	if [ $? = 0 ] && grep -qx RAN "$s/out" && last "sandbox: ok APP_DATA DB_URL"; then
		ok "sandbox-guard: passes a safe ${a##*"$s"}"
	else bad "sandbox-guard: passes a safe ${a##*"$s"}"; fi
done
d=$s/sgdb
mkdir -p "$d/work" "$d/prod/sub"
ln -s ../prod/sub "$d/work/link"
ln -s ../prod/live "$d/work/alias"
python3 -c 'import sqlite3, sys; c = sqlite3.connect(sys.argv[1]); c.execute("create table marker (id)"); c.execute("insert into marker values (73)"); c.commit()' "$d/prod/live"
git init -q "$d/work" && git -C "$d/work" remote add origin .
printf 'Sandbox env: APP_DATA\nProduction data: %s/prod/live\n' "$d" >"$d/work/AGENTS.md"
git -C "$d/work" add -A && git -C "$d/work" commit -qm lists
py='import os,sqlite3; u=os.environ["APP_DATA"].strip(); print(sqlite3.connect(u+"?mode=ro",uri=True).execute("select id from marker").fetchone()[0])'
js='const p=new URL(process.env.APP_DATA).pathname; console.log(new (require("node:sqlite").DatabaseSync)(p,{readOnly:true}).prepare("select id from marker").get().id)'
(cd "$d/work" && APP_DATA='file:link/../live ' bash "$sg" -- python3 -c "$py") >"$s/out" 2>"$s/err"
if [ $? = 1 ] && [ ! -s "$s/out" ] && last "sandbox: refused" &&
	[ "$(cd "$d/work" && APP_DATA='file:link/../live ' python3 -c "$py")" = 73 ]; then
	ok "sandbox-guard: refuses a trimmed file URI that SQLite opens through a symlink and .."
else bad "sandbox-guard: refuses a trimmed file URI that SQLite opens through a symlink and .."; fi
(cd "$d/work" && APP_DATA="sqlite://localhost$d/work/alias" bash "$sg" -- node --no-warnings -e "$js") >"$s/out" 2>"$s/err"
if [ $? = 1 ] && [ ! -s "$s/out" ] && last "sandbox: refused"; then
	ok "sandbox-guard: refuses a SQLite URL whose host Node drops"
else bad "sandbox-guard: refuses a SQLite URL whose host Node drops"; fi
sgr APP_DATA="daily/away/../test:db" DB_URL=zz9 bash "$sg" -- echo RAN
if [ $? = 0 ] && grep -qx RAN "$s/out" && last "sandbox: ok APP_DATA DB_URL"; then
	ok "sandbox-guard: passes .. and a colon when both paths are safe"
else bad "sandbox-guard: passes .. and a colon when both paths are safe"; fi
sgr APP_DATA="$tmpd" bash "$sg" -- sh -c 'echo RAN'
if [ $? = 1 ] && ! grep -q RAN "$s/out" && grep -qx 'sandbox: unset DB_URL' "$s/err" && last "sandbox: refused"; then
	ok "sandbox-guard: refuses an unset var"
else bad "sandbox-guard: refuses an unset var"; fi
for d in postgres://localhost:5432/app postgres://db.example.invalid:5432/app_test; do
	sgr APP_DATA="$tmpd/data" DB_URL="$d" bash "$sg"
	if [ $? = 0 ] && last "sandbox: ok APP_DATA DB_URL"; then ok "sandbox-guard: passes $d"; else bad "sandbox-guard: passes $d"; fi
done
sgr APP_DATA="$tmpd/data" DB_URL="postgres://localhost/app_test" bash "$sg" -- sh -c 'echo RAN; exit 7'
if [ $? = 7 ] && grep -qx RAN "$s/out" && grep -qx 'sandbox: ok APP_DATA DB_URL' "$s/err"; then
	ok "sandbox-guard: runs the command on a temp dir and passes its exit code"
else bad "sandbox-guard: runs the command on a temp dir and passes its exit code"; fi
printf 'Sandbox env: APP_DATA\nProduction data: file://%s/%%61lias\n' "$s" >"$s/sg/AGENTS.md"
save_lists
sgr APP_DATA="$s/prod/live" bash "$sg" -- echo RAN
if [ $? = 1 ] && [ ! -s "$s/out" ] && last "sandbox: refused"; then
	ok "sandbox-guard: refuses a path declared through a file URI"
else bad "sandbox-guard: refuses a path declared through a file URI"; fi
printf 'Sandbox env: APP_DATA\nProduction data: file://%s/sg/sub/daily/away/../db:latest\n' "$s" >"$s/sg/AGENTS.md"
save_lists
sgr APP_DATA="$s/prod/live" bash "$sg" -- echo RAN
if [ $? = 1 ] && [ ! -s "$s/out" ] && last "sandbox: refused"; then
	ok "sandbox-guard: checks .. in a production file URI both ways"
else bad "sandbox-guard: checks .. in a production file URI both ways"; fi
for a in "file://$s/sg/sub//../chain" "file://$s/sg/sub//%2e%2e/chain" "file:chain?mode=ro"; do
	printf 'Sandbox env: APP_DATA\nProduction data: %s\n' "$a" >"$s/sg/AGENTS.md"
	save_lists
	sgr APP_DATA="$s/prod/live" bash "$sg" -- echo RAN
	if [ $? = 1 ] && [ ! -s "$s/out" ] && last "sandbox: refused"; then
		ok "sandbox-guard: refuses a path declared as ${a##*"$s"}"
	else bad "sandbox-guard: refuses a path declared as ${a##*"$s"}"; fi
done
mongo=mongodb://h1.invalid,h2.invalid:27017/app
for case in "a JDBC URL|db.invalid/app|jdbc:postgresql://db.invalid:5432/app|1" \
	"a later host in a list|db.invalid/app|mongodb://u:p@h1.invalid:27017,db.invalid:27017/app|1" \
	"a login before each host|db.invalid/app|jdbc:mysql://u:p@db.invalid:3306,u:p@h1.invalid:3306/app|1" \
	"a reordered replica set|$mongo|mongodb://u:p@h2.invalid:27017,h1.invalid:27017/app|1" \
	"part of a replica set|$mongo|mongodb://H2.invalid/app?replicaSet=rs|1" \
	"another database on a replica set|$mongo|mongodb://h2.invalid,h1.invalid/app_test|0" \
	"another JDBC host|db.invalid/app|jdbc:postgresql://localhost:5432/app|0" \
	"a host named jdbc|jdbc:5432/app|postgresql://jdbc/app|1" \
	"a JDBC URL with a second prefix|db.invalid/app|jdbc:mysql:replication://db.invalid:3306,spare.invalid:3306/app|1" \
	"a JDBC host before one with a login|db.invalid/app|jdbc:mysql://db.invalid:3306,u:p@h1.invalid:3306/app|1" \
	"a comma in the login of another host|mongodb://a,b@live.invalid/app|mongodb://a,b@dev.invalid/app|0" \
	"a comma in the login of a production host|mongodb://a,b@live.invalid/app|mongodb://a,b@dev.invalid,live.invalid/app|1" \
	"a relative production path|./data/prod.db|data/prod.db|1" \
	"a relative production path in a parent|../data/prod.db|$tmpd/new.db|1"; do
	IFS='|' read -r name entry a want <<<"$case"
	printf 'Sandbox env: APP_DATA\nProduction data: %s\n' "$entry" >"$s/sg/AGENTS.md"
	save_lists
	sgr APP_DATA="$a" bash "$sg" -- echo RAN
	code=$?
	if [ "$want" = 1 ]; then ran='' end='sandbox: refused'; else ran=RAN end='sandbox: ok APP_DATA'; fi
	if [ "$code" = "$want" ] && [ "$(cat "$s/out")" = "$ran" ] && last "$end"; then
		ok "sandbox-guard: exit $want on $name"
	else bad "sandbox-guard: exit $want on $name"; fi
done
rm "$s/sg/AGENTS.md"
save_lists
sgr APP_DATA="$tmpd" bash "$sg" -- sh -c 'echo RAN'
if [ $? = 3 ] && ! grep -q RAN "$s/out" && last "sandbox: undeclared"; then ok "sandbox-guard: undeclared notes run nothing"; else bad "sandbox-guard: undeclared notes run nothing"; fi
echo 'Sandbox env: DATA_DIR' >"$s/sg/CLAUDE.md"
save_lists
sgr DATA_DIR="$tmpd" bash "$sg" -- sh -c 'echo RAN'
if [ $? = 3 ] && last "sandbox: undeclared"; then ok "sandbox-guard: vars with no Production data line are undeclared"; else bad "sandbox-guard: vars with no Production data line are undeclared"; fi
echo 'Sandbox env: none' >"$s/sg/CLAUDE.md"
save_lists
sgr bash "$sg" -- sh -c 'echo RAN'
if [ $? = 0 ] && grep -qx RAN "$s/out" && last "sandbox: ok none"; then ok "sandbox-guard: Sandbox env: none runs"; else bad "sandbox-guard: Sandbox env: none runs"; fi
sgr bash "$sg" --
if [ $? = 2 ]; then ok "sandbox-guard: usage needs a command after --"; else bad "sandbox-guard: usage needs a command after --"; fi
rmdir "$tmpd"

# qa-gate.sh: QA starts only on review's GO at the head, unless it is the
# final round or the agent notes allow parallel QA, and never on a head
# review rejected, in any verdict form.
qg=$repo/skills/maestro-qa-lead/scripts/qa-gate.sh
mkdir -p "$s/qbin" "$s/qfx"
cat >"$s/qbin/gh" <<'EOF'
#!/usr/bin/env bash
case "$1 $2" in
"api user") echo me ;;
"pr view") echo "$QHEAD" ;;
"api --paginate") cat "$QFX/comments.json" ;;
*) echo "gh stand-in: $*" >&2; exit 9 ;;
esac
EOF
chmod +x "$s/qbin/gh"
git init -q "$s/q" && git -C "$s/q" commit -q --allow-empty -m init
git -C "$s/q" remote add origin .
qh=1111111111111111111111111111111111111111 qo=2222222222222222222222222222222222222222
qgate() { # qgate <name> <exit> <want line start> <final_round> <comment body>...
	local name=$1 code=$2 line=$3 fin=$4 rc
	shift 4
	jq -n '[$ARGS.positional[] | {author_association: "MEMBER", user: {login: "x"}, body: .}]' --args "$@" >"$s/qfx/comments.json"
	(cd "$s/q" && PATH=$s/qbin:$PATH QFX=$s/qfx QHEAD=$qh bash "$qg" 1 "$qh" "$fin") >"$s/out" 2>"$s/err"
	rc=$?
	if [ "$rc" = "$code" ] && [ "$(wc -l <"$s/out")" -eq 1 ] && [[ $(cat "$s/out") == "$line"* ]] && [ ! -s "$s/err" ]; then
		ok "qa-gate: $name"
	else bad "qa-gate: $name (exit $rc, want $code)"; fi
}
rej="qa_start=rejected: QA not needed: review rejected $qh: "
qgate "Kickback at the head is rejected" 1 "${rej}Kickback: 2 blockers" no "Kickback: 2 blockers at $qh"
qgate "Review: NO-GO at the head is rejected" 1 "${rej}Review: NO-GO" no "Review: NO-GO at $qh"
qgate "a bare NO-GO at the head is rejected" 1 "${rej}NO-GO** at" no "**NO-GO** at $qh"
qgate "Review: blockers at the head is rejected" 1 "${rej}Review: blockers" no "Review: blockers at $qh"
qgate "Rereview: <n> blockers at the head is rejected" 1 "${rej}Rereview: 1 blockers" no "Rereview: 1 blockers at $qh"
qgate "Escalation at the head is rejected" 1 "${rej}Escalation: review" no "Escalation: review at $qh: round cap"
qgate "a rejection stops QA on the final round too" 1 "$rej" yes "Kickback: 1 blocker at $qh"
qgate "review's GO at the head is go" 0 "qa_start=go: Review: GO at $qh" no "Kickback: 1 blocker at $qo" "Review: GO at $qh (PR u), tier 0, gated on $qo"
qgate "no verdict yet is wait" 3 "qa_start=wait: " no
qgate "QA's own fail at the head is no review verdict" 3 "qa_start=wait: " no "Kickback: QA fail at $qh (PR u), tier 1, on main at $qo"
qgate "a Kickback at an old sha doesn't block a new head" 3 "qa_start=wait: " no "Kickback: 2 blockers at $qo" "**NO-GO** at $qo"
qgate "the final round is final" 0 "qa_start=final: " yes "Kickback: 2 blockers at $qo"
echo '- `Parallel QA: yes`' >"$s/q/AGENTS.md"
qgate "the notes' Parallel QA: yes is parallel" 0 "qa_start=parallel: " no "Kickback: 2 blockers at $qo"
qgate "the notes can't start QA on a rejected head" 1 "$rej" no "Kickback: 2 blockers at $qh"
echo 'Parallel QA: no' >"$s/q/AGENTS.md"
qgate "the notes' Parallel QA: no still waits" 3 "qa_start=wait: " no
rm "$s/q/AGENTS.md"
(cd "$s/q" && PATH=$s/qbin:$PATH QFX=$s/qfx QHEAD=$qo bash "$qg" 1 "$qh" no) >"$s/out" 2>"$s/err"
if [ $? = 4 ] && grep -qx "qa_start=moved: head moved off $qh to $qo" "$s/out"; then ok "qa-gate: a moved head is moved"; else bad "qa-gate: a moved head is moved"; fi
(cd "$s/q" && PATH=$s/qbin:$PATH bash "$qg" 1 "$qh" maybe) >"$s/out" 2>"$s/err"
if [ $? = 2 ]; then ok "qa-gate: final_round must be yes or no"; else bad "qa-gate: final_round must be yes or no"; fi

# Off GitHub: each script that needs gh exits 7 up front with one line,
# calling gh for nothing but a login check.
og=$repo/skills/maestro-working-principles/scripts/on-github.sh
mkdir -p "$s/glbin" "$s/nogh" "$s/run"
printf '#!/usr/bin/env bash\necho "$*" >>"$GH_CALLS"\nexit 1\n' >"$s/glbin/gh"
chmod +x "$s/glbin/gh"
git init -q "$s/gl" && git -C "$s/gl" commit -q --allow-empty -m init
git -C "$s/gl" remote add origin https://gitlab.example.com/team/app.git
sha=$(printf a%.0s {1..40})
echo "Review: GO at $sha" >"$s/note"
printf '| id | depends on |\n|---|---|\n| D1 | |\n' >"$s/gl/plan.md"
printf '%s\n' 'Problem: p' 'Breadboard: b' 'Directions:' 'A: one' 'B: two' 'Pick: A: why' 'States: s' 'Motion: none' \
	'Reuses: r' 'Criteria:' '1. shows the form at 390px' 'Taste calls: t' >"$s/run/spec.md"
touch "$s/run/sheet-1.png" "$s/run/a-390.png"
offgh() { # offgh <script> <args>...
	local script=$1 name=${1##*/}
	name=${name%.sh}
	shift
	: >"$s/calls"
	(cd "$s/gl" && PATH=$s/glbin:$PATH GH_CALLS=$s/calls bash "$repo/skills/$script" "$@" </dev/null) >"$s/out" 2>"$s/err"
	if [ $? = 7 ] && [ "$(wc -l <"$s/err")" -eq 1 ] && ! grep -qv '^auth token' "$s/calls" &&
		grep -qx "$name: not on GitHub: origin is on gitlab.example.com, and gh has no login there; do this step by hand" "$s/err"; then
		ok "$name: exit 7 off GitHub"
	else bad "$name: exit 7 off GitHub"; fi
}
offgh maestro-code-review/scripts/review-prep.sh 1 main
offgh maestro-code-review/scripts/review-prep.sh --qa 1 main
offgh maestro-designer/scripts/design-pr.sh T-1 "$s/run" --title "Design: form"
offgh maestro-qa-lead/scripts/merge-gate.sh 1
offgh maestro-qa-lead/scripts/merge-reviewed.sh 1 "$sha" main "$sha"
offgh maestro-qa-lead/scripts/wait-review.sh 1 "$sha"
offgh maestro-qa-lead/scripts/qa-gate.sh 1 "$sha" no
offgh maestro-software-engineer/scripts/plan-ready.sh plan.md
offgh maestro-software-engineer/scripts/pr-body-lint.sh 1
offgh maestro-working-principles/scripts/post-verdict.sh 1 "$sha" "$s/note"
# ssh -G stand-in: github-work is an alias of github.com in ssh's config.
printf '#!/usr/bin/env bash\n[ "$1" = -G ] || exit 1\ncase $2 in github-work) echo "hostname github.com" ;; *) echo "hostname $2" ;; esac\n' >"$s/glbin/ssh"
chmod +x "$s/glbin/ssh"
for t in git tr; do ln -s "$(command -v "$t")" "$s/nogh/$t"; done
(cd "$s/gl" && PATH=$s/nogh "$BASH" "$og" x) >"$s/out" 2>"$s/err"
if [ $? = 7 ] && grep -qx "x: not on GitHub: gh isn't installed; do this step by hand" "$s/err"; then
	ok "on-github: exit 7 with no gh"
else bad "on-github: exit 7 with no gh"; fi
for u in https://github.com/o/r.git git@github.com:o/r.git ssh://git@ssh.github.com:443/o/r.git https://x.ghe.com/o/r \
	https://git.corp.example/o/r "$s/w" file:///srv/r.git git@gitlab.com:o/r.git git@github-work:o/r.git \
	ssh://git@github-work/o/r.git https://github-work/o/r.git; do
	git -C "$s/gl" remote set-url origin "$u"
	code=0
	case $u in *gitlab* | *corp* | https://github-work/*) code=7 ;; esac
	(cd "$s/gl" && PATH=$s/glbin:$PATH GH_CALLS=$s/calls bash "$og" x) >"$s/out" 2>"$s/err"
	got=$?
	(cd "$s/gl" && PATH=$s/glbin:$PATH GH_CALLS=$s/calls GH_HOST=git.corp.example bash "$og" x) >"$s/out" 2>"$s/err"
	ghost=$?
	case $u in *corp*) codeh=0 ;; *) codeh=$code ;; esac
	if [ "$got$ghost" = "$code$codeh" ]; then ok "on-github: $u exits $code, $codeh with GH_HOST"; else bad "on-github: $u exits $got, $ghost; want $code, $codeh"; fi
done
for u in git@github.com:/o/r.git ssh://git@github.com//o/r.git https://github.com//o/r.git; do
	git -C "$s/gl" remote set-url origin "$u"
	got=$(cd "$s/gl" && PATH=$s/glbin:$PATH GH_CALLS=$s/calls bash "$og" x --repo 2>&1)
	pinned=$(cd "$s/gl" && PATH=$s/glbin:$PATH GH_CALLS=$s/calls GH_REPO=o/r bash "$og" x --repo 2>&1)
	if [ "$got $pinned" = 'github.com/o/r github.com/o/r' ]; then ok "on-github: $u is o/r"; else bad "on-github: $u gives $got, $pinned with GH_REPO"; fi
done

[ "$fail" = 0 ] && echo "ok: scripts"
exit "$fail"
