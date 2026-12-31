#!/usr/bin/env bash
set -u
usage() { echo 'usage: onboard-check.sh [--template [--owner-merges]] (in a project checkout)' >&2; exit 2; }
case $#:${1-}:${2-} in 0:: | 1:--template: | 2:--template:--owner-merges) ;; *) usage ;; esac
export GIT_NO_LAZY_FETCH=1 GIT_OPTIONAL_LOCKS=0
scripts=$(cd "$(dirname "$0")" && pwd -P)
root=$(git rev-parse --show-toplevel 2>/dev/null) || usage
cd "$root" || usage
source "$scripts/resolve-base.sh" || exit 1
source "$scripts/sandbox-lines.sh" || exit 1
: "${conf:?}" "${base_remote:?}"

source "$scripts/on-github.sh" || exit 1
github=1
maestro_pin_github onboard-check --offline || {
	case $? in 7 | 8) github='' ;; *) exit 10 ;; esac
}
default='' default_oid=''
if ! learn_default || ! valid_branch "$default"; then
	default_oid=''
	default=''
	[ -z "$github" ] || default=$(gh api --method GET 'repos/{owner}/{repo}' 2>/dev/null | jq -r '.default_branch // empty')
	valid_branch "$default" || default=''
fi
base='' broken='' inferred=''
if [ -n "$default_oid" ]; then
	if GIT_ALLOW_PROTOCOL='' git ls-tree "$default_oid" -- "$conf" AGENTS.md CLAUDE.md >/dev/null 2>&1; then
		GIT_ALLOW_PROTOCOL='' declared "$default_oid:"
	else
		broken=$conf
	fi
