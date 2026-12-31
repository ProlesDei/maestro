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
expect 9 bash "$wp/setting.sh" check
[[ ! -s $tmp/out ]]
expect 9 bash "$wp/setting.sh" lines 'Merged by'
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
if [[ -n ${HIDDEN_HEAD-} && $* == 'repo view --json defaultBranchRef --jq .defaultBranchRef.name // empty' ]]; then
	echo "$HIDDEN_HEAD"
	exit 0
fi
if [[ -n ${REPORT-} ]]; then
	[[ ${GH_REPO-} == team/origin && ${GH_HOST-} == "$FORGE" ]] || { touch "$HOME/wrong"; exit 1; }
	case "$*" in
	'api user --jq .login') echo reviewer ;;
	'api --method GET --paginate repos/{owner}/{repo}/issues/comments '*) echo '[]' ;;
	'api --method GET repos/{owner}/{repo}/branches/'*) echo '{"protected":true}' ;;
	*) exit 1 ;;
	esac
	exit 0
fi
if [[ -n ${HELPER-} ]]; then
	[[ ${GH_REPO-} == team/origin && ${GH_HOST-} == "$FORGE" ]] || { touch "$HOME/wrong"; exit 1; }
	case "$*" in
	'pr edit 21 --body -Release 2/3' | 'pr create --fill --title -Release 2/3') [[ $# == 5 && $5 == '-Release 2/3' ]] || exit 1; echo preserved ;;
	'pr create -f --title -Release 2/3' | 'pr create --fill-first --title -Release 2/3' | 'pr create --fill-verbose --title -Release 2/3')
		[[ $# == 5 && $3 == "$FILL" && $5 == '-Release 2/3' ]] || exit 1; echo preserved ;;
	'pr create --dry-run --title -Release 2/3' | 'pr create --no-maintainer-edit --title -Release 2/3' | 'pr create -df --title -Release 2/3')
		[[ $# == 5 && $3 == "$OPTION" && $5 == '-Release 2/3' ]] || exit 1; echo preserved ;;
	'pr create -BRelease --title Update') [[ $# == 5 && $3 == -BRelease ]] || exit 1; echo preserved ;;
	'pr create --base main --head topic --title -Release 2/3 --body-file body') [[ $8 == '-Release 2/3' ]] || exit 1; echo created ;;
	'api -X POST repos/{owner}/{repo}/pulls -f base=main -f head=topic -f title=-Release 2/3 -F body=@body -F draft=false') [[ ${10} == 'title=-Release 2/3' ]] || exit 1; echo '{"html_url":"created"}' ;;
	'pr create --base dev --head topic --title -Release notes --body-file body') echo created ;;
	'api -X POST repos/{owner}/{repo}/pulls -f base=dev -f head=topic -f title=-Release notes -F body=@body -F draft=false') echo '{"html_url":"created"}' ;;
	'pr edit 21 -m'*)
		[[ $# == 6 && $4 == "$MILESTONE" && $5 == "$TEXT_FLAG" && $6 == "$LINK" ]] || exit 1
		echo edited ;;
	'pr edit 21 '*)
		[[ $# == 7 && ( $4 == --body || $4 == -b ) && $5 == "$LINK" &&
			( $6 == --title || $6 == -t ) && $7 == "$LINK" ]] || exit 1
		echo edited ;;
	'pr view 21 '*) jq -n --arg base "$BASE" --arg head "$HEAD_SHA" '{state:"OPEN",baseRefName:$base,headRefOid:$head,isCrossRepository:false}' ;;
	'api repos/{owner}/{repo}/pulls/21') jq -n --arg base "$BASE" --arg head "$HEAD_SHA" '{state:"open",base:{ref:$base,repo:{id:1}},head:{sha:$head,repo:{id:1}}}' ;;
	'pr create --fill --no-maintainer-edit --title -Release' | 'pr create --fill --dry-run' | \
	"pr close 1 --comment https://$FORGE/team/other/pull/2 replaces this" | 'pr list --search https://example.com')
		[[ $# == "$COUNT" ]] || exit 1; echo preserved ;;
	'pr merge 21 --disable-auto') echo disabled ;;
	'pr merge 21 '* | 'api -X PUT repos/{owner}/{repo}/pulls/21/merge '*) touch "$HOME/merged"; echo '{"merged":true}' ;;
	*) exit 1 ;;
	esac
	exit 0
