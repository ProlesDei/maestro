#!/usr/bin/env bash
set -euo pipefail
skills=$(cd "$(dirname "$0")/../skills" && pwd)
helper=$skills/maestro-working-principles/scripts/pr.sh
qa=$skills/maestro-qa-lead/scripts
s=$(mktemp -d)
trap 'rm -rf "$s"' EXIT
cd "$s"
git init -q -b main
git -c user.name=t -c user.email=t@t commit -q --allow-empty -m base
H=$(git -c user.name=t -c user.email=t@t commit-tree -p HEAD -m head 'HEAD^{tree}')
git remote add origin .
export PATH="$s:$PATH" H M=2222222222222222222222222222222222222222
unset MAESTRO_GH_MODE
printf '#!/bin/sh\nexit 0\n' >./sleep
chmod +x sleep
cat >gh <<'GH'
#!/usr/bin/env bash
set -eu
echo "$*" >>calls
case "$*" in
"api graphql"*)
	if [ -f available ]; then echo '{"data":{"viewer":{"login":"me"}}}'; exit 0; fi
	echo "gh: Forbidden (HTTP 403)" >&2; exit 1 ;;
"api user"*) echo me ;;
"api --paginate "*/issues/7/comments)
	jq -n --arg h "$H" '["Review: GO at ", "QA: pass at "] | map({user:{login:"me"}, body:(. + $h)})' ;;
"api repos/{owner}/{repo}") echo '{"default_branch":"main"}' ;;
"api "*/pulls\?state=all\&per_page=100\&page=1)
	echo '[{"number":7,"state":"closed","merged_at":"date","head":{"ref":"topic"}},{"number":8,"state":"closed"}]' ;;
"api "*/issues/7/comments" -F body=@"*" --jq .id") echo 42 ;;
"api -X PATCH "*/pulls/7" -F body=@body") touch edited ;;
"api -X POST "*/issues/7/labels" -f labels[]=docs") touch added ;;
"api -X DELETE "*/issues/7/labels/old%20label) touch removed ;;
"api "*/pulls/7)
	sha=$H merged=false mergeable=null
	if [ -f moved ]; then sha=$M; fi
	if [ -f merged ]; then merged=true; fi
	if [ -f viewed ]; then mergeable=true; fi
	touch viewed
	jq -n --arg h "$sha" --arg m "$M" --argjson merged "$merged" --argjson able "$mergeable" '{
		number:7, html_url:"pr-url", state:(if $merged then "closed" else "open" end), merged:$merged, merge_commit_sha:$m,
		head:{ref:"topic",sha:$h,repo:{id:1}},base:{ref:"main",repo:{id:1}},mergeable:$able,
		user:{login:"writer"},labels:[{name:"docs"}],body:"No visible UI change\nRevert: revert merge"}' ;;
"api --paginate "*/pulls/7/files*) echo '[{"filename":"README.md"}]' ;;
"api -X PUT "*/pulls/7/merge*)
	[[ " $* " == *" sha=$H "* ]] || exit 9
	if [ -f pending ]; then echo 'HTTP 405' >&2; exit 1; fi
	if [ -f race ]; then touch moved; echo 'HTTP 409' >&2; exit 1; fi
	touch merged
	echo "{\"merged\":true,\"sha\":\"$M\"}" ;;
"api "*/git/ref/heads/topic) echo "{\"object\":{\"sha\":\"$H\"}}" ;;
"api -X DELETE "*/git/refs/heads/topic) test -f merged; touch deleted ;;
"api repos/{owner}/{repo}/branches/main") echo '{"protection":{"required_status_checks":{"contexts":["lint"]}}}' ;;
"api --paginate "*/rules/branches/main) echo '[{"type":"required_status_checks","parameters":{"required_status_checks":[{"context":"build"}]}}]' ;;
"api --paginate "*/commits/"$H"/check-runs*)
	if [ -f passed ]; then echo '{"check_runs":[{"name":"build","status":"completed","conclusion":"success"}]}'
	else echo '{"check_runs":[{"name":"build","status":"in_progress","conclusion":null}]}'; fi ;;