elif [ $# = 0 ]; then
	broken=$conf
fi
if [ -z "$broken" ] && { [ -z "$base" ] || [ "$base" = "$default" ]; }; then
	named=$base
	declared ./
	base=${base:-$named}
	[ -n "$base" ] || base=$default inferred=1
fi
if [ -n "$broken" ]; then
	base=''
	if [ $# -gt 0 ]; then
		echo "unknown: base branch (cannot read $broken)" >&2
		exit 1
	fi
fi

manager=npm
if [ -f pnpm-lock.yaml ]; then manager=pnpm
elif [ -f yarn.lock ]; then manager=yarn
elif [ -f bun.lock ] || [ -f bun.lockb ]; then manager=bun
fi
command_for() {
	if [ -f package.json ] && jq -e --arg key "$1" '
		.scripts[$key] | strings | test("\\S") and . != "echo \"Error: no test specified\" && exit 1"
	' package.json >/dev/null 2>&1; then
		if [ "$1" = test ]; then echo "$manager test"; else echo "$manager run $1"; fi
	elif [ -f Makefile ] && grep -Eq "^$1[[:space:]]*::?([^:=]|$)" Makefile; then
		echo "make $1"
	fi
}
test_cmd=$(command_for test)
if [ $# -gt 0 ]; then
	cat "$scripts/../references/project.conf" || exit 1
	if [ "${2-}" = --owner-merges ]; then
		echo 'Merged by: outside'
	elif [ "$base" = main ] && [ -n "$inferred" ]; then
		base=development
	fi
	if [ "$base" != main ]; then echo 'Banned: PRs targeting main even if a ticket asks.'; fi
	if [ -n "$base" ]; then
		printf 'Base branch: %s\n' "$base" | LC_ALL=C sed -e "s/'/\\\\x27/g" -e 's/"/\\x22/g' -e 's/`/\\x60/g'
	fi
	check=$(command_for check)
	if [ -n "$check" ]; then echo "Check: $check"; fi
	if [ -n "$test_cmd" ]; then echo "Unit tests: $test_cmd"; fi
	exit 0
fi

gaps=0 accepted='' valid=''
report() {
	local state=$1 item=$2
	if [ "$state" != ok ] && grep -Fxq -- "$item" <<<"$accepted"; then state=accepted; fi
	printf '%s: %s\n' "$state" "$item"
	case $state in ok | accepted) return ;; esac
	gaps=1
	cat <<EOF

### Ticket: $3
Goal: $4

1. $5
2. $6

Not handled: $7
Areas: $8
Fields: type ship, tier senior, route review, priority 1

EOF
}

get() {
	[ -n "$valid" ] || return 0
	bash "$scripts/setting.sh" get --file "$conf" "$1"
}
state=missing
if [ -f "$conf" ] && bash "$scripts/setting.sh" check --file "$conf" >/dev/null; then
	valid=yes state=ok
fi
report "$state" 'project settings' 'Set up project settings' 'Give every role the same project rules.' \
	'The project has a .maestro/project.conf file.' 'setting.sh check --file .maestro/project.conf prints settings=ok.' \
	'Changes to the installer.' "$conf"

tip_readable() { GIT_ALLOW_PROTOCOL='' git ls-tree "$1" -- "$conf" >/dev/null 2>&1; }
bases_agree() {
	local tip f named text
	local -x GIT_ALLOW_PROTOCOL=''
	for tip in "$default_oid" "$base_oid"; do
		[ -n "$tip" ] && tip_readable "$tip" || continue
		for f in "$conf" AGENTS.md CLAUDE.md; do
			at "$tip:" "$f" || continue
			if [ "$f" = "$conf" ]; then named=$(file_base 2>/dev/null) || named=''
			else named=$(noted 'Base branch' | awk '{ print $3 }' | sort -u)
			fi
			[ -z "$named" ] || [ "$named" = "$base" ] || return 1
		done
	done
}
state=unknown base_oid='' resolved='' absent=''
goal='Give every role the same usable PR target.'
if [ -n "$base" ]; then
	state=missing
	if resolved=$(resolve_base --onboard "$default" "$default_oid") && [ "${resolved%% *}" = "$base" ]; then
		state=ok
	else
		resolved=''
	fi
	if [ "$base" = main ] && get Banned | grep -Eiq '(PRs?|pull requests?) (targeting|into|to) main([^[:alnum:]_./-]|$)'; then
		state=missing
		goal='Choose an integration branch because the project bans PRs into main.'
	fi
	if [ "$base" = "$default" ]; then
		base_oid=$default_oid
	else
		if base_oid=$(GIT_TERMINAL_PROMPT=0 git ls-remote "$base_remote" "refs/heads/$base" 2>/dev/null); then
			[ -n "$base_oid" ] || absent=1
		else
			base_oid=''
		fi
		base_oid=${base_oid%%[[:space:]]*}
	fi
	if [ -n "$absent" ]; then
		state=missing
		goal="Create $base and push it to $base_remote."
	elif ! bases_agree; then
		state=missing
		goal="Name $base as the base in every published settings file and agent note."
	fi
fi
report "$state" 'base branch' 'Confirm a base that allows pull requests' "$goal" \
	'The default branch names the base in settings or agent notes.' 'resolve-base.sh returns that branch and no rule bans PRs into it.' \
	'Changing branch protection.' "$conf, AGENTS.md or CLAUDE.md"

state=unknown
if [ -n "$absent" ] || { [ -n "$base" ] && [ -z "$resolved" ]; }; then
	state=missing
elif [ -n "$base_oid" ] && tip_readable "$base_oid"; then
	if GIT_ALLOW_PROTOCOL='' at "$base_oid:" "$conf"; then
		state=missing
		if [ -n "$valid" ] && [ "$text" = "$(tr -d '\r' <"$conf")" ]; then state=ok; fi
	elif [ $? = 1 ]; then
		state=missing
	fi
fi
report "$state" 'settings on base' 'Publish project settings on the base branch' 'Make the local rules available to every role.' \
	'The remote base contains .maestro/project.conf.' 'Its contents match the validated local settings.' \
	'Changing the default branch.' "$conf"

repo_install() {
	case $scripts/ in "$(pwd -P)/.maestro/skills/"*) return 0 ;; esac
	[ -f .maestro/manifest ] && [[ $(head -n 1 .maestro/manifest) != home* ]]
}
if repo_install; then
	state=unknown
	if [ -n "$absent" ]; then
		state=missing
	elif [ -n "$base_oid" ] && tip_readable "$base_oid"; then
		GIT_ALLOW_PROTOCOL='' at "$base_oid:" .maestro/manifest
		case $? in 0) state=ok ;; 1) state=missing ;; esac
	fi
	report "$state" 'install on base' 'Publish the Maestro install on the base branch' 'Give every worktree the same skills.' \
		'The remote base contains .maestro/manifest.' 'A new worktree from the base has the Maestro skills.' \
		'Home installs.' '.maestro/, .claude/skills/ and .agents/skills/'
