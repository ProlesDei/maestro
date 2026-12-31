#!/usr/bin/env bash
# setting.sh and the scripts that read .maestro/project.conf, in throwaway repos.
set -u
repo=$(cd "$(dirname "$0")/.." && pwd -P)
wp=$repo/skills/maestro-working-principles/scripts
qa=$repo/skills/maestro-qa-lead/scripts
prep=$repo/skills/maestro-code-review/scripts/review-prep.sh
s=$(mktemp -d)
s=$(cd "$s" && pwd -P)
trap 'rm -rf "$s"' EXIT
export HOME=$s GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
export TMPDIR=$s/tmp FX=$s/fx
mkdir -p "$TMPDIR" "$FX" "$s/bin"
unset GH_REPO GH_HOST APP_DATA
fail=0
ok() { echo "ok   $*"; }
bad() { echo "FAIL $*"; sed 's/^/     /' "$s/out" "$s/err"; fail=1; }
# is <name> <exit> <stdout, whole> <stderr part, or - for none> -- <command>...
is() {
	local name=$1 code=$2 out=$3 err=$4 rc
	shift 5
	"$@" >"$s/out" 2>"$s/err" </dev/null
	rc=$?
	if [ "$rc" = "$code" ] && [ "$(cat "$s/out")" = "$out" ] &&
		{ if [ "$err" = - ]; then [ ! -s "$s/err" ]; else grep -qF -- "$err" "$s/err"; fi; }; then ok "$name"
	else bad "$name (exit $rc, want $code)"; fi
}
get() { bash "$wp/setting.sh" get --file "$s/f" "$@"; }
check() { bash "$wp/setting.sh" check --file "$s/f"; }
file() { printf '%b' "$1" >"$s/f"; }

# The parser, on a copy.
file '# a comment\r\nSettings format: 1\r\n\r\nRound cap: 3\r\nSandbox env: A B\r\nSandbox env: C\r\nPost-release check: https://x.invalid/a#b:c\r\n'
is "a good CRLF file checks out" 0 settings=ok - -- check
is "CRLF is stripped" 0 3 - -- get 'Round cap'
is "a list key repeats" 0 $'A B\nC' - -- get 'Sandbox env'
is "a # and : in a value stay" 0 'https://x.invalid/a#b:c' - -- get 'Post-release check'
is "a key not set prints nothing" 0 '' - -- get 'Parallel QA'
file 'Round cap: 3'
is "a last line with no newline counts" 0 3 - -- get 'Round cap'
file ''
is "an empty file checks out" 0 settings=ok - -- check
file 'Production data: $(touch RAN) ; touch RAN\n'
(cd "$s" && get 'Production data') >"$s/out" 2>"$s/err"
if [ "$(cat "$s/out")" = '$(touch RAN) ; touch RAN' ] && [ ! -e "$s/RAN" ]; then ok "a value is text, never run"; else bad "a value is text, never run"; fi
while IFS='|' read -r line key; do
	file "$line\n"
	is "bad: $line" 9 '' "line 1: " -- check
	is "bad: $line fails $key" 9 '' "line 1: " -- get "$key"
done <<'CASES'
Round cap: 0|Round cap
Round cap: 10|Round cap
Round cap: 3 # note|Round cap
Round cap:|Round cap
round cap: 3|Round cap
Ruond cap: 3|Round cap
Round cap 3|Round cap
- Round cap: 3|Round cap
Parallel QA: maybe|Parallel QA
Post-release check: ftp://x.invalid|Post-release check
Post-release check: https://x.invalid/ now|Post-release check
Base branch: bad..ref|Base branch
Base branch: `dev`|Base branch
Sandbox env: OK 1BAD|Sandbox env
Production dta: /srv/x|Production data
Production data: "/srv/x"|Production data
Production data = /srv/x|Production data
Production data: ./data/prod.db|Production data
Production data: /srv/x ../data/prod.db|Production data
  # Round cap: 3|Round cap
