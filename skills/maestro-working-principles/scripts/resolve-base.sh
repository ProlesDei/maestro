#!/usr/bin/env bash
# resolve-base.sh: the one place that decides the project's base branch.
# Every script that needs it, or reads settings or notes from it, asks here.
#
#   resolve-base.sh [<branch>]
#     Prints "<base> <what names it>": .maestro/project.conf, AGENTS.md or
#     CLAUDE.md; argument; default, when no file names one; or unconfirmed,
#     the default branch against a name only the main checkout holds. Then
#     " settings" while a settings file is in use.
#     <branch> is a base the caller was given: see below.
#   resolve-base.sh --settings
#     The first two words only, or nothing while no settings file is in use.
#
# A clone that may lack the default branch, such as one of a PR's branch alone,
# fetches it first, so its settings file is seen. With no settings file, no
# other clone asks the remote unless rule 3 below does.
#
# Trust order. A branch never counts for its name, or because a PR targets
# it: main may be a PR's own branch.
#   With a settings file in use, in the main checkout or on any fetched branch,
#   since only the default branch can say which of them is the base:
#     1. The remote says which branch is its default: git ls-remote, else
#        GitHub through gh. origin/HEAD may be missing or stale: never read.
#     2. origin/<default>'s settings file, else its AGENTS.md, else its
#        CLAUDE.md, may name another base.
#     3. Else the default branch is the base.
#     A base only the main checkout names is not trusted, since it may hold a
#     PR: with a settings file on origin/<default> that branch stays the base,
#     with a stderr line, else it is an error. A <branch> must be the base
#     found here; when an error hides that, only the default branch passes, so
#     the fix can be reviewed.
#   With none in use:
#     1. <branch>.
#     2. The main checkout's AGENTS.md, else its CLAUDE.md, else this
#        checkout's.
#     3. The remote's default branch, asked as above.
#   No answer is exit 9, never a guess. HEAD is no branch name here:
#   origin/HEAD would stand in for one.
#
# What counts once settings are in use: only the base's own files, as base_text
# reads them. Where the base has none there is none: a PR's notes never fill in.
#
# Exit 0; 2: usage, or notes that name an invalid branch; 9: no base can be
# trusted. The why is on stderr. setting.sh and post-release.sh source it.
# Bash 3.2 safe.
set -u

conf=.maestro/project.conf
base_remote=$(git remote 2>/dev/null) || base_remote=''
base_ambiguous=''
case $base_remote in
'') base_remote=origin ;;
*$'\n'*)
	case $'\n'$base_remote$'\n' in *$'\n'origin$'\n'*) ;; *) base_ambiguous=1 ;; esac
	base_remote=origin ;;
esac
base_scripts=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)
base_fail() { echo "base-branch: $1" >&2; exit 9; }
no_dead_link() {
	[ ! -L "$mainwt/$conf" ] || [ -e "$mainwt/$conf" ] ||
		base_fail "the main checkout's $conf may hide its base branch; $conf is a link that leads to no file; fix it or remove it"
}
one_remote() { [ -z "$base_ambiguous" ] || base_fail 'multiple remotes and no origin; name the project remote origin'; }

