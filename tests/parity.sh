#!/usr/bin/env bash
# parity.sh [<ref>]: compare script output on the same throwaway repos.
#   With <ref>, <ref>'s scripts against this tree's, with no settings file.
#   Run it by hand for a PR that must change nothing there; a later change
#   that means to change output differs, so check.sh never passes a ref.
#   With none, this tree's scripts with no settings file against the same
#   scripts with one that sets nothing.
# Exit codes, stdout, stderr and review prep's files must match once temp
# paths, run names and times are masked.
set -u
repo=$(cd "$(dirname "$0")/.." && pwd -P)
ref=${1-}
s=$(mktemp -d)
s=$(cd "$s" && pwd -P)
trap 'rm -rf "$s"' EXIT
new=$repo/skills old=$repo/skills
if [ -n "$ref" ]; then
	mkdir "$s/old"
	git -C "$repo" archive "$ref" skills >"$s/old.tar" && tar -xf "$s/old.tar" -C "$s/old" || exit 2
	old=$s/old/skills
fi
export HOME=$s GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
export TMPDIR=$s/tmp FX=$s/fx MAESTRO_GH_MODE=graphql
unset GH_REPO GH_HOST APP_DATA
mkdir -p "$TMPDIR" "$FX" "$s/bin" "$s/res"
cat >"$s/bin/gh" <<'GH'
#!/usr/bin/env bash
case "$1 $2" in
"api user") echo me ;;
"repo view") echo main ;;
"pr view") if [[ $* == *"--jq .headRefOid"* ]]; then jq -r .headRefOid "$FX/pr.json"; else cat "$FX/pr.json"; fi ;;
"api --paginate") cat "$FX/comments.json" ;;
"auth status" | "api graphql" | 'api repos/{owner}/{repo}') ;;
*) echo "gh stand-in: $*" >&2; exit 9 ;;
esac
GH
printf '#!/usr/bin/env bash\necho "curl $*"\nprintf 204\n' >"$s/bin/curl"
chmod +x "$s/bin/gh" "$s/bin/curl"
export PATH=$s/bin:$PATH

git init -q --bare "$s/origin.git"
git -C "$s/origin.git" symbolic-ref HEAD refs/heads/main
git clone -q "$s/origin.git" "$s/w" 2>/dev/null
cd "$s/w" || exit 2
git checkout -q -b main
echo one >a.txt
git add a.txt
git commit -qm base
git push -q origin main main:dev
git clone -q "$s/origin.git" "$s/trusted"
git worktree add -q -b maestro/x "$s/p"
cd "$s/p" || exit 2
mkdir -p docs db/migrations skills/x .github/workflows
echo two >a.txt
for f in docs/a.md db/migrations/1.sql skills/x/SKILL.md .github/workflows/ci.yml package.json app.ts a.test.ts notes.txt; do echo x >"$f"; done
git add -A
git commit -qm change
git push -q origin maestro/x
H=$(git rev-parse HEAD)
o=0123456789abcdef0123456789abcdef01234567
printf 'No visible UI change\nRevert: revert the merge\n' >"$s/body.md"