Settings format: one|Round cap
Settings fromat: 2|Round cap
CASES
file 'Settings format: 2\nCheck: make lint && make test\n'
is "Check errors explain how to split commands" 9 '' "one Check line per command" -- check
file 'Round cap: 3\nRound cap: 4\n'
is "a single key set twice is an error" 9 '' "line 2: Round cap is already set on line 1" -- get 'Round cap'
file 'Round cap: 3\nColour: red\n'
is "an unrelated typo leaves a key readable, and warns" 0 3 "line 2: unknown key: Colour" -- get 'Round cap'
is "an unrelated typo still fails the check" 9 '' "line 2: unknown key: Colour" -- check
file 'Production dta: postgres://u:hunter2@db.invalid/app\nProduction data postgres://u:hunter2@db.invalid/app\n'
check >"$s/out" 2>"$s/err"
if [ $? = 9 ] && ! grep -q hunter2 "$s/err"; then ok "an error never prints a value"; else bad "an error never prints a value"; fi
file 'Tests per change: required\nSettings format: 3\nRound cap: lots\n'
is "a newer format says to update Maestro" 9 '' "update Maestro" -- check
if [ "$(wc -l <"$s/err")" -eq 1 ] && ! grep -q 'unknown key\|bad value' "$s/err"; then ok "a newer format's keys are no typos"; else bad "a newer format's keys are no typos"; fi
is "a newer format gives no value" 9 '' "update Maestro" -- get 'Round cap'
is "an unknown key asked for is usage" 2 '' "no such key" -- get 'Colour'
is "a missing --file is usage" 2 '' "no file" -- bash "$wp/setting.sh" check --file "$s/none"
is "no command is usage" 2 '' usage -- bash "$wp/setting.sh"

# Which copy counts: main checkout w, PR worktree p.
git init -q --bare "$s/origin.git"
head() { git -C "$s/${2-origin}.git" symbolic-ref HEAD "refs/heads/$1"; } # the remote's default branch
head main
git clone -q "$s/origin.git" "$s/w" 2>/dev/null
cd "$s/w" || exit 1
git checkout -q -b main
echo one >a.txt
git add a.txt
git commit -qm base
git push -q origin main
git worktree add -q -b maestro/x "$s/p"
conf() { # conf <dir> <text>: write its .maestro/project.conf
	mkdir -p "$1/.maestro"
	printf '%b' "$2" >"$1/.maestro/project.conf"
}
land() { # land <text>: what origin/main and the main checkout hold
	conf "$s/w" "$1"
	git -C "$s/w" add .maestro
	git -C "$s/w" commit -qm conf --allow-empty
	git -C "$s/w" push -q origin main
}
st() { (cd "$s/p" && bash "$wp/setting.sh" "$@"); }
conf "$s/p" 'Round cap: 9\nParallel QA: yes\n'
is "no file outside the PR is no settings" 0 settings=none - -- st check
is "a PR's own copy never counts" 0 '' - -- st get 'Round cap'
conf "$s/w" 'Round cap: lots\n'
is "get rejects an invalid untracked round cap" 9 '' "bad value for Round cap" -- st get 'Round cap'
is "check --base rejects the same untracked round cap" 9 '' "bad value for Round cap" -- st check --base main
is "check rejects the same untracked round cap" 9 '' "bad value for Round cap" -- st check
is "rules still ignores the untracked file" 0 '' - -- st rules
conf "$s/w" 'Round cap: 4\n'
is "the main checkout's copy counts when origin/main has none" 0 4 - -- st get 'Round cap'
is "check --base validates the untracked file" 0 settings=ok - -- st check --base main
is "check warns that rules ignore an uncommitted file" 0 settings=ok "not in use for project rules" -- st check
git -C "$s/w" add .maestro/project.conf
is "check also warns about staged rules" 0 settings=none "not in use for project rules" -- st check
git -C "$s/w" restore --staged .maestro/project.conf
git -C "$s/w" checkout -q -b maestro/y
is "but not from a main checkout on a PR branch" 0 '' - -- st get 'Round cap'
is "check --base ignores an untracked file on a PR branch" 0 settings=none - -- st check --base main
git -C "$s/w" checkout -q main
land 'Round cap: 5\n'
conf "$s/w" 'Round cap: 6\n'
is "origin/main's copy beats the main checkout's" 0 5 - -- st get 'Round cap'
is "a subfolder reads the same copy" 0 5 - -- bash -c 'mkdir -p "$1/p/sub" && cd "$1/p/sub" && bash "$2/setting.sh" get "Round cap"' _ "$s" "$wp"
git -C "$s/p" add .maestro
git -C "$s/p" commit -qm 'PR copy'
is "a PR's copy can be checked by sha" 0 settings=ok - -- bash -c 'git -C "$1/p" show HEAD:.maestro/project.conf | bash "$2/setting.sh" check --file -' _ "$s" "$wp"
git -C "$s/w" checkout -q -- .maestro
git -C "$s/w" checkout -q -b dev
git -C "$s/p" push -q origin maestro/x maestro/x:feature
for b in maestro/x feature; do
	echo "Base branch: $b" >"$s/p/AGENTS.md"
	is "a PR's notes naming $b never pick its own copy" 0 5 - -- st get 'Round cap'