fi

checks_exist() {
	local check
	while IFS= read -r check; do
		[[ $check =~ ^(npm|pnpm)\ run\ ([A-Za-z0-9_][A-Za-z0-9:_.-]*)(\ --\ .*)?$ ]] || continue
		jq -e --arg key "${BASH_REMATCH[2]}" '.scripts[$key] | strings' package.json >/dev/null 2>&1 || return 1
	done <<<"$(get Check)"
}
merge_notes_valid() (
	die() { exit "$1"; }
	source "$scripts/../../maestro-qa-lead/scripts/merge-policy.sh" || exit 1
	export GIT_ALLOW_PROTOCOL=''
	rules=$(for f in AGENTS.md CLAUDE.md; do
		! at ./ "$f" || noted 'Merged by'
		! at "$base_oid:" "$f" || noted 'Merged by'
	done)
	merge_rules_valid <<<"$rules"
)
for key in Project Check 'Merged by'; do
	state=ok
	case $(get "$key") in '' | 'outside if /path/to/fleet-marker') state=missing ;; esac
	case $key in
	Check) checks_exist || state=missing ;;
	'Merged by') merge_notes_valid || state=missing ;;
	esac
	case $key in
	Project) goal='Identify the project on each PR.' proof='Project matches the project ID.' ;;
	Check) goal='Give every role a check command.' proof='Check names a command that runs in the project.' ;;
	'Merged by') goal='Name who merges each PR.' proof='Merged by names QA or an outside merger and uses a real fleet marker when conditional.' ;;
	esac
	report "$state" "$key" "Set $key in project settings" "$goal" "$proof" \
		"setting.sh get returns the configured value on the base." 'Changing the workflow.' "$conf"
done
accepted=$(get 'Accepted gap')