"api --paginate "*/commits/"$H"/status*) echo '{"statuses":[{"context":"lint","state":"success"}]}' ;;
"api -X POST "*/pulls*" -f base=main "*"head=topic"*"title=Test"*"body=@body"*) echo '{"html_url":"pr-url"}' ;;
"pr view 7 --json number") echo '{"number":7}' ;;
*) echo "unexpected gh $*" >&2; exit 9 ;;
esac
GH
chmod +x gh
bash "$helper" view 7 --json headRefOid,mergeable,labels,author |
	jq -e '.headRefOid == env.H and .mergeable == "MERGEABLE" and .labels[0].name == "docs" and .author.login == "writer"' >/dev/null
[ "$(grep -c '/pulls/7$' calls)" = 2 ]
echo 'ok: REST view polls null mergeability'
bash "$skills/maestro-software-engineer/scripts/pr-body-lint.sh" 7 | grep -qx ok
echo 'ok: REST body and diff'
bash "$helper" list --state all --limit 1000 --json number,state,headRefName |
	jq -e '.[0] == {number:7,state:"MERGED",headRefName:"topic"} and .[1].state == "CLOSED"' >/dev/null
echo 'ok: REST list distinguishes merged and closed'
bash "$skills/maestro-working-principles/scripts/post-verdict.sh" 7 "$H" - <<<"Review: GO at $H" 2>err | grep -qx 42
echo 'ok: REST verdict checks head and posts comment'
bash "$helper" checks 7 --json name,bucket |
	jq -e 'map({(.name):.bucket}) | add == {"build":"pending","lint":"pass"}' >/dev/null
echo 'ok: REST checks pending and status success'
echo text >body
[ "$(bash "$helper" create --base main --head topic --title Test --body-file body)" = pr-url ]
echo 'ok: REST create'
bash "$helper" edit 7 --body-file body --add-label docs --remove-label 'old label' | grep -qx pr-url
[ -f edited ] && [ -f added ] && [ -f removed ] || exit 1
echo 'ok: REST edits body and labels'
touch pending
rc=0
bash "$qa/merge-reviewed.sh" 7 "$H" main "$(git rev-parse HEAD)" 2>err || rc=$?
[ "$rc" = 5 ] && grep -q 'required checks pending: build$' err || { cat err; exit 1; }
echo 'ok: REST merge-reviewed reports pending required checks'
rm pending
touch passed
bash "$helper" checks 7 --required --json name,bucket |
	jq -e 'map({(.name):.bucket}) | add == {"build":"pass","lint":"pass"}' >/dev/null
echo 'ok: REST check run succeeds'
touch race
rc=0
bash "$qa/merge-reviewed.sh" 7 "$H" main "$(git rev-parse HEAD)" 2>err || rc=$?
[ "$rc" = 1 ] && grep -q "head $M" err && [ ! -e deleted ] || { cat err; exit 1; }
rm moved
rc=0
bash "$qa/merge-gate.sh" 7 2>err || rc=$?
[ "$rc" = 5 ] && grep -q '409' err && [ ! -e deleted ] || { cat err; exit 1; }
echo 'ok: REST changed head returns 409 and keeps branch'
rm race moved
: >calls
[ "$(bash "$qa/merge-gate.sh" 7)" = "$M" ]
[ -f deleted ]
[ "$(awk '/\/pulls\/7$/ {reads++} /^api -X PUT / {print reads; exit}' calls)" = 2 ]
echo 'ok: REST merge uses the last checked target for branch cleanup'
[ "$(grep -c '^api graphql' calls)" = 1 ]
echo 'ok: REST merge pins reviewed sha, deletes branch and probes once'
touch available
: >calls
bash "$helper" view 7 --json number | grep -q number
grep -qx 'pr view 7 --json number' calls
echo 'ok: available GraphQL keeps gh pr'
: >calls
MAESTRO_GH_MODE=graphql bash "$helper" view 7 --json number | grep -q number
MAESTRO_GH_MODE=rest bash "$helper" view 7 --json number | grep -q number
[ "$(wc -l <calls)" -eq 2 ]
echo 'ok: mode overrides skip probe'