fi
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
(
	cd "$tmp"
	expect 10 bash "$wp/pr.sh" view "https://${tmp##*/}/team/other/pull/21"
	expect 10 bash -c 'source "$1"; maestro_pr merge 21 --merge' _ "$wp/pr.sh"
	git init -q --bare bare
	cd bare
	expect 9 bash "$wp/setting.sh" check
	expect 9 bash "$wp/setting.sh" lines 'Merged by'
	expect 10 bash "$wp/pr.sh" view 21
	[[ ! -e $tmp/called ]]
)
echo 'ok: settings and PR commands require a worktree'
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
NO_DEFAULT=1 HIDDEN_HEAD=stable expect 3 bash "$wp/sync-main.sh" dev
grep -q stable-only "$tmp/err"
echo 'ok: sync still checks default-only commits when Git hides HEAD'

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

(
	export APP_DATA="$tmp/safe" entry="$tmp/safe" name=original val=original k=original hit=original
	printf 'Sandbox env: entry name val k hit\nProduction data: none\n' >"$tmp/notes"
	expect 0 bash "$wp/sandbox-guard.sh" --notes "$tmp/notes" -- bash -c '
		[[ $entry == "$APP_DATA" && $name == original && $val == original && $k == original && $hit == original ]]
	'
	expect 0 bash "$wp/sandbox-guard.sh" APP_DATA entry -- bash -c '[[ $entry == "$APP_DATA" ]]'
	entry="$tmp/data" expect 1 bash "$wp/sandbox-guard.sh" APP_DATA entry -- touch "$tmp/ran"
	grep -q 'refused entry: matches Production data entry' "$tmp/err"
	[[ ! -e $tmp/ran ]]
)
echo 'ok: sandbox validation preserves child variables and checks the original entry in any position'

(
	account=$tmp/account
	mkdir -p "$account/.config/maestro" "$tmp/passwd" "$tmp/fresh"
	printf '#!/bin/sh\necho "t:x:1:1::%s:/bin/sh"\n' "$account" >"$tmp/passwd/getent"
	chmod +x "$tmp/passwd/getent"
	printf '%s\n' "$tmp/listed" >"$account/.config/maestro/production-data"
	printf 'Sandbox env: HOME APP_DATA\nProduction data: ~/live\n' >"$tmp/notes"
	export PATH="$tmp/passwd:$PATH" HOME="$tmp/fresh"
	for path in "$tmp/listed/db" "$account/live/db"; do
		APP_DATA=$path expect 1 bash "$wp/sandbox-guard.sh" --notes "$tmp/notes" -- touch "$tmp/ran"
		grep -q 'refused APP_DATA: matches Production data entry' "$tmp/err"
		[[ ! -e $tmp/ran ]]
	done
	APP_DATA="$HOME/live" expect 0 bash "$wp/sandbox-guard.sh" --notes "$tmp/notes"
)
echo 'ok: a temp HOME hides neither the account list nor ~ production entries'

for dir in "$tmp/.config/maestro" "$tmp/.config"; do
	chmod 000 "$dir"
	rc=0
	bash "$wp/sandbox-guard.sh" -- touch "$tmp/ran" >"$tmp/out" 2>"$tmp/err" || rc=$?
	chmod 700 "$dir"
	[[ $rc == 1 && ! -e $tmp/ran ]]
	grep -qx 'sandbox: refused' "$tmp/err"
done
echo 'ok: inaccessible production list directories stop commands'