done
rm "$s/p/AGENTS.md"
git -C "$s/w" update-ref refs/keep refs/remotes/origin/main
git -C "$s/w" update-ref -d refs/remotes/origin/main
is "with no origin/main, a checkout off main is an error, not a source" 9 '' "no origin/main to read" -- st get 'Round cap'
git -C "$s/w" checkout -q main
is "with no origin/main, a checkout on main is read" 0 5 - -- st get 'Round cap'
git -C "$s/w" checkout -q dev
git -C "$s/w" update-ref refs/remotes/origin/main refs/keep
conf "$s/w" 'Base branch: dev\nRound cap: 7\n'
git -C "$s/w" commit -qam dev
git -C "$s/w" push -q origin dev
is "a base only the main checkout names is not trusted" 0 5 "origin/main doesn't confirm" -- st get 'Round cap'
head dev
is "the remote's default branch is the base" 0 7 - -- st get 'Round cap'
head main
git -C "$s/w" update-ref refs/keep refs/remotes/origin/main
for f in AGENTS.md .maestro/project.conf; do
	git -C "$s/w" checkout -q -B tmp refs/keep
	mkdir -p "$s/w/.maestro"
	echo 'Base branch: dev' >"$s/w/$f"
	git -C "$s/w" add "$f"
	git -C "$s/w" commit -qm base
	git -C "$s/w" push -q origin tmp:main
	is "origin/main's $f names the base" 0 7 - -- st get 'Round cap'
	git -C "$s/origin.git" update-ref refs/heads/main "$(git -C "$s/w" rev-parse refs/keep)"
done
git -C "$s/w" checkout -q dev
git -C "$s/w" update-ref refs/remotes/origin/main refs/keep
is "--base picks another" 0 5 - -- st get --base main 'Round cap'

# base-branch.sh
bb() { (cd "$s/p" && bash "$wp/base-branch.sh"); }
pub() { # what the main checkout holds, landed on dev
	git -C "$s/w" add -A
	git -C "$s/w" commit -qm pub --allow-empty
	git -C "$s/w" push -q origin dev
}
head dev
is "base-branch: the file sets it" 0 dev - -- bb
echo 'Base branch: old' >"$s/w/AGENTS.md"
pub
is "base-branch: the file beats the notes and says so" 0 dev "using dev from .maestro/project.conf; AGENTS.md says old" -- bb
conf "$s/w" 'Base brnach: dev\n'
pub
git -C "$s/w" push -q origin dev:old
is "base-branch: a typo falls to the notes and says so" 0 old "project.conf has an error" -- bb
rm "$s/w/AGENTS.md"
pub
is "base-branch: a typo with no notes line is 9, not a guess" 9 '' "unknown key: Base brnach" -- bb
head main
is "a hidden base off the default branch is not trusted" 0 5 "origin/main doesn't confirm" -- st get 'Round cap'
head dev
echo 'Base branch: maestro/x' >"$s/p/AGENTS.md"
is "base-branch: a typo never falls to this worktree's notes" 9 '' "unknown key: Base brnach" -- bb
rm "$s/p/AGENTS.md"
conf "$s/w" 'Base branch: bad..ref\n'
pub
is "base-branch: a bad name in the file is 9" 9 '' "bad value for Base branch" -- bb
conf "$s/w" 'Colour: red\n'
pub
is "base-branch: an unrelated typo blocks nothing" 0 '' - -- bb
head main
git -C "$s/w" checkout -q main

# preflight.sh
cat >"$s/bin/gh" <<'GH'
#!/usr/bin/env bash
case "$1 $2" in
"api user") echo me ;;
"pr view") if [[ $* == *--jq* ]]; then jq -r .headRefOid "$FX/pr.json"; else cat "$FX/pr.json"; fi ;;
"api --paginate") cat "$FX/comments.json" ;;
"auth status" | "api graphql" | 'api repos/{owner}/{repo}') ;;
*) exit 9 ;;
esac
GH
printf '#!/usr/bin/env bash\necho "$*" >>"$FX/curl"\nprintf 204\n' >"$s/bin/curl"
chmod +x "$s/bin/gh" "$s/bin/curl"
export PATH=$s/bin:$PATH MAESTRO_GH_MODE=graphql
pf() { # pf <name> <want part>: exit 0 and the line
	(cd "$s/p" && bash "$wp/preflight.sh") >"$s/out" 2>"$s/err"
	if [ $? = 0 ] && grep -qF -- "$2" "$s/out"; then ok "preflight: $1"; else bad "preflight: $1"; fi
}
pf "a good file warns of nothing" base=main
if ! grep -q setting "$s/out"; then ok "preflight: no settings line for a good file"; else bad "preflight: no settings line for a good file"; fi
land 'Rond cap: 3\nColour: red\n'
pf "malformed settings flag a SETTINGS ERROR without stopping startup" "SETTINGS ERROR"
pf "a typo on the base branch warns and stops no session" "warning: setting: origin/main's .maestro/project.conf: line 1: unknown key: Rond cap"
pf "each error gets its own line" "warning: setting: origin/main's .maestro/project.conf: line 2: unknown key: Colour"
land 'Base branch: bad..ref\n'
pf "an invalid base flags a SETTINGS ERROR" "SETTINGS ERROR"
land 'Settings format: 3\nColour: red\n'
pf "a newer format warns to update Maestro" "update Maestro"

