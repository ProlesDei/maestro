#!/usr/bin/env bash
set -euo pipefail
skills=$(cd "$(dirname "$0")/../skills" && pwd -P)
wp=$skills/maestro-working-principles/scripts
qa=$skills/maestro-qa-lead/scripts
tmp=$(mktemp -d)
tmp=$(cd "$tmp" && pwd -P)
trap 'rm -rf "$tmp"' EXIT
export HOME=$tmp GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t
export MAESTRO_GH_MODE=graphql
unset GH_REPO GH_HOST XDG_CONFIG_HOME TEST_OWNER
cd "$tmp"
expect() {
	local want=$1 rc=0
	shift
	"$@" >"$tmp/out" 2>"$tmp/err" || rc=$?
	[[ $rc == "$want" ]] || { echo "FAIL: expected exit $want, got $rc"; cat "$tmp/err"; exit 1; }
}
expect 9 bash "$wp/setting.sh" rules
expect 9 bash "$wp/setting.sh" get 'Merged by'
echo 'ok: settings refuse reads outside Git'

git init -q -b stable source
cd source
git commit -qm root --allow-empty
git branch dev
echo 'Base branch: dev' >AGENTS.md
git add AGENTS.md
git commit -qm production
stable=$(git rev-parse HEAD)
git checkout -q dev
mkdir .maestro
conf=.maestro/project.conf
printf 'Settings format: 2\nMerged by: outside\nSandbox env: APP_DATA\nProduction data: none\n' >"$conf"
git add "$conf"
git commit -qm rules
dev=$(git rev-parse HEAD)
git checkout -q stable
git clone -q . ../work
cd ../work
mkdir "$tmp/bin"
export REAL_GIT
REAL_GIT="$(command -v git)"
cat >"$tmp/bin/git" <<'GIT'
#!/usr/bin/env bash
if [[ $1 == ls-remote && $2 == --symref && -n ${NO_DEFAULT-} ]]; then exit 1; fi
if [[ $1 == ls-remote && ${*: -1} == refs/heads/dev && -n ${STALE-} ]]; then
	printf '%s\t%s\n' "$STALE" "${*: -1}"
	exit 0
fi
if [[ $1 == fetch && -f $HOME/retries ]]; then
	n=$(cat "$HOME/retries")
	if ((n > 0)); then echo "$((n-1))" >"$HOME/retries"; exit 1; fi
fi
if [[ $1 == remote && $2 == get-url && -n ${FORGE-} ]]; then
	printf 'https://%s/%s/%s.git\n' "$FORGE" "${TEST_OWNER:-team}" "$3"
	exit 0
fi
exec "$REAL_GIT" "$@"
GIT
cat >"$tmp/bin/gh" <<'GH'
#!/usr/bin/env bash
touch "$HOME/called"
case "$1 $2" in
'pr merge') touch "$HOME/merged" ;;
'pr view')
	if [[ ${GH_REPO-} == team/unrelated ]]; then
		echo MERGED
	elif [[ -n ${FORGE-} ]]; then
		if [[ $GH_REPO == "team/$EXPECTED" && $GH_HOST == "$FORGE" ]]; then echo OPEN; else echo MERGED; fi
	else
		jq -n --arg base "$BASE" --arg head "$HEAD_SHA" '{state:"OPEN",baseRefName:$base,headRefOid:$head,isCrossRepository:false}'
	fi ;;
*) exit 1 ;;
esac
GH
chmod +x "$tmp/bin/"*
export PATH="$tmp/bin:$PATH" HEAD_SHA=$stable
BASE=stable expect 1 bash "$qa/merge-reviewed.sh" 21 "$stable" stable "$stable"
grep -q "isn't the project's base branch" "$tmp/err"
BASE=dev expect 8 bash "$qa/merge-reviewed.sh" 21 "$stable" dev "$dev"
grep -q 'Merged by: outside' "$tmp/err"
[[ ! -e $tmp/merged ]]
echo 'ok: QA refuses the wrong base and respects the outside merger on dev'
old=$(git rev-parse "$dev^")
BASE=dev STALE=$old expect 8 bash "$qa/merge-reviewed.sh" 21 "$stable" dev "$old"
grep -q 'Merged by: outside' "$tmp/err"
BASE=dev STALE=$old HEAD_SHA=$dev expect 3 bash "$qa/merge-reviewed.sh" 21 "$dev" dev "$old"
grep -Fq "$dev changes $conf" "$tmp/err"
[[ ! -e $tmp/merged ]]
echo 'ok: QA uses the resolved commit for merge rules and changed files'
expect 3 bash "$wp/sync-main.sh" dev
grep -q stable-only "$tmp/err"
[[ $(git rev-parse HEAD) == "$stable" ]]
echo 'ok: sync refuses commits unique to the remote default branch'