printf 'original\n' >live.db
ln live.db test.db
printf '%s\n' "$PWD/live.db" >"$tmp/.config/maestro/production-data"
APP_DATA="$PWD/test.db" expect 1 bash "$wp/sandbox-guard.sh" -- bash -c 'echo changed >"$APP_DATA"'
grep -qx 'sandbox: refused' "$tmp/err"
grep -qx original live.db
cp live.db separate.db
APP_DATA="$PWD/separate.db" expect 0 bash "$wp/sandbox-guard.sh"
echo 'ok: a hard link to a listed production file is refused and a separate copy is allowed'
mkdir -p 'other data/nested'
printf 'protected\n' >'other data/nested/live.db'
ln 'other data/nested/live.db' linked.db
printf '%s\n' "$PWD/other data" >"$tmp/.config/maestro/production-data"
APP_DATA="$PWD/linked.db" expect 1 bash "$wp/sandbox-guard.sh" -- bash -c 'echo changed >"$APP_DATA"'
grep -qx 'sandbox: refused' "$tmp/err"
grep -qx protected 'other data/nested/live.db'
APP_DATA="$PWD/test.db" expect 0 bash "$wp/sandbox-guard.sh"
echo 'ok: hard links into a listed directory are refused and unrelated links are allowed'
mkdir -p 'sandbox data/nested'
ln 'other data/nested/live.db' 'sandbox data/nested/test.db'
APP_DATA="$PWD/sandbox data" expect 1 bash "$wp/sandbox-guard.sh" -- bash -c 'echo changed >"$APP_DATA/nested/test.db"'
grep -qx 'sandbox: refused' "$tmp/err"
grep -qx protected 'other data/nested/live.db'
rm 'sandbox data/nested/test.db'
ln separate.db 'sandbox data/nested/test.db'
APP_DATA="$PWD/sandbox data" expect 0 bash "$wp/sandbox-guard.sh"
echo 'ok: a sandbox directory cannot contain a hard link into a listed production directory'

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
	git remote set-url --push origin "https://${tmp##*/}/team/unrelated.git"
	MAESTRO_GH_MODE=auto expect 10 bash "$wp/pr.sh" merge 21 --merge
	expect 10 bash "$qa/merge-reviewed.sh" 21 "$stable" dev "$dev"
	[[ ! -e $tmp/called && ! -e $tmp/merged ]]
	git config --unset-all remote.origin.pushurl
done
echo 'ok: local and file mirrors refuse GH_REPO before pruning or merging'
echo 'ok: local fetch and different push URLs stop merges before gh'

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
git remote rename origin central
ambiguous() {
	expect 10 bash "$@"
	grep -q 'multiple remotes' "$tmp/err"
	if grep -Eiq 'by hand|manual' "$tmp/err"; then exit 1; fi
	[[ ! -e $tmp/called ]]
}
ambiguous "$qa/merge-reviewed.sh" 21 "$stable" dev "$dev"
ambiguous "$qa/merge-gate.sh" 21
ambiguous "$qa/qa-gate.sh" 21 "$stable" no
ambiguous "$wp/pr.sh" merge 21 --merge
git remote rename central origin
echo 'ok: ambiguous remotes stop both merge scripts, QA and the PR helper without a manual fallback'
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
rm -f "$tmp/called"
report=$skills/maestro-code-review/scripts/repeat-findings.sh
for script in "$report" "$wp/onboard-check.sh"; do
	GH_REPO=team/upstream repo_conflict "$script"
