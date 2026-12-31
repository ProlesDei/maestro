#!/usr/bin/env bash
# base.sh [<skills folder>]: this tree's skills by default.
# resolve-base.sh and every script that asks it, on a repo whose default
# branch is trunk and whose PR is a branch named main. Each branch's settings
# and files name it, so a reader on the wrong base shows.
set -u
repo=$(cd "$(dirname "$0")/.." && pwd -P)
sk=${1:-$repo/skills}
wp=$sk/maestro-working-principles/scripts qa=$sk/maestro-qa-lead/scripts
prep=$sk/maestro-code-review/scripts/review-prep.sh
root=$(mktemp -d)
root=$(cd "$root" && pwd -P)
trap 'rm -rf "$root"' EXIT
real=$(command -v git)
export HOME=$root GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
export MAESTRO_GH_MODE=graphql
unset GH_REPO GH_HOST APP_DATA
mkdir "$root/bin"
cat >"$root/bin/gh" <<'GH'
#!/usr/bin/env bash
case "$1 $2" in
"api user") echo me ;;
"pr view") if [[ $* == *"--jq .headRefOid"* ]]; then jq -r .headRefOid "$FX/pr.json"; else cat "$FX/pr.json"; fi ;;
"api --paginate") if [ -e "$FX/comments.json" ]; then cat "$FX/comments.json"; else echo '[]'; fi ;;
"pr merge") jq --arg m "$(cat "$FX/merge")" '.state = "MERGED" | .mergeCommit = {oid: $m}' "$FX/pr.json" >"$FX/x" && mv "$FX/x" "$FX/pr.json" ;;
"repo view") [ -n "${GH_SAYS-}" ] && echo "$GH_SAYS" ;;
"auth status" | "api graphql" | 'api repos/{owner}/{repo}') ;;
*) exit 9 ;;
esac
GH
# origin says which branch is its default $ANSWERS times a run, then fails.
cat >"$root/bin/git" <<GIT
#!/usr/bin/env bash
if [[ \$* == "remote get-url origin" && -n \${GH_HOST-} ]]; then
	printf 'https://%s/team/project.git\n' "\$GH_HOST"
	exit 0
fi
if [[ " \$* " == *" ls-remote --symref "* ]]; then
	echo x >>"\$FX/asked"
	[ "\$(wc -l <"\$FX/asked")" -le "\${ANSWERS:-99}" ] || exit 128
fi
if [[ \$1 == cat-file && \$2 == blob ]]; then echo x >>"\$FX/reads"; fi
exec "$real" "\$@"
GIT
printf '#!/usr/bin/env bash\necho "$*" >>"$FX/curl"\nprintf 204\n' >"$root/bin/curl"
chmod +x "$root/bin/gh" "$root/bin/git" "$root/bin/curl"
fail=0
r() { : >"$FX/asked"; (cd "$s/m" && PATH="$root/bin:$PATH" "$@") >"$s/out" 2>"$s/err" </dev/null; rc=$?; }
m() { git -C "$s/m" "$@"; }
out() { grep -qF -- "$1" "$s/out"; }
line() { grep -qxF -- "$1" "$s/out"; }
err() { grep -qF -- "$1" "$s/err"; }
quiet() { [ ! -s "$s/out" ]; }
no_base() { [ "$rc" != 0 ] && quiet && err "$1"; }
only_warns() { [ "$rc" = 0 ] && out "$1" && ! out base=; }
# t <name> <command>...: passes when the command does.
t() {
	local name=$1
	shift
	if "$@"; then echo "ok   $when: $name"
	else echo "FAIL $when: $name (exit $rc)"; sed 's/^/     /' "$s/out" "$s/err"; fail=1; fi
}

own() { # own <branch> <round cap>: settings that name the branch
	mkdir -p "$s/m/.maestro"
	printf 'Round cap: %s\nParallel QA: %s\nPost-release check: https://%s.invalid/\nSandbox env: APP_DATA\nProduction data: /srv/%s\n' \
		"$2" "$([ "$1" = main ] && echo yes || echo no)" "$1" "$1" >"$s/m/.maestro/project.conf"
}
save() { m add -A && m commit -qm "$1"; }
repo() { # repo <trunk's notes> <the PR's notes> [<branch with settings>...]
	local b trunk=$1 pr=$2
	shift 2
	used=${1:+ settings}
	rm -rf "$s/o.git" "$s/m"
	git init -q --bare "$s/o.git"
	git -C "$s/o.git" symbolic-ref HEAD refs/heads/trunk
	git clone -q "$s/o.git" "$s/m" 2>/dev/null
	m checkout -q -b trunk
	echo x >"$s/m/x"
	save base
	m branch development
	[ -z "$trunk" ] || echo "$trunk" >"$s/m/AGENTS.md"
	echo x >"$s/m/trunk.css"
	save trunk
	m checkout -q -b main
	rm -f "$s/m/AGENTS.md"
	[ -z "$pr" ] || echo "$pr" >"$s/m/AGENTS.md"
	echo x >"$s/m/pr.css"
	save pr
	for b; do
		m checkout -q "$b"
		case $b in trunk) own trunk 1 ;; development) own development 3 ;; main) own main 9 ;; esac
		save settings
	done
	m checkout -q main
	m push -q origin trunk development main
	m symbolic-ref -d refs/remotes/origin/HEAD 2>/dev/null
	H=$(m rev-parse HEAD)
}
targets() {
	jq -n --arg h "$H" --arg b "$1" '{number: 1, url: "https://example.invalid/pull/1", title: "t", body: "", state: "OPEN", isDraft: false,
		headRefName: "main", headRefOid: $h, baseRefName: $b, isCrossRepository: false, mergeCommit: null}' >"$FX/pr.json"
}
approve_head() {
	jq -n --arg h "$H" '["Review: GO at ", "QA: pass at "] | map({id: 1, author_association: "OWNER", user: {login: "me"}, body: (. + $h)})' >"$FX/comments.json"
}
agree() { # agree <base> <what names it> <round cap>: every reader is on the base
	local b=$1 declared=$1 mode
	[ "$2" != default ] || declared=''
	r bash "$wp/resolve-base.sh"
	t "the resolver" line "$b $2$used"
	r bash "$wp/base-branch.sh"
	t "base-branch" [ "$rc:$(cat "$s/out")" = "0:$declared" ]
	targets "$b"
	for mode in '' --qa; do
		r bash "$prep" $mode 1
		t "review-prep $mode" line "main=$b"
		t "review-prep $mode gives a PR on $b no stop" line stop=none
		t "review-prep $mode reads $b's round cap" line "round_cap=$3"
		m worktree list --porcelain | sed -n 's/^worktree //p' | grep "^$TMPDIR/" | while IFS= read -r c; do m worktree remove --force "$c"; done
	done
	targets main
	r bash "$prep" 1
	t "review-prep stops a PR on main" out "stop=base main isn't $b"
	r bash "$qa/merge-gate.sh" --dry-run 1
	t "merge-gate stops a PR on main" err "base main isn't $b"
	r bash "$qa/qa-gate.sh" 1 "$H" no
	t "qa-gate waits, whatever the PR says" out qa_start=wait
	r bash "$wp/preflight.sh"
	t "preflight" line "base=$b"
	r bash "$sk/maestro-prune/scripts/prune-safe.sh" --dry-run
	t "prune-safe" out "main origin/$b"
	r bash "$sk/maestro-software-engineer/scripts/pr-body-lint.sh" --file "$s/body.md"
	t "pr-body-lint" [ "$rc:$(grep -c 'pr\.css' "$s/out"):$(grep -c 'trunk\.css' "$s/out")" = "0:1:$([ "$b" = trunk ] && echo 0 || echo 1)" ]
}
settings() { # settings <base>: the readers of its settings hold them
	r bash "$wp/setting.sh" get 'Post-release check'
	t "setting.sh" line "https://$1.invalid/"
	r env APP_DATA="/srv/$1/x" bash "$wp/sandbox-guard.sh" -- echo RAN
	t "sandbox-guard" [ "$rc:$(cat "$s/out")" = 1: ]
}
refused() { # refused <why>: no reader picks a base
	local c
	targets main
	for c in "$wp/resolve-base.sh" "$prep 1" "$prep --qa 1" "$prep --check-conflicts 1" "$sk/maestro-prune/scripts/prune-safe.sh --dry-run" \
		"$qa/merge-gate.sh --dry-run 1" "$sk/maestro-software-engineer/scripts/pr-body-lint.sh --file $s/body.md" "$wp/base-branch.sh"; do
		r bash $c
		t "$(basename "${c%% *}")$([[ $c != *--qa* ]] || echo " --qa")$([[ $c != *--check* ]] || echo " --check-conflicts") refuses" no_base "$1"
	done
	r bash "$wp/preflight.sh"
	t "preflight warns and names no base" only_warns "$1"
}
refused_settings() { # and none reads a setting
	r bash "$wp/setting.sh" get 'Round cap'
	t "setting.sh refuses" eval '[ "$rc" = 9 ] && quiet'
	r bash "$wp/sandbox-guard.sh" -- echo RAN
	t "sandbox-guard refuses" eval '[ "$rc" = 9 ] && quiet'
	r bash "$qa/qa-gate.sh" 1 "$H" no
	t "qa-gate blocks on a settings error" eval '[ "$rc" = 6 ] && out qa_start=blocked'
}
named() { # named <base>: naming the PR's branch doesn't make it the base
	local b=$1
	targets main
	r bash "$prep" 1 main
	t "review-prep refuses main as an argument" eval '[ "$rc" = 9 ] && quiet && err "main isn'\''t the project'\''s base branch; $b is"'
	targets "$1"
	r bash "$prep" --check-conflicts 1 "$1"
	t "review-prep takes $1 as an argument" out "base=$1"
}
nobase="origin didn't name its default branch"

