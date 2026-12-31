#!/usr/bin/env bash
set -euo pipefail
skills=$(cd "$(dirname "$0")/../skills" && pwd -P)
reader=$skills/maestro-working-principles/scripts/setting.sh
lint=$skills/maestro-software-engineer/scripts/pr-body-lint.sh
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export HOME=$tmp GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
fail() { echo "FAIL: $*" >&2; exit 1; }
mentions() {
	local role=$1 key
	shift
	for key in "$@"; do
		grep -Fq -- "\`$key" "$skills/maestro-$role"/*.md "$skills/maestro-$role"/references/*.md 2>/dev/null ||
			fail "$role needs $key"
	done
}
mentions working-principles 'Settings format' Project 'Needs owner' 'Accepted gap' 'Staging URL' 'Staging sign-in' 'Release branch' 'Merged by'
for role in planner software-engineer code-review qa-lead; do
	mentions "$role" 'Tests per change' 'Unit tests' 'Interaction tests' 'Screen proof' 'App in PR' 'E2E runs on' 'PR proof' Banned
done
for role in software-engineer code-review qa-lead; do
	mentions "$role" Check 'Uses storybook' 'E2E tests'
done
mentions qa-lead 'Merged by' 'RC checks' 'Release branch' 'Staging URL' 'Staging sign-in'
mentions code-review 'setting.sh check --file -'
mentions code-review 'Answer: no'
mentions planner '[unit]' '[wire]' '[screen]'
mentions tdd 'Tests per change'
mentions prove-complete 'Screen proof' 'App in PR'
mentions create-ticket 'Tests per change'
cd "$tmp"
git init -q --bare -b base remote
git init -q -b base repo
cd repo
git remote add origin "$tmp/remote"
mkdir .maestro
conf=.maestro/project.conf
cat >"$conf" <<'CONF'
Settings format: 2
Project: sample
Check: make lint
Check: make test
Tests per change: required
Unit tests: make unit
Interaction tests: make wire
Uses storybook: yes
Screen proof: embed the story report
App in PR: no
PR proof: test both paths through the front-end guard
PR proof: show the test fails with the change undone
E2E runs on: release
E2E tests: make smoke
Release branch: release/<date>
Staging URL: use the release record
Staging sign-in: use a test account
Merged by: outside
Needs owner: billing
Banned: calls to paid services
Banned: $(touch RAN)
Accepted gap: hosted CI
CONF
git add . && git commit -qm base && git push -q origin base
git switch -qc change
echo change >view.css
printf 'Settings format: 2\nTests per change: asked\nMerged by: qa\n' >"$conf"
git add . && git commit -qm change
head=$(git rev-parse HEAD)
bash "$reader" rules >"$tmp/rules"
git show "base:$conf" | diff -u - "$tmp/rules"
[[ $(bash "$reader" get Check) == $'make lint\nmake test' && ! -e RAN ]] || fail 'read repeated lines as data'
bad() {
	local rc=0
	printf '%b\n' "$1" | bash "$reader" check --file - >"$tmp/out" 2>"$tmp/err" || rc=$?
	[[ $rc == 9 && ! -s $tmp/out ]] && grep -qF "$2" "$tmp/err" || fail "expected settings error for $2"
}
bad 'Settings format: 1\nApp in PR: no' 'Settings format: 2'
for line in 'Tests per change: yes' 'App in PR: false' 'Uses storybook: true' 'E2E runs on: later' 'Merged by: outside if ./marker' 'Check: make; false' 'Project: bad name' 'Screen proof:' 'Merged by: qa\nMerged by: outside'; do
	bad "Settings format: 2\n$line" "${line%%:*}"
done
lint_body() {
	local rc=0
	printf '%s\n' "$2" >"$tmp/body"
	bash "$lint" --file "$tmp/body" --diff-from base >"$tmp/out" || rc=$?
	[[ $rc == "$1" ]] || { cat "$tmp/out"; fail "lint exit $rc, wanted $1"; }
}
report='[Story report](report.html)'
revert='Revert: revert the merge'
lint_body 0 "$report
Screenshots: at $head
$revert"
lint_body 1 "Screenshots: at $head
$revert"
lint_body 1 "$report
Screenshots: at $(git rev-parse base)
$revert"
lint_body 1 "$report
Screenshots: at $head"
lint_body 0 "No visible UI change
$revert"
git remote remove origin
git rm -q "$conf"
lint_body 0 "No visible UI change
$revert"
lint_body 1 "$report
Screenshots: at $head
$revert"

git init -q -b trunk "$tmp/source"
cd "$tmp/source"
echo 'Base branch: integration' >AGENTS.md
git add AGENTS.md
git commit -qm trunk
git branch integration
git clone -q --single-branch -b integration "$tmp/source" "$tmp/proposal"
git clone -q --single-branch "$tmp/source" "$tmp/narrow"
cd "$tmp/proposal"
mkdir .maestro
printf 'Settings format: 2\nScreen proof: story report\nTests per change: asked\n' >"$conf"
echo change >view.css
git add .
git commit -qm proposal
head=$(git rev-parse HEAD)
printf '%s\n' "$report" "Screenshots: at $head" "$revert" >"$tmp/body"
reject_report() {
	local rc=0
	bash "$lint" --file "$tmp/body" "$@" >"$tmp/out" || rc=$?
	[[ $rc == 1 ]] && grep -q '0 screenshots embedded' "$tmp/out" || fail "accepted proposed Screen proof on $mode head"
}
for mode in named detached; do
	[[ $mode == named ]] || git checkout -q --detach
	bash "$reader" rules >"$tmp/rules"
	[[ ! -s $tmp/rules ]] || fail "read proposed settings on $mode head"
	reject_report
	reject_report --diff-from origin/integration
done
echo 'ok: proposed settings cannot change proof on a named or detached head'

cd "$tmp/source"
git switch -q integration
(
	git clone -q "$tmp/source" "$tmp/review"
	cd "$tmp/review"
	git switch -qc change
	echo 'Parallel QA: yes' >AGENTS.md
	git commit -qam change
	mkdir "$tmp/bin"
	cat >"$tmp/bin/gh" <<'GH'
#!/usr/bin/env bash
case "$1 $2" in
"api user") echo me ;;
"api --paginate") echo '[]' ;;
"pr view")
	if [[ $* == *--jq* ]]; then git rev-parse HEAD
	else jq -n --arg h "$(git rev-parse HEAD)" '{headRefOid:$h,headRefName:"change",baseRefName:"integration",isCrossRepository:false,state:"OPEN"}'
	fi ;;
*) exit 1 ;;
esac
GH
	chmod +x "$tmp/bin/gh"
	export PATH=$tmp/bin:$PATH TMPDIR=$tmp MAESTRO_GH_MODE=graphql
	for caps in '8 1' '1 8'; do
		printf 'Parallel QA: no\nRound cap: %s\n' "${caps% *}" >"$tmp/source/AGENTS.md"
		printf -- '- `Round cap:` %s\n' "${caps#* }" >"$tmp/source/CLAUDE.md"
		git -C "$tmp/source" add AGENTS.md CLAUDE.md
		git -C "$tmp/source" commit -qm notes
		bash "$skills/maestro-code-review/scripts/review-prep.sh" 1 >"$tmp/out"
		grep -qx round_cap=1 "$tmp/out" || fail "wrong round cap for $caps"
	done
	echo 'ok: review uses the lower round cap in both file orders'
	rc=0
	bash "$skills/maestro-qa-lead/scripts/qa-gate.sh" 1 "$(git rev-parse HEAD)" no >"$tmp/out" || rc=$?
	[[ $rc == 3 ]] && grep -q '^qa_start=wait:' "$tmp/out" || fail 'checkout enabled parallel QA'
	echo 'ok: checkout notes cannot enable parallel QA without settings'
)
mkdir .maestro
for state in unfetched stale; do
	printf 'Settings format: 2\nTests per change: required\nBanned: %s\n' "$state" >"$conf"
	git add "$conf"
	git commit -qm "$state"
	git switch -q trunk
	(cd "$tmp/narrow" && bash "$reader" rules) >"$tmp/rules"
	git show "integration:$conf" | diff -u - "$tmp/rules" || fail "missed rules on $state integration branch"
	[[ $(cd "$tmp/narrow" && bash "$reader" get Banned) == "$state" ]] || fail "missed ban on $state integration branch"
	git switch -q integration
done
git switch -q trunk
git config uploadpack.hideRefs refs/heads/integration
rc=0
(cd "$tmp/narrow" && bash "$reader" rules) >"$tmp/rules" 2>"$tmp/err" || rc=$?
[[ $rc == 9 && ! -s $tmp/rules ]] || fail 'used stale settings after a failed fetch'
echo 'ok: project rules refresh the integration branch or refuse'
echo 'ok: project rules'
