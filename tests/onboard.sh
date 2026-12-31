#!/usr/bin/env bash
set -eu
wp=$(cd "$(dirname "$0")/../skills/maestro-working-principles" && pwd -P)
s=$(mktemp -d)
trap 'rm -rf "$s"' EXIT
export HOME=$s GIT_CONFIG_NOSYSTEM=1
mkdir "$s/bin"
export PATH="$s/bin:$PATH"
cat >"$s/bin/gh" <<'GH'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$HOME/calls"
[ "$#" = 4 ] || { touch "$HOME/unexpected"; exit 1; }
case "$*" in
'api --method GET repos/{owner}/{repo}') echo '{"default_branch":"trunk"}' ;;
'api --method GET repos/{owner}/{repo}/branches/'*)
	case $(cat "$HOME/mode") in
	denied) echo 'HTTP 403' >&2; exit 1 ;;
	base) if [ "${4##*/}" = trunk ]; then echo '{"protected":true}'; else echo '{"protected":false}'; fi ;;
	missing) echo '{"protected":false}' ;;
	*) echo '{"protected":true}' ;;
	esac ;;
*) touch "$HOME/unexpected"; exit 1 ;;
esac
GH
chmod +x "$s/bin/gh"
echo missing >"$s/mode"
git init -q -b trunk "$s/source"
cd "$s/source"
git -c user.name=t -c user.email=t@t commit -q --allow-empty -m start
git branch team/base
git clone -q . "$s/project"
cd "$s/project"
conf=.maestro/project.conf
mkdir .maestro
fail() { echo "FAIL $*"; cat "$s/out" "$s/err"; exit 1; }
check_template_base() {
	local base
	base=$(bash "$wp/scripts/setting.sh" get --file "$1" 'Base branch') || fail 'invalid template base'
	if [ -n "$base" ] && grep '^Banned:' "$1" | grep -Fq "PRs targeting $base "; then
		fail 'template bans PRs into its own base'
	fi
}
run() {
	local want=$1 rc=0
	shift
	bash "$wp/scripts/onboard-check.sh" "$@" >"$s/out" 2>"$s/err" || rc=$?
	[ "$rc" = "$want" ] || fail "exit $rc, want $want"
	[ ! -e "$s/unexpected" ] || fail "unexpected gh call"
	if [ "$rc" = 0 ] && [ "${1-}" = --template ]; then check_template_base "$s/out"; fi
}
has() { grep -qF -- "$1" "$s/out" || fail "missing $1"; }
lacks() { if grep -qF -- "$1" "$s/out"; then fail "unexpected $1"; fi; }
check_file() { bash "$wp/scripts/setting.sh" check --file "$conf" >/dev/null || fail "invalid settings"; }
run 2 --other
run 1
for gap in 'project settings' 'settings on base' Project Check 'Merged by' 'hosted CI' tests staging 'protected trunk' 'agent notes'; do
	has "missing: $gap"
done
for line in '### Ticket: ' 'Goal: ' '1. ' '2. ' 'Not handled: ' 'Areas: ' 'Fields: '; do
	[ "$(grep -c "^$line" "$s/out")" = 10 ] || fail "drafts: $line"
done
[ ! -e "$conf" ] || fail 'wrote settings'
git remote set-url origin "$s/unavailable"
run 0 --template
has 'Base branch: trunk'
git remote set-url origin "$s/source"
git -C "$s/source" switch -qc main
run 0 --template
has 'Base branch: development'
has 'PRs targeting main'
sed 's/^Base branch: development$/Base branch: main/' "$s/out" >"$conf"
run 1
has 'missing: base branch'
has 'the project bans PRs into main'
has 'missing: settings on base'
rm "$conf"
echo 'ok: a ban on PRs into the selected base blocks onboarding'
git -C "$s/source" switch -q trunk
run 0 --template
has 'Base branch: trunk'
lacks 'Unit tests:'
cp "$s/out" "$conf"
check_file
mkdir "$s/source/.maestro"
cp "$conf" "$s/source/$conf"
commit_source() {
	git -C "$s/source" add -A
	git -C "$s/source" -c user.name=t -c user.email=t@t commit -qm update
	git fetch -q origin
}
commit_source
run 1
has 'ok: settings on base'
for gap in Project Check 'Merged by'; do has "missing: $gap"; done
echo 'ok: missing project id, check command and merge rule each get a draft'
rules() { bash "$wp/scripts/setting.sh" rules >"$s/out" 2>"$s/err" || fail 'read trusted settings'; }
rules
for part in 'Tests per change: required' '[unit]' '[wire]' '[screen]' 'fails' 'front-end guards' 'double press' 'stale replies' 'paid API' 'main'; do
	has "$part"
