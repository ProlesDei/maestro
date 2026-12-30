#!/usr/bin/env bash
# setting.sh: read or check the project settings, .maestro/project.conf.
#
#   setting.sh get [--base <branch> | --file <file|->] <key>
#     Prints the key's values, one per line, or nothing when it isn't set.
#   setting.sh check [--base <branch> | --file <file|->]
#     Prints settings=ok or settings=none. To check a copy, a PR's too,
#     without using it:
#       git show <sha>:.maestro/project.conf | setting.sh check --file -
#   setting.sh lines [--base <branch>] <key>...
#     For sandbox-guard.sh and qa-gate.sh. Nothing with no file, else
#     "# .maestro/project.conf" and its lines for the keys, then
#     "# agent notes" and the base branch's: per key, those of its
#     AGENTS.md, else of its CLAUDE.md, links followed.
#   setting.sh base
#     For base-branch.sh: the base branch, then what names it: a file, or
#     nothing when it is only the remote's default. Nothing with no file.
#
# The file holds one "Key: value" per line. It is parsed as text, never
# run. A # opens a comment only as a line's first character. Keys:
#   Settings format: 1        (1 when absent)
#   Base branch: <branch>     read through base-branch.sh, not here
#   Round cap: <1 to 9>
#   Parallel QA: yes|no
#   Post-release check: <http or https URL>
#   Sandbox env: <vars>|none  Production data: <entries>|none
# The last two are lists: space-separated, and the key may repeat.
#
# With no --file it reads origin/<base>'s copy as last fetched, else the
# main checkout's while that is on <base>. Any other copy may be a PR's
# own: it never counts, and with no origin/<base> to read it is an error.
# <base> is --base, else what the remote's default branch declares in its
# own copy of the file or its agent notes, else that default branch. The
# remote itself says which that is: origin/HEAD may be missing or stale, and
# a PR may use any branch name, main too. No answer is an error. Nothing
# asks the remote while no fetched branch and no main checkout has the file.
# The main checkout may hold a PR, so the base it names alone is not
# trusted: the default branch's file is read, with a stderr line, or with
# none there, any other file is an error.
#
# Each error is one stderr line that names the line and never its value.
# Exit 0; 2: usage; 9: a settings error. get exits 9 only when the error
# may touch its key: a bad or repeated value, a line that holds one of the
# key's words and may be it misspelled, a bad Settings format, or one newer
# than this script reads. Any other error leaves get at 0, with the stderr
# line. A new key needs a new Settings format, so an older Maestro says to
# update instead of calling it a typo. Bash 3.2 safe.
set -u

conf=.maestro/project.conf
scripts=$(cd "$(dirname "$0")" && pwd -P)
usage() {
	echo 'usage: setting.sh get [--base <branch> | --file <file|->] <key> | check [--base <branch> | --file <file|->] | lines [--base <branch>] <key>... | base' >&2
	exit 2
}
fail() { echo "setting: $1" >&2; exit 9; }

cmd=${1-} base='' file='' keys=';' checkout=''
case $cmd in get | check | lines | base) shift ;; *) usage ;; esac
while [ $# -gt 0 ]; do
	case $1 in
	--base) [ $# -ge 2 ] && [ -n "$2" ] && [ -z "$file" ] || usage; base=$2; shift 2 ;;
	--file) [ $# -ge 2 ] && [ -n "$2" ] && [ -z "$base" ] || usage; file=$2; shift 2 ;;
	'Settings format' | 'Base branch' | 'Round cap' | 'Parallel QA' | 'Post-release check' | 'Sandbox env' | 'Production data')
		case $cmd$keys in 'get;' | lines*) keys="$keys$1;"; shift ;; *) usage ;; esac ;;
	-* | '') usage ;;
	*) echo "setting: no such key: $1" >&2; exit 2 ;;
	esac
done
case $cmd$keys in 'get;' | 'lines;') usage ;; esac
[ "$cmd" != lines ] || [ -z "$file" ] || usage
[ "$cmd" != base ] || [ -z "$file$base" ] || usage

