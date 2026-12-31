#!/usr/bin/env bash
# sandbox-guard.sh: refuse a test, QA, demo or seed run that could reach production data.
#
#   sandbox-guard.sh [--notes <file>] [VAR ...] [-- <command> [args]]
#
# Reads two lines from the agent notes (--notes, else AGENTS.md, else
# CLAUDE.md at the repo root) and from .maestro/project.conf (setting.sh),
# each value space-separated:
#   Sandbox env: DATA_DIR DATABASE_URL UPLOAD_BUCKET     (or: Sandbox env: none)
#   Production data: /srv/app/data postgres://db.internal/app s3://app-uploads
# With a settings file, the lines in the base branch's agent notes count too.
# Entries from every place add up, so none in one never clears another's. When
# the file and those notes hold only one of the two lines, this checkout's
# can't complete it, nor can the arguments: the run is undeclared.
# Every VAR that line or the arguments name must be set, non-empty and clear of
# each Production data entry: a value may not hold an entry as a whole token,
# nor name its host and, when the entry has one, its database or bucket path
# (scheme, user@, :port and ?query aside, so db.internal/app refuses
# postgres://u@db.internal:5432/app?ssl=1), and a path may not equal, sit
# inside or hold one once ~, relative parts and
# symlinks resolve. With a command, runs it only when all pass. Prints names
# and entry numbers, never a value. Its own last line, on stderr: sandbox: ok |
# refused | undeclared. Exit 0 (or the command's code); 1 refused; 2 bad usage;
# 3 undeclared; 9 refused, since an error in .maestro/project.conf may hide
# either line. Bash 3.2 safe.
set -u

say() { printf 'sandbox: %s\n' "$*" >&2; }
usage() {
	say "usage: sandbox-guard.sh [--notes <file>] [VAR ...] [-- <command> [args]]"
	exit 2
}
valid_name() { case $1 in '' | [0-9]* | *[!A-Za-z0-9_]*) return 1 ;; esac; }

notes=
vars=()
run=
while [ $# -gt 0 ]; do
	case $1 in
		--notes) [ $# -ge 2 ] || usage; notes=$2; shift 2 ;;
		--) shift; run=1; break ;;
		-*) usage ;;
		*) valid_name "$1" || usage; vars+=("$1"); shift ;;
	esac
