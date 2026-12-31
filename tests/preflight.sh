#!/usr/bin/env bash
set -eu
root=$(cd "$(dirname "$0")/.." && pwd -P)
scripts=$root/skills/maestro-working-principles/scripts
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export HOME=$tmp GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
unset GH_REPO GH_HOST AUTH REST GRAPHQL
mkdir "$tmp/bin"
for tool in bash git dirname sed tr awk sleep; do
	ln -s "$(command -v "$tool")" "$tmp/bin/$tool"
done

run() {
	status=0
	out=$(PATH="$tmp/bin" bash "$scripts/preflight.sh" 2>&1) || status=$?
	[[ $status == "$1" ]] || { echo "FAIL exit $status: $out"; exit 1; }
}
has() { [[ $out == *"$1"* ]] || { echo "FAIL missing $1: $out"; exit 1; }; }
lacks() { [[ $out != *"$1"* ]] || { echo "FAIL unexpected $1: $out"; exit 1; }; }

cd "$tmp"
run 1
has 'Git worktree'
git init -q repo
cd repo
git checkout -qb main
git commit -qm root --allow-empty
git init -q --bare -b main "$tmp/origin"
git remote add origin "$tmp/origin"
git push -q origin main
run 0
has "gh isn't installed"
has 'base=main'
has 'playwright-cli missing'
has 'Playwright/Chromium not found'
status=0
out=$(PATH="$tmp/bin" bash "$root/skills/maestro-designer/scripts/screens.sh" --shoot --out shots --widths 375 --run test index.html 2>&1) || status=$?
[[ $status == 4 ]]
has 'stop=no browser'
has 'playwright-cli'
has 'npm install -g @playwright/cli'

cat > "$tmp/bin/gh" <<'GH'
#!/bin/bash
echo private-output >&2
case "$1 $2" in
'auth status') exit "${AUTH:-0}" ;;
'api repos/{owner}/{repo}') exit "${REST:-0}" ;;
'api graphql') [[ $* == *query* ]] && exit "${GRAPHQL:-0}" ;;
esac
exit 1
GH
chmod +x "$tmp/bin/gh"
ln -s "$tmp/bin/bash" "$tmp/bin/chromium"
AUTH=1 run 0
has 'gh auth'
has 'Playwright/Chromium found'
lacks private-output
REST=1 run 0
has 'REST unavailable'
lacks 'GraphQL unavailable'
GRAPHQL=1 run 0
has 'GraphQL unavailable'
has 'REST fallback'
has 'PR'
REST=1 GRAPHQL=1 run 0
has 'REST unavailable'
has 'GraphQL unavailable'
lacks 'REST fallback'
rm "$tmp/bin/chromium"
mkdir -p node_modules/playwright
run 0
has 'Playwright/Chromium found'
rmdir node_modules/playwright node_modules
ln -s "$tmp/bin/bash" "$tmp/bin/playwright-cli"
touch package.json
run 0
has node_modules
has 'install command'
lacks 'playwright-cli missing'
mkdir node_modules
run 0
lacks 'warning'
rm package.json
echo 'ok: preflight worktree, gh auth, REST, GraphQL, browsers and dependencies'