done
[ "$(git ls-tree -r --name-only origin/trunk)" = "$conf" ] || fail 'neutral fixture'
echo 'ok: settings alone carry required tests, proof and the paid API ban'

cp "$wp/references/release.conf" "$conf"
check_file
check_template_base "$conf"
grep -qx 'Base branch: development' "$conf"
grep -qx 'Project: bltz' "$conf"
echo 'ok: templates never ban PRs into their own base'
grep -qx 'Check: pnpm check:fast' "$conf"
if grep -q '^Check: pnpm check ' "$conf"; then fail 'conditional check in command list'; fi
grep -q '^Banned: .*main' "$conf"
grep -q '^Staging sign-in: .*email.*password.*never Google' "$conf"
grep -q '^App in PR: no' "$conf"
grep -q '^E2E runs on: release' "$conf"
echo denied >"$s/mode"
run 1
has 'accepted: hosted CI'
has 'accepted: protected development'
has 'ok: Project'
has 'ok: Check'
has 'missing: Merged by'
has 'fleet marker'
echo 'ok: release settings identify the project, accept development protection and flag the fleet marker placeholder'
sed '/^Accepted gap: protected development$/d' "$conf" >"$s/local"
mv "$s/local" "$conf"
run 1
has 'unknown: protected development'
has 'unknown: protected trunk'
has 'missing: staging'
has 'accepted: same notes on default and base'
echo 'ok: example parses and a denied protection read stays unknown'
sed 's/^Base branch: development$/Base branch: trunk/' "$conf" >"$s/source/$conf"
commit_source
rules
for part in 'App in PR: no' 'Tests per change: required' 'E2E runs on: release' 'Merged by: outside if' '[wire]' 'pnpm ui:shots' 'never Google' 'paid API' 'new runtime dependencies'; do
	has "$part"
done

cat > AGENTS.md <<'NOTES'
Base branch: team/base
Board: local
Start the app: make start
Sandbox env: none
Production data: none
Sensitive paths: auth
Critical flows: sign in
NOTES
rm "$conf"
echo '{"scripts":{"test":"touch unexpected","check":"check"}}' >package.json
touch pnpm-lock.yaml
run 0 --template
has 'Base branch: team/base'
has 'Unit tests: pnpm test'
has 'Check: pnpm run check'
cp "$s/out" "$conf"
cat >>"$conf" <<'RULES'
Project: sample
Merged by: qa
Staging URL: ask the owner
Staging sign-in: password
RULES
run 1
has 'missing: tests'
has 'missing: staging'
has 'unknown: protected team/base'
grep -q 'branches/team%2Fbase$' "$s/calls"
touch feature.test.ts
mkdir -p .github/workflows
printf 'on: push\n# pull_request:\n' >.github/workflows/check.yml
run 1
has 'missing: hosted CI'
has 'ok: tests'
cat >.github/workflows/check.yml <<'WORKFLOW'
on:
  workflow_dispatch:
    inputs:
      pull_request:
        type: string
WORKFLOW
run 1
has 'missing: hosted CI'
for events in ' {workflow_dispatch: {inputs: {pull_request: {type: string}}}}' '\n  push:\n    branches: [pull_request]' ' pull_request_target'; do
	printf 'on:%b\n' "$events" >.github/workflows/check.yml
	run 1
	has 'missing: hosted CI'
done
for events in ' pull_request' '\n  - push\n  - pull_request' '\n  push:\n    branches: [trunk]\n  pull_request:' ' {push: {}, pull_request: {}}'; do
	printf 'on:%b\n' "$events" >.github/workflows/check.yml
	run 1
	has 'ok: hosted CI'