git -C ../source checkout -q dev
echo 'Round cap: 3' >>"../source/$conf"
git -C ../source commit -qam move
git -C ../source checkout -q stable
pids=()
for i in {1..12}; do
	bash "$wp/setting.sh" rules >"$tmp/$i" &
	pids+=("$!")
done
for pid in "${pids[@]}"; do wait "$pid"; done
for i in {1..12}; do grep -qx 'Round cap: 3' "$tmp/$i"; done
echo 5 >"$tmp/retries"
expect 0 bash "$wp/setting.sh" rules
grep -qx 'Round cap: 3' "$tmp/out"
echo 6 >"$tmp/retries"
expect 9 bash "$wp/setting.sh" rules
[[ ! -s $tmp/out ]]
echo 'ok: 12 concurrent readers see the new base and fetch retries stop after five'

export APP_DATA="$tmp/data"
expect 0 bash "$wp/sandbox-guard.sh"
mkdir -p "$tmp/.config/maestro"
printf '%s\n%s' "$tmp/other" "$tmp/data" >"$tmp/.config/maestro/production-data"
expect 1 bash "$wp/sandbox-guard.sh" -- touch "$tmp/ran"
[[ ! -e $tmp/ran ]]
if grep -Fq "$APP_DATA" "$tmp/err"; then exit 1; fi
grep -qx 'sandbox: refused' "$tmp/err"
echo 'ok: shared production entries block the command without exposing values'

printf ' \t \r\n \t%s\t \r\n%s ' "$tmp/data dir" "$tmp/data" >"$tmp/.config/maestro/production-data"
expect 1 bash "$wp/sandbox-guard.sh" -- touch "$tmp/ran"
APP_DATA="$tmp/data dir" expect 1 bash "$wp/sandbox-guard.sh" -- touch "$tmp/ran"
[[ ! -e $tmp/ran ]]
echo 'ok: shared entries ignore surrounding spaces and tabs and keep internal spaces'

rm -f "$tmp/called"
ev=.git/maestro/evidence/pr-21
mkdir -p "$ev"
touch -t 200001010000 "$ev"
prune=$skills/maestro-prune/scripts/prune-safe.sh
git branch maestro/T-1 "$dev"
git worktree add -q --detach "$tmp/qa-pr-21-run" "$dev"
git worktree add -q --detach "$tmp/review-pr-21-run" "$dev"
git worktree add -q -b maestro/T-2 "$tmp/unmerged" "$stable"
git push -q origin maestro/T-2
git_only() {
	expect 0 bash "$prune" --dry-run
	grep -Fxq "would_remove=branch maestro/T-1 $dev" "$tmp/out"
	grep -Fxq "kept=$tmp/qa-pr-21-run pr-open-or-unknown" "$tmp/out"
	grep -Fxq "kept=$tmp/review-pr-21-run pr-open-or-unknown" "$tmp/out"
	grep -Fxq "kept=$tmp/unmerged unmerged" "$tmp/out"
	grep -Fxq "kept=$tmp/work/.git/maestro/evidence unverified" "$tmp/out"
	expect 0 bash "$prune"
	grep -Fxq "removed=branch maestro/T-1 $dev" "$tmp/out"
	[[ ! -e $tmp/called && -d $ev && -d $tmp/qa-pr-21-run && -d $tmp/review-pr-21-run && -d $tmp/unmerged ]]
	git branch maestro/T-1 "$dev"
}
FORGE="gitlab.${tmp##*/}" MAESTRO_GH_MODE=auto git_only
FORGE="gitlab.${tmp##*/}" NO_DEFAULT=1 expect 1 bash "$prune" --dry-run
grep -Fq 'no trusted base branch' "$tmp/err"
[[ ! -e $tmp/called ]]
echo 'ok: GitLab prune removes merged branches and keeps PR worktrees and evidence without calling gh'
repo_conflict() {
	expect 10 bash "$@"
	grep -Fiq 'unset or fix GH_REPO' "$tmp/err"
	if grep -Eiq 'by hand|manual' "$tmp/err"; then exit 1; fi
	[[ ! -s $tmp/out && ! -e $tmp/called ]]
}
for mirror in "$tmp/source" "file://$tmp/source"; do
	git remote set-url origin "$mirror"
	GH_REPO=team/unrelated git_only
	GH_REPO=team/unrelated repo_conflict "$qa/merge-reviewed.sh" 21 "$stable" dev "$dev"
	[[ ! -e $tmp/called && -d $ev ]]