echo '- Base branch: `dev`' > AGENTS.md
git add AGENTS.md
git commit -qm notes
git branch dev
git commit -qm main-only --allow-empty
git checkout -qb ticket
git commit -qm ticket --allow-empty
git push -q origin main dev
git update-ref -d refs/remotes/origin/main
before=$(git rev-parse HEAD)
run 0
has 'base=dev'
has 'main-only'
has 'git cherry-pick'
lacks rebase
[[ ! -e .git/FETCH_HEAD ]]
status=0
out=$(bash "$scripts/sync-main.sh" dev 2>&1) || status=$?
[[ $status == 3 && $(git rev-parse HEAD) == "$before" ]]
has 'main-only'
has 'git cherry-pick'
git checkout -qb clean dev
git commit -qm clean --allow-empty
git checkout -q dev
git commit -qm advance --allow-empty
git push -q origin dev
git checkout -q clean
run 0
has 'sync-main.sh dev'
lacks 'main-only'
out=$(bash "$scripts/sync-main.sh" dev)
has 'result=merged'
run 0
lacks warning
git checkout -q ticket
status=0
out=$(bash "$scripts/sync-main.sh" dev 2>&1) || status=$?
[[ $status == 3 && $(git rev-parse HEAD) == "$before" ]]
has 'main-only'
git -C "$tmp/origin" update-ref refs/heads/dev "$(git rev-parse main)"
git -C "$tmp/origin" config uploadpack.hideRefs refs/heads/dev
run 0
has "can't fetch origin/dev"
has 'base=dev'
lacks 'to read its settings'
lacks 'main-only'
lacks 'sync-main.sh'
git checkout -qb malformed dev
mkdir .maestro
echo 'Round cap: bad' >.maestro/project.conf
git add .maestro/project.conf
git commit -qm malformed
git update-ref refs/remotes/origin/dev HEAD
git checkout -q ticket
run 0
has 'bad value for Round cap'
has 'SETTINGS ERROR: fix .maestro/project.conf before QA or merge.'
has "can't fetch origin/dev"
lacks 'main-only'
git -C "$tmp/origin" config --unset uploadpack.hideRefs
run 0
has 'base=dev'
lacks 'SETTINGS ERROR'
lacks 'main-only'
lacks 'sync-main.sh'
[[ $(git rev-parse origin/dev) == "$(git rev-parse main)" ]]
echo 'ok: preflight fetches the promoted base or warns and skips ancestry'
git checkout -q clean
git branch other "$(git commit-tree -m unrelated 'HEAD^{tree}')"
git push -q origin other
git checkout -qb other-ticket other
out=$(bash "$scripts/sync-main.sh" other)
has 'result=up_to_date'
echo 'Base branch: absent' > AGENTS.md
git commit -qam absent
git push -q origin HEAD:refs/heads/notes
git -C "$tmp/origin" symbolic-ref HEAD refs/heads/notes
run 0
has 'git fetch origin absent'
echo 'Base branch: bad..ref' > AGENTS.md
git commit -qam invalid
git push -q origin HEAD:refs/heads/notes
run 0
has 'invalid branch'
echo 'ok: preflight base ancestry and sync-main refusal before merge'

git init -q --bare -b main "$tmp/fresh.git"
git init -q -b main "$tmp/fresh"
cd "$tmp/fresh"
git remote add origin "$tmp/fresh.git"
echo 'Base branch: dev' >AGENTS.md
git add AGENTS.md
git commit -qm notes
git push -q origin main main:dev
git commit -qm promotion --allow-empty
git push -q origin main
run 0
has 'main-only commits on this branch. Start a fresh branch with git checkout -b <new-branch>'
lacks 'cherry-pick'
git checkout -qb work origin/dev
git commit -qm work --allow-empty
run 0
lacks 'main-only'
echo 'ok: a fresh main starts from the work branch with no commits to cherry-pick'
mkdir .maestro
printf 'Settings format: 2\nProject: sample\n' >.maestro/project.conf
git checkout -q main
echo 'Base branch: development' >AGENTS.md
git add AGENTS.md .maestro
git commit -qm settings
git push -q origin main
run 0
has 'base=development'
has 'origin has no branch development; push it first'
lacks 'SETTINGS ERROR'
lacks 'to read .maestro/project.conf'
status=0
out=$(bash "$scripts/setting.sh" rules 2>&1) || status=$?
[[ $status == 9 ]]
has 'origin has no branch development; push it first'
git remote set-url origin "$tmp/fresh-gone.git"
out=$(bash -c 'source "$1" && fetch_tip development' _ "$scripts/resolve-base.sh" 2>&1) || true
has "can't fetch origin/development; run git fetch"
lacks 'has no branch'
echo 'ok: a missing work branch asks for a push, and a failed fetch does not'