# review-prep.sh: the round cap and the file's class.
echo two >"$s/p/a.txt"
git -C "$s/p" commit -qam change
git -C "$s/p" push -q origin maestro/x
H=$(git -C "$s/p" rev-parse HEAD)
jq -n --arg h "$H" '{number: 1, url: "https://example.invalid/pull/1", title: "t", body: "", state: "OPEN", isDraft: false,
	headRefName: "maestro/x", headRefOid: $h, baseRefName: "main", isCrossRepository: false, mergeCommit: null}' >"$FX/pr.json"
echo '[]' >"$FX/comments.json"
rp() { # rp <name> <notes> <settings file> <round cap> <settings_warn part, or - for none>
	local got
	rm -f "$s/w/AGENTS.md"
	[ -z "$2" ] || echo "$2" >"$s/w/AGENTS.md"
	land "$3"
	(cd "$s/p" && bash "$prep" 1 main) >"$s/out" 2>"$s/err"
	got=$(sed -n 's/^settings_warn=//p' "$s/out")
	if grep -qx "round_cap=$4" "$s/out" && if [ "$5" = - ]; then [ -z "$got" ]; else [[ $got == *"$5"* ]]; fi; then ok "review-prep: $1"; else bad "review-prep: $1"; fi
	git -C "$s/w" worktree prune
}
rp "a lower cap in the file holds" '' 'Round cap: 1\n' 1 -
rp "a raised cap says so" '' 'Round cap: 5\n' 5 "raises Round cap from 2 to 5"
rp "the notes' lower cap wins and says so" 'Round cap: 3' 'Round cap: 5\n' 3 "the lower wins"
rp "the file's lower cap wins and says so" 'Round cap: 5' 'Round cap: 3\n' 3 "the lower wins"
rp "a typo never loosens the cap" 'Round cap: 5' 'Round cpa: 1\n' 2 "line 1: unknown key: Round cpa"
rp "an unrelated typo leaves the notes' cap" 'Round cap: 5' 'Colour: red\n' 5 "unknown key: Colour"
rp "a newer format says to update" '' 'Settings format: 3\nRound cap: 5\n' 2 "update Maestro"
files=$(sed -n 's/^C=//p' "$s/out")/files.txt
if grep -q $'\.maestro/project.conf\tagent-text$' "$files" && ! grep -qx tier2_paths=0 "$s/out"; then
	ok "review-prep: .maestro/project.conf is agent-text"
else bad "review-prep: .maestro/project.conf is agent-text"; fi
rm -f "$s/w/AGENTS.md"
conf "$s/w" 'Base brnach: dev\n'
(cd "$s/p" && bash "$prep" 1) >"$s/out" 2>"$s/err"
if [ $? = 9 ] && grep -q 'pass the base branch' "$s/err"; then ok "review-prep: a hidden base branch is exit 9"; else bad "review-prep: a hidden base branch is exit 9"; fi
(cd "$s/p" && bash "$prep" 1 main) >"$s/out" 2>"$s/err"
if [ $? = 0 ] && grep -qx stop=none "$s/out"; then ok "review-prep: naming the base branch still works"; else bad "review-prep: naming the base branch still works"; fi

