#!/usr/bin/env bash
# setting.sh: read or check the project settings, .maestro/project.conf.
#
#   setting.sh get [--base <branch> | --file <file|->] <key>
#     Prints the key's values, one per line, or nothing when it isn't set.
#   setting.sh check [--base <branch> | --file <file|->]
#     Prints settings=ok or settings=none. To check a copy, a PR's too,
#     without using it:
#       git show <sha>:.maestro/project.conf | setting.sh check --file -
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
# main checkout's: with no origin/<base>, or when origin/<base> has none
# and the main checkout is on <base>. Never this worktree's own copy.
# <base> is --base, else base-branch.sh's, else origin/HEAD's, else main.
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
	echo 'usage: setting.sh get [--base <branch> | --file <file|->] <key> | check [--base <branch> | --file <file|->]' >&2
	exit 2
}
fail() { echo "setting: $1" >&2; exit 9; }

cmd=${1-} base='' file='' key=''
case $cmd in get | check) shift ;; *) usage ;; esac
while [ $# -gt 0 ]; do
	case $1 in
	--base) [ $# -ge 2 ] && [ -n "$2" ] && [ -z "$file" ] || usage; base=$2; shift 2 ;;
	--file) [ $# -ge 2 ] && [ -n "$2" ] && [ -z "$base" ] || usage; file=$2; shift 2 ;;
	*) [ "$cmd" = get ] && [ -z "$key" ] || usage; key=$1; shift ;;
	esac
done
if [ "$cmd" = get ]; then
	case $key in
	'Settings format' | 'Base branch' | 'Round cap' | 'Parallel QA' | 'Post-release check' | 'Sandbox env' | 'Production data') ;;
	*) echo "setting: no such key: $key" >&2; exit 2 ;;
	esac
fi

none() { [ "$cmd" = get ] || echo settings=none; exit 0; }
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
	known=1
	if [ -z "$base" ]; then
		base=$(bash "$scripts/base-branch.sh" 2>/dev/null)
		[ $? != 9 ] || known=
		[ -n "$base" ] || base=$(git symbolic-ref -q refs/remotes/origin/HEAD 2>/dev/null)
		base=${base#refs/remotes/origin/}
		base=${base:-main}
	fi
	tip=
	[ -z "$known" ] || tip=$(git rev-parse -q --verify "refs/remotes/origin/$base^{commit}" 2>/dev/null)
	if [ -n "$tip" ] && blob=$(git rev-parse -q --verify "$tip:$conf" 2>/dev/null); then
		src="origin/$base's $conf"
		text=$(git cat-file blob "$blob" 2>/dev/null | LC_ALL=C tr -d '\r'; exit "${PIPESTATUS[0]}") || fail "can't read $src"
	else
		[ -f "$mainwt/$conf" ] || none
		[ -z "$tip" ] || [ "$(git -C "$mainwt" symbolic-ref -q --short HEAD 2>/dev/null)" = "$base" ] || none
		src="the main checkout's $conf"
		read_file "$mainwt/$conf"
	fi
fi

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
	case $1 in *";$key;"* | *';Settings format;'*) hit=1 ;; esac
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
	elif [ "$k" = "$key" ]; then
		values=$values$v$'\n'
	fi
done <<<"$records"

if [ "$cmd" = check ]; then
	[ -z "$errors" ] || exit 9
	echo settings=ok
	exit 0
fi
[ -z "$hit" ] || exit 9
printf '%s' "$values"
