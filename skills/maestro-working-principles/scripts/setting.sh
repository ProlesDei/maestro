#!/usr/bin/env bash
# setting.sh: read or check the project settings, .maestro/project.conf.
#
#   setting.sh get [--base <branch> | --commit <sha> | --file <file|->] <key>
#     Prints the key's values, one per line, or nothing when it isn't set.
#   setting.sh check [--base <branch> | --file <file|->]
#     Prints settings=ok or settings=none. To check a copy, a PR's too,
#     without using it:
#       git show <sha>:.maestro/project.conf | setting.sh check --file -
#   setting.sh rules
#     Prints all validated settings from the base as Key: value lines.
#   setting.sh lines [--base <branch> | --commit <sha>] <key>...
#     Prints "# .maestro/project.conf" and the file's matching lines,
#     then "# agent notes" and each key's lines from AGENTS.md or, if
#     absent there, CLAUDE.md. Follows links. With --commit, reads only
#     that commit and checks notes even without a settings file. Otherwise
#     prints nothing when no settings file is in use.
#
# The file holds one "Key: value" per line. It is parsed as text, never
# run. A # opens a comment only as a line's first character. Keys:
#   Settings format: 1|2      (1 when absent)
#   Base branch: <branch>     read through resolve-base.sh, not here
#   Round cap: <1 to 9>
#   Parallel QA: yes|no
#   Post-release check: <http or https URL>
#   Sandbox env: <vars>|none  Production data: <entries>|none
# The last two take space-separated lists and may repeat.
# Format 2 also accepts:
#   Project: <id>             Tests per change: asked|required
#   Uses storybook: yes|no    App in PR: yes|no
#   Screen proof: <text>      E2E runs on: pr|release
#   Release branch: <text>    Staging URL: <text>    Staging sign-in: <text>
#   Merged by: qa|outside|outside if <absolute or ~/ path>
# Repeat Check, Unit tests, Interaction tests and E2E tests for each command.
# PR proof, Needs owner, Banned and Accepted gap take text and may repeat.
#
# Without --file or --commit, rules and format 2 keys use the current
# remote base commit. A failed fetch stops the read. Legacy keys can use
# an untracked file in the main checkout at the exact fetched base tip.
#
# Each error is one stderr line that names the line and never its value.
# Exit 0; 2: usage; 9: a settings error. get exits 9 only when the error
# may touch its key: a bad or repeated value, a line that holds one of the
# key's words and may be it misspelled, a bad Settings format, or one newer
# than this script reads. Any other error leaves get at 0, with the stderr
# line. A new key needs a new Settings format, so an older Maestro says to
# update instead of calling it a typo. Bash 3.2 safe.
set -u

# shellcheck source=skills/maestro-working-principles/scripts/resolve-base.sh
source "$(dirname "$0")/resolve-base.sh"
usage() {
	echo 'usage: setting.sh get [--base <branch> | --commit <sha> | --file <file|->] <key> | check [--base <branch> | --file <file|->] | lines [--base <branch> | --commit <sha>] <key>... | rules' >&2
	exit 2
}
fail() { echo "setting: $1" >&2; exit 9; }

legacy='Settings format;Base branch;Round cap;Parallel QA;Post-release check;Sandbox env;Production data'
project='Project;Check;Tests per change;Unit tests;Interaction tests;E2E tests;E2E runs on;Uses storybook;Screen proof;App in PR;PR proof;Needs owner;Banned;Accepted gap;Release branch;Staging URL;Staging sign-in;Merged by'
cmd=${1-} commit='' base='' file='' keys=';' checkout='' found=''
mode=--settings
case $cmd in
get | lines) ;;
check | rules) mode=--rules ;;
*) usage ;;
esac
shift
while [ $# -gt 0 ]; do
	case $1 in
	--base) [ $# -ge 2 ] && [ -n "$2" ] && [ -z "$file" ] || usage; base=$2; shift 2 ;;
	--file) [ $# -ge 2 ] && [ -n "$2" ] && [ -z "$base" ] || usage; file=$2; shift 2 ;;
	--commit) [[ ( $cmd == lines || $cmd == get ) && ${2-} =~ ^[0-9a-f]{40}$ ]] || usage; commit=$2; shift 2 ;;
	-* | *';'* | '') usage ;;
	*)
		if [[ ";$project;" == *";$1;"* ]]; then
			mode=--rules
		elif [[ ";$legacy;" != *";$1;"* ]]; then
			echo "setting: no such key: $1" >&2; exit 2
		fi
		case $cmd$keys in 'get;' | lines*) keys="$keys$1;"; shift ;; *) usage ;; esac ;;
	esac