pr() { # pr <state> <fork> <comment>...
	jq -n --arg h "$H" --arg st "$1" --argjson fork "$2" '{number: 1, url: "https://example.invalid/pull/1", title: "t", body: "", state: $st, isDraft: false,
		headRefName: "maestro/x", headRefOid: $h, baseRefName: "main", isCrossRepository: $fork, mergeCommit: null, autoMergeRequest: null}' >"$FX/pr.json"
	shift 2
	jq -n '[$ARGS.positional[] | {id: 1, author_association: "OWNER", user: {login: "me"}, body: .}]' --args "$@" >"$FX/comments.json"
}
mask() {
	LC_ALL=C sed -E -e "s#$old#SKILLS#g; s#$new#SKILLS#g; s#$TMPDIR/tmp\.[A-Za-z0-9]+#TMP#g; s#/(tmp|var)/[^ ]*/tmp\.[A-Za-z0-9]+/tmp/tmp\.[A-Za-z0-9]+#TMP#g" \
		-e 's/qa-pr-1-[a-z]{6}/RUN/g; s/review-pr-1-[0-9]+/RUN/g; s/^S=[0-9]+$/S=N/; s/\(PID [0-9]+\)//' \
		-e 's/^(maestro_version_warn=).*/\1/'
}
one() { # one <out> <skills> <script> <args>...: run it once, masked
	local out=$1 skills=$2 script=$3 c
	shift 3
	(cd "$s/p" && env ${with[@]+"${with[@]}"} bash "$skills/$script" "$@" </dev/null) >"$s/1" 2>"$s/2"
	{
		echo "exit $?"
		mask <"$s/1"
		echo "-- stderr"
		mask <"$s/2"
		c=$(sed -n 's/^C=//p' "$s/1")
		if [ -n "$c" ]; then for f in "$c"/*; do echo "-- ${f##*/}"; mask <"$f"; done; fi
	} >"$out"
	git -C "$s/w" worktree list --porcelain | sed -n 's/^worktree //p' | grep "^$TMPDIR/" | while IFS= read -r c; do git -C "$s/w" worktree remove --force "$c"; done
}
fail=0 n=0 with=()
same() { # same <name> <exit both must give> <script> <args>...
	local name=$1 code=$2
	shift 2
	rm -rf "$s/w/.maestro"
	one "$s/res/a" "$old" "$@"
	if [ -z "$ref" ]; then mkdir "$s/w/.maestro" && printf '# nothing set\nSettings format: 1\n' >"$s/w/.maestro/project.conf"; fi
	one "$s/res/b" "$new" "$@"
	n=$((n + 1))
	if [ "$(head -n 1 "$s/res/a")" = "exit $code" ] && cmp -s "$s/res/a" "$s/res/b"; then echo "ok   $name"
	else
		echo "FAIL $name (want exit $code)"
		diff "$s/res/a" "$s/res/b" || true
		fail=1
	fi
}
publish() {
	if [ -n "$1" ]; then printf '%s\n' "$1" >"$s/trusted/AGENTS.md"; else rm -f "$s/trusted/AGENTS.md"; fi
	git -C "$s/trusted" add -A
	git -C "$s/trusted" diff --cached --quiet && return 0
	git -C "$s/trusted" commit -qm notes && git -C "$s/trusted" push -q origin main &&
		git fetch -q origin main:refs/remotes/origin/main || exit 2
}
publish_lists() {
	publish "$(grep -E 'Round cap:' "$s/w/AGENTS.md" 2>/dev/null
		grep -E 'Sandbox env:|Production data:' "$s/p/AGENTS.md")"
}
notes() { # notes <main checkout's AGENTS.md> [<this worktree's>]
	local declaration
	rm -f "$s/w/AGENTS.md" "$s/p/AGENTS.md"
	# With a file, a base branch origin/main doesn't confirm is an error, so
	# the run with no ref leaves that line out.
	[ -z "$1" ] || printf '%b' "$1" | if [ -n "$ref" ]; then cat; else grep -v 'Base branch: `dev`'; fi >"$s/w/AGENTS.md"
	[ -z "${2-}" ] || printf '%b' "$2" >"$s/p/AGENTS.md"
	declaration=$(cat "$s/w/AGENTS.md" 2>/dev/null)
	if [ -n "$ref" ] && [ -z "$declaration" ]; then declaration=$(grep 'Base branch:' "$s/p/AGENTS.md" 2>/dev/null); fi
	publish "$declaration"
}
wp=maestro-working-principles/scripts qa=maestro-qa-lead/scripts prep=maestro-code-review/scripts/review-prep.sh
lint=maestro-software-engineer/scripts/pr-body-lint.sh
prune=maestro-prune/scripts/prune-safe.sh

pr OPEN false
notes ''
same "base-branch, no notes" 0 $wp/base-branch.sh
same "preflight, no notes" 0 $wp/preflight.sh
same "sandbox-guard, no notes" 3 $wp/sandbox-guard.sh -- echo RAN
same "post-release, no notes" 0 $qa/post-release.sh
same "pr-body-lint, no notes" 0 $lint --file "$s/body.md"
same "prune-safe, no notes" 0 $prune --dry-run
same "merge-gate, no verdicts" 1 $qa/merge-gate.sh --dry-run 1
same "qa-gate, no verdict" 3 $qa/qa-gate.sh 1 "$H" no
same "qa-gate, final round" 0 $qa/qa-gate.sh 1 "$H" yes
same "review-prep, no notes" 0 $prep 1
same "review-prep --qa, no notes" 0 $prep --qa 1
same "review-prep --check-conflicts" 0 $prep --check-conflicts 1
pr OPEN false "Kickback: 1 blockers at $o"$'\n'"- F1 [blocker, auto-fix] a.txt:1 (criterion 2): x" "Escalation: review at $o: round cap" "QA: pass at $o"
same "review-prep, after a round cap" 0 $prep 1
pr OPEN true
same "review-prep, a fork" 0 $prep 1
pr OPEN false "Review: GO at $H (PR u), tier 1, gated on $o" "QA: pass at $H (PR u), tier 1, on main at $o"
same "qa-gate, a GO" 0 $qa/qa-gate.sh 1 "$H" no
same "merge-gate, both passed" 0 $qa/merge-gate.sh --dry-run 1
pr OPEN false "Kickback: 1 blockers at $H"
same "qa-gate, a Kickback" 1 $qa/qa-gate.sh 1 "$H" yes