done
echo 'ok: local and file mirrors refuse GH_REPO before pruning or merging'

(
	printf '#!/bin/sh\nexec git upload-pack "$HOME/source"\n' >"$tmp/bin/local-upload"
	chmod +x "$tmp/bin/local-upload"
	export GIT_ALLOW_PROTOCOL=file:ssh GIT_SSH_COMMAND=local-upload GIT_SSH_VARIANT=simple
	path=mirror@github.com:team/unrelated.git
	mkdir -p "${path%/*}"
	ln -s "$tmp/source" "$path"
	mirror_refused() {
		GH_REPO=team/unrelated repo_conflict "$@"
		expect 10 bash "$@"
		[[ ! -s $tmp/out && ! -e $tmp/called ]]
	}
	for mirror in "$PWD/$path" "./$path" "file://$PWD/$path" "$path"; do
		git remote set-url origin "$mirror"
		mirror_refused "$qa/merge-reviewed.sh" 21 "$stable" dev "$dev"
		mirror_refused "$qa/merge-gate.sh" 21
		mirror_refused "$qa/qa-gate.sh" 21 "$stable" no
		mirror_refused "$wp/pr.sh" merge 21 --merge
		mirror_refused "$wp/on-github.sh" prune --repo --offline
		git_only
	done
)
git remote set-url origin "$tmp/source"
echo 'ok: local paths containing SSH syntax stop PR commands before gh and keep evidence'

git remote add upstream .
git_only
FORGE=$(printf %s "${tmp##*/}" | tr "[:upper:]" "[:lower:]")
export FORGE GH_HOST="$FORGE" EXPECTED=origin
(
	export TEST_OWNER=team/subgroup GH_REPO="$FORGE/team/subgroup/origin"
	repo_conflict "$qa/merge-reviewed.sh" 21 "$stable" dev "$dev"
	repo_conflict "$qa/merge-gate.sh" 21
	repo_conflict "$qa/qa-gate.sh" 21 "$stable" no
	repo_conflict "$wp/pr.sh" merge 21 --merge
	repo_conflict -c 'source "$1"; maestro_pr merge 21 --merge' _ "$wp/pr.sh"
)
echo 'ok: both merge scripts, the QA gate and the PR helper refuse matching nested GH_REPO paths with exit 10'
GH_REPO='' repo_conflict "$wp/pr.sh" merge 21 --merge
GH_REPO="$FORGE/team/origin" GH_HOST='' repo_conflict "$wp/on-github.sh" test --repo --offline
GH_REPO=team/upstream repo_conflict "$qa/merge-gate.sh" 21
GH_REPO=team/upstream repo_conflict "$qa/merge-reviewed.sh" 21 "$stable" dev "$dev"
GH_REPO=team/upstream repo_conflict "$wp/on-github.sh" test
GH_REPO=team/upstream repo_conflict "$wp/pr.sh" merge 21 --merge
GH_REPO=team/upstream repo_conflict -c 'source "$1"; maestro_pr merge 21 --merge' _ "$wp/pr.sh"
GH_REPO=team/upstream GH_HOST='' repo_conflict "$qa/merge-reviewed.sh" 21 "$stable" dev "$dev"
echo 'ok: GH_REPO conflicts stop QA and PR commands with exit 10 and no manual fallback'
GH_REPO=team/upstream git_only
[[ ! -e $tmp/called && -d $ev ]]
expect 0 bash "$prune"
[[ -e $tmp/called && -d $ev ]]
grep -Fxq "removed=branch maestro/T-1 $dev" "$tmp/out"
grep -q 'pr-OPEN' "$tmp/out"
git remote remove origin
EXPECTED=upstream GH_REPO=Team/Upstream expect 0 bash "$wp/pr.sh" view 21
grep -qx OPEN "$tmp/out"
echo 'ok: merges and pruning use the settings remote and reject a different GH_REPO'
