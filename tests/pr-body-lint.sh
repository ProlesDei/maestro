#!/usr/bin/env bash
set -u

lint=$(cd "$(dirname "$0")/.." && pwd -P)/skills/maestro-software-engineer/scripts/pr-body-lint.sh
s=$(mktemp -d)
trap 'rm -rf "$s"' EXIT
export HOME=$s GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
fail=0

git init -q -b main "$s/r" && cd "$s/r" || exit 1
git commit -q --allow-empty -m init
git init -q --bare "$s/o.git" && git -C "$s/o.git" symbolic-ref HEAD refs/heads/main && git remote add origin "$s/o.git" && git push -q origin main && git remote set-head origin main
git switch -q -c work
mkdir -p src/components && echo x > src/lib.ts && git add . && git commit -q -m lib
api=$(git rev-parse HEAD)
echo x > src/components/Card.tsx && git add . && git commit -q -m card
head=$(git rev-parse HEAD)
img='![shot](https://example.com/a.png)'
shots="$img $img
$img $img"
rv='Revert: git revert -m1 <merge>'

mkdir "$s/bin"
cat > "$s/bin/gh" <<'GH'
#!/usr/bin/env bash
[ -z "${GH_DOWN-}" ] || exit 1
case "$1 $2" in
"pr view") echo "$GH_HEAD"; cat "$GH_BODY" ;;
"pr diff") printf '%s\n' "$GH_FILES" ;;
*) exit 1 ;;
esac
GH
chmod +x "$s/bin/gh"

# check <name> <exit> <grep for output> <body> <args...>
check() {
  local name=$1 want=$2 pat=$3 rc
  printf '%s\n' "$4" > "$s/body.md"
  shift 4
  PATH=$s/bin:$PATH GH_BODY=$s/body.md bash "$lint" "$@" > "$s/out" 2>&1
  rc=$?
  if [ "$rc" = "$want" ] && grep -qE "$pat" "$s/out"; then
    echo "ok   $name"
  else
    echo "FAIL $name: exit $rc, want $want and /$pat/"; sed 's/^/     /' "$s/out"; fail=1
  fi
}

git checkout -q "$api"
check "non-UI with the line" 0 '^ok$' "Fix it.
No visible UI change
$rv" --file "$s/body.md" --diff-from main
check "non-UI without the line" 1 "^fail no line 'No visible UI change'" "Fix it." --file "$s/body.md" --diff-from main
check "non-UI with the line inline" 1 '^fail .*whole line' "Fix it. No visible UI change." --file "$s/body.md" --diff-from main
check "non-UI with CRLF line" 0 '^ok$' "Fix it."$'\r\n'"No visible UI change"$'\r\n'"$rv"$'\r' --file "$s/body.md" --diff-from main
check "no Revert line" 1 "^fail no line 'Revert: <how to undo this change>'" "Fix it.
No visible UI change" --file "$s/body.md" --diff-from main
check "bulleted Revert line" 1 "^fail 'Revert:' must open its own line" "No visible UI change
- Revert: git revert -m1 <merge>" --file "$s/body.md" --diff-from main
check "empty Revert line" 1 "^fail 'Revert:' must open its own line" "No visible UI change
Revert:" --file "$s/body.md" --diff-from main
check "Revert line with a migration to undo" 0 '^ok$' "No visible UI change
Revert: git revert -m1 <merge>, then run the down migration 0042" --file "$s/body.md" --diff-from main
git checkout -q "$head"
check "UI with screenshots and sha" 0 '^ok$' "Before and after:
$shots
Screenshots: at $head
$rv" --file "$s/body.md" --diff-from main
check "UI missing the sha line" 1 "^fail UI files changed: src/components/Card.tsx; .*'Screenshots: at $head'" "$shots" --file "$s/body.md" --diff-from main
check "UI with neither line" 1 "^fail UI files changed: src/components/Card.tsx; .*No visible UI change'$" "Restyle the card." --file "$s/body.md" --diff-from main
check "UI sha not the head" 1 "^fail 'Screenshots: at $api' isn't the head" "$shots
Screenshots: at $api" --file "$s/body.md" --diff-from main
check "UI short sha" 1 '^fail .*short sha' "$shots
Screenshots: at ${head:0:7}" --file "$s/body.md" --diff-from main
check "UI with too few images" 1 '^fail 2 screenshots' "$img $img
Screenshots: at $head" --file "$s/body.md" --diff-from main
check "UI saying no UI change warns" 0 '^warn says No visible UI change.*Card.tsx' "Rename a prop.
No visible UI change
$rv" --file "$s/body.md" --diff-from main
check "UI saying no UI change passes" 0 '^ok$' "No visible UI change
$rv" --file "$s/body.md" --diff-from main
check "UI sha with trailing space" 1 '^fail .*spaces around the sha' "$shots
Screenshots: at $head " --file "$s/body.md" --diff-from main
check "backticked line" 1 '^fail .*no backticks' "\`No visible UI change\`" --file "$s/body.md" --diff-from main
check "UI in the default base" 0 '^ok$' "$shots
Screenshots: at $head
$rv" --file "$s/body.md"
git push -q origin "$head:refs/heads/development" && git fetch -q origin
echo 'Base branch: development' > AGENTS.md
git worktree add -q "$s/base" main
cp AGENTS.md "$s/base/"
git -C "$s/base" add AGENTS.md && git -C "$s/base" commit -qm notes && git -C "$s/base" push -q origin main
check "the notes' Base branch is the default base" 1 "^fail no line 'No visible UI change'" "Fix it.
$rv" --file "$s/body.md"
rm AGENTS.md

export GH_HEAD=$head GH_FILES="src/lib.ts"
check "gh: non-UI with the line" 0 '^ok$' "No visible UI change
$rv" 7
check "gh: non-UI without the line" 1 '^fail no line' "nothing" 7
GH_FILES="src/lib.ts
app/page.ts"
check "gh: maybe-UI warns" 0 'warn .*app/page.ts' "No visible UI change
$rv" 7
GH_FILES="web/index.html"
check "gh: UI ok" 0 '^ok$' "$shots
Screenshots: at $head
$rv" 7
check "gh: UI sha not the head" 1 "isn't the head" "$shots
Screenshots: at $api" 7
check "gh: diff from git" 1 '^fail UI files changed: src/components/Card.tsx' "nothing" 7 --diff-from main
GH_DOWN=1 check "gh down" 6 "couldn't read PR 7" "x" 7
check "usage: no target" 2 usage "x"
check "usage: both" 2 usage "x" 7 --file "$s/body.md"
check "missing file" 6 "can't read" "x" --file "$s/none.md"

git remote set-url origin "$s/offline"
check "offline diff without settings uses default proof" 0 '^ok$' "$shots
Screenshots: at $head
$rv" --file "$s/body.md" --diff-from main
mkdir .maestro
printf 'Settings format: 2\nScreen proof: story report\n' >.maestro/project.conf
check "offline diff cannot trust local settings" 9 "can't tell the base branch" "$shots
Screenshots: at $head
$rv" --file "$s/body.md" --diff-from main

[ "$fail" = 0 ] && echo "ok: pr-body-lint tests passed"
exit "$fail"