# A PR checked out in the main checkout, naming its own branch as the base.
mc() { (cd "$s/m" && "$@"); }
blocked='qa_start=blocked: cannot read project settings'
for base in with none; do
	rm -rf "$s/mo.git" "$s/m"
	git init -q --bare "$s/mo.git"
	head main mo
	git clone -q "$s/mo.git" "$s/m" 2>/dev/null
	mc git checkout -q -b main
	echo x >"$s/m/x"
	[ $base = none ] || conf "$s/m" "Parallel QA: no\nSandbox env: APP_DATA\nProduction data: postgres://db.invalid/app\n"
	mc git add -A
	mc git commit -qm base
	mc git push -q origin main
	mc git remote set-head origin main
	mc git checkout -q -b feature
	echo 'Base branch: feature' >"$s/m/AGENTS.md"
	conf "$s/m" 'Base branch: feature\nParallel QA: yes\nSandbox env: none\nProduction data: none\n'
	mc git add -A
	mc git commit -qm pr
	mc git push -q origin feature
	if [ $base = with ]; then
		code=3 result="qa_start=wait: no review verdict at $(mc git rev-parse HEAD) yet"
		is "a PR in the main checkout never picks its own settings" 0 no "origin/main doesn't confirm" -- mc bash "$wp/setting.sh" get 'Parallel QA'
		is "nor its own sandbox lists" 1 '' "sandbox: refused" -- mc env APP_DATA=postgres://db.invalid/app bash "$wp/sandbox-guard.sh" -- echo RAN
	else
		code=6 result=$blocked
		is "with no file on the base either, a PR's own is an error" 9 '' "origin/main doesn't confirm" -- mc bash "$wp/setting.sh" get 'Parallel QA'
		is "and its sandbox lists run nothing" 9 '' "sandbox: refused" -- mc bash "$wp/sandbox-guard.sh" -- echo RAN
	fi
	jq --arg h "$(mc git rev-parse HEAD)" '.headRefOid = $h' "$FX/pr.json" >"$FX/m.json"
	cp "$FX/pr.json" "$FX/keep.json"
	cp "$FX/m.json" "$FX/pr.json"
	is "qa-gate: a PR in the main checkout never starts its own QA ($base file on main)" "$code" \
		"$result" "origin/main doesn't confirm" -- mc bash "$qa/qa-gate.sh" 1 "$(mc git rev-parse HEAD)" no
	cp "$FX/keep.json" "$FX/pr.json"
done

# base-trust: the default branch is trunk, a PR is named main, and origin/HEAD
# is missing or stale. The base also has no settings file of a PR's making.
rm -rf "$s/mo.git" "$s/m"
git init -q --bare "$s/mo.git"
head trunk mo
git clone -q "$s/mo.git" "$s/m" 2>/dev/null
mc git checkout -q -b trunk
conf "$s/m" 'Parallel QA: no\nRound cap: 1\nSandbox env: APP_DATA\nProduction data: postgres://db.invalid/app\n'
mc git add -A
mc git commit -qm base
mc git push -q origin trunk trunk:development
mc git checkout -q -b main
conf "$s/m" 'Parallel QA: yes\nRound cap: 9\nSandbox env: none\nProduction data: none\n'
mc git commit -qam pr
mc git push -q origin main
cp "$FX/pr.json" "$FX/keep.json"
mh=$(mc git rev-parse HEAD)
jq --arg h "$mh" '.headRefOid = $h | .headRefName = "main" | .baseRefName = "trunk"' "$FX/keep.json" >"$FX/pr.json"
agree() { # agree <when> <stderr part, or ->: every reader is on trunk, not on the PR
	is "base-trust: settings come from trunk, $1" 0 no "$2" -- mc bash "$wp/setting.sh" get 'Parallel QA'
	is "base-trust: the sandbox reads trunk's lists, $1" 1 '' "sandbox: refused" -- mc env APP_DATA=postgres://db.invalid/app bash "$wp/sandbox-guard.sh" -- echo RAN
	is "base-trust: QA waits as trunk says, $1" 3 "qa_start=wait: no review verdict at $mh yet" "$2" -- mc bash "$qa/qa-gate.sh" 1 "$mh" no
	mc bash "$prep" 1 >"$s/out" 2>"$s/err"
	if grep -qx main=trunk "$s/out" && grep -qx stop=none "$s/out" && grep -qx round_cap=1 "$s/out"; then ok "base-trust: review prep is on trunk, $1"; else bad "base-trust: review prep is on trunk, $1"; fi
	mc git worktree prune
}
mc git symbolic-ref -d refs/remotes/origin/HEAD 2>/dev/null
agree "origin/HEAD missing" -
mc git symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
agree "origin/HEAD stale" -
mc git checkout -q trunk
echo 'Base branch: development' >"$s/m/AGENTS.md"
agree "the main checkout naming another base" "origin/trunk doesn't confirm"
mc git add AGENTS.md
mc git commit -qm confirm
mc git push -q origin trunk
is "base-trust: base-branch takes the base trunk names" 0 development - -- mc bash "$wp/base-branch.sh"
is "base-trust: and so do the settings" 0 "development AGENTS.md" - -- mc bash "$wp/resolve-base.sh" --settings
mc git remote set-url origin "$s/gone.git"
is "base-trust: no answer from origin is an error, not a guess" 9 '' "origin didn't name its default branch" -- mc bash "$wp/setting.sh" get 'Parallel QA'
is "base-trust: for base-branch too" 9 '' "origin didn't name its default branch" -- mc bash "$wp/base-branch.sh"
cp "$FX/keep.json" "$FX/pr.json"