done
REPORT=1 expect 0 bash "$report"
grep -qx 'No recurring blocker findings.' "$tmp/out"
[[ -e $tmp/called && ! -e $tmp/wrong ]]
rm "$tmp/called"
REPORT=1 expect 1 bash "$wp/onboard-check.sh"
grep -q 'ok.*protected dev' "$tmp/out"
[[ -e $tmp/called && ! -e $tmp/wrong ]]
rm "$tmp/called"
echo 'ok: both reports pin the settings remote and reject a conflicting GH_REPO before gh'
(
	export HELPER=1 BASE=dev
	for mode in graphql rest; do
		export MAESTRO_GH_MODE=$mode
		for op in view merge; do
			expect 10 bash "$wp/pr.sh" "$op" "https://$FORGE/team/other/pull/21" --merge
			expect 10 bash "$wp/pr.sh" "$op" 21 -R team/other
			expect 10 bash "$wp/pr.sh" "$op" 21 --repo=team/other
			expect 10 bash "$wp/pr.sh" "$op" 21 -Rteam/other
		done
		expect 10 bash "$wp/pr.sh" --repo team/other merge 21
		FORGE=github.com expect 10 bash "$wp/pr.sh" edit -B -b https://github.com/team/other/pull/21 -B main
		expect 10 bash "$wp/pr.sh" edit -b -B "https://$FORGE/team/other/pull/21" -b text
		expect 10 bash "$wp/pr.sh" edit -B -B -b -b "https://$FORGE/team/other/pull/21"
		expect 10 bash "$wp/pr.sh" edit --add-assignee -b "https://$FORGE/team/other/pull/21" -B main
		[[ ! -e $tmp/called ]]
		expect 0 bash "$wp/pr.sh" create --base main --head topic --title '-Release 2/3' --body-file body
		grep -qx created "$tmp/out"
		expect 0 bash "$wp/pr.sh" create --base dev --head topic --title '-Release notes' --body-file body
		grep -qx created "$tmp/out"
		rm "$tmp/called"
		expect 10 bash "$wp/pr.sh" create --title '-Release notes' -R team/other
		[[ ! -e $tmp/called ]]
		BASE=stable expect 1 bash "$wp/pr.sh" merge 21 --merge --match-head-commit "$stable"
		grep -q 'targeting dev' "$tmp/err"
		expect 8 bash "$wp/pr.sh" merge "https://$FORGE/team/origin/pull/21" --merge --match-head-commit "$stable"
		grep -q 'Merged by: outside' "$tmp/err"
		expect 8 bash -c 'source "$1"; maestro_pr merge 21 --merge' _ "$wp/pr.sh"
		[[ ! -e $tmp/merged && ! -e $tmp/wrong ]]
		rm "$tmp/called"
	done
	echo 'ok: GraphQL and REST pass through a title starting with -R and containing a slash'
	export MAESTRO_GH_MODE=graphql LINK="https://$FORGE/team/other/pull/21"
	expect 0 bash "$wp/pr.sh" edit 21 --body '-Release 2/3'
	grep -qx preserved "$tmp/out"
	expect 0 bash "$wp/pr.sh" create --fill --title '-Release 2/3'
	grep -qx preserved "$tmp/out"
	rm "$tmp/called"
	expect 10 bash "$wp/pr.sh" edit 21 --body '-Release 2/3' -R team/other
	expect 10 bash "$wp/pr.sh" create --fill --title '-Release 2/3' --repo=team/other
	[[ ! -e $tmp/called ]]
	echo 'ok: dash-prefixed bodies and titles after --fill pass unchanged without hiding overrides'
	for fill in -f --fill-first --fill-verbose; do
		FILL=$fill expect 0 bash "$wp/pr.sh" create "$fill" --title '-Release 2/3'
		grep -qx preserved "$tmp/out"
		rm "$tmp/called"
		expect 10 bash "$wp/pr.sh" create "$fill" --title '-Release 2/3' -R team/other
		[[ ! -e $tmp/called ]]
	done
	echo 'ok: -f, --fill-first and --fill-verbose preserve dash-prefixed titles and still reject overrides'
	for option in --dry-run --no-maintainer-edit -df; do
		OPTION=$option expect 0 bash "$wp/pr.sh" create "$option" --title '-Release 2/3'
		grep -qx preserved "$tmp/out"
	done
	expect 0 bash "$wp/pr.sh" create -BRelease --title Update
	grep -qx preserved "$tmp/out"
	rm "$tmp/called"
	expect 10 bash "$wp/pr.sh" create -dfRteam/other --title Update
	expect 10 bash "$wp/pr.sh" create -BRelease --title Update -R team/other
	[[ ! -e $tmp/called ]]
	echo 'ok: create preserves dash-prefixed titles and attached bases while rejecting bundled repo overrides'
	COUNT=6 expect 0 bash "$wp/pr.sh" create --fill --no-maintainer-edit --title -Release
	COUNT=4 expect 0 bash "$wp/pr.sh" create --fill --dry-run
	COUNT=5 expect 0 bash "$wp/pr.sh" close 1 --comment "https://$FORGE/team/other/pull/2 replaces this"
	COUNT=4 expect 0 bash "$wp/pr.sh" list --search https://example.com
	grep -qx preserved "$tmp/out"
	rm "$tmp/called"
	expect 10 bash "$wp/pr.sh" close --comment "$LINK" "$LINK"
	expect 10 bash "$wp/pr.sh" close 1 --comment "$LINK" -dR team/other
	expect 10 bash "$wp/pr.sh" list --search https://example.com --repo team/other
	expect 10 bash "$wp/pr.sh" list --unknown --search --repo=team/other
	expect 10 bash "$wp/pr.sh" list -xvalue -R team/other
	[[ ! -e $tmp/called ]]
	echo 'ok: flags consume their values, free text can hold a URL and overrides are still refused'
	expect 0 bash "$wp/pr.sh" merge 21 --disable-auto
	grep -qx disabled "$tmp/out"
	expect 8 bash "$wp/pr.sh" merge 21 --merge --body --disable-auto
	expect 8 bash "$wp/pr.sh" merge 21 --merge --disable-auto --disable-auto=false
	expect 8 bash "$wp/pr.sh" merge 21 --merge --unknown --disable-auto
	[[ ! -e $tmp/merged ]]
	rm "$tmp/called"
	echo 'ok: --disable-auto skips the merge policy and cannot hide a merge'
	expect 0 bash "$wp/pr.sh" edit 21 --body "$LINK" --title "$LINK"
	grep -qx edited "$tmp/out"
	expect 0 bash "$wp/pr.sh" edit "https://$FORGE/team/origin/pull/21" -b "$LINK" -t "$LINK"
	grep -qx edited "$tmp/out"
	rm "$tmp/called"
	expect 10 bash "$wp/pr.sh" edit -b "$LINK" -t "$LINK" "$LINK"
	[[ ! -e $tmp/called ]]
	echo 'ok: PR links pass unchanged in titles and bodies and a foreign edit target is refused'
	git clone -q --bare "$tmp/source" "$tmp/outside.git"
	git clone -q "$tmp/outside.git" "$tmp/first"
	git -C "$tmp/first" remote rename origin first
	git -C ../source checkout -q dev
	printf 'Settings format: 2\nMerged by: qa\n' >"../source/$conf"
	git -C ../source commit -qam allow
	git -C ../source checkout -q stable
	for mode in graphql rest; do
		rm -f "$tmp/called"
		MAESTRO_GH_MODE=$mode expect 10 bash "$wp/pr.sh" merge 21 --merge -b --body --repo=team/other
		[[ ! -e $tmp/called && ! -e $tmp/merged ]]
		MAESTRO_GH_MODE=$mode expect 0 bash "$wp/pr.sh" merge "https://$FORGE/team/origin/pull/21" --merge --match-head-commit "$stable"
		[[ -e $tmp/merged && ! -e $tmp/wrong ]]
		rm "$tmp/merged"
		MAESTRO_GH_MODE=$mode expect 0 bash -c '
			cd "$1/first" && source "$2" && cd "$1/work" || exit 1
			maestro_pr merge 21 --merge --match-head-commit "$3" || exit
			[[ -z ${GH_REPO+x} ]]
		' _ "$tmp" "$wp/pr.sh" "$stable"
		[[ -e $tmp/merged && ! -e $tmp/wrong ]]
		rm "$tmp/merged"
	done
	echo 'ok: sourced PR commands follow the current worktree and keep -R titles intact'
	git -C "$tmp/first" remote rename first origin
	for mode in graphql rest; do
		MAESTRO_GH_MODE=$mode expect 8 bash -c '
			source "$1" && source "$2" || exit 1
			die() { echo "$2" >&2; exit "$1"; }
			pr=21
			TEST_OWNER=allowed check_merge_policy --base dev
			cd "$3/first" || exit 1
			maestro_pr merge 21 --merge --match-head-commit "$4"
		' _ "$wp/pr.sh" "$qa/merge-policy.sh" "$tmp" "$stable"
		grep -q 'Merged by: outside' "$tmp/err"
		[[ ! -e $tmp/merged && ! -e $tmp/wrong ]]
	done
	echo 'ok: approval for PR 21 cannot cross into another repository with an outside merger'
	for milestone in -mv1 -m=v1 -mRelease; do
		for flag in -t --title -b --body; do
			MILESTONE=$milestone TEXT_FLAG=$flag expect 0 bash "$wp/pr.sh" edit 21 "$milestone" "$flag" "$LINK"
			grep -qx edited "$tmp/out"
		done
		rm "$tmp/called"
		expect 10 bash "$wp/pr.sh" edit "$milestone" -B -b "$LINK" -B main
		[[ ! -e $tmp/called ]]
	done
	expect 10 bash "$wp/pr.sh" merge 21 -mRteam/other
	[[ ! -e $tmp/called ]]
	echo 'ok: attached milestones preserve title and body links and cannot hide a foreign target'
	git -C "$tmp/source" checkout -qb main dev
	mkdir -p "$tmp/source/.maestro"
	printf 'Settings format: 2\nBase branch: main\nMerged by: outside\n' >"$tmp/source/$conf"
	git -C "$tmp/source" add "$conf"
	git -C "$tmp/source" commit -qm outside
	git clone -q "$tmp/source" "$tmp/policy"
	cd "$tmp/policy"
	export BASE=main
	NO_DEFAULT=1 HIDDEN_HEAD=main expect 0 bash "$wp/sync-main.sh" main
	grep -qx result=up_to_date "$tmp/out"
	echo 'ok: sync uses the GitHub default branch when Git hides HEAD'
	for mode in graphql rest; do
		MAESTRO_GH_MODE=$mode expect 8 bash -c '
			source "$1" && source "$2" || exit 1
			die() { echo "$2" >&2; exit "$1"; }
			pr=21
			check_merge_policy --base dev
			touch "$HOME/checked"
			maestro_pr merge 21 --merge --match-head-commit "$3"
		' _ "$wp/pr.sh" "$qa/merge-policy.sh" "$stable"
		rm "$tmp/checked"
		grep -q 'Merged by: outside' "$tmp/err"
		[[ ! -e $tmp/merged ]]
	done
	echo 'ok: a dev policy check cannot approve a main merge in the same repository'
	printf 'Settings format: 2\nBase branch: main\nMerged by: outside if ~/owner/marker\n' >"$tmp/source/$conf"
	git -C "$tmp/source" commit -qam conditional
	git fetch -q origin
	expect 0 bash "$wp/pr.sh" merge 21 --merge
	rm "$tmp/merged"
	mkdir "$tmp/owner"
	touch "$tmp/owner/marker"
	chmod 000 "$tmp/owner"
	rc=0
	bash "$wp/pr.sh" merge 21 --merge >"$tmp/out" 2>"$tmp/err" || rc=$?
	chmod 700 "$tmp/owner"
	[[ $rc == 8 && ! -e $tmp/merged ]]
	grep -q 'Merged by: outside' "$tmp/err"
	echo 'ok: an inaccessible owner marker refuses the merge and a missing marker permits it'
)
echo 'ok: GraphQL and REST reject overrides, foreign PRs, wrong bases and outside merges and allow QA merges'
git remote remove origin
EXPECTED=upstream GH_REPO=Team/Upstream expect 0 bash "$wp/pr.sh" view 21
grep -qx OPEN "$tmp/out"
echo 'ok: merges and pruning use the settings remote and reject a different GH_REPO'
