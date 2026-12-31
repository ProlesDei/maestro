#!/usr/bin/env bash
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd -P)
tmp=$(mktemp -d)
tmp=$(cd "$tmp" && pwd -P)
trap 'rm -rf "$tmp"' EXIT
export HOME=$tmp GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
cd "$tmp"
mkdir bin
export PATH="$tmp/bin:$PATH"
cat >bin/gh <<'GH'
#!/bin/sh
echo "$*" >>"$HOME/calls"
exit 1
GH
chmod +x bin/gh
git init -q --bare "$tmp/gitlab/group/project.git"
git init -q -b main project
cd project
git commit -qm base --allow-empty
git remote add origin "$tmp/gitlab/group/project.git"
head=$(git rev-parse HEAD)
home="$tmp/project tools"
skills=$home/skills
scripts=$skills/maestro-working-principles/scripts
qa=$skills/maestro-qa-lead/scripts
workflow=$scripts/workflow.sh
refuse() {
	local status=0
	output=$(bash "$@" 2>&1) || status=$?
	[[ $status == 8 && $output == *refused* && $output != *'by hand'* ]] || {
		echo "FAIL expected refusal, got $status $output"; exit 1
	}
}
bash "$repo/install.sh" --home "$home" --external >/dev/null
[[ ! -e $HOME/.claude && ! -e $HOME/.agents && ! -e .git/maestro ]]
[[ -z $(git status --porcelain --ignored) ]]
for skill in "$skills"/*/SKILL.md; do grep -q 'External workflow' "$skill"; done
[[ $(bash "$scripts/preflight.sh") == *workflow=external* ]]
git worktree add -q -b feature "$tmp/feature"
server=$scripts/server.sh
find "$HOME/project" "$HOME/feature" -print | sort >"$tmp/before"
unchanged() {
	find "$HOME/project" "$HOME/feature" -print | sort | diff - "$tmp/before"
}
TMPDIR=$PWD bash "$scripts/gate.sh" -- bash -c '
	[[ -L "$1/state/gate/slot-1" ]] &&
	find "$HOME/project" "$HOME/feature" -print | sort | diff - "$2/before"
' _ "$home" "$tmp"
unchanged
started=$(MAESTRO_HARNESS_PID=$$ bash "$server" start -- sh -c 'echo ready; exec sleep 60')
pid=$(printf '%s\n' "$started" | sed -n 's/^pid=//p')
log=$(printf '%s\n' "$started" | sed -n 's/^log=//p')
[[ $log == "$home"/state/* && $(bash "$server" list) == live$'\t'"$pid"$'\t'* ]]
[[ -z $(cd "$tmp/feature" && bash "$server" list) ]]
unchanged
bash "$server" stop "$pid"
[[ -z $(bash "$server" list) ]]
grep -qx ready "$log"
unchanged
echo 'ok: external gate and server leave the repo untouched during use and after shutdown'
(
	cd "$tmp/feature"
	mkdir "$tmp/jira"
	printf '%s\n' 'Sort names in ascending order' >"$tmp/jira/APP-42"
	bash "$workflow" start APP-42 <"$tmp/jira/APP-42" >"$tmp/start"
	evidence=$(sed -n 's/^evidence=//p' "$tmp/start")
	[[ -d $evidence && $evidence == "$home"/evidence.* ]]
	git commit -qm sorting --allow-empty
	git push -q origin feature
	head=$(git ls-remote origin refs/heads/feature | cut -f1)
	grep -qx 'ticket=APP-42' "$tmp/start"
	url=https://${tmp##*/}/group/project/-/merge_requests/3
	bash "$workflow" handoff APP-42 "$url" "$head" >"$evidence/result"
	grep -Fxq "Handoff: APP-42 $url at $head ready for human review" "$evidence/result"
	grep -qx 'Next: none' "$evidence/result"
	git commit -qm changed --allow-empty
	refuse "$workflow" handoff APP-42 "$url" "$head"
	[[ -z $(git status --porcelain --ignored) ]]
)
echo 'ok: external Jira brief and GitLab handoff stop at human review'
git clone -q . "$tmp/other"
(
	cd "$tmp/other"
	git remote set-url origin "$tmp/gitlab/group/project.git"
	refuse "$scripts/preflight.sh"
	refuse "$skills/maestro-prune/scripts/prune-safe.sh" --dry-run
	refuse "$scripts/gate.sh" -- true
	refuse "$server" list
	refuse "$workflow" start APP-42 <<<brief
	refuse "$repo/install.sh" --home "$home" --external
)
git remote set-url --push origin other
refuse "$workflow" start APP-42 <<<brief
git config --unset remote.origin.pushurl
echo 'ok: wrong clone and changed push remote refused'
export GH_REPO=group/project
refuse "$qa/merge-reviewed.sh" 3 "$head" main "$head"
refuse "$qa/merge-gate.sh" 3
refuse "$scripts/pr.sh" merge 3 --merge
refuse -c 'source "$1"; maestro_pr merge 3 --merge' _ "$scripts/pr.sh"
refuse "$scripts/sync-main.sh" main
refuse "$skills/maestro-code-review/scripts/review-prep.sh" --qa 3
refuse "$workflow" manual-merge
[[ $output == *"manual merges are forbidden"* ]]
grep -q 'workflow.sh manual-merge' "$skills/maestro-working-principles/SKILL.md"
grep -q 'Never merge by script or by hand' "$skills/maestro-qa-lead/SKILL.md"
refuse "$workflow" start APP-42 </dev/null
[[ ! -e $HOME/calls && ! -e .git/maestro ]]
guard=$repo/skills/maestro-working-principles/scripts/on-github.sh
status=0
output=$(bash "$guard" test 2>&1) || status=$?
[[ $status == 10 && $output == *"cannot verify GH_REPO"* && $output != *"by hand"* && ! -e $HOME/calls ]]
(unset GH_REPO; bash "$guard" test)
echo broken >"$scripts/workflow"
refuse "$scripts/preflight.sh"
refuse "$qa/merge-gate.sh" 3
echo 'ok: scripted and manual merges refused before forge access'

git init -q --bare "$tmp/mirror.git"
git init -q --bare "$tmp/publish.git"
git config --add remote.origin.url "$tmp/mirror.git"
git config remote.origin.pushurl "$tmp/publish.git"
multiple=$tmp/multiple
bash "$repo/install.sh" --home "$multiple" --external >/dev/null
check=$multiple/skills/maestro-working-principles/scripts/preflight.sh
[[ $(bash "$check") == workflow=external ]]
git config --unset remote.origin.url 'mirror[.]git$'
git config remote.origin.pushurl "$tmp/mirror.git"
git config --add remote.origin.pushurl "$tmp/publish.git"
refuse "$check"
git config --unset-all remote.origin.pushurl
echo 'ok: moving a fetch URL to the push list invalidates the install'

git init -q --bare "$tmp/nested/gitlab/group/project.git"
git worktree add -q --detach "$tmp/nested/feature"
git remote set-url origin ../gitlab/group/project.git
relative=$tmp/relative
bash "$repo/install.sh" --home "$relative" --external >/dev/null
check=$relative/skills/maestro-working-principles/scripts/preflight.sh
mkdir "$tmp/feature/subdir"
(cd "$tmp/feature/subdir" && [[ $(bash "$check") == workflow=external ]])
(cd "$tmp/nested/feature" && refuse "$check")
echo 'ok: relative origin must resolve to the same repo across worktrees'