done
case $cmd$keys in 'get;' | 'lines;') usage ;; esac
[ "$cmd" != rules ] || [ -z "$base$file" ] || usage
[ "$cmd" != lines ] || [ -z "$file" ] || usage
[ -z "$commit" ] || [ -z "$base$file" ] || usage

none() { [ "$cmd" != check ] || echo settings=none; exit 0; }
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
	[[ -n $mainwt && $(git rev-parse --is-inside-work-tree 2>/dev/null) == true ]] || fail 'run inside a git worktree'
	tip=''
	[ -n "$commit" ] || one_remote
	if [ -n "$commit" ]; then
		git cat-file -e "$commit^{commit}" 2>/dev/null || fail "can't read base commit"
		base=$commit tip=$commit
	elif [ -z "$base" ]; then
		if [ "$cmd" = lines ] && [[ $keys == *';Sandbox env;'* ]]; then
			mode=--sandbox
		fi
		case $cmd$keys in
		'rules;' | 'get;Screen proof;')
			git remote get-url "$base_remote" >/dev/null 2>&1 || in_use || none ;;
		esac
		offline=''
		[ "$cmd$keys" != 'get;Screen proof;' ] || offline=--offline-if-absent
		found=$(resolve_base "$mode" "$offline") || exit 9
		[ -n "$found" ] || none
		if [[ $cmd == check && -f $mainwt/$conf ]] && [[ -n $(git -C "$mainwt" status --porcelain -- "$conf") ]]; then
			echo "setting: uncommitted $conf is not in use for project rules" >&2
		fi
		base=${found%% *}
		[ "$mode" = --settings ] || tip=${found#* }
	elif [ "$cmd" != check ] || [ -z "$(tip_of "$base")" ]; then
		valid_branch "$base" || fail "invalid base branch"
		fetch_tip "$base"
	fi
	[ -n "$tip" ] || tip=$(tip_of "$base")
	src="origin/$base's $conf" rc=1
	[ -z "$tip" ] || { at "$tip:" "$conf"; rc=$?; }
	[ $rc != 2 ] || fail "can't read $src"
	if [ $rc = 1 ] && [[ $mode == --settings || $cmd == check ]] && [ -z "$commit" ] && { [ -f "$mainwt/$conf" ] || dead_link "$mainwt/$conf"; } &&
		on_base "$base" && [ "$tip" = "$(git -C "$mainwt" rev-parse HEAD)" ] &&
		! git -C "$mainwt" ls-files --error-unmatch -- "$conf" >/dev/null 2>&1; then
		src="the main checkout's $conf"
		! dead_link "$mainwt/$conf" || fail "can't read $src"
		read_file "$mainwt/$conf"
		checkout=1
	elif [ $rc = 1 ]; then
		if [ -z "$tip" ] && ! on_base "$base"; then
			fail "no origin/$base to read $conf from, and the main checkout isn't on $base; $(fetch_hint "$base")"
		fi
		[ "$cmd" = lines ] && { [ -n "$found$commit" ] || [ "$mode" = --rules ]; } || none
		text=''
		[ -n "$tip" ] || checkout=1
	fi
fi

# One record per line: "value<tab>key<tab>line number<tab>value", or
# "bad<tab>;keys it may touch;<tab><tab>message".
parse="$base_decode"'
	BEGIN {
		n = split(legacy ";" project, name, ";")
		for (i = 1; i <= n; i++) known[name[i]] = 1
		m = split("Sandbox env;Production data;Check;Unit tests;Interaction tests;E2E tests;PR proof;Needs owner;Banned;Accepted gap", multi, ";")
		for (i = 1; i <= m; i++) list[multi[i]] = 1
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
	function relative(k, v) { return k == "Production data" && v ~ /(^| )\.\.?\// }
	function valid(k, v,    i, m, w) {
		if (v ~ /[[:cntrl:]]/) return 0
		if (index(";" legacy ";", ";" k ";") && v ~ /[\140\042\047]/) return 0
		if (relative(k, v)) return 0
		if (k == "Settings format") return v ~ /^[12]$/
		if (k == "Project") return v ~ /^[a-zA-Z0-9][a-zA-Z0-9_.-]*$/
		if (k == "Tests per change") return v == "required" || v == "asked"
		if (k == "E2E runs on") return v == "pr" || v == "release"
		if (k == "Merged by") return v == "qa" || v == "outside" || v ~ /^outside if ~?\/[A-Za-z0-9._\/-]+$/
		if (k == "Check") return v !~ /[;&<>|\140$]/
		if (k == "Round cap") return v ~ /^[1-9]$/
		if (k == "Parallel QA" || k == "App in PR" || k == "Uses storybook") return v == "yes" || v == "no"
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
		if (!i || k !~ /^[A-Za-z][A-Za-z0-9 -]*$/) bad(maybe($0), NR, "not a \"Key: value\" line")
		else if (!(k in known)) bad(maybe(k), NR, "unknown key: " k)
		else {
			if (k == "Settings format") {
				format = v
				if (v + 0 > newest) newer = NR
			}
			if (!added && index(";" project ";", ";" k ";")) added = NR
			if (v == "") bad(";" k ";", NR, k " has no value")
			else if (!valid(k, v)) bad(";" k ";", NR, "bad value for " k (k == "Check" ? ", use one Check line per command" : relative(k, v) ? ", use absolute file paths" : ""))
			else if ((k in seen) && !(k in list)) bad(";" k ";", NR, k " is already set on line " seen[k])
			else {
				if (k == "Base branch") v = decode_base(v)
				out = out "value\t" k "\t" NR "\t" v "\n"
			}
			if (!(k in seen)) seen[k] = NR
		}
	}
	END {
		if (added && format != 2) bad(";Settings format;", added, "project rules need Settings format: 2")
		if (newer) print "bad\t;Settings format;\t\tline " newer ": Settings format is newer than " newest ", the newest this Maestro reads; update Maestro with .maestro/install.sh"
		else printf "%s", out
	}'
records=$(printf '%s\n' "$text" | LC_ALL=C awk -v newest=2 -v legacy="$legacy" -v project="$project" "$parse") || fail "can't parse $src"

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
	elif [ "$k" = 'Base branch' ] && ! valid_branch "$v"; then
		bad ";$k;" "line $at: bad value for $k"
	else
		case $cmd$keys in
		get*";$k;"*) values=$values$v$'\n' ;;
		rules* | lines*";$k;"*) values="$values$k: $v"$'\n' ;;
		esac
	fi
done <<<"$records"

[ "$cmd" = get ] || [ -z "$errors" ] || exit 9
if [ "$cmd" = rules ]; then
	printf '%s' "$values"
	exit 0
fi
if [ "$cmd" = check ]; then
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
				at "$tip:" "$f"
				case $? in 1) continue ;; 2) fail "can't read origin/$base's $f" ;; esac
			else
				[ -n "$checkout" ] && [ -f "$mainwt/$f" ] || continue
				text=$(<"$mainwt/$f") || fail "can't read the main checkout's $f"
			fi
			found=$(noted "$k")
			[ -n "$found" ] || continue
			printf '%s\n' "$found"
			case $k in 'Merged by' | 'Sandbox env' | 'Production data') ;; *) break ;; esac
		done
	done
done
exit 0