state=missing
for f in .github/workflows/*.yml .github/workflows/*.yaml; do
	[ -f "$f" ] || continue
	if awk '
		{ sub(/#.*/, ""); gsub(/[\042\047]/, "") }
		!NF { next }
		/^on[[:space:]]*:/ {
			sub(/^on[[:space:]]*:[[:space:]]*/, "")
			block = !NF
			indent = 0
			if (sub(/^[{[]/, "")) {
				while (gsub(/\{[^{}]*\}|\[[^][]*\]/, "")) {}
				if (/(^|,)[[:space:]]*pull_request[[:space:]]*[],:]/) found=1
			} else if (/^pull_request[[:space:]]*$/) found=1
			next
		}
		block {
			column = match($0, /[^[:space:]]/)
			if (column == 1 && !/^- /) block=0
			if (!indent) indent=column
			if (block && column == indent && /^[[:space:]]*(pull_request[[:space:]]*:|-[[:space:]]+pull_request[[:space:]]*$)/) found=1
		}
		END { exit !found }
	' "$f"; then state=ok; break; fi
done
if [ -f .circleci/config.yml ] || [ -f .gitlab-ci.yml ]; then state=ok; fi
report "$state" 'hosted CI' 'Run checks on pull requests' 'Catch failing checks before merge.' \
	'Opening a PR starts the project checks.' 'A failing test turns the check red.' \
	'Deploy previews.' '.github/workflows/ or the project CI configuration'

state=missing
if [ -n "$test_cmd$(get 'Unit tests')$(get 'Interaction tests')$(get 'E2E tests')" ]; then
	while IFS= read -r -d '' file; do
		case $file in .maestro/*) continue ;; esac
		if [ -f "$file" ] && [[ $file =~ (^|/)(test_[^/]+\.py|[^/]+(_test|\.test|\.spec)\.[^/]+|tests?/[^/]+\.sh)$ ]]; then
			state=ok
			break
		fi
	done < <(GIT_ALLOW_PROTOCOL='' git -c core.fsmonitor=false ls-files -z --cached --others --exclude-standard)
fi
report "$state" tests 'Add a runnable test' 'Give changes a repeatable check.' \
	'Project settings or the build manifest name a test command.' 'That command runs a test file and fails when the behaviour breaks.' \
	'Full coverage.' "$conf, test suite"

state=missing
if [[ $(get 'Staging URL') =~ ^https?://[^[:space:]]+$ ]] && [ -n "$(get 'Staging sign-in')" ]; then state=ok; fi
report "$state" staging 'Document staging access' 'Let QA verify a release away from production.' \
	'Staging URL names the test site.' 'Staging sign-in describes how to log in without storing credentials.' \
	'Production access.' "$conf"

protection() {
	local branch=$1 encoded result state=unknown
	if [ -z "$branch" ]; then
		local accepted=''
	else
		encoded=$(jq -nr --arg branch "$branch" '$branch | @uri')
		if [ -n "$github" ] && result=$(gh api --method GET "repos/{owner}/{repo}/branches/$encoded" 2>/dev/null); then
			case $(jq -r '.protected | booleans' <<<"$result" 2>/dev/null) in true) state=ok ;; false) state=missing ;; esac
		fi
	fi
	report "$state" "protected ${branch:-$2}" "Verify protection on the $2" 'Keep unchecked changes off the branch.' \
		'The branch API reports protection through branch rules or a ruleset.' 'The active rules list the checks required before merge.' \
		'Changing who can merge.' 'Repository branch settings'
}
protection "$default" 'default branch'
if [ "$base" != "$default" ]; then protection "$base" 'base branch'; fi

notes='' sandbox_notes=''
for f in AGENTS.md CLAUDE.md; do
	[ -f "$f" ] || continue
	sandbox_notes=${sandbox_notes:-$f}
	notes=$notes$'\n'$(<"$f")
done
missing=''
for key in Board 'Start the app' 'Sandbox env' 'Production data' 'Sensitive paths' 'Critical flows'; do
	case $key in
	'Sandbox env' | 'Production data')
		[ -z "$(get "$key")" ] || continue
		if [ -n "$sandbox_notes" ] && text=$(<"$sandbox_notes") noted "$key" | lines "$key" | grep -q '[^[:space:]]'; then continue; fi ;;
	'Start the app') grep -Eiq '^[#*[:space:]-]*(The )?Start the app([*[:space:]][^:]*)?:[*[:space:]]*[^[:space:]*]' <<<"$notes" && continue ;;
	*) grep -Eiq "^[#*[:space:]-]*(The )?${key}[*]*:[*[:space:]]*[^[:space:]*]" <<<"$notes" && continue ;;
	esac
	missing="${missing:+$missing, }$key"
done
state=ok
if [ -n "$missing" ]; then state=missing; fi
report "$state" 'agent notes' 'Fill in project instructions' "Document $missing." \
	'The notes name the board, start command, sensitive paths and critical flows.' 'Sandbox env and Production data name the data boundaries.' \
	'Board changes.' 'AGENTS.md or CLAUDE.md'

compare_notes() {
	local f left right a b text
	[ -n "$default_oid" ] && [ -n "$base_oid" ] || return 2
	[ "$default" != "$base" ] || return 0
	local -x GIT_ALLOW_PROTOCOL=''
	git ls-tree "$base_oid" -- AGENTS.md CLAUDE.md >/dev/null 2>&1 || return 2
	for f in AGENTS.md CLAUDE.md; do
		at "$default_oid:" "$f"; a=$? left=$text
		at "$base_oid:" "$f"; b=$? right=$text
		[ "$a" != 2 ] && [ "$b" != 2 ] || return 2
		[ "$a" = "$b" ] && [ "$left" = "$right" ] || return 1
	done
}
compare_notes
case $? in 0) state=ok ;; 1) state=missing ;; *) state=unknown ;; esac
report "$state" 'same notes on default and base' 'Check the notes on both branches' 'Give sessions the same instructions on either branch.' \
	'Both remote tips are available for inspection.' 'AGENTS.md and CLAUDE.md match across the two tips.' \
	'Pushing to a protected branch.' 'AGENTS.md or CLAUDE.md'
exit "$gaps"