done
echo 'ok: only direct workflow events count as PR triggers'
printf 'on: [push, pull_request]\n' >.github/workflows/check.yml
run 1
has 'ok: hosted CI'
sed "s|ask the owner|https://$(git rev-parse --short HEAD)|" "$conf" >"$s/changed"
mv "$s/changed" "$conf"
printf 'on:\n  pull_request:\n' >.github/workflows/check.yml
echo ok >"$s/mode"
cp AGENTS.md "$s/source/"
cp "$conf" "$s/source/$conf"
git -C "$s/source" add AGENTS.md "$conf"
git -C "$s/source" -c user.name=t -c user.email=t@t commit -qm notes
run 1
has 'unknown: same notes on default and base'
git fetch -q origin
run 1
has 'missing: same notes on default and base'
echo 'Accepted gap: same notes on default and base' >>"$conf"
git -C "$s/source" switch -q team/base
mkdir -p "$s/source/.maestro"
cp "$conf" "$s/source/$conf"
commit_source
git -C "$s/source" switch -q trunk
run 0
has 'accepted: same notes on default and base'
lacks '### Ticket:'
cp "$conf" "$s/source/$conf"
commit_source
git -C "$s/source" branch -f team/base HEAD
git fetch -q origin
run 0
for item in 'project settings' 'hosted CI' tests staging 'protected team/base' 'protected trunk' 'agent notes' 'same notes on default and base'; do
	has "ok: $item"
done
echo 'ok: detected commands, test files, CI, staging, notes and both branches'
sed '/^Base branch:/d; /^Accepted gap:/d' "$conf" >"$s/local"
mv "$s/local" "$conf"
sed '/^Base branch:/d' AGENTS.md >"$s/local"
mv "$s/local" AGENTS.md
cp AGENTS.md "$s/source/"
printf 'Base branch: team/base\n' >"$s/source/$conf"
commit_source
echo base >"$s/mode"
run 1
has 'ok: protected trunk'
has 'missing: protected team/base'
has 'missing: same notes on default and base'
run 0 --template
has 'Base branch: team/base'
rm "$s/source/$conf"
echo 'Base branch: team/base' >"$s/source/CLAUDE.md"
git -C "$s/source" add -A
git -C "$s/source" -c user.name=t -c user.email=t@t commit -qm 'name base in notes'
run 1
has 'unknown: same notes on default and base'
git fetch -q origin
run 1
has 'missing: protected team/base'
has 'missing: same notes on default and base'
git -C "$s/source" branch -f team/base HEAD
git fetch -q origin
echo 'ok: the remote default alone can name the base for checks and templates'
echo 'Accepted gap: protected trunk' >>"$conf"
echo denied >"$s/mode"
run 1
has 'accepted: protected trunk'
has 'unknown: protected team/base'
echo 'Typo: do not echo this' >>"$conf"
run 1
has 'missing: project settings'
lacks 'accepted:'
lacks 'do not echo this'
rm "$conf"
run 1
has 'ok: tests'
rm feature.test.ts
run 1
has 'missing: tests'
[ ! -e unexpected ] || fail 'executed a command'
cat >"$conf" <<'RULES'
Settings format: 2
Project: sample
Check: make check
Merged by: outside
Accepted gap: hosted CI
Accepted gap: tests
Accepted gap: staging
Accepted gap: agent notes
Accepted gap: protected team/base
Accepted gap: protected trunk
RULES
rm AGENTS.md .github/workflows/check.yml
echo 'Base branch: team/base' >>"$conf"
git -C "$s/source" switch -q team/base
mkdir -p "$s/source/.maestro"
cp "$conf" "$s/source/$conf"
commit_source
git -C "$s/source" switch -q trunk
run 0
for item in 'hosted CI' tests staging 'agent notes' 'protected team/base' 'protected trunk'; do
	has "accepted: $item"
done
lacks '### Ticket:'
echo 'ok: onboarding drafts gaps without running project commands or making network writes'

git init -q -b trunk "$s/labels"
cd "$s/labels"
git remote add origin .
mkdir .maestro
echo ok >"$s/mode"
cat >"$conf" <<'RULES'
Settings format: 2
Project: sample
Check: make check
Merged by: qa
Accepted gap: hosted CI
Accepted gap: tests
Accepted gap: staging
RULES
cat >AGENTS.md <<'NOTES'
Board: local
Start the app in a worktree: make start
Sensitive paths: auth
Critical flows: sign in
**Sandbox env**: none
**Production data**: none
- **Sandbox env:** none
- **Production data:** none
NOTES
git add AGENTS.md "$conf"
git -c user.name=t -c user.email=t@t commit -qm bold
rc=0
bash "$wp/scripts/sandbox-guard.sh" >"$s/out" 2>"$s/err" || rc=$?
[ "$rc" = 3 ] && grep -qx 'sandbox: undeclared' "$s/err" || fail 'guard accepted bold labels'
run 1
has 'missing: agent notes'
has 'Document Sandbox env, Production data.'
printf '%s\n' '- Sandbox env: none' '* Production data: none' >>AGENTS.md
git -c user.name=t -c user.email=t@t commit -qam bullets
bash "$wp/scripts/sandbox-guard.sh" >"$s/out" 2>"$s/err" || fail 'guard rejected bullets'
run 0
has 'ok: agent notes'
echo 'ok: start instructions allow context before the colon'
echo 'ok: onboarding and the sandbox guard reject bold labels and accept bullets'