done
[ -z "$run" ] || [ $# -gt 0 ] || usage

if [ -z "$notes" ]; then
	top=$(git rev-parse --show-toplevel 2>/dev/null) || top=$PWD
	for f in AGENTS.md CLAUDE.md; do
		if [ -f "$top/$f" ]; then notes=$top/$f; break; fi
	done
elif [ ! -f "$notes" ]; then
	say "no notes file: $notes"
	exit 2
fi

source "$(dirname "$0")/sandbox-lines.sh" || exit 1
field() {
	[ -n "$notes" ] || return 0
	lines "$1" "$notes"
}

# Local names only: a global here would replace the caller's variable of
# that name, which may be one to check and which the command inherits.
from_settings() {
	local found v p none='' env='' names='' data=''
	found=$(bash "$(dirname "$0")/setting.sh" lines 'Sandbox env' 'Production data') || {
		say refused
		exit 9
	}
	for v in $(printf '%s\n' "$found" | lines 'Sandbox env'); do
		declared=1 env=1
		[ "$v" = none ] || names=1
		case " none ${vars[*]-} " in *" $v "*) continue ;; esac
		valid_name "$v" || { say "bad name in Sandbox env: $v"; exit 2; }
		vars+=("$v")
	done
	for p in $(printf '%s\n' "$found" | lines 'Production data'); do
		data=1
		if [ "$p" = none ]; then none=1; continue; fi
		case " ${prod[*]-} " in *" $p "*) ;; *) prod+=("$p") ;; esac
	done
	[ -z "$none" ] || [ ${#prod[@]} -gt 0 ] || prod=(none)
	if [ -n "$names" ] && [ -z "$data" ]; then declared='Production data'
	elif [ -n "$data" ] && [ -z "$env" ]; then declared='Sandbox env'; fi
}

set -f
declared=
for v in $(field 'Sandbox env'); do
	[ "$v" = none ] && continue
	valid_name "$v" || { say "bad name in Sandbox env: $v"; exit 2; }
	vars+=("$v")
done
prod=()
for p in $(field 'Production data'); do prod+=("$p"); done
from_settings
set +f

if [ -z "$declared" ]; then
	say "no 'Sandbox env:' line in ${notes:-the agent notes (none found)}"
	say undeclared
	exit 3
fi
if [ ${#vars[@]} -gt 0 ] && [ ${#prod[@]} = 0 ]; then
	say "no 'Production data:' line in ${notes:-the agent notes (none found)}"
	say undeclared
	exit 3
fi

account_home() {
	local uid entry
	uid=$(id -u) || return 0
	entry=$({ getent passwd "$uid" || id -P || grep "^[^:]*:[^:]*:$uid:" /etc/passwd; } 2>/dev/null) || return 0
	entry=${entry%%$'\n'*}
	entry=${entry%:*}
	entry=${entry##*:}
	case $entry in /*) printf '%s\n' "$entry" ;; esac
}

read_entries() {
	local file=$1/maestro/production-data entry dir
	if [[ ! -e $file && ! -L $file ]]; then
		dir=${file%/*}
		while [[ ! -e $dir && ! -L $dir && $dir != / && $dir != . ]]; do
			dir=$(dirname -- "$dir") || { say refused; exit 1; }
		done
		[[ -d $dir && -x $dir ]] || { say refused; exit 1; }
		return 0
	fi
	[[ -f $file ]] && {
		while IFS= read -r entry || [[ -n $entry ]]; do
			entry=${entry%$'\r'}
			entry=${entry#"${entry%%[![:blank:]]*}"}
			entry=${entry%"${entry##*[![:blank:]]}"}
			[[ -z $entry ]] || prod+=("$entry")
		done <"$file"
	} || { say refused; exit 1; }
}

machine_entries() {
	local config=${XDG_CONFIG_HOME:-${HOME-}/.config} account
	account=$(account_home)
	read_entries "$config"
	[[ -z $account || $account/.config == "$config" ]] || read_entries "$account/.config"
}
machine_entries

norm() { # absolute path with ., .. and // dropped
	local out='' pending=$1/ part target links=0
	while [ -n "$pending" ]; do
		part=${pending%%/*}
		pending=${pending#*/}
		case $part in
			'' | .) continue ;;
			..) out=${out%/*}; continue ;;
		esac
		if [ "$2" = physical ] && [ -L "$out/$part" ]; then
			links=$((links + 1))
			[ "$links" -le 40 ] || return 1
			target=$(readlink "$out/$part" 2>/dev/null && printf .) || return 1
			target=${target%$'\n'.}
			case $target in /*) out='' ;; esac
			pending=$target/$pending
		else
			out=$out/$part
		fi
	done
	paths+=("$out/")
}

clean() {
	u=${1//[$'\t\r\n']/}
	u=${u#"${u%%[![:space:][:cntrl:]]*}"}
	u=${u%"${u##*[![:space:][:cntrl:]]}"}
}

file_uri() {
	local u
	clean "$1"
	case $u in [Ff][Ii][Ll][Ee]:*) return 0 ;; *) return 1 ;; esac
}

uri_path() {
	p=${1#*:}
	p=${p%%[?#]*}
	case $p in
		//*/*) p=${p#//}; p=/${p#*/} ;;
		//*) p=/ ;;
	esac
}

url_dots() {
	local out='' pending=${p#/}/ part
	while [ -n "$pending" ]; do
		part=${pending%%/*}
		pending=${pending#*/}
		case $part in
			. | %2[Ee]) ;;
			.. | .%2[Ee] | %2[Ee]. | %2[Ee]%2[Ee]) out=${out%/*} ;;
			*) out=$out/$part ;;
		esac
	done
	p=${out:-/}
}

decode() {
	local out='' hex byte
	while [[ $p == *%* ]]; do
		out=$out${p%%\%*}
		p=${p#*%}
		hex=${p:0:2}
		case $hex in 00) return 1 ;; [[:xdigit:]][[:xdigit:]]) ;; *) return 1 ;; esac
		printf -v byte '%b' "\\x$hex"
		out=$out$byte
		p=${p:2}
	done
	p=$out$p
}

real_dir() {
	cwd=$(pwd -P && printf .) || return 1
	cwd=${cwd%$'\n'.}
}

resolve() { # absolute, physical path; parts that don't exist yet are kept as written
	local p=$1 u cwd dir lexical slash='\' LC_ALL=C
	local -a readings starts urls
	readings=()
	starts=()
	if file_uri "$1"; then
		case ${1#*:} in /*) ;; *) readings=("$1") ;; esac
		clean "$1"
		for p in "$1" "$u"; do
			uri_path "$p"
			decode || return 1
			readings+=("$p")
		done
		p=${u//"$slash"//}
		uri_path "$p"
		urls=("/${p#/}")
		case $p in
			/*) ;;
			*)
				real_dir || return 1
				for dir in "$PWD" "$cwd"; do
					dir=${dir%/}
					dir=${dir//[%]/%25}
					urls+=("$dir/$p")
				done
				;;
		esac
		for p in "${urls[@]}"; do
			url_dots
			decode || return 1
			readings+=("$p")
		done
	else
		case $p in \~) p=$HOME ;; \~/*) p=$HOME/${p#\~/} ;; esac
		readings=("$p")
	fi
	for p in "${readings[@]}"; do
		case $p in
			/*) starts+=("$p") ;;
			*)
				real_dir || return 1
				starts+=("$PWD/$p" "$cwd/$p")
				;;
		esac
	done
	paths=()
	for p in "${starts[@]}"; do
		norm "$p" lexical || return 1
		lexical=${paths[${#paths[@]}-1]}
		norm "$p" physical || return 1
		case $p/ in
			*/../*) norm "$lexical" physical || return 1 ;;
		esac
	done
}

entry_path() { case $1 in /* | \~ | \~/*) return 0 ;; *) return 1 ;; esac; }
value_path() { [[ ! $1 =~ ^[A-Za-z][A-Za-z0-9+.-]*:// ]] || file_uri "$1"; }

hard_link_ids() {
	find -H "$1" -type f -links +1 -exec stat "$2" '%d:%i' {} + 2>/dev/null
}

share_hard_link() {
	local format=-Lc ids match
	[[ -e $1 && -e $2 && ( -d $1 || -d $2 ) ]] || return 1
	stat -Lc '%d:%i' / >/dev/null 2>&1 || format=-Lf
	ids=$(hard_link_ids "$1" "$format") || return 0
	[[ -n $ids ]] || return 1
	match=$(
		set -o pipefail
		hard_link_ids "$2" "$format" | awk '
			NR == FNR { sandbox[$0] = 1; next }
			$0 in sandbox { found = 1 }
			END { print found }' /dev/fd/3 - 3<<<"$ids"
	) || return 0
	[[ -n $match ]]
}

overlaps() { # one path equals the other or sits inside it
	local a b
	local -a paths values
	resolve "$1" || return 0
	values=("${paths[@]}")
	resolve "$2" || return 0
	for a in "${values[@]}"; do
		for b in "${paths[@]}"; do
			case $a in "$b"*) return 0 ;; esac
			case $b in "$a"*) return 0 ;; esac
			[[ ${a%/} -ef ${b%/} ]] && return 0
			share_hard_link "${a%/}" "${b%/}" && return 0
		done
	done
	return 1
}

reaches() {
	local u path rest='' base
	if value_path "$1" && overlaps "$1" "$2"; then return 0; fi
	clean "$1"
	[[ $u =~ ^([Jj][Dd][Bb][Cc]:)?[Ss][Qq][Ll][Ii][Tt][Ee][A-Za-z0-9+._-]*: ]] || return 1
	u=${u#"${BASH_REMATCH[0]}"}
	u=${u%%\?*}
	case $u in //[!/]*/*) rest=${u#//}; rest=${rest#*/} ;; esac
	for base in "$u" "$rest"; do
		base=${base#"${base%%[!/]*}"}
		case $base in '' | :memory:) continue ;; esac
		for path in "$base" "/$base" "file:$base" "file:/$base"; do
			if overlaps "$path" "$2"; then return 0; fi
		done
	done
	return 1
}

has_token() { # the value holds the entry with no letter, digit, _ or - next to it
	V=$1 E=$2 awk 'BEGIN {
		v = ENVIRON["V"]; e = ENVIRON["E"]; n = length(e); w = "[A-Za-z0-9_-]"
		for (i = 1; i + n - 1 <= length(v); i++)
			if (substr(v, i, n) == e && (i == 1 || substr(v, i - 1, 1) !~ w) && substr(v, i + n, 1) !~ w) exit 0
		exit 1
	}'
}

same_host() { # the value names the entry's host, and its path or one under it
	V=$1 E=$2 awk 'function split_url(s, part, hosts,    i, n, jdbc) {
			jdbc = sub(/^[Jj][Dd][Bb][Cc]:[A-Za-z0-9+.:-]*:\/\//, "", s)
			sub(/^[A-Za-z][A-Za-z0-9+.-]*:\/\//, "", s); sub(/[?#].*/, "", s)
			i = index(s, "/"); if (i) { part[2] = substr(s, i); s = substr(s, 1, i - 1) } else part[2] = ""
			sub(/\/+$/, "", part[2])
			n = split(tolower(s), hosts, ",")
			if (!jdbc && s ~ /@/) for (i = 1; hosts[i] !~ /@/; i++) hosts[i] = ""
			for (i = 1; i <= n; i++) { sub(/^.*@/, "", hosts[i]); sub(/:[0-9]*$/, "", hosts[i]) }
			return n
		}
		BEGIN {
			vn = split_url(ENVIRON["V"], v, vhosts); en = split_url(ENVIRON["E"], e, ehosts)
			if (e[2] != "" && v[2] != e[2] && index(v[2], e[2] "/") != 1) exit 1
			for (i = 1; i <= en; i++) for (j = 1; j <= vn; j++)
				if (ehosts[i] != "" && vhosts[j] == ehosts[i]) exit 0
			exit 1
		}'
}

reaches_entry() {
	local path=$2
	case $2 in
		\~ | \~/*)
			[ -z "$3" ] || path=$3${2#\~}
			case " ${vars[*]} " in
				*' HOME '*) ;;
				*) if reaches "$1" "$2"; then return 0; fi ;;
			esac
			;;
	esac
	reaches "$1" "$path"
}

check_value() {
	local name=$1 val=$2 k entry hit account
	if [ -z "$val" ]; then
		say "unset $name"
		bad=1
		return
	fi
	account=$(account_home)
	k=0
	for entry in "${prod[@]}"; do
		k=$((k + 1))
		hit=
		case $entry in
			./* | ../*)
				say "refused $name: Production data entry $k is relative; use an absolute path"
				bad=1
				continue
				;;
		esac
		if has_token "$val" "$entry" || { ! entry_path "$entry" && same_host "$val" "$entry"; }; then
			hit=1
		elif { entry_path "$entry" || file_uri "$entry"; } && reaches_entry "$val" "$entry" "$account"; then
			hit=1
		fi
		if [ -n "$hit" ]; then
			say "refused $name: matches Production data entry $k"
			bad=1
		fi
	done
}

check_values() {
	local bad=
	while [ "$#" -gt 0 ]; do
		check_value "$1" "${!1-}"
		shift
	done
	if [ -n "$bad" ]; then
		say refused
		exit 1
	fi
}
check_values ${vars[@]+"${vars[@]}"}
if [ "$declared" = 'Production data' ] || [ "$declared" = 'Sandbox env' ]; then
	say "no '$declared:' line in .maestro/project.conf or the base branch's agent notes"
	say undeclared
	exit 3
fi
if [ ${#vars[@]} = 0 ]; then say "ok none"; else say "ok ${vars[*]}"; fi
[ -z "$run" ] || exec "$@"
exit 0