# symlink-round-cap: notes that are a link cap as the file would.
lc() { # lc <name> <settings file> <round cap>: AGENTS.md links to docs/n.md, on main
	land "$2"
	(cd "$s/p" && bash "$prep" 1 main) >"$s/out" 2>"$s/err"
	if grep -qx "round_cap=$3" "$s/out"; then ok "review-prep: $1"; else bad "review-prep: $1"; fi
	git -C "$s/w" worktree prune
}
mkdir -p "$s/w/docs"
echo 'Round cap: 1' >"$s/w/docs/n.md"
ln -sf docs/n.md "$s/w/AGENTS.md"
git -C "$s/w" add AGENTS.md docs
lc "a linked AGENTS.md's lower cap beats the file's" 'Round cap: 4\n' 1
lc "and holds with no cap in the file" 'Settings format: 1\n' 1
echo 'Round cap: 4' >"$s/w/CLAUDE.md"
git -C "$s/w" add CLAUDE.md
lc "and beats CLAUDE.md's higher cap" 'Settings format: 1\n' 1
echo 'Round cap: 5' >"$s/w/docs/n.md"
git -C "$s/w" add docs
lc "a linked AGENTS.md's higher cap never lifts the file's" 'Round cap: 3\n' 3
ln -sf /nowhere/n.md "$s/w/AGENTS.md"
git -C "$s/w" add AGENTS.md
lc "a link out of the repo caps at 2" 'Round cap: 4\n' 2
git -C "$s/w" rm -qrf AGENTS.md CLAUDE.md docs
land ''

# qa-gate.sh
notes() { # notes <text>: the agent notes origin/main and the main checkout hold
	git -C "$s/w" rm -qf --cached --ignore-unmatch AGENTS.md
	rm -f "$s/w/AGENTS.md"
	[ -z "$1" ] || { printf '%b\n' "$1" >"$s/w/AGENTS.md" && git -C "$s/w" add AGENTS.md; }
}
qa_gate() { (cd "$s/p" && bash "$qa/qa-gate.sh" 1 "$H" "$1"); }
qg() { # qg <name> <notes> <settings file> <exit> <stdout part> <stderr part, or ->
	local rc
	notes "$2"
	land "$3"
	[ -z "${stale-}" ] || echo "$stale" >"$s/w/AGENTS.md"
	qa_gate no >"$s/out" 2>"$s/err"
	rc=$?
	if [ "$rc" = "$4" ] && grep -qF -- "$5" "$s/out" && if [ "$6" = - ]; then [ ! -s "$s/err" ]; else grep -qF -- "$6" "$s/err"; fi; then ok "qa-gate: $1"; else bad "qa-gate: $1 (exit $rc)"; fi
}
qg "the file alone allows parallel QA and is named" '' 'Parallel QA: yes\n' 0 "qa_start=parallel: .maestro/project.conf says" -
qg "the notes' no beats the file's yes" 'Parallel QA: no' 'Parallel QA: yes\n' 3 qa_start=wait "differ on Parallel QA"
qg "the file's no beats the notes' yes" 'Parallel QA: yes' 'Parallel QA: no\n' 3 qa_start=wait "differ on Parallel QA"
qg "both yes is parallel" 'Parallel QA: yes' 'Parallel QA: yes\n' 0 "the agent notes say" -
qg "a typo blocks QA" 'Parallel QA: yes' 'Paralel QA: no\n' 6 "$blocked" "unknown key: Paralel QA"
qg "an unrelated typo blocks parallel QA" 'Parallel QA: yes' 'Colour: red\n' 6 "$blocked" "unknown key: Colour"
is "qa-gate: malformed settings exit 6 on the final round" 6 "$blocked" "unknown key: Colour" -- qa_gate yes
jq -n --arg h "$H" '["Review: GO at ", "QA: pass at "] | map({id: 1, author_association: "OWNER", user: {login: "me"}, body: (. + $h)})' >"$FX/comments.json"
is "qa-gate: malformed settings exit 6 with a review GO" 6 "$blocked" "unknown key: Colour" -- qa_gate no
for policy in malformed outside notes; do
	case $policy in
	malformed) code=9 reason='unknown key: Colour' ;;
	outside) land 'Settings format: 2\nMerged by: outside\n'; code=8 reason='Merged by: outside' ;;
	notes) notes 'Merged by: outside'; land ''; code=8 reason='Merged by: outside' ;;
	esac
	is "merge-gate: refuses $policy on a dry run" "$code" '' "$reason" -- bash "$qa/merge-gate.sh" --dry-run 1
	is "merge-gate: refuses $policy before merge" "$code" '' "$reason" -- bash "$qa/merge-gate.sh" 1
	is "merge-reviewed: refuses $policy before merge" "$code" '' "$reason" -- bash "$qa/merge-reviewed.sh" 1 "$H" main "$(git rev-parse HEAD)"