git branch -m main
run 0 --template --owner-merges
has 'Base branch: main'
has 'Agent pushes to main'
has 'merges into main'
sed '/^Settings format:/d; /^Merged by:/d' "$conf" >>"$s/out"
mv "$s/out" "$conf"
git -c user.name=t -c user.email=t@t commit -qam 'leave merges to the owner'
run 0
has 'ok: base branch'
has 'ok: Merged by'
[ "$(bash "$wp/scripts/setting.sh" get 'Merged by')" = outside ] || fail 'QA can merge'
echo 'ok: the owner template allows PRs into main and leaves merges to the owner'

git init -q -b "team's-main" "$s/upstream"
git -C "$s/upstream" config uploadpack.allowFilter true
git -C "$s/upstream" -c user.name=t -c user.email=t@t commit -q --allow-empty -m initial
git clone -q --no-local --filter=blob:none "$s/upstream" "$s/partial"
cd "$s/partial"
mkdir .maestro
run 0 --template
cp "$s/out" "$conf"
check_file
[ "$(bash "$wp/scripts/setting.sh" get --file "$conf" 'Base branch')" = "team's-main" ] || fail 'branch name changed'
quoted='topic/"a`b'
git -C "$s/upstream" switch -qc "$quoted"
rm "$conf"
run 0 --template
cp "$s/out" "$conf"
check_file
[ "$(bash "$wp/scripts/setting.sh" get --file "$conf" 'Base branch')" = "$quoted" ] || fail 'quoted branch name changed'
echo 'ok: a template preserves an apostrophe in the branch name'
rm "$conf"

touch sample.test.ts
printf 'test := echo\ncheck ::= echo\n' >Makefile
run 0 --template
lacks 'Unit tests:'
lacks 'Check:'
run 1
has 'missing: tests'
printf 'test: check\n\t@echo test\ncheck::\n\t@echo check\n' >Makefile
run 0 --template
has 'Unit tests: make test'
has 'Check: make check'
echo 'ok: Makefile targets count and assignments do not'

printf '#!/bin/sh\ntouch "$HOME/monitor-ran"\n' >"$s/monitor"
chmod +x "$s/monitor"
git config core.fsmonitor "$s/monitor"
run 1
has 'ok: tests'
[ ! -e "$s/monitor-ran" ] || fail 'ran the filesystem monitor'
git config --unset core.fsmonitor
echo 'ok: test discovery leaves the filesystem monitor off'

git -C "$s/upstream" -c user.name=t -c user.email=t@t commit -q --allow-empty -m newer
objects=$(git count-objects -v)
run 1
has 'unknown: same notes on default and base'
[ "$(git count-objects -v)" = "$objects" ] || fail 'fetched the missing default tip'
echo 'Base branch: integration' >"$conf"
git -C "$s/upstream" branch integration
git -C "$s/upstream" switch -q "team's-main"
objects=$(git count-objects -v)
run 1
has 'unknown: same notes on default and base'
[ "$(git count-objects -v)" = "$objects" ] || fail 'fetched the missing base tip'
mkdir "$s/upstream/.maestro"
cp "$conf" "$s/upstream/$conf"
git -C "$s/upstream" add "$conf"
git -C "$s/upstream" -c user.name=t -c user.email=t@t commit -qm settings
for filter in tree:0 tree:1 blob:none; do
	git clone -q --no-local --filter="$filter" --no-checkout "$s/upstream" "$s/$filter"
	cd "$s/$filter"
	objects=$(git count-objects -v)
	run 1
	has 'unknown: same notes on default and base'
	[ "$(git count-objects -v)" = "$objects" ] || fail "fetched missing objects for $filter"
done
echo 'ok: missing commits, trees and blobs stay unknown without fetching'