# at <"<commit>:" | "<folder>/"> <path>: text is the file's there, a link
# followed as a checkout follows it; 1 when there is none, 2 when it can't be
# read.
at() {
	local found
	text=''
	case $1 in
	: | /) return 1 ;;
	*/)
		[ -f "$1$2" ] || return 1
		text=$(LC_ALL=C tr -d '\r' <"$1$2") || return 2
		return 0 ;;
	esac
	git rev-parse -q --verify "$1$2" >/dev/null 2>&1 || {
		git ls-tree --full-tree "${1%:}" -- "$2" >/dev/null 2>&1 || return 2
		return 1
	}
	found=$(printf '%s\n' "$1$2" | git cat-file --follow-symlinks --batch-check='%(objectname) %(objecttype)' 2>/dev/null)
	case $found in
	dangling* | loop* | notdir*) [ "$2" != "$conf" ] && git cat-file -e "$1$2" 2>/dev/null || return 2; return 1 ;;
	*' tree') return 1 ;;
	*' blob') text=$(git cat-file blob "${found% blob}" 2>/dev/null | LC_ALL=C tr -d '\r'; exit "${PIPESTATUS[0]}") || return 2 ;;
	*) return 2 ;;
	esac
}
valid_branch() {
	case $1 in [Hh][Ee][Aa][Dd]) return 1 ;; esac
	git check-ref-format "refs/heads/$1"
}
tip_of() { git rev-parse -q --verify "refs/remotes/$base_remote/$1^{commit}" 2>/dev/null; }
# on_base <base>: the main checkout, mainwt, is on it.
on_base() { [ "$(git -C "$mainwt" symbolic-ref -q --short HEAD 2>/dev/null)" = "$1" ]; }
# base_text <base> <path>: text is <base>'s own copy: origin/<base>'s, else the
# main checkout's while that is on <base>. Fails as at does.
base_text() {
	local rc=0
	at "$(tip_of "$1"):" "$2" || rc=$?
	[ $rc = 1 ] && on_base "$1" || return $rc
	at "$mainwt/" "$2"
}
# noted <key>: its lines in text, agent notes, as "Key: value".
noted() {
	printf '%s\n' "$text" | LC_ALL=C awk -v key="$1" '{
		if (key == "Sandbox env" || key == "Production data") sub(/^[ \t]*[-*+]?[ \t]*/, "")
		else {
			sub(/^[ \t]*([-+]|[*][ \t])?[ \t]*/, "")
			tick = (key == "Parallel QA" || key == "Merged by") && sub(/^\140/, "")
			shut = ""
			while ((c = substr($0, 1, 1)) == "*" || c == "_") {
				shut = c shut
				$0 = substr($0, 2)
			}
			if (shut != "" && sub(/^\140/, "")) tick = 1
			if (index($0, key) != 1) next
			v = substr($0, length(key) + 1)
			if (tick) gsub(/\140/, "", v)
			while ((c = substr(v, 1, 1)) == "*" || c == "_") {
				shut = (c == substr(shut, 1, 1)) ? substr(shut, 2) : ""
				v = substr(v, 2)
			}
			if (substr(v, 1, 1) != ":") next
			v = substr(v, 2)
			gsub(/\r/, "", v)
			sub(/[ \t]+$/, "", v)
			n = length(shut)
			if (n && substr(v, 1, n) == shut) v = substr(v, n + 1)
			else if (n && length(v) > n && substr(v, length(v) - n + 1) == shut) v = substr(v, 1, length(v) - n)
			sub(/^[ \t]+/, "", v)
			while (v ~ /^[*].*[*]$/) v = substr(v, 2, length(v) - 2)
			$0 = key ":" v
		}
		if (index($0, key ":") != 1) next
		v = substr($0, length(key) + 2)
		gsub(/[\140\r]/, "", v); gsub(/^[ \t]+|[ \t]+$/, "", v)
		if (v != "") print key ": " v
	}'
}
file_base() { printf '%s\n' "$text" | bash "$base_scripts/setting.sh" get --file - 'Base branch'; }
# declared <where, as at takes it>: base is the one its settings file or its
# notes name, by that file. broken is a file that may hide it.
declared() {
	local f
	base='' by='' broken=''
	at "$1" "$conf"
	case $? in
	0) if base=$(file_base 2>/dev/null); then by=$conf; else base='' broken=$conf; fi ;;
	2) broken=$conf ;;
	esac
	for f in AGENTS.md CLAUDE.md; do
		[ -z "$base" ] || break
		at "$1" "$f"
		case $? in 1) continue ;; 2) broken=${broken:-$f}; continue ;; esac
		base=$(noted 'Base branch' | awk 'NR == 1 { print $3 }') by=$f
		[ -z "$base" ] || valid_branch "$base" || base='' broken=${broken:-$f}
	done
	[ -n "$base" ] || by=''
}
# notes_base <folder/>: base is the one its notes name, by that file's path.
notes_base() {
	local f
	base='' by=''
	for f in AGENTS.md CLAUDE.md; do
		at "$1" "$f" || continue
		base=$(noted 'Base branch' | awk 'NR == 1 { print $3 }') by=$1$f
		[ -z "$base" ] || return 0
	done
	return 1
}
valid_notes() {
	valid_branch "$base" || {
		echo "base-branch: $by declares an invalid branch: $base" >&2
		exit 2
	}
}
# has <commit>: it holds a settings file.
has() { [ -n "$1" ] && git rev-parse -q --verify "$1:$conf" >/dev/null 2>&1; }
# in_use: the main checkout, or some fetched branch, has a settings file.
in_use() {
	local tree
	[ -n "$mainwt" ] || return 1
	[ ! -f "$mainwt/$conf" ] || return 0
	while IFS= read -r tree; do
		[ -n "$tree" ] || continue
		! git rev-parse -q --verify "$tree:${conf##*/}" >/dev/null 2>&1 || return 0
	done <<<"$(git for-each-ref --format="%(objectname):${conf%/*}" "refs/remotes/$base_remote" 2>/dev/null |
		git cat-file --batch-check='%(objectname) %(objecttype)' 2>/dev/null | awk '$2 == "tree" && !seen[$1]++ { print $1 }')"
	return 1
}
# learn_default: default is the branch origin names, or empty: then 1 when it
# didn't answer, 0 when it names none.
learn_default() {
	local answer
	git remote get-url "$base_remote" >/dev/null 2>&1 || return 1
	answer=$(GIT_TERMINAL_PROMPT=0 git ls-remote --symref "$base_remote" HEAD 2>/dev/null </dev/null) || return 1
	default_oid=$(printf '%s\n' "$answer" | awk '$2 == "HEAD" { print $1 }')
	default=$(printf '%s\n' "$answer" | sed -n 's@^ref: refs/heads/\(.*\)[[:space:]]HEAD$@\1@p')
}
# ask_default: default is the branch origin, else GitHub, names, or this fails.
ask_default() {
	if learn_default && valid_branch "$default"; then return 0; fi
	default_oid=''
	if [[ ${1-} != --git-only ]] && command -v gh >/dev/null 2>&1; then
		default=$({ source "$base_scripts/pr.sh" && maestro_repo_view defaultBranchRef '.defaultBranchRef.name // empty'; } 2>/dev/null </dev/null) &&
			valid_branch "$default" && return 0
	fi
	return 1
}
full_clone() {
	case $'\n'$(git config --get-all "remote.$base_remote.fetch") in *$'\n^'*) return 1 ;; esac
	fetches_all && [ "$(git rev-parse --is-shallow-repository)" = false ]
}
fetches_all() {
	case $(git config --get-all "remote.$base_remote.fetch") in
	*'refs/heads/*:refs/remotes/'"$base_remote"'/*'*) return 0 ;;
	esac
	return 1
}
# see_default: fetch the default branch where this clone may lack it: one set to
# fetch only some branches, or one with no origin/HEAD, which a full clone has,
# and no settings file in sight. A failed fetch is an error; no answer from
# origin is one only for the first kind.
see_default() {
	local current
	git remote get-url "$base_remote" >/dev/null 2>&1 || base_fail "no remote to read $default from"
	current=$(tip_of "$default") || current=''
	if [ -z "$current" ]; then
		if fetches_all && in_use && ! on_base "$default"; then
			base_fail "no $base_remote/$default to read the base branch from; run git fetch $base_remote $default:refs/remotes/$base_remote/$default"
		fi
	elif [ "$current" = "$default_oid" ]; then
		return 0
	fi
	fetch_tip "$default"
	current=$(tip_of "$default") || base_fail "no $base_remote/$default to read the base branch from"
	[ -z "$default_oid" ] || [ "$default_oid" = "$current" ] || base_fail "$base_remote/$default changed during fetch; retry"
	default_oid=$current
}

fetch_hint() {
	local hint="run git fetch $base_remote $1:refs/remotes/$base_remote/$1" rc=0
	GIT_TERMINAL_PROMPT=0 git ls-remote --exit-code --refs "$base_remote" "refs/heads/$1" >/dev/null 2>&1 </dev/null || rc=$?
	[ "$rc" != 2 ] || hint="$base_remote has no branch $1; push it first, then $hint"
	echo "$hint"
}
fetch_tip() {
	local attempt
	for attempt in 0 1 2 3 4 5; do
		[ "$attempt" = 0 ] || sleep "0.0$((RANDOM % 9 + 1))"
		git symbolic-ref -q "refs/remotes/$base_remote/$1" >/dev/null 2>&1 && base_fail "$base_remote/$1 is a symbolic ref"
		GIT_TERMINAL_PROMPT=0 git fetch -q --no-tags --no-write-fetch-head --recurse-submodules=no "$base_remote" \
			"+refs/heads/$1:refs/remotes/$base_remote/$1" >/dev/null 2>&1 </dev/null && return 0
	done
	base_fail "can't fetch $base_remote/$1; $(fetch_hint "$1")"
}

project_at() { bash "$base_scripts/setting.sh" get --commit "$1" Project; }
check_merge() {
	local branch=$1 source=$2 oid=$3 f names='' ours theirs
	if [ "$source" != "$conf" ]; then
		for f in AGENTS.md CLAUDE.md; do
			! at "$default_oid:" "$f" || names=$names$(noted 'Base branch')$'\n'
		done
		[ "$(awk 'NF && !seen[$3]++ { n++ } END { print n + 0 }' <<<"$names")" -le 1 ] ||
			base_fail "$base_remote/$default's notes declare more than one base branch"
	fi
	[ "$branch" != "$default" ] || return 0
	ours=$(project_at "$default_oid") || base_fail "can't read Project on $base_remote/$default"
	[ -n "$ours" ] || return 0
	theirs=$(project_at "$oid") || base_fail "can't read Project on $base_remote/$branch"
	[ -z "$theirs" ] || [ "$ours" = "$theirs" ] ||
		base_fail "$base_remote/$default and $base_remote/$branch declare different Project ids"
}

emit_base() {
	local branch=$1 source=$2 suffix=${3-} oid=$default_oid
	[ -z "$given" ] || [ "$given" = "$branch" ] ||
		base_fail "$given isn't the project's base branch; $branch is"
	[ -z "$given" ] || [ -n "$suffix" ] || source=argument
	if [ -n "$pin" ]; then
		if [ "$branch" != "$default" ]; then
			[ "$pin" != --sandbox ] || [ -z "$suffix" ] || [ -n "$(tip_of "$branch")" ] ||
				base_fail "no $base_remote/$branch to read; $(fetch_hint "$branch")"
			if ! (fetch_tip "$branch"); then
				case $pin in --preflight | --gate) ;; *) exit 9 ;; esac
				echo "$branch -"
				return 0
			fi
			oid=$(tip_of "$branch")
		fi
		[ -n "$oid" ] || base_fail "no $base_remote/$branch to read"
		case $pin in
		--merge) check_merge "$branch" "$source" "$oid" ;;
		--gate) [ "$merge_target" != "$branch" ] || check_merge "$branch" "$source" "$oid" ;;
		*) suffix='' ;;
		esac
		echo "$branch $oid$suffix"
	elif [ -z "$only" ]; then
		echo "$branch $source$suffix"
	elif [ -n "$suffix" ]; then
		[ "$branch" = "$default" ] || { [ -z "$(tip_of "$branch")" ] && ! on_base "$branch"; } || fetch_tip "$branch"
		echo "$branch $source"
	fi
}

base_decode='
	function decode_base(v) {
		gsub(/\\x27/, "\047", v)
		gsub(/\\x22/, "\042", v)
		gsub(/\\x60/, "\140", v)
		return v
	}
'

branch_tips() (
	set -o pipefail
	if [ "${1-}" = --fetched ]; then
		git for-each-ref --format='%(objectname) %(refname:strip=3) %(symref)' "refs/remotes/$base_remote"
	else
		case ${allowed-} in '') ;; any) unset GIT_ALLOW_PROTOCOL ;; *) export GIT_ALLOW_PROTOCOL="$allowed" ;; esac
		GIT_TERMINAL_PROMPT=0 git ls-remote --refs "$base_remote" 'refs/heads/*' 2>/dev/null </dev/null |
			awk '{ sub(/^refs\/heads\//, "", $2); print $1, $2 }'
	fi | awk -v skip="$default_oid" -v name="$default" 'NF == 2 && $1 "" != skip "" && $2 "" != name "" {print $1, $2}'
)

unreadable() {
	local kind name entry
	git config --get-regexp '^(extensions\.partialclone|remote\..*\.promisor)$' >/dev/null 2>&1 || return 1
	while read -r kind name; do
		[ -n "$name" ] || continue
		entry=$(git ls-tree --full-tree "${name%%:*}" -- "${name#*:}" 2>/dev/null) || return 0
		[ -n "$entry" ] || continue
		[ "$kind" = dangling ] || return 0
		entry=${entry%%$'\t'*}
		git cat-file -e "${entry##* }" 2>/dev/null || return 0
	done <<<"$(awk -v conf="$conf" 'NF && !seen[$1]++ { print $1 ":" conf; print $1 ":AGENTS.md"; print $1 ":CLAUDE.md" }' <<<"$1" |
		git cat-file --follow-symlinks --batch-check 2>/dev/null |
		awk '/^dangling [0-9]+$/ { getline; print "dangling", $0; next } sub(/ missing$/, "") { print "missing", $0 }')"
	return 1
}

declaration_tips() (
	set -o pipefail
	local refs=$1
	[ -n "$refs" ] || return 0
	awk -v conf="$conf" '!seen[$1]++ {
		print $1 ":" conf
		print $1 ":AGENTS.md"
		print $1 ":CLAUDE.md"
	}' <<<"$refs" |
		git cat-file --follow-symlinks --batch-check |
		awk '$2 == "blob" && $1 ~ /^[0-9a-f]+$/ && !seen[$1]++ {print $1}' |
		git cat-file --batch |
		LC_ALL=C awk "$base_decode"'
			function named(branch) {
				if (branch in tip) {
					print tip[branch], branch
					delete tip[branch]
				}
			}
			NR == FNR { tip[$2] = $1; next }
			{ gsub(/[\140\r*]/, "") }
			sub(/^[ \t]*[-+]?[ \t]*_*Base branch_*[ \t]*:(_+[ \t])?[ \t]*/, "") {
				branch = decode_base($1)
				named(branch)
				bare = branch
				while (sub(/_$/, "", bare)) named(bare)
				while (sub(/^_/, "", branch)) named(branch)
			}' <(printf '%s\n' "$refs") -
)

