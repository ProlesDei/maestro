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
git -C "$s/a" -c user.name=t -c user.email=t@t commit -q --allow-empty -m base
git -C "$s/a" remote add origin "$s/origin.git"
git -C "$s/a" push -q origin main
git clone -q "$s/origin.git" "$s/b"
on_origin() { git --git-dir="$s/origin.git" rev-parse -q --verify "refs/heads/maestro/claim/$1" >/dev/null; }

expect 0 '^claimed b5$' "$s/a" claim b5 --holder engineer/aaaaaaaa
on_origin b5 || bad 'b5 claim not on origin'
[[ $(git --git-dir="$s/origin.git" log -1 --format=%P maestro/claim/b5) == '' ]] || bad 'claim commit has a parent'
expect 1 '^held b5 by engineer/aaaaaaaa since [0-9T:-]+Z$' "$s/b" claim b5 --holder engineer/bbbbbbbb
expect 0 '^claimed b5$' "$s/b" claim b5 --holder engineer/aaaaaaaa
expect 1 '^held b5 by engineer/aaaaaaaa since ' "$s/b" release b5 --holder engineer/bbbbbbbb
on_origin b5 || bad 'non-holder release removed b5'

# shellcheck disable=SC2016
for r in B5 -b5 .b5 a/b a..b b5.lock b5. 'b5;touch x' '$(touch x)' 'b 5' ''; do
	expect 2 '' "$s/a" claim "$r" --holder engineer/aaaaaaaa
done
expect 2 '' "$s/a" claim b6 --holder 'bad holder'
expect 2 '' "$s/a" frob b6
[[ ! -e $s/a/x && ! -e $s/x ]] || bad 'a row ran a command'
[[ $(git --git-dir="$s/origin.git" for-each-ref refs/heads/maestro/claim | wc -l | tr -d ' ') == 1 ]] || bad 'a bad row reached origin'

GIT_COMMITTER_DATE='2020-01-02T03:04:05Z' expect 0 '^claimed old$' "$s/a" claim old --holder planner/cccccccc
expect 0 '' "$s/b" list
out=$(cd "$s/b" && "$claim" list)
grep -qx 'held b5 by engineer/aaaaaaaa since [0-9T:-]*Z' <<<"$out" || bad "list lacks a fresh b5: $out"
grep -qx 'held old by planner/cccccccc since 2020-01-02T03:04:05Z stale: a person or the planner may run claim.sh release old --holder planner/cccccccc' <<<"$out" || bad "list lacks a stale old: $out"

expect 0 '^released b5$' "$s/b" release b5 --holder engineer/aaaaaaaa
on_origin b5 && bad 'release left b5 on origin'
expect 0 '^free b5$' "$s/b" release b5 --holder engineer/aaaaaaaa
expect 0 '^released old$' "$s/a" release old --holder planner/cccccccc
expect 0 '^none$' "$s/b" list

git -C "$s/a" worktree add -q -b maestro/w "$s/w"
id=$(cd "$s/w" && "$holder" engineer)
expect 0 '^claimed b7$' "$s/w" claim b7
expect 1 "^held b7 by $id since " "$s/b" claim b7 --holder engineer/bbbbbbbb
expect 0 '^released b7$' "$s/w" release b7
expect 2 'no holder' "$s/a" claim b7

for k in 1 2 3 4; do
	(cd "$s/b" && "$claim" claim race --holder "engineer/0000000$k" >"$s/race.$k" 2>&1) &
done
wait
won=$(grep -lx 'claimed race' "$s"/race.* | wc -l | tr -d ' ')
lost=$(grep -l '^held race by engineer/0000000[1-4] since ' "$s"/race.* | wc -l | tr -d ' ')
[[ $won == 1 && $lost == 3 ]] || bad "race: $won won, $lost held: $(cat "$s"/race.*)"

expect 3 '' "$s" list
[[ $fail == 0 ]] && echo 'ok: claim.sh'
exit "$fail"