echo 'Base branch: fallback' >"$s/upstream/AGENTS.md"
git -C "$s/upstream" add AGENTS.md
git -C "$s/upstream" -c user.name=t -c user.email=t@t commit -qm notes
git -C "$s/upstream" branch fallback
git clone -q --no-local --filter=blob:none --no-checkout "$s/upstream" "$s/incomplete"
cd "$s/incomplete"
git hash-object -w "$s/upstream/AGENTS.md" >/dev/null
mkdir .maestro
cat >"$conf" <<'RULES'
Settings format: 2
Accepted gap: hosted CI
Accepted gap: tests
Accepted gap: staging
Accepted gap: agent notes
RULES
echo ok >"$s/mode"
objects=$(git count-objects -v)
run 1
has 'unknown: protected base branch'
has 'unknown: same notes on default and base'
lacks 'protected fallback'
run 1 --template
lacks 'Base branch:'
[ "$(git count-objects -v)" = "$objects" ] || fail 'fetched missing settings'
echo 'ok: unreadable settings prevent a fallback to the base in the notes'

git init -q -b main "$s/remote"
git -C "$s/remote" -c user.name=t -c user.email=t@t commit -qm start --allow-empty
git -C "$s/remote" switch -qc development
mkdir "$s/remote/.maestro"
echo 'Base branch: development' >"$s/remote/$conf"
git -C "$s/remote" add "$conf"
git -C "$s/remote" -c user.name=t -c user.email=t@t commit -qm settings
git -C "$s/remote" switch -q main
git clone -q -b development "$s/remote" "$s/integration"
cd "$s/integration"
rc=0
bash "$wp/scripts/resolve-base.sh" >"$s/out" 2>"$s/resolver" || rc=$?
[ "$rc" = 9 ] || fail 'expected unconfirmed base'
run 1
has 'missing: base branch'
has 'missing: settings on base'
grep -Fxf "$s/resolver" "$s/err" >/dev/null || fail 'missing resolver error'
echo 'ok: onboarding reports the resolver error for a base named only on development'

git switch -qc feature origin/main
mkdir -p .maestro
printf 'Settings format: 2\nProject: sample\nCheck: make check\nMerged by: qa\n' >"$conf"
run 1
has 'missing: settings on base'
git add "$conf"
git -c user.name=t -c user.email=t@t commit -qm settings
run 1
has 'missing: settings on base'
echo 'ok: uncommitted and feature-only settings do not count as settings on base'

printf '%s\n' '{"scripts":{"test":"echo \\"Error: no test specified\\" && exit 1"}}' >package.json
touch sample.test.ts
run 0 --template
lacks 'Unit tests:'
run 1
has 'missing: tests'
echo 'ok: the npm placeholder does not count as a test command'

publish() {
	git add -A
	git -c user.name=t -c user.email=t@t commit -qm update --allow-empty
	git push -q origin "HEAD:refs/heads/$1"
	git fetch -q origin
}
git init -q --bare -b main "$s/checks.git"
git clone -q "$s/checks.git" "$s/checks" 2>/dev/null
cd "$s/checks"
git checkout -qB main
echo ok >"$s/mode"
settings='Settings format: 2\nProject: sample\nCheck: npm run check\nMerged by: qa\nBase branch: %s\n'
for gap in 'hosted CI' tests staging 'agent notes'; do settings="${settings}Accepted gap: $gap\n"; done
mkdir .maestro
printf "$settings" main >"$conf"
printf 'Base branch: main\n' >AGENTS.md
echo '{"scripts":{"check":"touch \"$HOME/check-ran\"","lint":"true"}}' >package.json
publish main
run 0
has 'ok: base branch'
has 'ok: Check'
lacks 'install on base'
run 0 --template
has 'Base branch: main'
lacks 'PRs targeting main'
printf 'Notes\n' >AGENTS.md
grep -v '^Base branch:' "$conf" >"$s/local"
mv "$s/local" "$conf"
run 0 --template
has 'Base branch: main'
publish main
run 0 --template
has 'Base branch: development'
has 'PRs targeting main'
echo 'ok: a template keeps a named main and replaces an inferred one'

printf "$settings" main >"$conf"
for check in 'npm run nope' 'pnpm run nope' 'npm run nope -- --fast'; do
	sed "s/^Check: .*/Check: $check/" "$conf" >"$s/local"
	cp "$s/local" "$conf"
	publish main
	run 1
	has 'missing: Check'