pr OPEN false
notes '- Base branch: `dev`\n- `Round cap:` 3\n- `Parallel QA: yes`\nPost-release check: https://a.invalid/x\n' \
	'- Sandbox env: `APP_DATA`\nProduction data: /srv/prod postgres://db.invalid/app\n'
same "base-branch, notes" 0 $wp/base-branch.sh
same "preflight, notes" 0 $wp/preflight.sh
same "post-release, notes" 0 $qa/post-release.sh
same "pr-body-lint, notes" 0 $lint --file "$s/body.md"
same "prune-safe, notes" 0 $prune --dry-run
same "merge-gate, notes name another base" 1 $qa/merge-gate.sh --dry-run 1
same "qa-gate, notes" 0 $qa/qa-gate.sh 1 "$H" no
same "review-prep, notes name another base" 0 $prep 1
publish_lists
same "review-prep, notes" 0 $prep 1 main
same "review-prep --qa, notes" 0 $prep --qa 1 main
same "sandbox-guard, an unset var" 1 $wp/sandbox-guard.sh -- echo RAN
export APP_DATA=postgres://db.invalid/app
same "sandbox-guard, production" 1 $wp/sandbox-guard.sh -- echo RAN
export APP_DATA=$s/data
same "sandbox-guard, clean" 0 $wp/sandbox-guard.sh -- echo RAN
unset APP_DATA
# Every word either script holds, as the caller's own variable: the guard
# reads each and hands it to the command as it was.
with=(APP_DATA="$s/data")
words=$(cat "$old/$wp/sandbox-guard.sh" "$new/$wp/sandbox-guard.sh" | grep -oE '[a-z][a-z_]*' | sort -u)
for w in $words; do with+=("$w=x"); done
same "sandbox-guard, the command's variables" 0 $wp/sandbox-guard.sh -- sh -c 'env | grep "^[a-z][a-z_]*=" | sort'
notes '' "Sandbox env: $(tr '\n' ' ' <<<"$words")\nProduction data: /srv/prod\n"
publish_lists
same "sandbox-guard, vars named like its own" 1 $wp/sandbox-guard.sh -- echo RAN
with=()
notes '' 'Sandbox env: APP_DATA\nProduction data: /srv/prod\n'
same "sandbox-guard, usage" 2 $wp/sandbox-guard.sh --
notes 'Base branch: bad..ref\nRound cap: lots\nParallel QA: no\nPost-release check: nope\n' 'Sandbox env: none\n'
same "base-branch, bad notes" 2 $wp/base-branch.sh
same "preflight, bad notes" 0 $wp/preflight.sh
same "post-release, bad notes" 0 $qa/post-release.sh
same "pr-body-lint, bad notes" 6 $lint --file "$s/body.md"
same "qa-gate, notes say no" 3 $qa/qa-gate.sh 1 "$H" no
same "review-prep, bad base" 2 $prep 1
publish_lists
same "review-prep, bad round cap" 1 $prep 1 main
same "sandbox-guard, none" 0 $wp/sandbox-guard.sh -- echo RAN
notes '' 'Base branch: dev\nRound cap: 9\nParallel QA: yes\n'
# With a file, this worktree's notes never name the base.
[ -z "$ref" ] || same "base-branch, this worktree's notes" 0 $wp/base-branch.sh
# With a file, only the base branch's notes start QA early.
[ -z "$ref" ] || same "qa-gate, this worktree's notes" 0 $qa/qa-gate.sh 1 "$H" no
publish ''
same "review-prep, this worktree's notes" 0 $prep 1 main

[ "$fail" = 0 ] && echo "ok: parity, $n cases${ref:+ against $(git -C "$repo" rev-parse "$ref")}"
exit "$fail"
