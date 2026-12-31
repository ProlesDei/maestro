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
    view='pr view 1 --json state,baseRefName,isCrossRepository'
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