done
printf 'Check: npm run lint\n' >>"$conf"
publish main
run 1
has 'missing: Check'
for check in 'npm run lint' 'pnpm run check' 'npm --prefix app run nope'; do
	grep -v '^Check:' "$conf" >"$s/local"
	echo "Check: $check" >>"$s/local"
	cp "$s/local" "$conf"
	publish main
	run 0
	has 'ok: Check'
done
[ ! -e "$s/check-ran" ] || fail 'ran a check command'
echo 'ok: onboarding looks up npm scripts without running them'

for note in 'Merged by: nobody' '- **Merged by:** later'; do
	printf 'Merged by: outside\n%s\n' "$note" >CLAUDE.md
	publish main
	run 1
	has 'missing: Merged by'
	git rm -q --cached CLAUDE.md
	rm CLAUDE.md
	run 1
	has 'missing: Merged by'
	publish main
	run 0
	has 'ok: Merged by'
done
echo 'ok: an invalid merge rule in the notes blocks onboarding'

printf 'format 1\n' >.maestro/manifest
run 1
has 'missing: install on base'
publish main
run 0
has 'ok: install on base'
git rm -q --cached .maestro/manifest
printf 'home 1\n' >.maestro/manifest
echo manifest >.maestro/.gitignore
publish main
run 0
lacks 'install on base'
rm .maestro/manifest .maestro/.gitignore
mkdir "$s/checks/.maestro/skills"
cp -R "$wp" "$wp/../maestro-qa-lead" .maestro/skills/
echo skills >.maestro/.gitignore
publish main
rc=0
bash .maestro/skills/maestro-working-principles/scripts/onboard-check.sh >"$s/out" 2>"$s/err" || rc=$?
[ "$rc" = 1 ] || fail 'a repo install with no manifest passed'
has 'missing: install on base'
rm -rf .maestro/skills .maestro/.gitignore
echo 'ok: a repo install needs its manifest on the base and a home install does not'

printf 'Base branch: develop\n' >AGENTS.md
rm "$conf"
publish main
git checkout -qb develop
git push -q origin develop:staging
printf "$settings" staging >"$conf"
publish develop
run 1
has 'missing: base branch'
has 'Name develop as the base in every published settings file and agent note.'
printf "$settings" develop >"$conf"
publish develop
run 0
has 'ok: base branch'
printf 'Base branch: staging\n' >CLAUDE.md
publish develop
run 1
has 'missing: base branch'
git rm -q --cached CLAUDE.md
rm CLAUDE.md
printf 'Base branch: develop\nBase branch: staging\n' >AGENTS.md
rm "$conf"
publish main
publish develop
rc=0
bash "$wp/scripts/resolve-base.sh" --merge >/dev/null 2>&1 || rc=$?
[ "$rc" = 9 ] || fail 'merge accepted two bases in one file'
run 1
has 'missing: base branch'
printf "$settings" develop >"$conf"
printf 'Base branch: develop\nBase branch: develop\n' >AGENTS.md
publish develop
publish main
run 0
has 'ok: base branch'
echo 'ok: published settings and notes that name another base block onboarding'

git checkout -qB main
mkdir -p .maestro
printf "$settings" later >"$conf"
rm AGENTS.md
publish main
run 1
has 'missing: base branch'
has 'Create later and push it to origin.'
has 'missing: settings on base'
git push -q origin main:later
run 0
has 'ok: base branch'
echo 'ok: a base branch missing from the remote blocks onboarding'

root=$wp/../..
says() { grep -qF -- "$2" "$root/$1" || { echo "FAIL $1: missing $2"; exit 1; }; }
recall=skills/maestro-recall/SKILL.md
says $recall 'Check the repository before you read any exchange or ticket body.'
says $recall '`Project` id from [project settings](../maestro-working-principles/SKILL.md#project-settings)'
says $recall 'Skip a hit that names another repo or project, or that you can'"'"'t tie to this one.'
echo 'ok: recall checks the repository before it reads history'
for name in create-edit-skill sharpen technical-writing; do
	says "skills/maestro-$name/SKILL.md" 'Apply [project settings](../maestro-working-principles/SKILL.md#project-settings) to project work.'
done
echo 'ok: every writing skill loads project settings'
says INSTALL.md 'Create the base branch first if it does not exist, and publish it to `origin`.'
echo 'ok: setup publishes the work branch'
says INSTALL.md 'publish identical agent notes and `.maestro/project.conf` on the default branch'
echo 'ok: setup publishes identical settings for the first promotion'
