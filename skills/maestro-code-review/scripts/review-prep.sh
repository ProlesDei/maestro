#!/usr/bin/env bash
# review-prep.sh: prepare a PR for code review or QA.
#
#   review-prep.sh <PR number | maestro/<name> branch>
#     Finds the PR and the main branch, fetches, makes a
#     detached worktree at the head, writes the diff and its stats to a
#     folder of its own, checks the merge, sorts the changed files and
#     picks full or incremental mode. Prints key=value lines, also saved
#     to $C/prep.txt; wrote= lists the files in $C. A fork's PR, a merged
#     one or one on another base gets no review: it prints stop=<why>
#     and the PR's keys, and fetches and writes nothing. stop=merged adds
#     merge_commit=<sha> and remote_branch=gone|at_head|past_head.
#   review-prep.sh --qa <target>
#     maestro-qa-lead calls this mode directly. It uses the same target,
#     stops, fetch, diff files and sorting. A unique run name, run=qa-<id>-<6
#     letters>, names the worktree; today's main, G, is merged into it
#     (merged=yes|conflict; a conflict is aborted and exits 0, since QA
#     posts a fail for it), and the commit is never pushed. E is the
#     run's evidence folder in the repo's shared git folder. review_go is
#     the sha review's latest verdict passed; qa_last, qa_last_at and
#     qa_last_main are QA's own latest verdict. K is that verdict's sha
#     only when it is a fail that tested, at a sha in H's history: then
#     mode=retest, with the author's delta since K as review works it
#     out. delta_classes and main_since_classes name the file classes
#     the delta, and main since that verdict's G, changed. rounds_left
#     is review's, as below, and final_round=yes says QA may test
#     alongside the next review.
#
# Both modes, on a stop too, print ticket_branch=yes|no, yes for a
# maestro/ branch, which may name a ticket, no for a fork or any other
# branch, and phases=, the skill's phases and steps a session reads on
# that branch, in order, space apart: review reads A B C D E F G, or
# A B1 B2 B3 B4 C D E F G with no ticket; QA reads A B C D E F, or
# A B1 B3 B4 C D E F5 with no ticket.
#
# Run it inside the repo, any worktree. Needs git 2.38+, gh and jq. Earlier
# verdicts come from the PR's comments. Exit 2: bad target; 3: branch
# lookup found no PR; 7: origin isn't on GitHub or gh is missing
# (on-github.sh); 9: an error in the main checkout's .maestro/project.conf
# may hide the base branch, so pass [base]; 1: any other failure.
set -euo pipefail

die() { echo "review-prep: $2" >&2; exit "$1"; }

qa="" check_conflicts=""
if [ "${1-}" = --qa ]; then
	qa=1
	shift
elif [ "${1-}" = --check-conflicts ]; then
	check_conflicts=1
	shift