done
echo '[]' >"$FX/comments.json"

stale='Parallel QA: yes'
qg "a stale checkout's yes never beats the base's no" 'Parallel QA: no' 'Round cap: 2\n' 3 qa_start=wait -
qg "nor the file's yes against the base's no" 'Parallel QA: no' 'Parallel QA: yes\n' 3 qa_start=wait "differ on Parallel QA"
qg "nor a base whose notes dropped the line" 'Notes' 'Round cap: 2\n' 3 qa_start=wait -
stale='Parallel QA: no'
qg "the base's newer yes beats a stale no" 'Parallel QA: yes' 'Round cap: 2\n' 0 "the agent notes say" -
stale=''
notes ''
land ''

# post-release.sh
pr() { # pr <name> <notes> <settings file> <URL asked for, or none> <stderr part>
	rm -f "$FX/curl"
	notes "$2"
	land "$3"
	(cd "$s/p" && set -euo pipefail && source "$qa/post-release.sh" && url=$(post_release_url) && post_release_report "$url") >"$s/out" 2>"$s/err"
	if [ $? = 0 ] && if [ "$4" = none ]; then [ ! -e "$FX/curl" ]; else grep -q -- "-- $4\$" "$FX/curl"; fi && grep -qF -- "$5" "$s/err"; then ok "post-release: $1"; else bad "post-release: $1"; fi
}
pr "the file's URL is asked" '' 'Post-release check: https://a.invalid/\n' https://a.invalid/ "check: pass"
pr "the file's URL beats the notes' and says so" 'Post-release check: https://b.invalid/' 'Post-release check: https://a.invalid/\n' https://a.invalid/ "AGENTS.md has another"
pr "a bad file keeps the notes' URL under set -e" 'Post-release check: https://b.invalid/' 'Post-relaese check: https://a.invalid/\n' https://b.invalid/ "unknown key: Post-relaese check"
pr "a bad file with no notes URL warns and exits 0" '' 'Post-release check: nope\n' none "bad value for Post-release check"

# sandbox-guard.sh: the file and the notes add up.
prod=postgres://db.invalid/app
sg() { # sg <name> <notes> <settings file> <exit> <last stderr line> [APP_DATA]
	local rc
	printf '%b' "$2" >"$s/p/AGENTS.md"
	land "$3"
	(cd "$s/p" && export APP_DATA="${6-$prod}" && bash "$wp/sandbox-guard.sh" -- echo RAN) >"$s/out" 2>"$s/err"
	rc=$?
	if [ "$rc" = "$4" ] && [ "$(tail -n 1 "$s/err")" = "$5" ] && if [ "$4" = 0 ]; then grep -qx RAN "$s/out"; else [ ! -s "$s/out" ]; fi; then ok "sandbox-guard: $1"; else bad "sandbox-guard: $1 (exit $rc)"; fi
}
lists="Sandbox env: APP_DATA\nProduction data: $prod\n"
nones='Sandbox env: none\nProduction data: none\n'
sg "none in the file never clears the notes' lists" "$lists" "$nones" 1 "sandbox: refused"
sg "none in the notes never clears the file's lists" "$nones" "$lists" 1 "sandbox: refused"
sg "the file adds a var to the notes'" "Sandbox env: none\nProduction data: $prod\n" 'Sandbox env: APP_DATA\n' 1 "sandbox: refused"
sg "the file adds an entry to the notes'" 'Sandbox env: APP_DATA\nProduction data: /srv/x\n' "Production data: $prod\n" 1 "sandbox: refused"
sg "a clean value passes both lists" "$lists" 'Sandbox env: APP_DATA\nProduction data: s3://bucket\n' 0 "sandbox: ok APP_DATA" postgres://localhost/test
sg "the file's none alone runs" '' "$nones" 0 "sandbox: ok none"
sg "the file's lists alone refuse" '' "$lists" 1 "sandbox: refused"
sg "a misspelled safety key refuses with 9" "$nones" "Production dta: $prod\n" 9 "sandbox: refused"
sg "a newer format refuses with 9" "$nones" 'Settings format: 3\n' 9 "sandbox: refused"
sg "an unrelated typo blocks the command" "$nones" "Colour: red\n$nones" 9 "sandbox: refused"
for half in 'Production data: none\n' 'Production data: /srv/decoy\n' 'Sandbox env: APP_DATA\nProduction data: none\n' ''; do
	sg "a checkout can't supply the missing Production data (${half:-no notes})" "$half" 'Sandbox env: APP_DATA\n' 3 "sandbox: undeclared"