none() { [ "$cmd" != check ] || echo settings=none; exit 0; }
# at <commit|checkout> <path>: text is the file's there, a link followed as a
# checkout follows it; 1 when there is none, 2 when it can't be read.
at() {
	local found
	if [ "$1" = checkout ]; then
		[ -f "$mainwt/$2" ] || return 1
		text=$(LC_ALL=C tr -d '\r' <"$mainwt/$2") || return 2
		return 0
	fi
	git rev-parse -q --verify "$1:$2" >/dev/null 2>&1 || return 1
	found=$(printf '%s\n' "$1:$2" | git cat-file --follow-symlinks --batch-check='%(objectname) %(objecttype)' 2>/dev/null)
	case $found in
	dangling* | loop* | notdir* | *' tree') return 1 ;;
	*' blob') text=$(git cat-file blob "${found% blob}" 2>/dev/null | LC_ALL=C tr -d '\r'; exit "${PIPESTATUS[0]}") || return 2 ;;
	*) return 2 ;;
	esac
}
# noted <key>: its lines in text, agent notes, as "Key: value".
noted() {
	printf '%s\n' "$text" | LC_ALL=C awk -v key="$1" '{
		sub(/^[ \t]*[-*]?[ \t]*/, "")
		if (key == "Parallel QA") sub(/^\140/, "")
		if (index($0, key ":") != 1) next
		v = substr($0, length(key) + 2)
		gsub(/[\140\r]/, "", v); gsub(/^[ \t]+|[ \t]+$/, "", v)
		if (v != "") print key ": " v
	}'
}
# declared <commit|checkout>: base is the one its file or its agent notes
# name, named that file. broken=1 when an error in the file may hide it.
declared() {
	local f
	base='' named='' broken=''
	if at "$1" "$conf"; then
		if base=$(printf '%s\n' "$text" | bash "$scripts/setting.sh" get --file - 'Base branch' 2>/dev/null); then named=$conf
		else base='' broken=1; fi
	fi
	for f in AGENTS.md CLAUDE.md; do
		[ -z "$base" ] && at "$1" "$f" || continue
		base=$(noted 'Base branch' | awk 'NR == 1 { print $3 }') named=$f
	done
	[ -z "$base" ] || git check-ref-format "refs/heads/$base" || base=''
	[ -n "$base" ] || named=''
}
# in_use: the main checkout, or some fetched branch, has a settings file.
in_use() {
	local tree
	[ ! -f "$mainwt/$conf" ] || return 0
	while IFS= read -r tree; do
		! git rev-parse -q --verify "$tree:${conf##*/}" >/dev/null 2>&1 || return 0
	done <<<"$(git for-each-ref --format="%(objectname):${conf%/*}" refs/remotes/origin 2>/dev/null |
		git cat-file --batch-check='%(objectname) %(objecttype)' 2>/dev/null | awk '$2 == "tree" && !seen[$1]++ { print $1 }')"
	return 1
}
read_file() { text=$(LC_ALL=C tr -d '\r' <"$1") || fail "can't read $src"; }
if [ "$file" = - ]; then
	src=stdin
	text=$(LC_ALL=C tr -d '\r') || fail "can't read stdin"
elif [ -n "$file" ]; then
	src=$file
	[ -f "$file" ] || { echo "setting: no file: $file" >&2; exit 2; }
	read_file "$file"
else
	mainwt=$(git worktree list --porcelain 2>/dev/null | sed -n '1s/^worktree //p')
	[ -n "$mainwt" ] || none
	on=$(git -C "$mainwt" symbolic-ref -q --short HEAD 2>/dev/null)
	if [ -z "$base" ]; then
		in_use || none
		default=main
		if git remote get-url origin >/dev/null 2>&1; then
			default=$(GIT_TERMINAL_PROMPT=0 git ls-remote --symref origin HEAD 2>/dev/null </dev/null |
				sed -n 's@^ref: refs/heads/\(.*\)[[:space:]]HEAD$@\1@p')
			[ -n "$default" ] || fail "can't tell the base branch: origin didn't name its default branch"
		fi
		tip=$(git rev-parse -q --verify "refs/remotes/origin/$default^{commit}" 2>/dev/null)
		base='' named='' broken=''
		[ -z "$tip" ] || declared "$tip"
		if [ "$cmd$broken" = base1 ]; then
			if [ -z "$base" ]; then
				at "$tip" "$conf"
				printf '%s\n' "$text" | bash "$scripts/setting.sh" get --file - 'Base branch' >/dev/null
				fail "origin/$default's $conf may hide its base branch"
			fi
			echo "setting: using $base from $named; origin/$default's $conf has an error" >&2
		fi
		if [ -z "$base" ]; then
			declared checkout
			other=$base base=$default named=''
			[ -z "$broken" ] || [ -n "$other" ] || [ "$on" = "$default" ] || other='?'
			why="origin/$default doesn't confirm the base branch the main checkout names; add its Base branch: line to origin/$default's agent notes"
			if [ -z "$other" ] || [ "$other" = "$default" ]; then :
			elif git rev-parse -q --verify "$tip:$conf" >/dev/null 2>&1; then
				echo "setting: using origin/$default's $conf: $why" >&2
			elif [ -f "$mainwt/$conf" ] || git rev-parse -q --verify "refs/remotes/origin/$other:$conf" >/dev/null 2>&1; then
				fail "$why"
			fi
		fi
	fi
	tip=$(git rev-parse -q --verify "refs/remotes/origin/$base^{commit}" 2>/dev/null)
	src="origin/$base's $conf" rc=1
	[ -z "$tip" ] || { at "$tip" "$conf"; rc=$?; }
	[ $rc != 2 ] || fail "can't read $src"
	if [ $rc = 1 ]; then
		[ -f "$mainwt/$conf" ] || none
		if [ "$on" != "$base" ]; then
			[ -z "$tip" ] || none
			fail "no origin/$base to read $conf from, and the main checkout isn't on $base; run git fetch origin"
		fi
		src="the main checkout's $conf"
		read_file "$mainwt/$conf"
		checkout=1
	fi
fi

[ "$cmd" != base ] || { echo "$base $named"; exit 0; }

# One record per line: "value<tab>key<tab>line number<tab>value", or
# "bad<tab>;keys it may touch;<tab><tab>message".
parse='
	BEGIN {
		n = split("Settings format;Base branch;Round cap;Parallel QA;Post-release check;Sandbox env;Production data", name, ";")
		for (i = 1; i <= n; i++) known[name[i]] = 1
		list["Sandbox env"] = list["Production data"] = 1
	}
	function trim(s) { gsub(/^[ \t]+|[ \t]+$/, "", s); return s }
	function bad(keys, line, msg) { out = out "bad\t" keys "\t\tline " line ": " msg "\n" }
	function maybe(s,    i, j, m, w, r) {
		s = tolower(s); r = ";"
		for (i = 1; i <= n; i++) {
			m = split(tolower(name[i]), w, /[ -]/)
			for (j = 1; j <= m; j++) if (index(s, w[j])) { r = r name[i] ";"; break }
		}
		return r
	}
	function valid(k, v,    i, m, w) {
		if (v ~ /[\140\042\047\t]/) return 0
		if (k == "Settings format") return v == newest
		if (k == "Round cap") return v ~ /^[1-9]$/
		if (k == "Parallel QA") return v == "yes" || v == "no"
		if (k == "Post-release check") return v ~ /^https?:\/\/[^ ]+$/
		if (k == "Sandbox env") {
			m = split(v, w, / +/)
			for (i = 1; i <= m; i++) if (w[i] !~ /^[A-Za-z_][A-Za-z0-9_]*$/) return 0
		}
		return 1
	}
	/^#/ || !NF { next }
	{
		i = index($0, ":")
		k = trim(substr($0, 1, i - 1)); v = trim(substr($0, i + 1))
		if (!i || k !~ /^[A-Za-z][A-Za-z -]*$/) bad(maybe($0), NR, "not a \"Key: value\" line")
		else if (!(k in known)) bad(maybe(k), NR, "unknown key: " k)
		else {
			if (k == "Settings format" && v + 0 > newest) newer = NR
			if (v == "") bad(";" k ";", NR, k " has no value")
			else if (!valid(k, v)) bad(";" k ";", NR, "bad value for " k)
			else if ((k in seen) && !(k in list)) bad(";" k ";", NR, k " is already set on line " seen[k])
			else out = out "value\t" k "\t" NR "\t" v "\n"
			if (!(k in seen)) seen[k] = NR
		}
	}
	END {
		if (newer) print "bad\t;Settings format;\t\tline " newer ": Settings format is newer than " newest ", the newest this Maestro reads; update Maestro with .maestro/install.sh"
		else printf "%s", out
	}'
records=$(printf '%s\n' "$text" | LC_ALL=C awk -v newest=1 "$parse") || fail "can't parse $src"

values='' errors='' hit=''
bad() {
	errors=1
	echo "setting: $src: $2" >&2
	local rest=${keys#;}
	case $1 in *';Settings format;'*) hit=1 ;; esac
	while [ -n "$rest" ]; do
		case $1 in *";${rest%%;*};"*) hit=1 ;; esac
		rest=${rest#*;}
	done
}
while IFS= read -r record; do
	[ -n "$record" ] || continue
	kind=${record%%$'\t'*} record=${record#*$'\t'}
	k=${record%%$'\t'*} record=${record#*$'\t'}
	at=${record%%$'\t'*} v=${record#*$'\t'}
	if [ "$kind" = bad ]; then
		bad "$k" "$v"
	elif [ "$k" = 'Base branch' ] && ! git check-ref-format "refs/heads/$v"; then
		bad ";$k;" "line $at: bad value for $k"
	else
		case $cmd$keys in
		get*";$k;"*) values=$values$v$'\n' ;;
		lines*";$k;"*) values="$values$k: $v"$'\n' ;;
		esac
	fi
done <<<"$records"

if [ "$cmd" = check ]; then
	[ -z "$errors" ] || exit 9
	echo settings=ok
	exit 0
fi
[ -z "$hit" ] || exit 9
[ "$cmd" = lines ] || { printf '%s' "$values"; exit 0; }

printf '# %s\n%s# agent notes\n' "$conf" "$values"
keys=${keys#;}
while [ -n "$keys" ]; do
	k=${keys%%;*} keys=${keys#*;}
	for from in tip checkout; do
		for f in AGENTS.md CLAUDE.md; do
			if [ $from = tip ]; then
				[ -n "$tip" ] || continue
				at "$tip" "$f"
				case $? in 1) continue ;; 2) fail "can't read origin/$base's $f" ;; esac
			else
				[ -n "$checkout" ] && [ -f "$mainwt/$f" ] || continue
				text=$(<"$mainwt/$f") || fail "can't read the main checkout's $f"
			fi
			found=$(noted "$k")
			[ -z "$found" ] || { printf '%s\n' "$found"; break; }
		done
	done
done
exit 0