fi
[ $# -ge 1 ] && [ $# -le 2 ] || die 2 "usage: review-prep.sh [--qa|--check-conflicts] <PR number | maestro/<name>> [base]"
target=$1
main=${2-} given=${2-}

# 4.4: "${a[@]}" of an empty array under set -u.
[ -n "$check_conflicts" ] || ((BASH_VERSINFO[0] * 100 + BASH_VERSINFO[1] >= 404)) || die 1 "needs bash 4.4 or later (macOS: brew install bash)"
[[ $(git version) =~ ([0-9]+)\.([0-9]+) ]] && ((BASH_REMATCH[1] * 100 + BASH_REMATCH[2] >= 238)) || die 1 "needs git 2.38 or later"
bash "$(dirname -- "${BASH_SOURCE[0]}")/../../maestro-working-principles/scripts/on-github.sh" review-prep || exit
source "$(dirname -- "${BASH_SOURCE[0]}")/../../maestro-working-principles/scripts/pr.sh"
# Paths as written, not quoted. Attributes from an empty tree and no
# global attributes file, so a -diff in the PR's or the checkout's
# .gitattributes, or the user's, hides no code from the counts or the
# patch (the tree part needs git 2.40+). Only .git/info/attributes, the
# repo's own, still applies: binary= reports what it, or a real binary,
# leaves uncounted. diff-tree and rev-list are plumbing: no diff, color
# or log setting of the user's changes what they print.
attrs=()
empty=$(git hash-object -t tree /dev/null)
git --attr-source="$empty" rev-parse --git-dir >/dev/null 2>&1 && attrs=(--attr-source="$empty")
gd() { git -c core.quotePath=false -c core.attributesFile=/dev/null "${attrs[@]}" diff-tree -r -M "$@"; }

mainwt=$(git worktree list --porcelain | sed -n '1s/^worktree //p')
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)
# The base branch: the argument, else the one the agent notes declare in
# a "Base branch: <name>" line, else the remote's default branch.
declared=
[ -n "$main" ] || declared=$(bash "$here/../../maestro-working-principles/scripts/base-branch.sh") || {
	[ $? != 9 ] || die 9 "no base branch; fix .maestro/project.conf, or pass the base branch after $target"
	die 2 "the agent notes' Base branch: line names no valid branch"
}
main=${main:-$declared}
if [ -z "$main" ]; then
	# The main branch, from the remote's default branch, never the PR's tree:
	# GitHub's answer, else origin/HEAD, which goes stale when the default
	# branch is renamed.
	main=$(git ls-remote --symref origin HEAD 2>/dev/null |
		sed -n 's@^ref: refs/heads/\(.*\)[[:space:]]HEAD$@\1@p' || true)
	[ -n "$main" ] || main=$(git symbolic-ref -q refs/remotes/origin/HEAD 2>/dev/null || true)
	main=${main#refs/remotes/origin/}
	main=${main:-main}
fi
git check-ref-format "refs/heads/$main" || die 2 "invalid base branch: $main"

# The root files agents read as rules, as main has them since the last
# fetch; the main checkout's copy only where main has none. A link's text
# there is only its target; followed holds the rules with links followed,
# and unread=1 says one leads where git can't.
rules='' followed='' unread=''
load_rules() {
	local f at
	rules='' followed='' unread=''
	for f in AGENTS.md AGENTS.override.md CLAUDE.md CLAUDE.local.md .claude/CLAUDE.md GEMINI.md \
		.github/copilot-instructions.md; do
		if git cat-file -e "$tip:$f" 2>/dev/null; then
			rules+=$(git cat-file blob "$tip:$f")$'\n'
			at=$(git cat-file --follow-symlinks --batch-check='%(objectname) %(objecttype)' <<<"$tip:$f")
			case $at in
			*' blob') followed+=$(git cat-file blob "${at% blob}")$'\n' ;;
			dangling* | loop* | notdir* | *' tree') ;;
			*) unread=1 ;;
			esac
		elif [ -f "$mainwt/$f" ]; then
			rules+=$(cat "$mainwt/$f")$'\n'
			followed+=$(cat "$mainwt/$f")$'\n'
		fi
	done
}
# named: the rules name this path, or a folder it sits in (`docs/x/`,
# ./docs/x/ or `docs/x`), as words of their own, so agents may obey it.
# The quoted part of a bash regex matches as written.
named() {
	local d=$1
	[[ $rules =~ (^|[^[:alnum:]_.-])"$d"([^[:alnum:]_/-]|$) ]] && return 0
	while [[ $d == */* ]]; do
		d=${d%/*}
		[[ $rules =~ (^|[^[:alnum:]_-])"$d"/([^[:alnum:]_.-]|$) || $rules == *"\`$d\`"* ]] && return 0
	done
	return 1
}

# File classes, first match wins. agent-text, ci, deps and schema are the
# paths the tier-2 row names. Tier 0 allows docs and config: a
# doc at the root, or a .md, .rst or .adoc in a root docs/ folder and no
# dot folder, that the rules don't name, nor a folder it sits in. Other
# prose is text. Instruction files match in any case:
# a case-insensitive disk loads claude.md as CLAUDE.md.
class() {
	local p=$1 l
	l=$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')
	case /$l in
	*/agents.md | */agent.md | */agents.override.md | */claude.md | */claude.local.md | \
		*/gemini.md | */conventions.md | */.cursorrules | */.windsurfrules | */.clinerules | \
		*/.clinerules/* | */.mcp.json | */skills/* | */prompts/* | */prompt/* | */agents/* | \
		/.maestro/project.conf | \
		/.claude/* | /.agents/* | /.codex/* | /.cursor/* | /.gemini/* | \
		/.windsurf/* | /.kiro/* | /.junie/* | /.roo/* | /.continue/* | /.amazonq/* | /.aider* | \
		/.github/copilot-instructions.md | /.github/instructions/* | /.github/chatmodes/* | \
		*.prompt | *.prompt.md | *.mdc)
		echo agent-text
		return
		;;
	esac
	case /$p in
	/.github/* | /.gitlab-ci.yml | /.circleci/* | /.buildkite/* | */Jenkinsfile | /.husky/* | \
		/.githooks/* | */lefthook.yml | */.pre-commit-config.yaml | */Dockerfile* | *.dockerfile | \
		*/docker-compose* | */compose.yml | */compose.yaml | *.tf | *.tfvars | */deploy/* | \
		*/infra/* | */k8s/* | */helm/* | */terraform/* | /.devcontainer/* | */Procfile | \
		*/CODEOWNERS | */fly.toml | */vercel.json | */netlify.toml | */.gitattributes | /.changeset/*)
		echo ci ;;
	*/package.json | *-lock.json | */yarn.lock | */pnpm-lock.yaml | */bun.lock | */bun.lockb | \
		*/go.mod | */go.sum | */go.work | */go.work.sum | */Cargo.toml | */requirements*.txt | \
		*/constraints*.txt | */pyproject.toml | */Pipfile | */setup.py | */setup.cfg | \
		*/Gemfile | *.gemspec | */composer.json | */pom.xml | */build.gradle* | \
		*/settings.gradle* | *.csproj | */Directory.Packages.props | */mix.exs | \
		*/Package.swift | */Package.resolved | */Podfile | */pubspec.yaml | */flake.nix | \
		*.lock | *.lockfile)
		echo deps ;;
	*/migrations/* | */migrate/* | */schema/* | */schemas/* | *schema* | *.sql | *.prisma | \
		*.proto | *.graphql | *.avsc)
		echo schema ;;
	*/test/* | */tests/* | */__tests__/* | */spec/* | *_test.* | *.test.* | *.spec.* | */test_*.py)
		echo test ;;
	/README | /README.md | /README.rst | /README.txt | /CHANGELOG | /CHANGELOG.md | /CHANGES.md | \
		/HISTORY.md | /LICENSE | /LICENSE.md | /LICENSE.txt | /LICENCE | /LICENCE.md | /COPYING | \
		/COPYING.md | /NOTICE | /NOTICE.md | /NOTICE.txt | /AUTHORS | /AUTHORS.md | \
		/CONTRIBUTING.md | /CODE_OF_CONDUCT.md | /SECURITY.md | /docs/*.md | /docs/*.rst | \
		/docs/*.adoc | /doc/*.md | /doc/*.rst | /doc/*.adoc)
		if named "$p"; then
			echo agent-text
		elif [[ /$p == */.* ]]; then
			echo text # in a dot folder, where a harness may look
		else
			echo docs
		fi
		;;
	*.md | *.markdown | *.rst | *.adoc | *.txt | *.MD)
		echo text ;;
	*/.gitignore | */.editorconfig | */.prettierignore | */.markdownlintignore | */.mailmap)
		echo config ;;
	*) echo code ;;
	esac
}