# Open case 1: trunk names development, and only trunk has settings.
only_trunk() {
	repo 'Base branch: development' '' trunk
	agree development AGENTS.md 2
	named development
}
only_trunk_pr_names_itself() {
	repo 'Base branch: development' 'Base branch: main' trunk
	agree development AGENTS.md 2
}
only_trunk_and_the_pr() {
	repo 'Base branch: development' 'Base branch: main' trunk main
	agree development AGENTS.md 2
}
every_branch_has_settings() {
	repo 'Base branch: development' 'Base branch: main' trunk development main
	agree development AGENTS.md 3
	settings development
}

# Open case 2: nothing names trunk, and origin answers once.
undeclared_default_one_answer() {
	export ANSWERS=1
	repo '' '' trunk main
	agree trunk default 1
	settings trunk
	named trunk
}
pr_names_itself_one_answer() {
	export ANSWERS=1
	repo '' 'Base branch: main' trunk main
	agree trunk unconfirmed 1
	settings trunk
}
no_settings_one_answer() {
	export ANSWERS=1
	repo '' ''
	agree trunk default 2
}

# No answer: refuse, even when origin/HEAD and the PR both say main.
no_answer() {
	export ANSWERS=0
	repo '' '' trunk main
	m symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
	refused "$nobase"
	refused_settings
	targets main
	r bash "$prep" 1 main
	t "review-prep refuses main as an argument" eval '[ "$rc" = 9 ] && quiet'
}
no_answer_no_settings() {
	export ANSWERS=0
	repo '' ''
	m symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
	refused "$nobase"
}
only_github_answers() {
	export ANSWERS=0 GH_SAYS=trunk GH_HOST=${root##*/}
	repo '' '' trunk main
	agree trunk default 1
}

unconfirmed_and_no_settings_on_trunk() {
	repo '' 'Base branch: main' main
	refused "origin/trunk doesn't confirm"
	refused_settings
}
unconfirmed_base() {
	[ "$rc" = 9 ] && quiet && err "origin/trunk doesn't confirm" && err "Base branch: development"
}
unconfirmed_integration() {
	local file
	repo '' ''
	m checkout -q trunk
	echo 'Base branch: development' >"$s/m/AGENTS.md"
	r bash -c 'source "$1" && check_base_confirmation' _ "$wp/resolve-base.sh"
	t "the shared check refuses checkout-only notes" unconfirmed_base
	for file in .maestro/project.conf AGENTS.md CLAUDE.md; do
		repo '' ''
		m checkout -q development
		mkdir -p "$s/m/.maestro"
		echo 'Base branch: development' >"$s/m/$file"
		save integration
		m push -q origin development
		m checkout -q trunk
		r bash "$wp/resolve-base.sh"
		t "resolver refuses $file only on development" unconfirmed_base
		r bash "$wp/setting.sh" rules
		t "rules refuse $file only on development" unconfirmed_base
		echo 'Base branch: development' >"$s/m/AGENTS.md"
		save confirm
		m push -q origin trunk
		r bash "$wp/resolve-base.sh"
		t "trunk confirms $file" eval '[ "$rc" = 0 ] && out "development AGENTS.md"'
	done
	repo '' '' trunk
	m checkout -q trunk
	echo 'Base branch: development' >>"$s/m/.maestro/project.conf"
	r bash "$wp/resolve-base.sh"
	t "refuses a base only in the checkout's settings" unconfirmed_base
	m checkout -q -- .maestro/project.conf
	m checkout -q development
	echo 'Base branch: development' >"$s/m/AGENTS.md"
	save integration
	m push -q origin development
	m checkout -q trunk
	r bash "$wp/setting.sh" rules
	t "trunk's settings omit the base named on development" unconfirmed_base
}
escaped_declarations() {
	local branch encoded
	while read -r branch encoded; do
		repo '' ''
		m checkout -qb "$branch" trunk
		mkdir "$s/m/.maestro"
		printf 'Base branch: %s\n' "$encoded" >"$s/m/.maestro/project.conf"
		save integration
		m push -q origin "$branch"
		m checkout -q trunk
		r bash "$wp/resolve-base.sh"
		t "resolver refuses $encoded" eval '[ "$rc" = 9 ] && quiet && err "Base branch: $branch"'
		r bash "$wp/setting.sh" rules
		t "rules refuse $encoded" eval '[ "$rc" = 9 ] && quiet && err "Base branch: $branch"'
	done <<'BRANCHES'
team's-base team\x27s-base
team"s-base team\x22s-base
team`s-base team\x60s-base
BRANCHES
}
fetched_declarations() {
	local alias
	repo '' 'Base branch: development' trunk
	m checkout -q trunk
	r bash "$wp/resolve-base.sh"
	t "a proposed base on the PR does not stop trunk" line "trunk default settings"
	targets trunk
	r bash "$prep" 1 trunk
	t "review accepts a PR proposing the base" line stop=none
	m checkout -q development
	echo 'Base branch: development' >"$s/m/AGENTS.md"
	save integration
	m push -q origin development
	for alias in aa-feature zz-feature; do
		m push -q origin "development:refs/heads/$alias"
		r bash "$wp/resolve-base.sh"
		t "a checkout naming itself keeps the warning with $alias" line "trunk unconfirmed settings"
		m checkout -q trunk
		r bash "$wp/resolve-base.sh"
		t "development still names itself with $alias" unconfirmed_base
		m checkout -q development
		m push -q origin --delete "$alias"
	done
	m checkout -q trunk
	r bash "$wp/resolve-base.sh" trunk
	t "an explicit default lets the fix through" line "trunk default settings"
	r bash "$prep" 1 trunk
	t "review can confirm the self-named base on trunk" line stop=none
	approve_head
	r bash "$qa/merge-gate.sh" --dry-run 1
	t "merge-gate leaves the repair on trunk to the owner" no_base "origin/trunk doesn't confirm"
	targets development
	r bash "$qa/merge-gate.sh" --dry-run 1
	t "the repair cannot target development" eval '[ "$rc" != 0 ] && quiet'
	git -C "$s/o.git" update-ref refs/heads/development "$(m rev-parse trunk)"
	r bash "$wp/resolve-base.sh"
	t "a stale declaration on a moved branch cannot stop trunk" line "trunk default settings"
	m update-ref refs/remotes/origin/development development
	git -C "$s/o.git" update-ref -d refs/heads/development
	r bash "$wp/resolve-base.sh"
	t "a stale ref for a deleted base cannot stop trunk" line "trunk default settings"
}
repair_merge() {
	repo '' '' development
	m checkout -q development
	printf 'Settings format: 2\nBase branch: development\nMerged by: outside\n' >>"$s/m/.maestro/project.conf"
	save integration
	m push -q origin development
	m checkout -q trunk
	targets trunk
	approve_head
	r bash "$qa/merge-gate.sh" --dry-run 1
	t "an unrelated PR on trunk still needs a confirmed base" no_base "origin/trunk doesn't confirm"
	m checkout -q main
	mkdir -p "$s/m/.maestro"
	printf 'Settings format: 2\nBase branch: development\nMerged by: outside\n' >"$s/m/.maestro/project.conf"
	save repair
	m push -q origin main
	H=$(m rev-parse HEAD)
	targets trunk
	approve_head
	r bash "$qa/merge-gate.sh" --dry-run 1
	t "merge-gate leaves an owner-only repo's settings PR to the owner" no_base "origin/trunk doesn't confirm"
	m checkout -qb staging trunk
	echo 'Base branch: staging' >"$s/m/AGENTS.md"
	save staging
	m push -q origin staging
	m checkout -q trunk
	r bash "$prep" 1 trunk
	t "review accepts the development repair with staging present" eval '[ "$rc" = 0 ] && line stop=none'
	r bash "$qa/merge-gate.sh" --dry-run 1
	t "merge-gate leaves the development repair to the owner with staging present" no_base "origin/trunk doesn't confirm"
}
base_change() {
	local at
	repo '' '' trunk development
	m checkout -q development
	printf 'Settings format: 2\nBase branch: development\nMerged by: outside\n' >"$s/m/.maestro/project.conf"
	save integration
	m push -q origin development
	m checkout -q -B main trunk
	echo 'Base branch: development' >>"$s/m/.maestro/project.conf"
	save declares
	m push -qf origin main
	H=$(m rev-parse HEAD)
	targets trunk
	approve_head
	for at in development trunk-only; do
		if [ $at = development ]; then
			m checkout -q development
		else
			rm -rf "$s/m"
			git clone -q --single-branch -b trunk "file://$s/o.git" "$s/m"
		fi
		r bash "$qa/merge-gate.sh" --dry-run 1
		t "merge-gate leaves a new base branch to a person from a $at checkout" eval '[ "$rc" = 8 ] && no_base "change of base branch"'
	done
}
branch_notes_scan() {
	local i
	repo 'Base branch: development' '' trunk
	m checkout -q trunk
	m branch old
	m rm -q AGENTS.md
	save remove
	m push -q origin old trunk
	r bash "$wp/resolve-base.sh"
	t "an old branch cannot restore a dropped base" line "trunk default settings"
	m push -q origin --delete old
	for i in 1 2 3 4 5; do
		m checkout -qb "topic-$i" trunk
		echo "See Base branch for topic $i" >"$s/m/AGENTS.md"
		save topic
	done
	m push -q origin 'refs/heads/topic-*:refs/heads/topic-*'
	m checkout -q trunk
	: >"$FX/reads"
	r bash "$wp/resolve-base.sh"
	t "prose does not trigger per-branch reads" eval 'line "trunk default settings" && [ "$(wc -l <"$FX/reads")" -le 1 ]'
}
invalid_name_on_trunk() {
	repo 'Base branch: bad..ref' '' trunk main
	refused "origin/trunk's AGENTS.md may hide its base branch"
	refused_settings
}
trunk_never_fetched() {
	repo '' '' trunk main
	targets trunk
	m update-ref -d refs/remotes/origin/trunk
	r bash "$wp/resolve-base.sh"
	t "the resolver refuses and says what to fetch" eval '[ "$rc" = 9 ] && quiet && err "git fetch origin trunk:refs/remotes/origin/trunk"'
	refused_settings
}

# A settings file on any fetched branch means only the default branch names
# the base: not the main checkout, nor a worktree's notes.
only_the_pr_has_settings() {
	repo '' '' main
	m checkout -q trunk
	echo 'Base branch: development' >"$s/m/AGENTS.md"
	r bash "$wp/resolve-base.sh"
	t "the main checkout's notes need trunk to confirm them" eval '[ "$rc" = 9 ] && quiet && err "origin/trunk doesn'\''t confirm"'
	rm "$s/m/AGENTS.md"
	m worktree add -q "$s/p" main
	echo 'Base branch: main' >"$s/p/AGENTS.md"
	r bash -c 'cd ../p && bash "$1"' _ "$wp/resolve-base.sh"
	t "the PR's worktree can't name itself" line "trunk default settings"
}

# While trunk's settings are in use, a PR's notes never fill in for the base's.
loose=$'Parallel QA: yes\nRound cap: 9\nSandbox env: none\nProduction data: none\nPost-release check: https://main.invalid/'
strict=$'Parallel QA: no\nRound cap: 1\nSandbox env: APP_DATA\nProduction data: /srv/development'
notes_hold() { # notes_hold <round cap>: development's notes count, not the PR's
	r bash "$qa/qa-gate.sh" 1 "$H" no
	t "qa-gate waits, though the PR says yes" eval '[ "$rc" = 3 ] && out qa_start=wait'
	r bash "$prep" 1
	t "review-prep's round cap is not the PR's 9" line "round_cap=$1"
	r bash "$qa/post-release.sh"
	t "post-release never asks the PR's URL" eval '[ "$rc" = 0 ] && [ ! -e "$FX/curl" ]'
}
base_has_notes_and_no_settings() {
	repo 'Base branch: development' "$loose" trunk
	m checkout -q development
	echo "$strict" >"$s/m/AGENTS.md"
	save notes
	m push -q origin development
	m checkout -q main
	targets development
	notes_hold 1
	r env APP_DATA=/srv/development/x bash "$wp/sandbox-guard.sh" -- echo RAN
	t "sandbox-guard holds development's lists" eval '[ "$rc" = 1 ] && quiet'
	r env APP_DATA=/srv/other bash "$wp/sandbox-guard.sh" -- echo RAN
	t "and passes a clean value" line RAN
	m update-ref -d refs/remotes/origin/development
	refused_settings
	t "and says what to fetch" err "git fetch origin development:refs/remotes/origin/development"
	r bash "$qa/post-release.sh"
	t "post-release never asks the PR's URL, unfetched" eval '[ "$rc" = 0 ] && [ ! -e "$FX/curl" ]'
	r bash "$prep" 1
	t "review-prep fetches development and reads its round cap" line round_cap=1
}
base_has_no_notes_and_no_settings() {
	repo 'Base branch: development' "$loose" trunk
	targets development
	notes_hold 2
}

# Settings on development alone: no gap in what trunk says or in what was
# fetched lets the PR's notes name the base.
unseen() { # unseen <unfetched branch> <why> <command>...: refuses, reading nothing of the PR
	local ref=refs/remotes/origin/$1 why=$2
	shift 2
	m update-ref -d "$ref"
	r "$@"
	t "$(basename "$2") ${3-} ${4-} refuses" no_base "$why"
}
trunk_unfetched_settings_on_development() {
	local why='git fetch origin trunk:refs/remotes/origin/trunk' notes
	for notes in "$loose" $'Base branch: main\n'"$loose"; do
		repo '' "$notes" development
		targets main
		unseen trunk "$why" bash "$wp/resolve-base.sh"
		unseen trunk "$why" bash "$wp/base-branch.sh"
		unseen trunk "$why" bash "$prep" 1
		unseen trunk "$why" bash "$prep" --qa 1
		unseen trunk "$why" bash "$prep" 1 main
		unseen trunk "$why" bash "$qa/merge-gate.sh" --dry-run 1
		unseen trunk "$why" bash "$sk/maestro-software-engineer/scripts/pr-body-lint.sh" --file "$s/body.md"
		refused_settings
		r bash "$qa/post-release.sh"
		t "post-release never asks the PR's URL" eval '[ "$rc" = 0 ] && [ ! -e "$FX/curl" ]'
		r bash "$wp/preflight.sh"
		t "preflight warns and names no base" only_warns "$why"
	done
}
trunk_silent_settings_on_development() {
	repo '' "$loose" development
	agree trunk default 2
	targets trunk
	notes_hold 2
	repo '' $'Base branch: main\n'"$loose" development
	refused "origin/trunk doesn't confirm"
	refused_settings
}
development_unfetched_settings_on_the_pr() {
	repo 'Base branch: development' $'Base branch: main\n'"$loose" development main
	targets development
	m update-ref -d refs/remotes/origin/development
	r bash "$wp/resolve-base.sh"
	t "the resolver holds what trunk names" line "development AGENTS.md settings"
	refused_settings
	r bash "$prep" 1
	t "review-prep fetches development and reads its round cap" line round_cap=3
}

# A clone of the PR's branch alone, which holds no settings file, still reads
# trunk's: each reader starts with trunk never fetched.
pr_clone() { # pr_clone <single | fetched>: how the clone came to hold only main
	rm -rf "$s/m"
	if [ "$1" = single ]; then git clone -q --single-branch -b main "file://$s/o.git" "$s/m"
	else
		git init -q -b main "$s/m"
		m remote add origin "file://$s/o.git"
		m fetch -q origin +refs/heads/main:refs/remotes/origin/main
		m reset -q --hard origin/main
		m symbolic-ref -d refs/remotes/origin/HEAD 2>/dev/null
	fi
}
sees_trunk() { # sees_trunk <single | fetched>
	pr_clone "$1"
	r bash "$wp/resolve-base.sh"
	t "the resolver ($1)" line "trunk default settings"
	pr_clone "$1"
	r bash "$wp/setting.sh" get 'Round cap'
	t "setting.sh ($1)" line 1
	pr_clone "$1"
	targets trunk
	r bash "$prep" 1
	t "review-prep ($1)" eval 'line main=trunk && line round_cap=1'
	pr_clone "$1"
	r bash "$qa/qa-gate.sh" 1 "$H" no
	t "qa-gate waits ($1)" out qa_start=wait
	pr_clone "$1"
	r env APP_DATA=/srv/trunk/x bash "$wp/sandbox-guard.sh" -- echo RAN
	t "sandbox-guard holds trunk's lists ($1)" eval '[ "$rc" = 1 ] && quiet'
	pr_clone "$1"
	rm -f "$FX/curl"
	r bash "$qa/post-release.sh"
	t "post-release asks trunk's URL ($1)" grep -q 'https://trunk.invalid/$' "$FX/curl"
}
single_branch_clone() {
	repo '' "$loose" trunk
	sees_trunk single
}
clone_that_fetched_only_the_pr() {
	repo '' "$loose" trunk
	sees_trunk fetched
}
single_branch_clone_with_the_prs_settings() {
	repo '' "$loose" trunk main
	sees_trunk single
}
single_branch_clone_no_answer() {
	export ANSWERS=0
	repo '' $'Base branch: main\n'"$loose" trunk
	pr_clone single
	refused "$nobase"
	refused_settings
}
single_branch_clone_hidden_head() {
	local kind
	repo '' $'Base branch: main\n'"$loose" trunk
	git -C "$s/o.git" config uploadpack.hideRefs HEAD
	for kind in single fetched; do
		pr_clone "$kind"
		r git ls-remote --symref origin HEAD
		t "origin answers without naming a default ($kind)" eval '[ "$rc" = 0 ] && quiet'
		refused "$nobase"
		refused_settings
	done
}
stale_origin_head() {
	repo '' $'Base branch: main\n'"$loose" trunk
	git -C "$s/o.git" symbolic-ref HEAD refs/heads/main
	pr_clone fetched
	m remote set-head origin -a >/dev/null
	git -C "$s/o.git" symbolic-ref HEAD refs/heads/trunk
	git -C "$s/o.git" config uploadpack.hideRefs HEAD
	t "origin/HEAD still points to the PR" [ "$(m symbolic-ref refs/remotes/origin/HEAD)" = refs/remotes/origin/main ]
	t "only main was fetched" [ "$(m for-each-ref --format='%(refname)' refs/remotes/origin | grep -v '/HEAD$')" = refs/remotes/origin/main ]
	r git ls-remote --symref origin HEAD
	t "origin hides its new default" eval '[ "$rc" = 0 ] && quiet'
	r bash "$wp/resolve-base.sh"
	t "the resolver refuses stale origin/HEAD" no_base "$nobase"
	r bash "$wp/resolve-base.sh" main
	t "an argument cannot replace the default" no_base "$nobase"
	r bash "$wp/sandbox-guard.sh" -- echo RAN
	t "sandbox-guard refuses stale origin/HEAD" eval '[ "$rc" = 9 ] && no_base "$nobase"'
	export GH_SAYS=trunk
	r bash "$wp/resolve-base.sh"
	t "GitHub names the new default" line "trunk unconfirmed settings"
}
base_matrix() {
	local refs source remote note file pr want row=0 notes settings label
	while read -r refs source remote note file pr want; do
		row=$((row + 1))
		label="$row $refs $source $remote $note $file $pr"
		notes=$'Sandbox env: APP_DATA\nProduction data: /srv/trunk'
		[ "$note" != self ] || notes=$'Base branch: trunk\n'"$notes"
		[ "$note" != empty ] || notes=''
		settings=''
		[ "$file" = off ] || settings=trunk
		repo "$notes" "$loose" $settings
		pr_clone single
		if [ "$remote" = main ] && [ "$note" = named ]; then
			m checkout -qb new-default
			printf 'Base branch: trunk\n%s\n' "$loose" >"$s/m/AGENTS.md"
			save integration
			m push -q origin new-default:main
			m checkout -q main
		elif [ "$remote" = main ]; then
			git -C "$s/o.git" update-ref refs/heads/main "$(git -C "$s/o.git" rev-parse trunk)"
		elif [ "$remote" = development ]; then
			m checkout -qb development
			echo 'Base branch: trunk' >"$s/m/AGENTS.md"
			save integration
			m push -q origin development
			m checkout -q main
		fi
		git -C "$s/o.git" symbolic-ref HEAD "refs/heads/$remote"
		case $refs in
		absent) m update-ref -d refs/remotes/origin/main ;;
		stale) m config remote.origin.fetch '+refs/heads/*:refs/remotes/origin/*'
			m symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main ;;
		symbolic) m symbolic-ref refs/remotes/origin/trunk refs/remotes/origin/main ;;
		misleading) m branch trunk HEAD
			m update-ref refs/remotes/origin/trunk HEAD ;;
		upstream) m remote rename origin upstream ;;
		none) m remote remove origin ;;
		esac
		case $pr in
		main) printf 'Base branch: main\n%s\n' "$loose" >"$s/m/AGENTS.md" ;;
		settings) own main 9 ;;
		absent) rm -f "$s/m/AGENTS.md" ;;
		esac
		export GH_SAYS='' ANSWERS=99
		case $source in
		git) GH_SAYS=main ;;
		api | missing | bad) git -C "$s/o.git" config uploadpack.hideRefs HEAD
			if [ "$source" = api ]; then GH_SAYS=$remote; elif [ "$source" = bad ]; then GH_SAYS=HEAD; fi ;;
		fallback) ANSWERS=0 GH_SAYS=$remote ;;
		down) ANSWERS=0 ;;
		esac
		r bash "$wp/resolve-base.sh"
		if [ "$want" = refuse ]; then
			t "$label refuses" eval '[ "$rc" = 9 ] && quiet'
		else
			t "$label picks $want" eval '[ "$rc" = 0 ] && [ "$(cut -d" " -f1 "$s/out")" = "$want" ]'
		fi
		if [ "$want" = trunk ]; then
			r bash "$wp/resolve-base.sh" main
			t "$label rejects a main argument" eval '[ "$rc" = 9 ] && quiet'
		fi
		rm -f "$s/ran"
		r env APP_DATA=/srv/trunk/x bash "$wp/sandbox-guard.sh" -- touch "$s/ran"
		case $want:$note in
		refuse:*) t "$label refuses before running" eval '[ "$rc" = 9 ] && quiet && [ ! -e "$s/ran" ]' ;;
		*:empty) t "$label cannot use PR permission" eval '[ "$rc" = 3 ] && [ ! -e "$s/ran" ]' ;;
		*) t "$label blocks production" eval '[ "$rc" = 1 ] && [ ! -e "$s/ran" ]'
			r env APP_DATA=/srv/test bash "$wp/sandbox-guard.sh" -- touch "$s/ran"
			t "$label allows clean data" eval '[ "$rc" = 0 ] && [ -e "$s/ran" ]' ;;
		esac
	done <<'ROWS'
upstream down trunk self off main refuse
none down trunk self off main refuse
absent git trunk self off main trunk
stale git trunk plain off main trunk
misleading git trunk self off main trunk
absent git trunk empty off main trunk
stale git trunk self on main trunk
misleading git trunk plain on main trunk
absent git trunk self on absent trunk
misleading git trunk self on settings trunk
stale git development named off main trunk
absent git development named on main trunk
stale git main plain off absent main
misleading git main plain on main main
stale missing trunk self off main refuse
misleading missing trunk plain on main refuse
absent missing trunk plain off absent refuse
misleading bad trunk self on main refuse
stale down trunk plain off main refuse
absent down main plain on settings refuse
absent api trunk self off main trunk
stale api trunk plain on main trunk
misleading api trunk self off main trunk
misleading fallback trunk plain on main trunk
absent fallback main plain off main main
stale api development named off main trunk
absent git main named off main trunk
stale api main named off main trunk
misleading git main named on main trunk
symbolic git trunk plain off main refuse
absent git trunk plain off absent trunk
upstream down trunk self on settings refuse
upstream api main named off main trunk
ROWS
	[ "$fail" != 0 ] || echo "ok: base matrix, $row rows"
}
single_branch_clone_no_settings() {
	repo 'Base branch: development' 'Base branch: development'
	pr_clone single
	r bash "$wp/resolve-base.sh"
	t "with no settings anywhere the notes count as before" line "development AGENTS.md"
}

# No origin: preflight keeps the refusal while settings are in use.
no_origin() {
	repo '' "$loose" trunk main
	m remote remove origin
	r bash "$wp/resolve-base.sh"
	t "the resolver refuses" eval '[ "$rc" = 9 ] && quiet'
	r bash "$wp/preflight.sh"
	t "preflight warns and names no base" only_warns "$nobase"
	m rm -qr .maestro
	r bash "$wp/preflight.sh"
	t "preflight without a trusted remote omits the base" only_warns "$nobase"
	m update-ref refs/remotes/origin/trunk trunk
	r bash "$wp/resolve-base.sh"
	t "the resolver refuses leftover fetched settings" eval '[ "$rc" = 9 ] && quiet'
	r bash "$wp/preflight.sh"
	t "preflight with leftover fetched settings omits the base" only_warns "$nobase"
	m update-ref -d refs/remotes/origin/trunk
	save "remove settings"
	m remote add origin .
	r bash "$wp/preflight.sh"
	t "preflight with no settings is as before" line base=main
}

# HEAD names no branch: a stale origin/HEAD would answer for it.
head_is_no_branch() {
	repo 'Base branch: HEAD' '' trunk main
	m symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
	refused "origin/trunk's AGENTS.md may hide its base branch"
	refused_settings
	r bash "$prep" 1 HEAD
	t "review-prep can't be given HEAD" eval '[ "$rc" = 2 ] && quiet && err "invalid base branch: HEAD"'
	for name in HEAD head; do # a case-blind disk reads origin/HEAD for both
		r bash "$wp/resolve-base.sh" "$name"
		t "the resolver can't be given $name" eval '[ "$rc" = 2 ] && quiet'
		printf 'Base branch: %s\n' "$name" >"$s/f"
		r bash "$wp/setting.sh" check --file "$s/f"
		t "the settings file can't name $name" eval '[ "$rc" = 9 ] && err "bad value for Base branch"'
	done
}
head_is_no_branch_without_settings() {
	repo 'Base branch: HEAD' 'Base branch: HEAD'
	refused "declares an invalid branch: HEAD"
}

# A merge asks for the base once, and never asks a PR's URL.
merge_asks_once() {
	local g gate reviewed
	repo '' "$loose" trunk
	g=$(m rev-parse trunk)
	m commit-tree -p trunk -p main -m merge "main^{tree}" >"$FX/merge"
	m push -q origin "$(cat "$FX/merge"):refs/heads/merged"
	approve_head
	gate="$qa/merge-gate.sh 1" reviewed="$qa/merge-reviewed.sh 1 $H trunk $g"
	export ANSWERS=1
	for c in "$gate" "$reviewed"; do
		rm -f "$FX/curl"
		targets trunk
		r bash $c
		t "$(basename "${c%% *}") merges and asks trunk's URL" eval '[ "$rc" = 0 ] && line "$(cat "$FX/merge")" && grep -q -- "-- https://trunk.invalid/\$" "$FX/curl"'
		t "$(basename "${c%% *}") looks the base up once" [ "$(wc -l <"$FX/asked")" -eq 1 ]
	done
	export ANSWERS=0
	rm -f "$FX/curl"
	targets trunk
	r bash $reviewed
	t "merge-reviewed with no answer leaves the PR open and asks no URL" eval '[ "$rc" = 9 ] && quiet && [ "$(jq -r .state "$FX/pr.json")" = OPEN ] && [ ! -e "$FX/curl" ] && err "no Post-release check"'
	targets trunk
	r bash $gate
	t "merge-gate with no answer merges nothing" eval '[ "$rc" = 6 ] && quiet'
	r bash "$qa/post-release.sh"
	t "post-release with no answer asks no URL and says so" eval '[ "$rc" = 0 ] && [ ! -e "$FX/curl" ] && err "no Post-release check"'
}

# A base given with a space is refused whole, not cut to its first word.
given_base_is_whole() {
	local d=$s/design
	repo '' ''
	r bash "$sk/maestro-prune/scripts/prune-safe.sh" --dry-run --main 'main backup'
	t "prune-safe refuses it" eval '[ "$rc" = 2 ] && quiet && err "bad main branch: main backup"'
	mkdir "$d"
	touch "$d/sheet-1.png" "$d/a-375.png"
	printf '%s\n' 'Problem: x' 'Breadboard: x' 'Directions:' 'A: one' 'B: two' 'Pick: A: x' 'States: x' 'Motion: none' 'Reuses: x' \
		'Criteria:' '1. x at 375px' 'Taste calls: x' >"$d/spec.md"
	r bash "$sk/maestro-designer/scripts/design-pr.sh" T-1 "$d" --title 'Design: x' --base 'main backup'
	t "design-pr refuses it" eval '[ "$rc" = 2 ] && err "invalid base branch: main backup"'
	r bash "$prep" 1 'main backup'
	t "review-prep refuses it" eval '[ "$rc" = 2 ] && err "invalid base branch: main backup"'
}

clones_that_hide_a_base() {
	local kind names
	for names in development ''; do
		repo '' ''
		m checkout -q development
		mkdir -p "$s/m/.maestro"
		printf 'Settings format: 2\nMerged by: outside\n%s\n' "${names:+Base branch: $names}" >"$s/m/.maestro/project.conf"
		save integration
		m push -q origin development
		for kind in full shallow single; do
			rm -rf "$s/m"
			case $kind in
			full) git clone -q "file://$s/o.git" "$s/m" ;;
			shallow) git clone -q --depth 1 "file://$s/o.git" "$s/m" ;;
			single) git clone -q --single-branch "file://$s/o.git" "$s/m" ;;
			esac
			r bash "$wp/resolve-base.sh"
			case $kind:$names in
			full:development) t "a full clone refuses the named base" unconfirmed_base ;;
			full:) t "a full clone warns of settings off the base" eval 'line "trunk default settings" && err "origin/development has one"' ;;
			*) t "a $kind clone refuses${names:+ with $names named}" no_base "this clone lacks some origin branches" ;;
			esac
		done
		r bash "$wp/resolve-base.sh" trunk
		t "an explicit default passes" line "trunk argument"
		m remote set-branches origin '*'
		m fetch -q origin
		r bash "$wp/resolve-base.sh"
		t "the suggested fetch completes the clone" eval '! err "this clone lacks"'
	done
	for kind in checkout single excluded; do
		repo '' '' trunk
		m checkout -q development
		echo 'Base branch: development' >"$s/m/AGENTS.md"
		save integration
		m push -q origin development
		m checkout -q trunk
		targets trunk
		approve_head
		r bash "$qa/merge-gate.sh" --dry-run 1
		t "a full clone refuses the merge ($kind)" no_base "origin/trunk doesn't confirm"
		rm -rf "$s/m"
		case $kind in
		single) git clone -q --depth 1 "file://$s/o.git" "$s/m" ;;
		*)
			git init -q -b trunk "$s/m"
			m remote add origin "file://$s/o.git"
			[ $kind = checkout ] || m config --add remote.origin.fetch '^refs/heads/development'
			if [ $kind = checkout ]; then m fetch -q --depth 1 origin trunk; else m fetch -q origin; fi
			m reset -q --hard origin/trunk ;;
		esac
		for c in "$qa/merge-gate.sh --dry-run 1" "$wp/resolve-base.sh --merge" "$wp/setting.sh rules"; do
			r bash $c
			t "$(basename "${c%% *}") refuses a $kind clone too" no_base "this clone lacks some origin branches"
		done
		m branch maestro/x
		r bash "$sk/maestro-prune/scripts/prune-safe.sh" --dry-run
		t "prune-safe selects nothing in a $kind clone" eval '[ "$rc" != 0 ] && quiet'
	done
	repo 'Base branch: trunk' '' development
	rm -rf "$s/m"
	git clone -q --depth 1 "file://$s/o.git" "$s/m"
	r bash "$wp/resolve-base.sh"
	t "trunk naming itself settles a shallow clone" line "trunk AGENTS.md"
}
wildcard_rule_one_branch() {
	local held
	repo '' '' trunk
	m checkout -q development
	mkdir -p "$s/m/.maestro"
	printf 'Settings format: 2\nBase branch: development\nMerged by: outside\n' >"$s/m/.maestro/project.conf"
	save integration
	m push -q origin development
	targets trunk
	approve_head
	for held in nothing old blocked; do
		rm -rf "$s/m"
		git init -q -b trunk "$s/m"
		m remote add origin "file://$s/o.git"
		m fetch -q origin trunk
		m reset -q --hard origin/trunk
		m update-ref -d refs/remotes/origin/development
		case $held in
		old) m update-ref refs/remotes/origin/development origin/trunk ;;
		blocked) m update-ref refs/remotes/origin/development/x origin/trunk ;;
		esac
		r bash "$qa/merge-gate.sh" --dry-run 1
		t "a merge stops when the clone fetched only trunk and holds $held for development" eval '[ "$rc" = 6 ] && quiet'
	done
}
numeric_branch_names() {
	repo '' ''
	m checkout -q development
	echo 'Base branch: 1.10' >"$s/m/AGENTS.md"
	save integration
	m push -q origin trunk:refs/heads/1.1 development:refs/heads/1.10
	git -C "$s/o.git" symbolic-ref HEAD refs/heads/1.1
	m push -q origin --delete trunk development
	m checkout -q -b 1.1 trunk
	m branch maestro/x
	targets 1.1
	approve_head
	r bash "$qa/merge-gate.sh" --dry-run 1
	t "merge-gate tells 1.10 from 1.1" no_base "origin/1.1 doesn't confirm"
	r bash "$sk/maestro-prune/scripts/prune-safe.sh" --dry-run
	t "prune-safe tells 1.10 from 1.1" no_base "origin/1.1 doesn't confirm"
}
blobless_clones() {
	local f filter
	for f in .maestro/project.conf AGENTS.md linked; do
		repo '' ''
		m checkout -q development
		mkdir -p "$s/m/.maestro" "$s/m/docs"
		if [ $f = linked ]; then
			echo 'Base branch: development' >"$s/m/docs/n.md"
			ln -s docs/n.md "$s/m/AGENTS.md"
		else
			echo 'Base branch: development' >"$s/m/$f"
		fi
		save integration
		m push -q origin development
		git -C "$s/o.git" config uploadpack.allowFilter true
		for filter in blob:none tree:0; do
			rm -rf "$s/m"
			git clone -q --filter=$filter "file://$s/o.git" "$s/m"
			targets trunk
			approve_head
			for c in "$wp/resolve-base.sh" "$wp/resolve-base.sh --merge" "$wp/setting.sh rules" "$qa/merge-gate.sh --dry-run 1"; do
				r env GIT_NO_LAZY_FETCH=1 bash $c
				t "$(basename "${c%% *}") refuses $f it cannot read ($filter)" no_base "can't read the settings or notes on some origin branches"
			done
			r bash "$wp/resolve-base.sh"
			t "lazy fetching reads $f ($filter)" unconfirmed_base
		done
	done
	for f in AGENTS.md linked; do
		repo 'Base branch: development' ''
		m checkout -q development
		mkdir -p "$s/m/docs"
		if [ $f = linked ]; then ln -s docs/n.md "$s/m/AGENTS.md"; fi
		echo 'Merged by: outside' >"$s/m/$([ $f = linked ] && echo docs/n.md || echo AGENTS.md)"
		save outside
		m push -q origin development
		git -C "$s/o.git" config uploadpack.allowFilter true
		for filter in blob:none tree:0; do
			rm -rf "$s/m"
			git clone -q --filter=$filter "file://$s/o.git" "$s/m"
			targets development
			approve_head
			r env GIT_NO_LAZY_FETCH=1 bash "$qa/merge-gate.sh" --dry-run 1
			t "merge-gate refuses merge rules it cannot read ($f, $filter)" eval '[ "$rc" != 0 ] && quiet'
		done
	done
	repo '' ''
	git -C "$s/o.git" config uploadpack.allowFilter true
	rm -rf "$s/m"
	git clone -q --filter=blob:none "file://$s/o.git" "$s/m"
	r env GIT_NO_LAZY_FETCH=1 bash "$wp/resolve-base.sh"
	t "a blobless clone with nothing hidden goes on" line "trunk default"
}
new_remote_branch() {
	repo '' ''
	git clone -q "file://$s/o.git" "$s/peer"
	git -C "$s/peer" commit -q --allow-empty -m peer
	git -C "$s/peer" push -q origin HEAD:refs/heads/maestro/peer
	m tag local-only
	m config fetch.prune true
	m config fetch.pruneTags true
	for c in "$wp/resolve-base.sh" "$wp/resolve-base.sh --merge" "$wp/setting.sh rules" "$sk/maestro-prune/scripts/prune-safe.sh --dry-run"; do
		m update-ref -d refs/remotes/origin/maestro/peer
		r bash $c
		t "$(basename "${c%% *}") fetches a new branch and keeps local tags" eval '[ "$rc" = 0 ] && [ "$(m tag)" = local-only ] && [ -n "$(m rev-parse -q --verify origin/maestro/peer)" ]'
	done
	git -C "$s/peer" checkout -q development
	echo 'Base branch: development' >"$s/peer/AGENTS.md"
	git -C "$s/peer" add AGENTS.md
	git -C "$s/peer" commit -qm integration
	git -C "$s/peer" push -q origin development
	r bash "$wp/resolve-base.sh"
	t "a base named since the last fetch needs trunk to confirm it" unconfirmed_base
	t "and local tags stay" [ "$(m tag)" = local-only ]
}
renamed_branch_collides() {
	local old new
	repo '' ''
	while read -r old new; do
		m push -q origin "trunk:refs/heads/$old"
		git -C "$s/o.git" update-ref -d "refs/heads/$old"
		git -C "$s/o.git" update-ref "refs/heads/$new" refs/heads/trunk
		r bash "$wp/resolve-base.sh"
		t "a deleted $old doesn't block the new $new" line "trunk default"
	done <<'NAMES'
docs docs/api
fix/login fix
NAMES
}
concurrent_readers() {
	local round i
	repo '' ''
	rc=0
	: >"$s/out"
	: >"$s/err"
	for round in 1 2 3; do
		m commit -q --allow-empty -m "$round"
		m push -q "file://$s/o.git" HEAD:refs/heads/maestro/peer
		for i in 1 2 3 4 5 6 7 8 9 10 11 12; do
			(cd "$s/m" && PATH="$root/bin:$PATH" bash "$wp/resolve-base.sh" 2>>"$s/err" || echo "exit $?") >>"$s/out" </dev/null &
		done
		wait
	done
	t "36 readers get the base while a remote branch moves" [ "$(grep -cx 'trunk default' "$s/out")" = 36 ]
}
dead_links_in_the_checkout() {
	local link notes how c
	for link in gone.conf project.conf; do
		for how in untracked staged committed; do for notes in '' trunk development; do
			[ $how = untracked ] || [ "$notes" = development ] || continue
			repo "${notes:+Base branch: $notes}" ''
			m checkout -q trunk
			m branch maestro/x trunk
			mkdir -p "$s/m/.maestro"
			ln -s "$link" "$s/m/.maestro/project.conf"
			[ $how = untracked ] || m add -A
			[ $how != committed ] || m commit -qm link
			targets "${notes:-trunk}"
			approve_head
			for c in "$wp/setting.sh check" "$wp/setting.sh check --base trunk" "$wp/setting.sh rules" "$wp/resolve-base.sh" "$wp/resolve-base.sh --merge" \
				"$qa/merge-gate.sh --dry-run 1" "$sk/maestro-prune/scripts/prune-safe.sh --dry-run"; do
				r bash $c
				t "${c##*/} refuses the $how link to $link${notes:+ when trunk names $notes}" no_base "project.conf is a link that leads to no file"
			done
		done; done
	done
}
underscored_label() {
	local note c
	for note in '__Base branch:__`development`' '- __Base branch:__development' '_Base branch:_`development`'; do
		repo "$note" ''
		r bash "$wp/resolve-base.sh"
		t "trunk's $note names the base" line "development AGENTS.md"
		repo '' ''
		m checkout -q development
		echo "$note" >"$s/m/AGENTS.md"
		save notes
		m push -q origin development
		m checkout -q trunk
		m branch maestro/x trunk
		targets trunk
		approve_head
		for c in "$wp/setting.sh check" "$qa/merge-gate.sh --dry-run 1" "$sk/maestro-prune/scripts/prune-safe.sh --dry-run"; do
			r bash $c
			t "$(basename "${c%% *}") stops on development's $note" no_base "origin/trunk doesn't confirm"
		done
	done
}
switched_origin() {
	local cap=1 name
	for name in alpha beta; do
		repo 'Base branch: development' '' trunk development
		m checkout -q development
		[ $name = alpha ] || cap=8
		printf 'Round cap: %s\nParallel QA: %s\nPost-release check: https://%s.invalid/\n' "$cap" "$([ $name = beta ] && echo yes || echo no)" $name >"$s/m/.maestro/project.conf"
		save $name
		m push -q origin development
		m checkout -q trunk
		mv "$s/o.git" "$s/$name.git"
	done
	m remote set-url origin "$s/alpha.git"
	r bash "$wp/setting.sh" get 'Round cap'
	t "the new origin's round cap" line 1
	m update-ref refs/remotes/origin/development development
	r bash "$wp/setting.sh" lines 'Parallel QA'
	t "the new origin's parallel QA" line 'Parallel QA: no'
	m checkout -q development
	echo 'Parallel QA: yes' >"$s/m/AGENTS.md"
	for name in "lines 'Parallel QA'" "get 'Parallel QA'"; do
		m update-ref -d refs/remotes/origin/development
		r eval "bash '$wp/setting.sh' $name"
		t "setting.sh ${name%% *} asks the new origin with no tracking ref" eval 'out no && ! out yes'
	done
	m update-ref -d refs/remotes/origin/development
	git -C "$s/alpha.git" branch -m development away
	r bash "$wp/setting.sh" lines 'Parallel QA'
	t "and stops when the new origin has no such branch" eval '[ "$rc" = 9 ] && quiet && err "origin has no branch development"'
	git -C "$s/alpha.git" branch -m away development
	rm -f "$s/m/AGENTS.md"
	m checkout -q trunk
	m update-ref refs/remotes/origin/development development
	r bash "$wp/setting.sh" get --base development 'Post-release check'
	t "the new origin's URL with a given base" line https://alpha.invalid/
	m update-ref refs/remotes/origin/development development
	r bash "$qa/post-release.sh"
	t "post-release asks the new origin's URL" eval 'grep -q "https://alpha.invalid/\$" "$FX/curl" && ! grep -q beta "$FX/curl"'
}
switched_from_no_settings() {
	local name step
	for name in none beta; do
		repo $'Base branch: development\nPost-release check: https://notes.invalid/' ''
		if [ $name = beta ]; then
			m checkout -q development
			mkdir -p "$s/m/.maestro"
			printf 'Settings format: 2\nMerged by: qa\nRound cap: 1\nParallel QA: no\nPost-release check: https://beta.invalid/\n' >"$s/m/.maestro/project.conf"
			save beta
			m push -q origin development
			targets development
			approve_head
		fi
		rm -rf "$s/$name.git"
		mv "$s/o.git" "$s/$name.git"
	done
	for step in release cap parallel merge; do
		rm -rf "$s/m" "$FX/curl"
		git clone -q "$s/none.git" "$s/m"
		m remote set-url origin "$s/beta.git"
		case $step in
		release)
			r bash "$qa/post-release.sh"
			t "the first release check asks the new origin's settings" eval 'grep -q "https://beta.invalid/\$" "$FX/curl" && [ "$(wc -l <"$FX/curl")" = 1 ]' ;;
		cap)
			r bash "$wp/setting.sh" get 'Round cap'
			t "the first round cap comes from the new origin's settings" line 1 ;;
		parallel)
			r bash "$wp/setting.sh" lines 'Parallel QA'
			t "so does the first parallel QA read" line 'Parallel QA: no' ;;
		merge)
			r bash "$wp/resolve-base.sh" --merge
			t "a merge sees the new origin's settings" eval '[ "$rc" = 0 ] && out " settings"' ;;
		esac
	done
	rm -rf "$s/m"
	git clone -q "$s/none.git" "$s/m"
	git -C "$s/none.git" update-ref -d refs/heads/development
	r bash "$wp/setting.sh" get 'Round cap'
	t "a legacy read stops when it cannot fetch the named base" eval '[ "$rc" = 9 ] && quiet && err "origin has no branch development"'
}
post_release_stays_pinned() {
	local pin asks='source "$1" && url=$(post_release_url "$2") && post_release_report "$url"'
	repo 'Base branch: development' '' trunk
	m checkout -q development
	echo 'Post-release check: https://old.invalid/' >"$s/m/AGENTS.md"
	save old
	m push -q origin development
	pin=$(m rev-parse HEAD)
	mkdir -p "$s/m/.maestro"
	echo 'Post-release check: https://settings.invalid/' >"$s/m/.maestro/project.conf"
	echo 'Post-release check: https://new.invalid/' >"$s/m/AGENTS.md"
	save new
	m push -q origin development
	m checkout -q trunk
	r bash -c "$asks" _ "$qa/post-release.sh" "development $pin settings"
	t "the pinned commit names the URL" eval 'grep -q "https://old.invalid/\$" "$FX/curl" && [ "$(wc -l <"$FX/curl")" = 1 ]'
	rm -f "$FX/curl"
	r bash -c "$asks" _ "$qa/post-release.sh" "development $(m rev-parse development) settings"
	t "the pinned commit's settings name the URL" grep -q 'https://settings.invalid/$' "$FX/curl"
	repo '' ''
	m checkout -q trunk
	echo 'Post-release check: https://pinned.invalid/' >"$s/m/AGENTS.md"
	save notes
	m push -q origin trunk
	pin=$(m rev-parse HEAD)
	mkdir -p "$s/m/.maestro"
	echo 'Post-release check: https://untracked.invalid/' >"$s/m/.maestro/project.conf"
	for asks in 'source "$1" && post_release_report "$(post_release_url "$2")"' 'bash "$1"'; do
		rm -f "$FX/curl"
		r bash -c "$asks" _ "$qa/post-release.sh" "trunk $pin settings"
		t "an untracked settings file names no URL" eval 'grep -q "https://pinned.invalid/\$" "$FX/curl" && [ "$(wc -l <"$FX/curl")" = 1 ]'
	done
	rm -f "$FX/curl"
	ln -sf gone.conf "$s/m/.maestro/project.conf"
	save link
	r bash -c 'source "$1" && post_release_report "$(post_release_url "$2")"' _ "$qa/post-release.sh" "trunk $(m rev-parse HEAD) settings"
	t "a dangling settings link asks no URL" [ ! -e "$FX/curl" ]
	repo 'Base branch: development' '' trunk
	rm -f "$FX/curl"
	git -C "$s/o.git" update-ref -d refs/heads/development
	r bash "$qa/post-release.sh"
	t "a failed fetch asks no stale URL" eval '[ "$rc" = 0 ] && [ ! -e "$FX/curl" ] && err "can'\''t fetch origin/development"'
}
prune_checks_its_base() {
	repo 'Base branch: development' '' trunk
	m branch maestro/x trunk
	r bash "$sk/maestro-prune/scripts/prune-safe.sh" --dry-run --main trunk
	t "prune-safe refuses a --main that isn't the base" no_base "trunk isn't the project's base branch; development is"
	r bash "$sk/maestro-prune/scripts/prune-safe.sh" --dry-run --main development
	t "prune-safe takes the base as --main" eval '[ "$rc" = 0 ] && line "kept=maestro/x unmerged"'
	repo '' ''
	m checkout -q development
	echo 'Base branch: development' >"$s/m/AGENTS.md"
	save integration
	m push -q origin development
	m checkout -q trunk
	m branch maestro/x trunk
	r bash "$sk/maestro-prune/scripts/prune-safe.sh" --dry-run --main trunk
	t "prune-safe refuses --main trunk while development is unconfirmed" no_base "origin/trunk doesn't confirm"
	repo 'Base branch: development' '' trunk
	m config remote.origin.fetch '+refs/heads/trunk:refs/remotes/origin/trunk'
	git -C "$s/o.git" update-ref -d refs/heads/development
	m branch maestro/y development
	r bash "$sk/maestro-prune/scripts/prune-safe.sh" --dry-run --main development
	t "prune-safe refuses a deleted --main its clone still tracks" no_base "can't fetch origin/development"
	r bash "$sk/maestro-prune/scripts/prune-safe.sh" --dry-run
	t "prune-safe refuses a deleted base its clone still tracks" no_base "can't fetch origin/development"
}
dead_settings() { # dead_settings <what>: check, merge and prune all stop
	r bash "$wp/setting.sh" check
	t "setting.sh check refuses $1" eval '[ "$rc" = 9 ] && quiet && err "may hide its base branch"'
	r bash "$wp/resolve-base.sh" --merge
	t "a merge refuses $1" no_base "may hide its base branch"
	targets development
	approve_head
	r bash "$qa/merge-gate.sh" --dry-run 1
	t "merge-gate refuses $1" no_base "may hide its base branch"
	r bash "$sk/maestro-prune/scripts/prune-safe.sh" --dry-run
	t "prune-safe refuses $1" no_base "may hide its base branch"
}
broken_settings_links() {
	local link
	for link in gone.conf project.conf; do
		repo '' '' trunk
		m checkout -q trunk
		ln -sf "$link" "$s/m/.maestro/project.conf"
		save link
		m push -q origin trunk
		H=$(m rev-parse HEAD)
		r bash "$wp/resolve-base.sh"
		t "the resolver refuses a link to $link" no_base "project.conf may hide its base branch"
		for c in check rules "get Project" "lines --commit $H Project"; do
			r bash "$wp/setting.sh" $c
			t "setting.sh ${c%% *} refuses a link to $link" eval '[ "$rc" = 9 ] && quiet'
		done
		H=$(m rev-parse main)
		targets trunk
		approve_head
		r bash "$qa/merge-gate.sh" --dry-run 1
		t "merge-gate refuses a link to $link" eval '[ "$rc" != 0 ] && quiet'
		echo 'Base branch: development' >"$s/m/AGENTS.md"
		save notes
		m push -q origin trunk
		m branch maestro/x development
		dead_settings "a link to $link beside notes that name a base"
		r bash "$wp/resolve-base.sh" trunk
		t "a review of the fix can still name trunk" line "trunk default settings"
		repo 'Base branch: development' '' development
		m branch maestro/x trunk
		m checkout -q development
		ln -sf "$link" "$s/m/.maestro/project.conf"
		save link
		m push -q origin development
		m checkout -q trunk
		targets development
		approve_head
		for c in "$wp/setting.sh check" "$qa/merge-gate.sh --dry-run 1" "$sk/maestro-prune/scripts/prune-safe.sh --dry-run"; do
			r bash $c
			t "$(basename "${c%% *}") refuses a link to $link on the base trunk names" no_base "'s .maestro/project.conf"
		done
	done
}
safety_notes_add_up() {
	repo $'Sandbox env: none\nProduction data: none' ''
	m checkout -q trunk
	printf 'Sandbox env: APP_DATA\nProduction data: /srv/trunk\n' >"$s/m/CLAUDE.md"
	save claude
	m push -q origin trunk
	r env APP_DATA=/srv/trunk/x bash "$wp/sandbox-guard.sh" -- echo RAN
	t "none in AGENTS.md never clears CLAUDE.md's lists" eval '[ "$rc" = 1 ] && quiet'
	r env APP_DATA=/srv/test bash "$wp/sandbox-guard.sh" -- echo RAN
	t "and a clean value passes" line RAN
}
two_remotes() {
	local c
	repo '' '' trunk
	pr_clone single
	m remote rename origin one
	m remote add two "file://$s/o.git"
	for c in rules check "get Project" "get --base trunk Project" "get Screen\ proof" "lines Merged\ by"; do
		eval "r bash \"\$wp/setting.sh\" $c"
		t "setting.sh $c refuses" eval '[ "$rc" = 9 ] && quiet && err "multiple remotes and no origin"'
	done
	r bash "$wp/resolve-base.sh"
	t "the resolver refuses" no_base "multiple remotes and no origin"
	m remote rename two origin
	r bash "$wp/setting.sh" get 'Round cap'
	t "a remote named origin settles it" line 1
}
given_base_never_fetched() {
	repo '' ''
	mv "$s/o.git" "$s/none.git"
	repo '' '' development
	rm -rf "$s/m"
	git clone -q --single-branch -b trunk "file://$s/none.git" "$s/m"
	m remote set-url origin "file://$s/o.git"
	r bash "$wp/setting.sh" get --base development 'Round cap'
	t "a given base is fetched before the read" line 3
	m update-ref -d refs/remotes/origin/development
	r bash "$wp/setting.sh" check --base development
	t "and before the check" line settings=ok
	m update-ref -d refs/remotes/origin/development
	git -C "$s/o.git" update-ref -d refs/heads/development
	for c in "get --base development Project" "lines --base development Project" "check --base development"; do
		r bash "$wp/setting.sh" $c
		t "setting.sh ${c%% *} stops when the given base cannot be fetched" eval '[ "$rc" = 9 ] && quiet && err "origin has no branch development"'
	done
	r bash "$wp/setting.sh" get --base development 'Round cap'
	t "so does a legacy read" eval '[ "$rc" = 9 ] && quiet && err "origin has no branch development"'
}
bold_notes() {
	local note
	for note in '- **Base branch:** development' '* **Base branch**: `development`' '**Base branch: development**' '- __Base branch:__ development' '__Base branch: development__' '_Base branch: development_' \
		'+ **Base branch:** development' '- **`Base branch`:** development' '**`Base branch: development`**' 'Base branch: **development**'; do
		repo "$note" ''
		r bash "$wp/resolve-base.sh"
		t "trunk's $note names the base" line "development AGENTS.md"
		repo '' ''
		m checkout -q development
		echo "$note" >"$s/m/AGENTS.md"
		save notes
		m push -q origin development
		m checkout -q trunk
		r bash "$wp/resolve-base.sh"
		t "development's $note needs trunk to confirm it" unconfirmed_base
	done
	for note in 'Base branch: _work_' '**Base branch:** _work_' '__Base branch:__ `_work_`'; do
		repo "$note" ''
		m push -q origin trunk:refs/heads/work trunk:refs/heads/_work_
		r bash "$wp/resolve-base.sh"
		t "$note keeps its underscores" line "_work_ AGENTS.md"
	done
}
bold_merge_rules() {
	local note
	for note in '- **Merged by:** outside' '* **Merged by**: outside' '- **Merged by: outside**' \
		'+ **Merged by:** outside' '+ Merged by: outside' '- **`Merged by`:** outside' '**`Merged by`**: outside' '**`Merged by:`** outside' '**`Merged by: outside`**' '`**Merged by:** outside`'; do
		repo "$note" ''
		targets trunk
		approve_head
		r bash "$qa/merge-gate.sh" --dry-run 1
		t "$note stops the merge" eval '[ "$rc" = 8 ] && quiet && err "Merged by: outside"'
	done
}
literal_marker_paths() {
	local note
	touch "$s/fleet*" "$s/fleet_"
	for note in "Merged by: outside if $s/fleet*" "* Merged by: outside if $s/fleet*" "**Merged by:** outside if $s/fleet*" "**Merged by: outside if $s/fleet***" "\`Merged by: outside if $s/fleet*\`" "__Merged by:__ outside if $s/fleet_"; do
		repo "$note" ''
		targets trunk
		approve_head
		r bash "$qa/merge-gate.sh" --dry-run 1
		t "${note//$s/} keeps the marker's last character" eval '[ "$rc" = 8 ] && quiet && err "outside on this machine"'
	done
}

one_place() {
	local others
	others=$(grep -rlE 'ls-remote --symref|origin/HEAD|defaultBranchRef|base-branch\.sh"' "$sk" --include='*.sh' | sed 's@.*/@@' | sort | tr '\n' ' ')
	echo "$others" >"$s/out"
	: >"$s/err"
	t "no other script finds the base by itself" [ "$others" = "pr.sh resolve-base.sh " ]
}

cases="only_trunk only_trunk_pr_names_itself only_trunk_and_the_pr every_branch_has_settings undeclared_default_one_answer
	pr_names_itself_one_answer no_settings_one_answer no_answer no_answer_no_settings only_github_answers
	unconfirmed_and_no_settings_on_trunk unconfirmed_integration escaped_declarations fetched_declarations repair_merge base_change branch_notes_scan invalid_name_on_trunk trunk_never_fetched only_the_pr_has_settings
	base_has_notes_and_no_settings base_has_no_notes_and_no_settings trunk_unfetched_settings_on_development
	trunk_silent_settings_on_development development_unfetched_settings_on_the_pr single_branch_clone clone_that_fetched_only_the_pr
	single_branch_clone_with_the_prs_settings single_branch_clone_no_answer single_branch_clone_hidden_head stale_origin_head single_branch_clone_no_settings
	no_origin head_is_no_branch head_is_no_branch_without_settings merge_asks_once given_base_is_whole one_place base_matrix
	clones_that_hide_a_base wildcard_rule_one_branch numeric_branch_names blobless_clones new_remote_branch renamed_branch_collides concurrent_readers dead_links_in_the_checkout underscored_label
	switched_origin switched_from_no_settings given_base_never_fetched post_release_stays_pinned prune_checks_its_base broken_settings_links safety_notes_add_up two_remotes bold_notes bold_merge_rules literal_marker_paths"
run() { # run <case>: in a folder of its own, so cases run side by side
	when=$1 s=$root/$1 rc=0
	export TMPDIR=$s/tmp FX=$s/fx
	mkdir -p "$TMPDIR" "$FX"
	printf 'No visible UI change\nRevert: revert the merge\n' >"$s/body.md"
	"$1" >"$s/log" 2>&1
	[ "$fail" = 0 ] && : >"$s/passed"
}
i=0
for c in $cases; do
	(run "$c") &
	i=$((i + 1))
	[ $((i % 8)) != 0 ] || wait
done
wait
for c in $cases; do
	cat "$root/$c/log"
	[ -e "$root/$c/passed" ] || { echo "FAIL $c"; fail=1; }
done
[ "$fail" = 0 ] && echo "ok: base"
exit "$fail"
