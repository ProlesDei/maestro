#!/usr/bin/env bash
set -uo pipefail
here=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
claim=$here/skills/maestro-swarm/scripts/claim.sh
holder=$here/skills/maestro-working-principles/scripts/holder.sh
s=$(mktemp -d)
trap 'rm -rf -- "$s"' EXIT
fail=0
bad() { echo "FAIL $*"; fail=1; }
# expect <exit code> <output pattern> <dir> <claim.sh args...>
expect() {
	local want=$1 pat=$2 dir=$3 out rc=0
	shift 3
	out=$(cd "$dir" && "$claim" "$@" 2>&1) || rc=$?
	[[ $rc == "$want" ]] || bad "claim.sh $*: exit $rc, want $want: $out"
	[[ $out =~ $pat ]] || bad "claim.sh $*: printed '$out', want /$pat/"
}

export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
git init -q --bare -b main "$s/origin.git"
git init -q -b main "$s/a"
mkdir "$s/a/plans"
echo '| b5 |' >"$s/a/plans/one.md"
echo '| b5 |' >"$s/a/plans/two.md"
git -C "$s/a" add plans
git -C "$s/a" -c user.name=t -c user.email=t@t commit -q -m base
git -C "$s/a" remote add origin "$s/origin.git"
git -C "$s/a" push -q origin main
git clone -q "$s/origin.git" "$s/b"
# claims <row>: how many claims on origin name this row, in any plan
claims() { git --git-dir="$s/origin.git" for-each-ref "refs/heads/maestro/claim/*/$1" | wc -l | tr -d ' '; }
one=(--plan plans/one.md)
two=(--plan plans/two.md)

expect 0 '^claimed b5 in plans/one.md$' "$s/a" claim b5 "${one[@]}" --holder engineer/aaaaaaaa
[[ $(claims b5) == 1 ]] || bad 'b5 claim not on origin'
[[ $(git --git-dir="$s/origin.git" log -1 --format=%P "$(git --git-dir="$s/origin.git" for-each-ref --format='%(refname)' 'refs/heads/maestro/claim/*/b5')") == '' ]] || bad 'claim commit has a parent'
expect 1 '^held b5 by engineer/aaaaaaaa since [0-9T:-]+Z in plans/one.md$' "$s/b" claim b5 "${one[@]}" --holder engineer/bbbbbbbb
expect 1 '^held b5 by engineer/aaaaaaaa since .* in plans/one.md$' "$s/b/plans" claim b5 --plan one.md --holder engineer/bbbbbbbb
expect 1 '^held b5 by engineer/aaaaaaaa since .* in plans/one.md$' "$s/b" claim b5 --plan "$s/b/plans/one.md" --holder engineer/bbbbbbbb
expect 0 '^claimed b5 in plans/one.md$' "$s/b" claim b5 "${one[@]}" --holder engineer/aaaaaaaa
expect 0 '^claimed b5 in plans/two.md$' "$s/b" claim b5 "${two[@]}" --holder engineer/bbbbbbbb
[[ $(claims b5) == 2 ]] || bad 'two plans sharing row b5 do not hold two claims'
expect 1 '^held b5 by engineer/bbbbbbbb since .* in plans/two.md$' "$s/a" claim b5 "${two[@]}" --holder engineer/aaaaaaaa
expect 1 '^held b5 by engineer/aaaaaaaa since ' "$s/b" release b5 "${one[@]}" --holder engineer/bbbbbbbb
[[ $(claims b5) == 2 ]] || bad 'non-holder release removed a b5 claim'

# shellcheck disable=SC2016
for r in B5 -b5 .b5 a/b a..b b5.lock b5. 'b5;touch x' '$(touch x)' 'b 5' ''; do
	expect 2 '' "$s/a" claim "$r" "${one[@]}" --holder engineer/aaaaaaaa
done
expect 2 '' "$s/a" claim b6 "${one[@]}" --holder 'bad holder'
expect 2 '' "$s/a" claim b6 --holder engineer/aaaaaaaa
expect 2 'no plan file' "$s/a" claim b6 --plan plans/none.md --holder engineer/aaaaaaaa
expect 2 '' "$s/a" frob b6
[[ ! -e $s/a/x && ! -e $s/x ]] || bad 'a row ran a command'
[[ $(git --git-dir="$s/origin.git" for-each-ref refs/heads/maestro/claim | wc -l | tr -d ' ') == 2 ]] || bad 'a bad row reached origin'

GIT_COMMITTER_DATE='2020-01-02T03:04:05Z' expect 0 '^claimed old in plans/one.md$' "$s/a" claim old "${one[@]}" --holder planner/cccccccc
expect 0 '' "$s/b" list
out=$(cd "$s/b" && "$claim" list)
grep -qx 'held b5 by engineer/aaaaaaaa since [0-9T:-]*Z in plans/one.md' <<<"$out" || bad "list lacks a fresh b5 in one: $out"
grep -qx 'held b5 by engineer/bbbbbbbb since [0-9T:-]*Z in plans/two.md' <<<"$out" || bad "list lacks a fresh b5 in two: $out"
grep -qxF 'held old by planner/cccccccc since 2020-01-02T03:04:05Z in plans/one.md (stale: a person or the planner may run claim.sh release old --plan plans/one.md --holder planner/cccccccc)' <<<"$out" || bad "list lacks a stale old: $out"

expect 0 '^released b5 in plans/one.md$' "$s/b" release b5 "${one[@]}" --holder engineer/aaaaaaaa
[[ $(claims b5) == 1 ]] || bad 'release of b5 in one did not leave just b5 in two'
expect 0 '^free b5 in plans/one.md$' "$s/b" release b5 "${one[@]}" --holder engineer/aaaaaaaa
expect 0 '^released b5 in plans/two.md$' "$s/a" release b5 "${two[@]}" --holder engineer/bbbbbbbb
expect 0 '^released old in plans/one.md$' "$s/a" release old "${one[@]}" --holder planner/cccccccc
expect 0 '^none$' "$s/b" list

git -C "$s/a" worktree add -q -b maestro/w "$s/w"
id=$(cd "$s/w" && "$holder" engineer)
expect 0 '^claimed b7 in plans/one.md$' "$s/w" claim b7 "${one[@]}"
expect 1 "^held b7 by $id since " "$s/b" claim b7 "${one[@]}" --holder engineer/bbbbbbbb
expect 0 '^released b7 in plans/one.md$' "$s/w" release b7 "${one[@]}"
expect 2 'no holder' "$s/a" claim b7 "${one[@]}"

for k in 1 2 3 4; do
	(cd "$s/b" && "$claim" claim race "${one[@]}" --holder "engineer/0000000$k" >"$s/race.$k" 2>&1) &
done
wait
won=$(grep -lx 'claimed race in plans/one.md' "$s"/race.* | wc -l | tr -d ' ')
lost=$(grep -l '^held race by engineer/0000000[1-4] since ' "$s"/race.* | wc -l | tr -d ' ')
[[ $won == 1 && $lost == 3 ]] || bad "race: $won won, $lost held: $(cat "$s"/race.*)"

expect 3 '' "$s" list
[[ $fail == 0 ]] && echo 'ok: claim.sh'
exit "$fail"