# The PR number, and the branch its target names.
want="" pr=""
case $target in
maestro/*)
	want=$target
	[[ $want =~ ^maestro/[A-Za-z0-9._/-]+$ ]] || die 2 "$target is no maestro/<name> branch"
	# {owner}: keeps out fork PRs, which anyone can open on any branch name.
	pr=$(maestro_find_pr "$want" all '.[0].number // empty') ||
		die 1 "gh couldn't list the PRs of $want"
	[ -n "$pr" ] || die 3 "no PR from $want"
	;;
'#'[0-9]* | [0-9]*)
	pr=${target#'#'}
	[[ $pr =~ ^[0-9]+$ ]] || die 2 "$target is no PR number"
	if [ -z "$check_conflicts" ] && ! maestro_pr view "$pr" --json number >/dev/null 2>&1; then
		want=maestro/$pr
		pr=$(maestro_find_pr "$want" all '.[0].number // empty') ||
			die 1 "gh couldn't read PR $target or list the PRs of $want"
		[ -n "$pr" ] || die 3 "no PR from $want"
	fi
	;;
*) die 2 "want a PR number or maestro/<name>, not $target" ;;
esac

view=$(maestro_pr view "$pr" --json number,url,title,body,state,isDraft,headRefName,headRefOid,baseRefName,isCrossRepository,mergeCommit) ||
	die 1 "couldn't read PR $pr"
H=$(jq -r .headRefOid <<<"$view")
branch=$(jq -r .headRefName <<<"$view")
fork=$(jq -r .isCrossRepository <<<"$view")
[[ $H =~ ^[0-9a-f]{40}$ ]] || die 1 "PR $pr has no head sha"
[ -z "$want" ] || [ "$branch" = "$want" ] || die 1 "PR $pr is on $branch, not $want"

ticket_branch=no
[ "$fork" != false ] || [[ $branch != maestro/* ]] || ticket_branch=yes
if [ -n "$qa" ]; then
	phases="A B C D E F"
	[ "$ticket_branch" = yes ] || phases="A B1 B3 B4 C D E F5"
else
	phases="A B C D E F G"
	[ "$ticket_branch" = yes ] || phases="A B1 B2 B3 B4 C D E F G"
fi

state=$(jq -r .state <<<"$view")
base=$(jq -r .baseRefName <<<"$view")
pkeys() {
	echo "pr=$pr"
	echo "url=$(jq -r .url <<<"$view")"
	echo "state=$state"
	echo "draft=$(jq -r .isDraft <<<"$view")"
	echo "fork=$fork"
	echo "branch=$branch"
	echo "base=$base"
	echo "main=$main"
	echo "H=$H"
	echo "ticket_branch=$ticket_branch"
	echo "phases=$phases"
}
# QA's run name, on a stop too: it keys the note QA posts for one. Six
# letters from the OS, so runs started in one second, by hundreds of
# sessions, still share no worktree, evidence folder or write key.
qarun=
if [ -n "$qa" ]; then
	abc=abcdefghijklmnopqrstuvwxyz rand=""
	for b in $(od -An -N6 -tu1 /dev/urandom); do rand+=${abc:b % 26:1}; done
	[ ${#rand} -eq 6 ] || die 1 "no 6 random bytes from /dev/urandom"
	qarun=qa-pr-$pr-$rand
fi
stop=
if [ "$fork" != false ]; then
	stop=fork # never run, or even check out, a fork's code
elif [ -n "$check_conflicts" ] && [ "$state" = CLOSED ]; then
	stop=closed
elif [ "$state" = MERGED ]; then
	stop=merged
	rb=$(git ls-remote origin "refs/heads/$branch") || die 1 "git ls-remote origin failed"
	case ${rb%%$'\t'*} in "") rb=gone ;; "$H") rb=at_head ;; *) rb=past_head ;; esac
	stop+=$'\n'"merge_commit=$(jq -r '.mergeCommit.oid // "none"' <<<"$view")"$'\n'"remote_branch=$rb"
elif [ "$base" != "$main" ]; then
	stop="base $base isn't $main"
	[ -n "$declared$given" ] ||
		stop+="; if PRs here target $base, add the line \"Base branch: $base\" to the agent notes (AGENTS.md)"
fi
if [ -n "$stop" ]; then
	pkeys
	echo "stop=$stop"
	[ -z "$check_conflicts" ] || exit 5
	[ -z "$qarun" ] || echo "run=$qarun"
	exit 0
fi

# Many sessions fetching in one checkout collide on ref locks: each fetch
# takes only main, not every branch others push, and a failure gets a
# random pause and two retries, as the working principles ask.
retry() {
	local i
	for i in 1 2 3; do
		"$@" && return 0
		[ "$i" = 3 ] || sleep $((RANDOM % 5 + 1))
	done
	return 1
}
retry git fetch -q origin "+refs/heads/$main:refs/remotes/origin/$main" || die 1 "git fetch origin $main failed"
git cat-file -e "$H^{commit}" 2>/dev/null || retry git fetch -q origin "pull/$pr/head" ||
	die 1 "can't fetch PR $pr's head $H"
tip=$(git rev-parse -q --verify "refs/remotes/origin/$main^{commit}") || die 1 "no origin/$main after the fetch"

check_merge() {
	merges=yes
	git merge-tree --write-tree "$tip" "$H" >/dev/null 2>&1 || {
		[ $? -eq 1 ] || die 1 "git merge-tree failed"
		merges=conflict
	}
}
if [ -n "$check_conflicts" ]; then
	check_merge
	printf '%s\n' "H=$H" "base=$base" "G=$tip" "merges=$merges"
	[ "$merges" = yes ] || exit 4
	exit 0
fi

load_rules
# The Maestro install main holds, its .maestro/VERSION, and the version
# of the install this script runs from, when it runs from one. Shas
# have no order offline, so a mismatch only warns.
mver=$(git cat-file blob "$tip:.maestro/VERSION" 2>/dev/null | head -n 1) || mver=
own=
[ ! -f "$here/../../../manifest" ] || own=$(head -n 1 "$here/../../../VERSION" 2>/dev/null) || own=

S=$(date +%s)
id=pr-$pr
run=review-$id-$S E="" G=""
if [ -n "$qa" ]; then
	run=$qarun
	G=$tip
	# In the shared git folder, never the worktree: the PR controls that.
	E=$(git rev-parse --path-format=absolute --git-common-dir)/maestro/evidence/$id/$run
fi
C=$(mktemp -d)
R=$(mktemp -d)/$run
# A failed prep leaves nothing behind for the session to clean up. Of
# the evidence folders only this run's goes: others may be writing in
# the PR's.
cleanup() {
	[ $? -eq 0 ] && return
	git worktree remove --force "$R" 2>/dev/null || true
	rm -rf -- "$C" "${R%/*}"
	[ -z "$E" ] || rm -rf -- "$E"
}
trap cleanup EXIT
# bash runs no EXIT trap when a signal kills it, and a run's time limit
# ends it with one: exit, so the trap runs.
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM
# The team's hooks expect their dependencies, which a fresh worktree
# lacks: run none, as the merge below does.
git -c core.hooksPath=/dev/null worktree add -q --detach "$R" "$H" || die 1 "git worktree add $R failed"
[ "$(git -C "$R" rev-parse HEAD)" = "$H" ] || die 1 "worktree $R isn't at $H"

merged=yes
if [ -n "$qa" ]; then
	mkdir -p "$E" || die 1 "can't make $E"
	# What ships is H on today's main, so that is what QA runs. The merge
	# commit stays in this worktree and is never pushed, so it takes a
	# stand-in author where git has none, no signature, and no hook: a
	# hook is a check, and the session runs the checks.
	ident=()
	{ git -C "$R" var GIT_AUTHOR_IDENT && git -C "$R" var GIT_COMMITTER_IDENT; } >/dev/null 2>&1 ||
		ident=(-c user.name=Test -c user.email=test)
	if ! err=$(git -C "$R" "${ident[@]}" -c commit.gpgsign=false -c core.hooksPath=/dev/null \
		merge -q --ff --no-edit "$G" 2>&1); then
		# Only a merge git stopped half way is a conflict.
		git -C "$R" rev-parse -q --verify MERGE_HEAD >/dev/null ||
			die 1 "git merge of $main at $G into $R failed: $(tail -n 1 <<<"$err")"
		git -C "$R" merge --abort || die 1 "git merge --abort in $R failed"
		merged=conflict
	fi
fi

B=$(git merge-base "$tip" "$H")
jq . <<<"$view" >"$C/pr.json"
gd -p "$B" "$H" >"$C/diff.patch"
gd --stat "$B" "$H" >"$C/stat.txt"
git rev-list --oneline "$B..$H" >"$C/log.txt"
# QA's real merge above has already said.
[ -n "$qa" ] || check_merge

# numstat <from> <to>: added, removed, path, class per file. A rename's
# path is "old => new" and its class names both paths' classes, comma
# apart, when they differ. A binary file counts no lines. Sets n_files,
# n_lines, n_binary, n_tier2 and n_classes, the distinct classes.
numstat() {
	local a d f o c
	n_files=0 n_lines=0 n_binary=0 n_tier2=0 n_classes=
	while IFS=$'\t' read -r -d '' a d f; do
		o=
		[ -n "$f" ] || { IFS= read -r -d '' o && IFS= read -r -d '' f; }
		if [ "$a" = - ]; then a=0 d=0 n_binary=$((n_binary + 1)); fi
		c=$(class "$f")
		if [ -n "$o" ] && [ "$(class "$o")" != "$c" ]; then c+=,$(class "$o"); fi
		case ,$c, in *,agent-text,* | *,ci,* | *,deps,* | *,schema,*) n_tier2=$((n_tier2 + 1)) ;; esac
		n_classes+=" ${c//,/ }"
		printf '%s\t%s\t%s\t%s\n' "$a" "$d" "${o:+$o => }$f" "$c"
		n_lines=$((n_lines + a + d)) n_files=$((n_files + 1))
	done < <(gd --numstat -z "$1" "$2")
	n_classes=$(tr ' ' '\n' <<<"$n_classes" | sort -u | tr '\n' ' ')
	n_classes=${n_classes# }
	n_classes=${n_classes% }
	n_classes=${n_classes:-none}
}
numstat "$B" "$H" >"$C/files.txt"
lines=$n_lines nfiles=$n_files binary=$n_binary tier2=$n_tier2

# K: the sha after the first "at" in review's latest verdict, a Review:,
# a Kickback: that isn't a Kickback: QA fail or a bare NO-GO, from PR
# comments by the
# repo's owner, members or collaborators, since anyone can comment on a
# public PR, or by the gh user this runs as, whom every Maestro session
# posts as: a member who keeps that private shows as a CONTRIBUTOR. QA
# reads no diff, so its kickback is never a base.
verdict='startswith("Review:") or test("^NO-GO(\\W|$)") or test("^Rereview: (pass|[0-9]+ blockers?) at ") or (startswith("Kickback:") and (startswith("Kickback: QA fail") | not))'
me=$(gh api user --jq .login 2>/dev/null) && [ -n "$me" ] || die 1 "gh couldn't read its own login"
comments=$(maestro_comments "$pr") || die 1 "gh couldn't read PR $pr's comments"
trusted='.[] | select(.author_association == "OWNER" or .author_association == "MEMBER" or .author_association == "COLLABORATOR" or ($me != "" and .user.login == $me)) | .body'
firsts=$(jq -r --arg me "$me" "$trusted"' | split("\n") | map(select(test("\\S") and (test("^\\s*```") | not))) | (.[0] // "") | sub("^[\\s*_#`]+"; "")' <<<"$comments") ||
	die 1 "gh couldn't read PR $pr's comments"
# A review or QA Escalation from before the Reason: line warns; its
# rounds count as before.
old_esc=$(jq -rs --arg me "$me" '[.[] | '"$trusted"' | split("\n") | map(sub("\r$"; ""))
	| select((map(select(test("\\S") and (test("^\\s*```") | not))) | (.[0] // "") | sub("^[\\s*_#`]+"; "") | test("^Escalation: (review|QA) at "))
		and (any(.[]; test("^Reason: ")) | not))] | length' <<<"$comments") || die 1 "jq couldn't read PR $pr's escalations"
[ "$old_esc" = 0 ] || echo "review-prep: warning: $old_esc old Escalation(s) without Reason: treated as other; rounds count as before" >&2
# classes: one line per line of firsts, "|" then each blocker line's
# class, ";" apart: "criterion <n>" or <file>:<function> from
# "- F<n> [blocker...] <file:line> (<criterion n | function>)", else, on
# the older form, the finding id.
classes=$(jq -r --arg me "$me" "$trusted"' | [split("\n")[] | capture("^\\s*- (?<id>F[0-9]+) \\[blocker[^\\]]*\\](?: (?<f>[^\\s:]+):[0-9][-0-9,]*(?: \\((?<k>[^)]+)\\))?)?")
	| if .k == null then .id elif (.k | test("^criterion [0-9]+$")) then .k else "\(.f):\(.k)" end] | "|" + join(";")' <<<"$comments") ||
	die 1 "jq couldn't read PR $pr's blocker lines"
# sha_after <line> <text>: the full sha right after the first <text> in
# the line, or nothing.
sha_after() {
	[[ $1 == *"$2"* ]] || return 0
	[[ ${1#*"$2"} =~ ^([0-9a-f]{40})([^[:alnum:]]|$) ]] && echo "${BASH_REMATCH[1]}"
	return 0
}
inc=incremental by="review's verdict" why="no earlier verdict"
if [ -n "$qa" ]; then
	# What review passed: its latest verdict, a Kickback: of its own
	# included, and only when that one opens as a GO.
	rlast=$(jq -Rr "select($verdict)" <<<"$firsts" | tail -n 1)
	review_go=
	[[ $rlast != "Review: GO at "* ]] || review_go=$(sha_after "$rlast" "Review: GO at ")
	[[ $rlast != "Rereview: pass at "* ]] || review_go=$(sha_after "$rlast" "Rereview: pass at ")
	review_tier='' re='\), tier ([0-2])(,|$)'
	[[ -z $review_go || ! $rlast =~ $re ]] || review_tier=${BASH_REMATCH[1]}
	# QA's own latest verdict. Only a fail that tested is a base for a
	# retest: a pass or a "not tested:" checked nothing to carry over.
	inc=retest by="QA's fail" why="no earlier QA verdict" K=""
	last=$(grep -E '^(QA: pass|Kickback: QA fail)' <<<"$firsts" | tail -n 1 || true)
	qa_last=none qa_at="" qa_main=""
	if [ -n "$last" ]; then
		qa_at=$(sha_after "$last" " at ")
		qa_main=$(sha_after "$last" " on $main at ")
		case $last in
		"QA: pass"*) qa_last=pass why="QA's last verdict is a pass" ;;
		*"not tested:"*) qa_last=not-tested why="QA's last fail tested nothing" ;;
		*) qa_last=fail K=$qa_at why="QA's last fail names no sha" ;;
		esac
	fi
else
	last=$(jq -Rr "select($verdict)" <<<"$firsts" | tail -n 1)
	# The word after the first " at " only, and only a full sha.
	case $last in *" at "*) K=$(awk '{print $1}' <<<"${last#* at }"); [[ $K =~ ^[0-9a-f]{40}$ ]] || K= ;; *) K= ;; esac
fi
# round_cap: review Kickbacks before a NO-GO must escalate, the one
# number every skill reads: 2, or the agent notes' line `Round cap: <n>`,
# 1 to 9. A Round cap: in .maestro/project.conf (setting.sh) counts too:
# the lower of the two wins, and an error in the file that may hide it
# caps at 2. settings_warn, printed only when there is one, names each
# settings error, a file that disagrees with the notes or raises the cap.
# Notes that are links count as the files they lead to: the lower cap wins,
# and a link git can't follow caps at 2.
round_cap=2 noted='' re=$'(^|\n)[-*[:blank:]]*`?Round cap:`?[[:blank:]]*([^[:space:]`]*)'
for text in "$rules" "$followed"; do
	[[ $text =~ $re ]] || continue
	round_cap=${BASH_REMATCH[2]}
	[[ $round_cap =~ ^[1-9]$ ]] || die 1 "agent notes: Round cap: $round_cap isn't 1 to 9"
	[ -n "$noted" ] && [ "$noted" -lt "$round_cap" ] || noted=$round_cap
	round_cap=$noted
done
setting() { bash "$here/../../maestro-working-principles/scripts/setting.sh" "$1" --base "$main" "${@:2}"; }
settings_warn=$(setting check 2>&1 >/dev/null | tr '\n' ';' || true)
settings_warn=${settings_warn%;}
if ! cap=$(setting get 'Round cap' 2>/dev/null); then
	[ "$round_cap" -le 2 ] || round_cap=2
elif [ -n "$cap" ]; then
	if [ -n "$noted" ] && [ "$cap" != "$noted" ]; then
		settings_warn+="${settings_warn:+;}Round cap is $cap in .maestro/project.conf and $noted in the agent notes; the lower wins"
	elif [ -z "$noted" ] && [ "$cap" -gt 2 ]; then
		settings_warn+="${settings_warn:+;}.maestro/project.conf raises Round cap from 2 to $cap"
	fi
	[ -n "$noted" ] && [ "$noted" -lt "$cap" ] || round_cap=$cap
fi
[ -z "$unread" ] || [ "$round_cap" -le 2 ] || round_cap=2
# rounds_left: review Kickbacks left before a NO-GO must escalate. A
# Kickback is any NO-GO form the skills read: post-verdict.sh's
# "Kickback: <n> blocker(s)", or wait-review.sh's older "Review: NO-GO",
# "Review: blockers" and a bare "NO-GO"; never a Kickback: QA fail.
# round_cap, less one per sha review kicked back at; after its latest
# round-cap escalation, one, less those since. A Rereview: <n> blockers
# counts as a Kickback. Kickbacks that name no sha still count, so a
# loop can't hide, but share one key: at most one round between them.
# kicked: the blocker classes review's Kickbacks named since that
# escalation; one class named at two shas leaves no round left.
# verify_only: review's latest round cap still holds, and the delta is
# small, so review checks only the blockers still standing. A Review:
# other than a NO-GO form, a
# Rereview: pass, a Kickback: QA fail or a comment opening
# `Answer: re-plan` after it ends the cap: the next review is a normal one. final_round: the next
# review is the last before an escalation, rounds_left=0 or the one more
# round after a round cap; QA may test alongside it.
# rounds: this review's round, 1-based: one more than the shas review
# kicked back at, keyed as above but never reset by a round cap, or that
# many when one of them is H. blockers_seen: the <n> of the first
# "<n> blocker(s)" at each of those shas but H. Both only count;
# no verdict reads them.
rounds_left=$round_cap seen=" " final_round=no all=" " rounds=1 blockers_seen=0 kre='^[^0-9]*([0-9]+) blockers?([^[:alnum:]]|$)'
capped=no kicked='' repeat=''
# ksha: one "<class><tab><shas>" line per kicked class, the last line for
# a class wins; a list, since bash 3.2 has no associative arrays.
ksha=''
kget() {
	local k v out=''
	while IFS=$'\t' read -r k v; do [ "$k" != "$1" ] || out=$v; done <<<"$ksha"
	printf '%s' "$out"
}
while IFS= read -r l; do
	IFS= read -r cl <&3 || cl=
	case $l in
	"Escalation: review at "*": round cap"*) rounds_left=1 seen=" " final_round=yes capped=yes kicked='' repeat='' ksha='' ;;
	"Kickback: QA fail"*) capped=no ;;
	"Kickback:"* | "Rereview: "[0-9]* | "Review: NO-GO"* | "Review: blockers"* | NO-GO | NO-GO[!A-Za-z0-9_-]*)
		s=$(sha_after "$l" " at ")
		s=${s:-none}
		[[ $seen == *" $s "* ]] || { seen+="$s " rounds_left=$((rounds_left - 1)); }
		IFS=';' read -ra cs <<<"${cl#|}"
		for c in "${cs[@]}"; do
			v=$(kget "$c")
			[ -n "$v" ] || kicked+="${kicked:+; }$c"
			[[ -z $v || $v == *" $s "* || "; $repeat; " == *"; $c; "* ]] || repeat+="${repeat:+; }$c"
			[[ $v == *" $s "* ]] || ksha+=$'\n'"$c"$'\t'"${v:- } $s "
		done
		if [[ $all != *" $s "* ]]; then
			all+="$s "
			[ "$s" = "$H" ] || {
				rounds=$((rounds + 1))
				[[ ! $l =~ $kre ]] || blockers_seen=$((blockers_seen + 10#${BASH_REMATCH[1]}))
			}
		fi
		;;
	"Answer: re-plan"* | "Review:"* | "Rereview: pass"*) capped=no ;;
	esac
done <<<"$firsts" 3<<<"$classes"
[ -z "$repeat" ] || rounds_left=0
[ "$rounds_left" -ge 0 ] || rounds_left=0
[ "$rounds_left" != 0 ] || final_round=yes

mode=full T="" dfiles="" dlines="" dclasses=""
if [ -n "$K" ]; then
	if ! git cat-file -e "$K^{commit}" 2>/dev/null || ! git merge-base --is-ancestor "$K" "$H"; then
		why="$K is not in $H's history"
		# QA's K is only ever a sha a retest can start from.
		[ -z "$qa" ] || K=
	else
		# The author's change since K, with main's merges taken out.
		if T=$(git merge-tree --write-tree "$K" "$B"); then
			T=${T%%$'\n'*}
			gd -p "$T" "$H" >"$C/delta.patch"
			numstat "$T" "$H" >/dev/null
			dfiles=$n_files dlines=$n_lines dclasses=$n_classes
			if [ "$dlines" -gt 400 ] || [ "$dfiles" -gt 15 ]; then
				why="delta of $dlines lines in $dfiles files: redone, not fixed"
			else
				mode=$inc why="from $by at $K"
			fi
		else
			T=
			why="can't build the delta base tree from $K and $B"
		fi
	fi
fi
# What main changed since the G of QA's last verdict; unknown when that
# verdict names no main, or one this repo doesn't have.
if [ -n "$qa" ]; then
	msince=unknown
	if [ -n "$qa_main" ] && git cat-file -e "$qa_main^{commit}" 2>/dev/null; then
		numstat "$qa_main" "$G" >/dev/null
		msince=$n_classes
	fi
fi

{
	pkeys
	echo "stop=none"
	echo "S=$S"
	if [ -n "$qa" ]; then
		echo "run=$run"
		echo "R=$R"
		echo "C=$C"
		echo "E=$E"
		echo "B=$B"
		echo "G=$G"
		echo "merged=$merged"
	else
		echo "R=$R"
		echo "C=$C"
		echo "B=$B"
		echo "merges=$merges"
	fi
	echo "files=$nfiles"
	echo "lines=$lines"
	echo "binary=$binary"
	echo "tier2_paths=$tier2"
	if [ -n "$qa" ]; then
		echo "review_go=${review_go:-none}"
		echo "review_tier=${review_tier:-none}"
		echo "qa_last=$qa_last"
		echo "qa_last_at=${qa_at:-none}"
		echo "qa_last_main=${qa_main:-none}"
	fi
	echo "round_cap=$round_cap"
	[ -z "$settings_warn" ] || echo "settings_warn=$settings_warn"
	echo "rounds_left=$rounds_left"
	echo "kicked=${kicked:-none}"
	echo "rounds=$rounds"
	echo "blockers_seen=$blockers_seen"
	[ -z "$qa" ] || echo "final_round=$final_round"
	echo "K=${K:-none}"
	echo "T=${T:-none}"
	echo "delta_files=${dfiles:-none}"
	echo "delta_lines=${dlines:-none}"
	if [ -n "$qa" ]; then
		echo "delta_classes=${dclasses:-none}"
		echo "main_since_classes=$msince"
	fi
	echo "mode=$mode"
	[ -n "$qa" ] || { [[ $capped == yes && $mode == incremental ]] && echo "verify_only=yes" || echo "verify_only=no"; }
	echo "mode_why=$why"
	echo "maestro_version=${mver:-none}"
	[ -z "$own" ] || [ -z "$mver" ] || [ "$own" = "$mver" ] ||
		echo "maestro_version_warn=$main has Maestro $mver, but this script is $own; update the checkout or the install"
	echo "wrote=$C: pr.json diff.patch stat.txt log.txt files.txt$([ -f "$C/delta.patch" ] && echo ' delta.patch') prep.txt"
} | tee "$C/prep.txt"