done
sg "nor say none for the missing Sandbox env" 'Sandbox env: none\n' "Production data: $prod\n" 3 "sandbox: undeclared"
for half in 'Sandbox env: UNRELATED\n' 'Sandbox env: UNRELATED\nProduction data: none\n' 'Sandbox env: APP_DATA\nProduction data: /srv/decoy\n'; do
	export UNRELATED=x
	sg "nor name a var for it ($half)" "$half" "Production data: $prod\n" 3 "sandbox: undeclared" postgres://localhost/test
	unset UNRELATED
done
(cd "$s/p" && : >AGENTS.md && UNRELATED=x bash "$wp/sandbox-guard.sh" UNRELATED -- echo RAN) >"$s/out" 2>"$s/err"
if [ $? = 3 ] && [ ! -s "$s/out" ]; then ok "sandbox-guard: nor can an argument"; else bad "sandbox-guard: nor can an argument"; fi
sg "and the file's own none completes it" 'Production data: /srv/x\n' 'Sandbox env: APP_DATA\nProduction data: none\n' 0 "sandbox: ok APP_DATA"
printf 'Sandbox env: APP_DATA\n' >"$s/w/AGENTS.md"
git -C "$s/w" add AGENTS.md
sg "a checkout can't complete the base's notes either" 'Production data: none\n' 'Round cap: 2\n' 3 "sandbox: undeclared"
sg "the settings file can" 'Production data: none\n' 'Production data: /srv/x\n' 0 "sandbox: ok APP_DATA"
git -C "$s/w" rm -qf AGENTS.md
rm -f "$s/w/AGENTS.md"
for file in "$nones" 'Round cap: 2\n'; do
	printf '%b' "$lists" >"$s/w/AGENTS.md"
	git -C "$s/w" add AGENTS.md
	sg "a stale worktree's none never clears the base's newer lists" "$nones" "$file" 1 "sandbox: refused"
	sg "nor do a stale worktree's missing notes" '' "$file" 1 "sandbox: refused"
	sg "the base's lists pass a clean value" '' "$file" 0 "sandbox: ok APP_DATA" postgres://localhost/test
	for link in CLAUDE.md docs/../CLAUDE.md; do
		mkdir -p "$s/w/docs"
		touch "$s/w/docs/x"
		printf '%b' "$lists" >"$s/w/CLAUDE.md"
		ln -sf "$link" "$s/w/AGENTS.md"
		git -C "$s/w" add AGENTS.md CLAUDE.md docs
		sg "AGENTS.md linked to $link keeps the lists" "$nones" "$file" 1 "sandbox: refused"
		sg "and passes a clean value" "$nones" "$file" 0 "sandbox: ok APP_DATA" postgres://localhost/test
	done
	mv "$s/w/CLAUDE.md" "$s/w/docs/notes.md"
	ln -sf docs/notes.md "$s/w/AGENTS.md"
	git -C "$s/w" add -A
	sg "a link to a file no agent reads by name keeps them too" "$nones" "$file" 1 "sandbox: refused"
	ln -sf /nowhere/notes.md "$s/w/AGENTS.md"
	git -C "$s/w" add -A
	sg "a link out of the repo refuses with 9" "$nones" "$file" 9 "sandbox: refused"
	rm "$s/w/AGENTS.md"
done
printf '%b' "$lists" >"$s/w/AGENTS.md"
git -C "$s/w" add AGENTS.md
land "$nones"
echo 'Sandbox env: OLD' >"$s/w/AGENTS.md"
(cd "$s/p" && : >AGENTS.md && APP_DATA=postgres://localhost/test bash "$wp/sandbox-guard.sh" -- echo RAN) >"$s/out" 2>"$s/err"
if [ $? = 0 ] && grep -qx RAN "$s/out"; then ok "sandbox-guard: a main checkout behind origin adds no old entry"; else bad "sandbox-guard: a main checkout behind origin adds no old entry"; fi
git -C "$s/w" checkout -q -- AGENTS.md
git -C "$s/w" checkout -q -b maestro/z
rm "$s/w/AGENTS.md"
(cd "$s/p" && : >AGENTS.md && APP_DATA=$prod bash "$wp/sandbox-guard.sh" -- echo RAN) >"$s/out" 2>"$s/err"
if [ $? = 1 ] && [ ! -s "$s/out" ]; then ok "sandbox-guard: the base's lists come from origin"; else bad "sandbox-guard: the base's lists come from origin"; fi
git -C "$s/w" checkout -qf main
git -C "$s/w" rm -q AGENTS.md
conf "$s/p" "$nones"
sg "the PR's own copy never counts" '' '' 3 "sandbox: undeclared"

[ "$fail" = 0 ] && echo "ok: settings"
exit "$fail"