require_confirmation() {
	base_fail "$base_remote/$default doesn't confirm the base named in $1's $by; add 'Base branch: $base' to AGENTS.md on $base_remote/$default or remove the declaration"
}

fetch_new_branches() {
	local refs live attempt
	live=$(GIT_TERMINAL_PROMPT=0 git ls-remote --refs "$base_remote" 'refs/heads/*' 2>/dev/null </dev/null) ||
		base_fail "can't list $base_remote's branches; one may name another base"
	refs=$(git for-each-ref --format='%(objectname) %(refname:strip=3)' "refs/remotes/$base_remote")
	[ -n "$(awk '
		{ line = $1 " " $2; sub(/ refs\/heads\//, " ", line) }
		NR == FNR { held[line] = 1; next }
		!(line in held)' <(printf '%s\n' "$refs") <(printf '%s\n' "$live"))" ] || return 0
	for attempt in 0 1 2 3 4 5; do
		[ "$attempt" = 0 ] || sleep "0.0$((RANDOM % 9 + 1))"
		GIT_TERMINAL_PROMPT=0 git fetch -q --no-tags --prune --no-prune-tags --no-write-fetch-head --recurse-submodules=no \
			"$base_remote" >/dev/null 2>&1 </dev/null && return 0
	done
	base_fail "can't fetch $base_remote's new branches, and one may name another base; run git remote prune $base_remote, then git fetch $base_remote"
}
check_fetched_bases() {
	local oid branch base by broken text refs tips remote other=''
	local fix="run git remote set-branches $base_remote '*' && git fetch $base_remote, or add 'Base branch: $default' to AGENTS.md on $base_remote/$default"
	if [ -z "${allowed+x}" ] && full_clone; then
		fetch_new_branches
		refs=$(branch_tips --fetched) ||
			base_fail "can't check fetched branches for a base; run git fetch --prune $base_remote and retry"
	elif refs=$(branch_tips); then
		other=$(awk 'NF { print $1 }' <<<"$refs" | git cat-file --batch-check 2>/dev/null | awk '$2 == "missing"')
	else
		other=missing refs=$(branch_tips --fetched) ||
			base_fail "can't check fetched branches for a base; run git fetch --prune $base_remote and retry"
	fi
	if [ -n "$other" ]; then
		other="this clone lacks some $base_remote branches, and one may name another base; $fix"
	elif unreadable "$refs"; then
		other="can't read the settings or notes on some $base_remote branches, and one may name another base; let Git fetch missing objects, or add 'Base branch: $default' to AGENTS.md on $base_remote/$default"
	fi
	if [ -n "$other" ]; then
		[ "$pin" = --gate ] && has "$default_oid" || base_fail "$other"
		echo "base-branch: $other" >&2
		incomplete=1
	fi
	tips=$(declaration_tips "$refs") || base_fail "can't check fetched branches for a base; run git fetch --prune $base_remote and retry"
	while read -r oid branch; do
		[ -n "$oid" ] || continue
		declared "$oid:"
		[ "$base" = "$branch" ] || continue
		if has "$default_oid" && { [ -n "$broken" ] || on_base "$branch"; }; then continue; fi
		remote=$(GIT_TERMINAL_PROMPT=0 git ls-remote --refs "$base_remote" "refs/heads/$branch" 2>/dev/null </dev/null) ||
			base_fail "can't verify $base_remote/$branch; run git fetch --prune $base_remote and retry"
		[ -n "$remote" ] || continue
		if [ "${remote%%[[:space:]]*}" != "$oid" ]; then
			fetch_tip "$branch"
			declared "$(tip_of "$branch"):"
			[ "$base" = "$branch" ] || continue
		fi
		require_confirmation "$base_remote/$branch"
	done <<<"$tips"
	if [ -n "$refs" ] && ! has "$default_oid"; then
		other=$(awk -v conf="$conf" '{ print $1 ":" conf, $2 }' <<<"$refs" |
			git cat-file --batch-check='%(objecttype) %(rest)' 2>/dev/null | awk '$1 == "blob" && !n++ { print $2 }')
		[ -z "$other" ] ||
			echo "base-branch: using $default, which has no $conf; $base_remote/$other has one. If $other is the base, add 'Base branch: $other' to AGENTS.md on $base_remote/$default" >&2
	fi
}

checkout_warning_only() {
	has "$default_oid" || return 1
	on_base "$base" && return 0
	[ "$by" != "$conf" ] && ! git -C "$mainwt" ls-files --error-unmatch -- "$by" >/dev/null 2>&1
}

# With a settings file in use, prints the base and returns 0; else returns 1.
settings_base() {
	local tip=$default_oid trusted trusted_by hidden why
	in_use || return 1
	[ -n "$tip" ] || base_fail "no $base_remote/$default to read the base branch from"
	declared "$tip:"
	[ -z "$base" ] || [ "$broken" != "$conf" ] || at "$tip:" "$conf" || base='' by=''
	trusted=$base trusted_by=$by hidden=$broken
	if [ -n "$trusted" ]; then
		[ -n "$only" ] || [ -z "$hidden" ] ||
			echo "base-branch: using $trusted from $trusted_by; $base_remote/$default's $hidden has an error" >&2
		[ -n "$only$given" ] || ! notes_base "$mainwt/" || [ "$base" = "$trusted" ] ||
			echo "base-branch: using $trusted from $trusted_by; ${by##*/} says $base" >&2
	elif [ -n "$hidden" ]; then
		if [ "$hidden" != "$conf" ] && ! has "$tip" && notes_base "$tip:"; then
			by=$mainwt/${by##*:}
			[ -n "$only" ] || valid_notes
		elif [ "$given" != "$default" ]; then
			[ "$hidden" != "$conf" ] || ! at "$tip:" "$conf" || file_base >/dev/null
			base_fail "$base_remote/$default's $hidden may hide its base branch"
		fi
		trusted=$default trusted_by=default
	elif [ "$given" = "$default" ]; then
		trusted=$default trusted_by=default
	else
		trusted=$default trusted_by=default
		declared "$mainwt/"
		why=''
		if [ -n "$base" ] && [ "$base" != "$default" ]; then
			if checkout_warning_only; then
				why="$base_remote/$default doesn't confirm the base branch the main checkout names; add its Base branch: line to $base_remote/$default's agent notes"
			else
				require_confirmation "the main checkout"
			fi
		elif [ -z "$base" ] && [ "$broken" = "$conf" ]; then
			has "$tip" || base_fail "the main checkout's $conf may hide its base branch"
			on_base "$default" || why="$base_remote/$default doesn't confirm the main checkout's broken $conf"
		fi
		check_fetched_bases
		if [ -n "$why" ]; then
			echo "base-branch: using $base_remote/$default's $conf: $why" >&2
			trusted_by=unconfirmed
		fi
	fi
	emit_base "$trusted" "$trusted_by" ' settings'
}

resolve_base() {
	local only='' pin='' given='' default='' default_oid='' mainwt base='' by='' broken='' text=''
	local merge_target='' incomplete=''
	case ${1-} in
	--settings) only=1 ;;
	--merge) if [ "$#" = 1 ]; then pin=$1; else pin=--gate merge_target=$2; fi ;;
	--git-only) ;;
	--onboard) default=$2 default_oid=$3 ;;
	--sandbox | --rules | --preflight) pin=$1 ;;
	*) given=${1-} ;;
	esac
	one_remote
	mainwt=$(git worktree list --porcelain 2>/dev/null | sed -n '1s/^worktree //p')
	if [ -n "$default_oid" ]; then
		local allowed=${GIT_ALLOW_PROTOCOL-any}
		local -x GIT_ALLOW_PROTOCOL=''
	elif ! ask_default "${1-}"; then
		if [[ ${2-} == --offline-if-absent ]] && ! in_use; then return 0; fi
		base_fail "can't tell the base branch: $base_remote didn't name its default branch"
	else
		see_default
	fi
	[ "$given" = "$default" ] || no_dead_link
	if [ "$given" != "$default" ] && ! has "$default_oid" && unreadable "$default_oid"; then
		base_fail "can't read the settings or notes on $base_remote/$default; let Git fetch missing objects"
	fi
	case ${1-} in
	--rules | --sandbox | --preflight | --onboard) ;;
	*)
		if ! in_use && notes_base "$default_oid:" && valid_branch "$base" && [ "$base" != "$default" ]; then
			(fetch_tip "$base") 2>/dev/null || [ -z "$only" ] ||
				base_fail "can't fetch $base_remote/$base; $(fetch_hint "$base")"
		fi ;;
	esac
	if [ -z "${allowed+x}" ] && ! in_use && notes_base "$default_oid:" && valid_branch "$base" && unreadable "$(tip_of "$base")"; then
		base_fail "can't read the settings or notes on $base_remote/$base; let Git fetch missing objects"
	fi
	! settings_base || return $((incomplete ? 3 : 0))
	if notes_base "$default_oid:"; then
		[ -z "$only" ] || return 0
		by=$mainwt/${by##*:}
		valid_notes
	elif [ "$given" = "$default" ]; then
		base=$default by=default
	else
		check_fetched_bases
		if notes_base "$mainwt/" && valid_branch "$base" && [ "$base" != "$default" ] && ! on_base "$base"; then
			by=${by##*/}
			require_confirmation "the main checkout"
		fi
		[ -z "$only" ] || return 0
		base=$default by=default
	fi
	emit_base "$base" "${by##*/}"
}

check_base_confirmation() ( resolve_base >/dev/null )

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
	case $#:${1-} in
	0: | 1:--settings | 1:--rules | 1:--merge | 1:--git-only) ;;
	1:-* | 1:) echo 'usage: resolve-base.sh [<branch> | --settings | --rules | --merge | --git-only]' >&2; exit 2 ;;
	1:*) valid_branch "$1" || { echo "base-branch: invalid base branch: $1" >&2; exit 2; } ;;
	*) echo 'usage: resolve-base.sh [<branch> | --settings | --rules | --merge | --git-only]' >&2; exit 2 ;;
	esac
	resolve_base "$@"
fi
