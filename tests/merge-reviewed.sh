#!/usr/bin/env bash
set -euo pipefail
scripts=$(cd "$(dirname "$0")/../skills/maestro-qa-lead/scripts" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export fixture="$tmp/gh" PATH="$tmp/bin:$PATH"
export MAESTRO_GH_MODE=graphql
mkdir "$fixture" "$tmp/bin"
cat > "$tmp/bin/gh" <<'STUB'
#!/usr/bin/env bash
set -eu
n=$(cat "$fixture/count")
n=$((n + 1))
echo "$n" > "$fixture/count"
want=$(cat "$fixture/$n.args")
if [[ $* != "$want" ]]; then
    echo "expected gh $want, got gh $*" >> "$fixture/error"
    exit 99
fi
[[ ! -f $fixture/$n.run ]] || bash "$fixture/$n.run" >&2
cat "$fixture/$n.out"
if [[ -f $fixture/$n.mark ]]; then touch "$HOME/marker"; fi
if [[ -f $fixture/$n.base ]]; then
    git --git-dir="$fixture/../origin" update-ref refs/heads/base "$(cat "$fixture/$n.base")"
fi
exit "$(cat "$fixture/$n.rc")"
STUB
chmod +x "$tmp/bin/gh"
git init -q --bare -b base "$tmp/origin"
git init -q "$tmp/work"
cd "$tmp/work"
git config user.name Test
git config user.email test
git remote add origin "$tmp/origin"
git checkout -qb base
echo original > feature
git add feature
git commit -qm initial
G=$(git rev-parse HEAD)
git checkout -qb topic
echo change > feature
git commit -qam feature
H=$(git rev-parse HEAD)
git checkout -q base
echo unrelated > other
git add other
git commit -qm disjoint
disjoint=$(git rev-parse HEAD)
echo conflicting > feature
git commit -qam overlap
overlap=$(git rev-parse HEAD)
tree=$(git rev-parse "$H^{tree}")
M=$(git commit-tree "$tree" -p "$G" -p "$H" -m merged)
git checkout -q --detach "$disjoint"
git merge -q --no-ff topic -m merged
moved_merge=$(git rev-parse HEAD)
git push -q origin "$M:refs/heads/clean" "$moved_merge:refs/heads/moved" base

reset_fixture() {
    name=$1
    rm -f "$fixture"/*
    steps=0
    echo 0 > "$fixture/count"
    git --git-dir="$tmp/origin" update-ref refs/heads/base "${2:-$G}"
}
reply() {
    steps=$((steps + 1))
    echo "$1" > "$fixture/$steps.args"
    echo "${2-}" > "$fixture/$steps.out"
    echo "${3:-0}" > "$fixture/$steps.rc"
}
start() {
    reset_fixture "$@"
    reply "api graphql -f query=query { viewer { login } }" '{"data":{"viewer":{"login":"reviewer"}}}'
}
unset MAESTRO_GH_MODE
fields=headRefOid,baseRefName,isCrossRepository,state,mergeCommit,autoMergeRequest
view="pr view 1 --json $fields"
open() {
    reply "$view" "{\"headRefOid\":\"${1:-$H}\",\"state\":\"${2:-OPEN}\",\"baseRefName\":\"${3:-base}\",\"isCrossRepository\":${4:-false}}"
}
merge() {
    open
    reply "pr merge 1 --merge --match-head-commit $H" "${1-}" "${2:-0}"
}
merged() {
    reply "$view" "{\"headRefOid\":\"${2:-$H}\",\"state\":\"MERGED\",\"baseRefName\":\"base\",\"isCrossRepository\":false,\"mergeCommit\":{\"oid\":\"$1\"}}"
}
verify() {
    local expected=$1 stdout=$2 reason=$3 rc=0
    shift 3
    bash "$@" > "$tmp/out" 2> "$tmp/err" || rc=$?
    if [[ $rc != "$expected" || $(cat "$tmp/out") != "$stdout" || $(cat "$fixture/count") != "$steps" || -f $fixture/error ]] ||
        { [[ -n $reason ]] && ! grep -Fq -- "$reason" "$tmp/err"; }; then
        echo "FAIL $name: exit $rc (expected $expected), gh calls $(cat "$fixture/count")/$steps" >&2
        cat "$tmp/out" "$tmp/err" >&2
        [[ ! -f $fixture/error ]] || cat "$fixture/error" >&2
        exit 1
    fi
    echo "ok: $name"
}
check() {
    verify "$@" "$scripts/merge-reviewed.sh" 1 "$H" base "$G"
    if [[ $1 != 0 && $(wc -l < "$tmp/err") -ne 1 ]]; then
        echo "FAIL $name: expected one reason" >&2
        cat "$tmp/err" >&2
        exit 1
    fi
}

action() {
    if ! grep -q "^merge-reviewed: action=$1: " "$tmp/err"; then
        echo "FAIL $name: expected action=$1 in one line" >&2
        cat "$tmp/err" >&2
        exit 1
    fi
    echo "ok: $name -> $1"
}

retarget_view() {
    if [[ $mode == rest ]]; then
        reply 'api repos/{owner}/{repo}/pulls/1' "{\"state\":\"open\",\"head\":{\"ref\":\"topic\",\"sha\":\"$H\",\"repo\":{\"id\":1}},\"base\":{\"ref\":\"$1\",\"repo\":{\"id\":1}}}"
    else
        open "$H" OPEN "$1"
    fi
}
for mode in graphql rest; do
    export MAESTRO_GH_MODE=$mode
    reset_fixture "$mode merge-reviewed refuses a retarget before merge"
    retarget_view base
    retarget_view main
    check 1 '' 'base main'
    action refuse

    reset_fixture "$mode merge-gate refuses a retarget before merge"
    view='pr view 1 --json state,headRefOid,baseRefName,isCrossRepository,mergeCommit'
    retarget_view base
    reply 'api user --jq .login' reviewer
    reply 'api --paginate repos/{owner}/{repo}/issues/1/comments' "[{\"author_association\":\"MEMBER\",\"body\":\"Review: GO at $H\"},{\"author_association\":\"MEMBER\",\"body\":\"QA: pass at $H\"}]"
    retarget_view main
    verify 1 '' 'action=stop: PR 1: base main' "$scripts/merge-gate.sh" 1
    view="pr view 1 --json $fields"
done
unset MAESTRO_GH_MODE

start 'head changed between QA and merge'
open "$overlap"
check 1 '' "PR changed since QA: head $overlap"
action rereview

start 'head changed during merge attempt'
open
merge 'head mismatch' 1
open "$overlap"
check 1 '' "PR changed since QA: head $overlap: head mismatch"
action rereview

start 'head changed after review'
reply 'pr view 1 --json headRefOid --jq .headRefOid' "$overlap"
verify 4 "qa_start=moved: head moved off $H to $overlap" '' "$scripts/qa-gate.sh" 1 "$H" no

start 'review escalation stops QA'
reply 'pr view 1 --json headRefOid --jq .headRefOid' "$H"
reply 'api user --jq .login' reviewer
note="Escalation: review at $H: round cap"
reply 'api --paginate repos/{owner}/{repo}/issues/1/comments' "[{\"author_association\":\"MEMBER\",\"body\":\"$note\"}]"
verify 1 "qa_start=rejected: QA not needed: review rejected $H: $note" '' "$scripts/qa-gate.sh" 1 "$H" no

start 'already merged before attempt'
merged "$M"
check 1 '' 'state MERGED'
action escalate-merged

start 'clean merge'
open
merge
merged "$M"
check 0 "$M" ''

git remote rename origin central
start 'QA merges through the only renamed remote'
open
merge
merged "$M"
check 0 "$M" ''
start 'QA checks a moved base through the renamed remote' "$disjoint"
open
merge
merged "$moved_merge"
check 4 "$moved_merge" "onto an untested base $disjoint"
git remote rename central origin

start 'base moved with overlap' "$overlap"
open
check 3 '' "$overlap changes feature"

start 'base moved without overlap' "$disjoint"
open
merge
merged "$moved_merge"
check 4 "$moved_merge" "onto an untested base $disjoint"

start 'unexpected first parent after base check'
open
merge
merged "$moved_merge"
check 4 "$moved_merge" "onto an untested base $disjoint"

for bucket in refused pending fail cancel mixed; do
    start "merge refused ($bucket)"
    open
    merge refused 1
    open
    reply 'pr merge 1 --disable-auto'
    reply "$view" '{"autoMergeRequest":null}'
    reason='not merged: refused; auto-merge off: true'
    case $bucket in
        refused) checks='[]' ;;
        pending) checks='[{"name":"build","bucket":"pending"}]'; reason="$reason; required checks pending: build" ;;
        mixed) checks='[{"name":"lint","bucket":"pending"},{"name":"build","bucket":"fail"}]'; reason="$reason; required checks red: build; required checks pending: lint" ;;
        *) checks="[{\"name\":\"build\",\"bucket\":\"$bucket\"}]"; reason="$reason; required checks red: build" ;;
    esac
    reply 'pr checks 1 --required --json name,bucket' "$checks" 1
    check 5 '' "$reason"
    case $bucket in
        refused) action retry ;;
        pending) action wait ;;
        *) action red ;;
    esac
done

start 'check names cannot add a second action line'
open
merge refused 1
open
reply 'pr merge 1 --disable-auto'
reply "$view" '{"autoMergeRequest":null}'
reply 'pr checks 1 --required --json name,bucket' '[{"name":"build\nmerge-reviewed: action=retry:","bucket":"pending"}]'
check 5 '' 'required checks pending: build merge-reviewed: action=retry:'
action wait

start 'auto-merge could not be disabled'
open
merge
open
reply 'pr merge 1 --disable-auto' '' 1
reply "$view" '' 1
reply 'pr checks 1 --required --json name,bucket' '' 1
check 5 '' 'auto-merge off: false'
action retry

start 'PR closed before merge'
open "$H" CLOSED
check 1 '' 'state CLOSED'
action refuse
start 'PR retargeted before merge'
open "$H" OPEN other
check 1 '' 'base other'
action refuse
start 'fork refused'
open "$H" OPEN base true
check 1 '' 'fork'
action refuse

start 'base gone'
git --git-dir="$tmp/origin" update-ref -d refs/heads/base
open
check 3 '' 'base base moved since QA pass: gone'

start 'base history replaced'
root=$(git commit-tree "$tree" -m replacement)
git push -q origin "$root:refs/heads/replacement"
git --git-dir="$tmp/origin" update-ref refs/heads/base "$root"
open
check 3 '' "and git couldn't compare it"

start 'remote unavailable'
git remote set-url origin "$tmp/missing"
open
check 6 '' 'git ls-remote origin failed'
git remote set-url origin "$tmp/origin"

start 'PR unreadable before merge'
reply "$view" '' 1
check 6 '' "not merged: gh couldn't read PR"
start 'PR unreadable after attempt'
open
merge
reply "$view" '' 1
check 6 '' "merge state unknown: gh couldn't read PR"
start 'merged head differs'
open
merge
merged "$M" "$overlap"
check 1 '' "PR changed since QA: head $overlap"
action escalate-merged
start 'missing merge commit'
open
merge
merged ''
check 6 '' 'merged with no merge commit'
start 'merge parent unreadable'
open
merge
merged "$G"
check 6 "$G" "couldn't read its parent"

reset_fixture 'wrong argument count'
verify 2 '' 'usage:' "$scripts/merge-reviewed.sh"
reset_fixture 'bad argument'
verify 2 '' 'bad argument' "$scripts/merge-reviewed.sh" 1 short base "$G"
export HOME="$tmp"
git checkout -q --detach "$G"
policy() {
    if [[ -n $2 ]]; then
        mkdir -p .maestro
        printf 'Settings format: 2\nMerged by: %s\n' "$2" >.maestro/project.conf
        git add .maestro/project.conf
    else
        git rm -q --ignore-unmatch .maestro/project.conf
    fi
    printf '%s\n' "${3-}" >AGENTS.md
    git add AGENTS.md
    git commit -q --allow-empty -m policy
    git push -q origin HEAD:refs/heads/policy
    start "$1" "$(git rev-parse HEAD)"
    open
}
policy 'outside stops before a merge even when the local ref is stale' outside
check 8 '' 'Merged by: outside'
policy 'settings cannot relax the notes' qa 'Merged by: outside'
check 8 '' 'Merged by: outside'
policy 'bad merge rule never looks like a changed PR' unknown
check 9 '' 'bad value for Merged by'
touch "$tmp/marker"
policy 'outside on this machine' 'outside if ~/marker'
check 8 '' 'Merged by: outside'
rm "$tmp/marker"
policy 'QA can merge without the marker' 'outside if ~/marker'
merge
merged "$moved_merge"
check 4 "$moved_merge" "onto an untested base $disjoint"
export REAL_GIT
REAL_GIT=$(command -v git)
cat >"$tmp/bin/git" <<'STUB'
#!/usr/bin/env bash
if [[ $* == 'remote -v' && -e $fixture/$(cat "$fixture/count").remote ]]; then
    touch "$HOME/marker"
fi
exec "$REAL_GIT" "$@"
STUB
chmod +x "$tmp/bin/git"
mark_on_remote() {
    name="$mode $1 refuses an owner marker created during the final remote check"
    echo 0 > "$fixture/count"
    mv "$fixture/$steps.mark" "$fixture/$steps.remote"
}
for mode in graphql rest; do
    export MAESTRO_GH_MODE=$mode
    reset_fixture "$mode merge-gate refuses an owner marker created during the final PR read" "$(git rev-parse HEAD)"
    view='pr view 1 --json state,headRefOid,baseRefName,isCrossRepository,mergeCommit'
    retarget_view base
    reply 'api user --jq .login' reviewer
    reply 'api --paginate repos/{owner}/{repo}/issues/1/comments' "[{\"author_association\":\"MEMBER\",\"body\":\"Review: GO at $H\"},{\"author_association\":\"MEMBER\",\"body\":\"QA: pass at $H\"}]"
    retarget_view base
    touch "$fixture/$steps.mark"
    verify 8 '' 'Merged by: outside' "$scripts/merge-gate.sh" 1
    rm "$tmp/marker"
    mark_on_remote merge-gate
    verify 8 '' 'Merged by: outside' "$scripts/merge-gate.sh" 1
    rm "$tmp/marker"
    view="pr view 1 --json $fields"
    reset_fixture "$mode merge-reviewed refuses an owner marker created during the final PR read" "$(git rev-parse HEAD)"
    retarget_view base
    retarget_view base
    touch "$fixture/$steps.mark"
    check 8 '' 'Merged by: outside'
    rm "$tmp/marker"
    mark_on_remote merge-reviewed
    check 8 '' 'Merged by: outside'
    rm "$tmp/marker"
done
rm "$tmp/bin/git"
reset_fixture 'REST refuses an owner marker created during the final branch lookup' "$(git rev-parse HEAD)"
retarget_view base
retarget_view base
touch "$fixture/$steps.mark"
verify 8 '' 'Merged by: outside' "$scripts/../../maestro-working-principles/scripts/pr.sh" merge 1 --merge --delete-branch --match-head-commit "$H"
rm "$tmp/marker"
unset MAESTRO_GH_MODE
policy 'base notes alone stop QA before any merge call' '' '- Merged by: outside'
printf 'Merged by: qa\n' >AGENTS.md
check 8 '' 'Merged by: outside'

policy 'allow QA' qa
allowed=$(git rev-parse HEAD)
policy 'outside only' outside
outside=$(git rev-parse HEAD)
helper="$scripts/../../maestro-working-principles/scripts/pr.sh"
for mode in graphql rest; do
    export MAESTRO_GH_MODE=$mode
    reset_fixture "$mode merge-reviewed refuses a new outside rule during the final PR read" "$allowed"
    retarget_view base
    retarget_view base
    echo "$outside" > "$fixture/$steps.base"
    check 8 '' 'Merged by: outside'

    reset_fixture "$mode merge-gate refuses a new outside rule during the final PR read" "$allowed"
    view='pr view 1 --json state,headRefOid,baseRefName,isCrossRepository,mergeCommit'
    retarget_view base
    reply 'api user --jq .login' reviewer
    reply 'api --paginate repos/{owner}/{repo}/issues/1/comments' "[{\"author_association\":\"MEMBER\",\"body\":\"Review: GO at $H\"},{\"author_association\":\"MEMBER\",\"body\":\"QA: pass at $H\"}]"
    retarget_view base
    echo "$outside" > "$fixture/$steps.base"
    verify 8 '' 'Merged by: outside' "$scripts/merge-gate.sh" 1

    reset_fixture "$mode pr.sh refuses a new outside rule during the PR read" "$allowed"
    view='pr view 1 --json state,baseRefName,isCrossRepository,headRefOid'
    retarget_view base
    echo "$outside" > "$fixture/$steps.base"
    verify 8 '' 'Merged by: outside' "$helper" merge 1 --merge --match-head-commit "$H"
    view="pr view 1 --json $fields"
done
reset_fixture 'REST refuses a new outside rule during the final branch lookup' "$allowed"
retarget_view base
retarget_view base
echo "$outside" > "$fixture/$steps.base"
verify 8 '' 'Merged by: outside' "$helper" merge 1 --merge --delete-branch --match-head-commit "$H"
unset MAESTRO_GH_MODE

# conflict <name> <default settings> <default AGENTS.md> <default CLAUDE.md> [<dev settings>]
# The PR targets dev when dev settings are given, else the default branch.
conflict() {
    local tip
    git checkout -qf --detach "$G"
    write_rules "$2" "$3" "$4"
    default_tip=$(git rev-parse HEAD) target=base
    tip=$default_tip
    if [[ $# -gt 4 ]]; then
        target=dev
        git checkout -qf --detach "$G"
        write_rules "$5" '' ''
        tip=$(git rev-parse HEAD)
    fi
    tested=$tip
    git merge -q --no-ff "$H" -m merged
    result=$(git rev-parse HEAD)
    git checkout -qf --detach "$G"
    git push -qf origin "$default_tip:refs/heads/rules" "$tip:refs/heads/dev" "$result:refs/heads/result"
    start "$1" "$default_tip"
    open "$H" OPEN "$target"
}
write_rules() {
    mkdir -p .maestro
    printf 'Settings format: 2\n%s\n' "$1" >.maestro/project.conf
    printf '%s\n' "$2" >AGENTS.md
    printf '%s\n' "$3" >CLAUDE.md
    git add .maestro/project.conf AGENTS.md CLAUDE.md
    git commit -qm rules
}
refused() { verify "$1" '' "$2" "$scripts/merge-reviewed.sh" 1 "$H" "$target" "$tested"; }
allowed() {
    open "$H" OPEN "$target"
    reply "pr merge 1 --merge --match-head-commit $H"
    reply "$view" "{\"headRefOid\":\"$H\",\"state\":\"MERGED\",\"baseRefName\":\"$target\",\"isCrossRepository\":false,\"mergeCommit\":{\"oid\":\"$result\"}}"
    verify 0 "$result" '' "$scripts/merge-reviewed.sh" 1 "$H" "$target" "$tested"
}
gate() {
    local expected=$1 stdout=$2 reason=$3 view='pr view 1 --json state,headRefOid,baseRefName,isCrossRepository,mergeCommit'
    name=${name#pr.sh merge: }
    start "merge-gate: $name"
    open "$H" OPEN "$target"
    reply 'api user --jq .login' reviewer
    reply 'api --paginate repos/{owner}/{repo}/issues/1/comments' "[{\"author_association\":\"MEMBER\",\"body\":\"Review: GO at $H\"},{\"author_association\":\"MEMBER\",\"body\":\"QA: pass at $H\"}]"
    [[ -z ${during_comments-} ]] || echo "$during_comments" >"$fixture/$steps.run"
    git --git-dir="$tmp/origin" update-ref refs/heads/base "$default_tip"
    verify "$expected" "$stdout" "$reason" "$scripts/merge-gate.sh" --dry-run 1
}
direct() {
    local fields=state,baseRefName,isCrossRepository,headRefOid
    name=${name#pr.sh merge: }
    name=${name#merge-gate: }
    start "pr.sh merge: $name"
    reply "pr view 1 --json $fields" "{\"headRefOid\":\"$H\",\"state\":\"OPEN\",\"baseRefName\":\"$target\",\"isCrossRepository\":false}"
    [[ $1 != 0 ]] || reply "pr merge 1 --match-head-commit $H --merge${4+ $4}" merged
    git --git-dir="$tmp/origin" update-ref refs/heads/base "$default_tip"
    verify "$1" "$2" "$3" "$scripts/../../maestro-working-principles/scripts/pr.sh" merge 1 --merge ${4-}
}
would_merge="gh pr merge 1 --merge --delete-branch --match-head-commit $H"
dev=$'Base branch: dev\nProject: one'

conflict 'different project ids on the default and base branches' "$dev" '' '' 'Project: two'
refused 9 'different Project'
gate 6 '' 'different Project'
conflict 'the same project id on both branches' "$dev" '' '' 'Project: one'
allowed
direct 0 merged ''
gate 0 "$would_merge" ''
conflict 'a project id on the default branch only' "$dev" '' '' 'Merged by: qa'
allowed

conflict 'outside in CLAUDE.md beats qa in AGENTS.md' '' 'Merged by: qa' 'Merged by: outside'
refused 8 'Merged by: outside'
gate 8 '' 'Merged by: outside'
conflict 'outside in AGENTS.md beats qa in CLAUDE.md' '' 'Merged by: outside' 'Merged by: qa'
refused 8 'Merged by: outside'
conflict 'qa in both notes files' '' 'Merged by: qa' 'Merged by: qa'
allowed
gate 0 "$would_merge" ''

two=$'Base branch: base\nBase branch: dev (owner only)'
conflict 'two base branches in AGENTS.md' '' "$two" ''
refused 9 'more than one base branch'
gate 6 '' 'more than one base branch'
conflict 'two base branches in CLAUDE.md' '' '' "$two"
refused 9 'more than one base branch'
conflict 'base branches split across the notes files' '' 'Base branch: base' 'Base branch: dev (owner only)'
refused 9 'more than one base branch'
gate 6 '' 'more than one base branch'
conflict 'the same base branch in both notes files' '' 'Base branch: base' '- Base branch: `base`'
allowed
gate 0 "$would_merge" ''
conflict 'settings name the base over the notes' 'Base branch: base' "$two" ''
allowed

conflict 'a project id that changes while the gate reads comments' "$dev" '' '' 'Project: one'
git checkout -qf --detach "$tested"
write_rules 'Project: two' '' ''
changed_dev=$(git rev-parse HEAD)
git checkout -qf --detach "$G"
git push -q origin "$changed_dev:refs/heads/changed"
during_comments="git --git-dir='$tmp/origin' update-ref refs/heads/dev $changed_dev"
gate 6 '' 'different Project'
during_comments=''

# first_settings <name> [<file the PR adds>]: the base has no settings file or merge rule.
first_settings() {
    git checkout -qf --detach "$G"
    if [[ -n ${2-} ]]; then
        mkdir -p "$(dirname "$2")"
        printf 'Settings format: 2\nProject: one\n' >"$2"
        git add "$2"
    fi
    echo change >feature
    git commit -qam 'first settings'
    H=$(git rev-parse HEAD) target=base tested=$G default_tip=$G
    would_merge="gh pr merge 1 --merge --delete-branch --match-head-commit $H"
    git checkout -q --detach "$G"
    git merge -q --no-ff "$H" -m merged
    result=$(git rev-parse HEAD)
    git checkout -q --detach "$G"
    git push -qf origin "$H:refs/heads/topic" "$result:refs/heads/result"
    start "$1"
    open
}
first_settings 'the PR that adds the first settings file' .maestro/project.conf
refused 8 'first .maestro/project.conf'
direct 8 '' 'first .maestro/project.conf'
gate 8 '' 'first .maestro/project.conf'
first_settings 'a repo with no settings file keeps merging'
allowed
direct 0 merged ''
gate 0 "$would_merge" ''
direct 0 merged '' "--match-head-commit $H"
direct 1 '' "isn't the checked head" "--match-head-commit $G"
direct 1 '' "isn't the checked head" "--match-head-commit=$G"

# base_pr <name> <base files> <PR files>: each is a function that writes a tree.
base_pr() {
    git checkout -qf --detach "$G"
    "$2"
    git add -A
    git commit -q --allow-empty -m base
    tested=$(git rev-parse HEAD) default_tip=$tested target=base
    "$3"
    echo change >feature
    git add -A
    git commit -qm head
    H=$(git rev-parse HEAD)
    would_merge="gh pr merge 1 --merge --delete-branch --match-head-commit $H"
    git checkout -qf --detach "$tested"
    git merge -q --no-ff "$H" -m merged
    result=$(git rev-parse HEAD)
    git checkout -qf --detach "$G"
    git push -qf origin "$tested:refs/heads/rules" "$H:refs/heads/topic" "$result:refs/heads/result"
    start "$1" "$tested"
    open
}
settings() { rm -rf .maestro/project.conf; mkdir -p .maestro; printf 'Settings format: 2\n%s\n' "$1" >.maestro/project.conf; }
plain() { settings 'Merged by: qa'; }
names_dev() { settings $'Merged by: outside\nBase branch: dev'; }
notes_dev() { echo 'Base branch: dev' >AGENTS.md; }
names_base() { settings $'Merged by: qa\nBase branch: base'; }
folder() { mkdir -p .maestro/project.conf; echo x >.maestro/project.conf/example; }
nothing() { :; }
base_pr 'a PR that adds the missing base branch to the settings' plain names_dev
refused 8 'change of base branch'
direct 8 '' 'change of base branch'
gate 8 '' 'change of base branch'
base_pr 'a PR that adds the missing base branch to the notes' plain notes_dev
refused 8 'change of base branch'
base_pr 'a PR that names the base it already targets' plain names_base
allowed
direct 0 merged ''
gate 0 "$would_merge" ''
base_pr 'notes that name another base than the settings file, which decides' names_base notes_dev
allowed
gate 0 "$would_merge" ''
base_pr 'a settings file that replaces a folder of that name' folder names_dev
refused 8 'first .maestro/project.conf'
direct 8 '' 'first .maestro/project.conf'
gate 8 '' 'first .maestro/project.conf'
base_pr 'a folder in place of the settings file on both sides' folder nothing
allowed
gate 0 "$would_merge" ''

legacy() { mkdir -p .maestro; echo 'Round cap: 3' >.maestro/project.conf; }
owner_settings() { settings $'Round cap: 3\nProject: one\nMerged by: outside'; }
owner_agents() { echo '- Merged by: outside' >AGENTS.md; }
owner_claude() { echo 'Merged by: outside' >CLAUDE.md; }
owner_marker() { echo 'Merged by: outside if ~/marker' >AGENTS.md; }
first_outside() {
    base_pr "$@"
    refused 8 'first Merged by: outside'
    direct 8 '' 'first Merged by: outside'
    gate 8 '' 'first Merged by: outside'
}
first_outside 'a PR that adds the first owner-only rule to legacy settings' legacy owner_settings
first_outside 'a PR that adds the first owner-only rule to AGENTS.md' nothing owner_agents
first_outside 'a PR that adds the first owner-only rule to CLAUDE.md' plain owner_claude
owner_after_invalid() { echo 'Merged by: owner' >AGENTS.md; owner_claude; }
base_pr 'a PR that adds an invalid merge rule before an owner-only one' plain owner_after_invalid
refused 9 'invalid Merged by rule'
direct 9 '' 'invalid Merged by rule'
gate 9 '' 'invalid Merged by rule'
base_pr 'a PR that adds an owner-only rule for machines with a marker this one lacks' plain owner_marker
allowed
direct 0 merged ''
gate 0 "$would_merge" ''

# dev_pr <name> <dev files> <PR files>: as base_pr, onto dev, which the default branch names.
dev_pr() {
    base_pr "$@"
    git checkout -qf --detach "$G"
    write_rules 'Base branch: dev' '' ''
    default_tip=$(git rev-parse HEAD) target=dev
    git checkout -qf --detach "$G"
    git push -qf origin "$default_tip:refs/heads/rules" "$tested:refs/heads/dev"
    start "$1" "$default_tip"
    open "$H" OPEN dev
    allowed
    direct 0 merged ''
    gate 0 "$would_merge" ''
}
dev_pr 'a normal PR into dev' plain nothing
dev_pr 'project settings with an owner-only rule installed into dev' legacy owner_settings
dev_pr 'notes with an owner-only rule installed into dev' plain owner_agents

first_settings 'a setup PR whose head is not in this clone' .maestro/project.conf
git clone -q --single-branch -b base "$tmp/origin" "$tmp/shallow"
cd "$tmp/shallow"
refused 8 'first .maestro/project.conf'
