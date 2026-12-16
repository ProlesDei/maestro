#!/usr/bin/env bash
# plan-ready.sh: list the rows of a build plan doc that a session can build now.
#
#   plan-ready.sh [--verbose] [--prs-json <file>] <plan.md>
#     Reads every Markdown table in the doc whose header has an id column
#     (#, id, row, no, key, item) and a depends-on or status column,
#     then the repo's pull requests from gh (or <file>, the JSON of
#     gh pr list --state all --json number,state,title,headRefName).
#     Prints one `ready <id> <title>` line per row in doc order, or `none`.
#     --verbose adds `blocked <id> waiting-on <ids>` lines after them.
#
# A row is ready when its status is not done, in progress, blocked or
# dropped, no open or merged PR covers it, and every dep is done. A PR
# covers a row when the row's PR or status cell names it (#12 or a
# .../pull/12 link), or, for an id with letters and digits such as D1,
# when its title or branch holds that id as a word. A dep is done when
# its row's status says so or a merged PR covers it. A dep cell token
# shaped like an id (D7, T-3) that no row has blocks the row. Same doc
# and PR states give the same output.
#
# Exit 0: ran; 2: bad usage; 3: no doc or no plan table in it (prints
# no-plan <path>); 6: gh or the JSON file could not be read; 7: with no
# --prs-json, origin isn't on GitHub or gh is missing (on-github.sh).
set -eu

usage() {
	echo "usage: plan-ready.sh [--verbose] [--prs-json <file>] <plan.md>" >&2
	exit 2
}

verbose=0 prs='' plan=''
while [ $# -gt 0 ]; do
	case $1 in
		--verbose) verbose=1 ;;
		--prs-json)
			[ $# -ge 2 ] && [ -n "$2" ] || usage
			prs=$2
			shift
			;;
		-*) usage ;;
		*)
			[ -z "$plan" ] || usage
			plan=$1
			;;
	esac
	shift
done
[ -n "$plan" ] || usage

export LC_ALL=C
tmp=$(mktemp -d "${TMPDIR:-/tmp}/plan-ready.XXXXXX")
trap 'rm -rf "$tmp"' EXIT

[ -f "$plan" ] && [ -r "$plan" ] || {
	echo "no-plan $plan"
	exit 3
}

# Rows: id, status class, deps cell, PR numbers named, title.
awk -F'\t' '
function clean(s,   pre, inner) {
	while (match(s, /\[[^]]*\]\([^)]*\)/)) {
		pre = substr(s, 1, RSTART - 1)
		inner = substr(s, RSTART, RLENGTH)
		sub(/\]\(.*$/, "", inner)
		s = pre substr(inner, 2) substr(s, RSTART + RLENGTH)
	}
	gsub(/[*`]|~~|<[^>]*>/, "", s)
	gsub(/[ \t]+/, " ", s)
	sub(/^ /, "", s)
	sub(/ $/, "", s)
	return s
}
function refs(s,   out, n) {
	out = ""
	while (match(s, /(#|\/pull\/)[0-9]+/)) {
		n = substr(s, RSTART, RLENGTH)
		sub(/^[^0-9]*/, "", n)
		out = out " " (n + 0)
		s = substr(s, RSTART + RLENGTH)
	}
	return out
}
function klass(s) {
	s = tolower(s)
	if (s ~ /unblock/) return "open"
	if (s ~ /cancel|drop|skip|won.?t|obsolete|superseded/) return "dropped"
	if (s ~ /done|merged|shipped|complete|landed|finished|✅|✔/) return "done"
	if (s ~ /block|hold|park|wait|paus/) return "blocked"
	if (s ~ /progress|wip|review|claimed|building|doing/) return "busy"
	return "open"
}
function cells(line, arr,   n, i) {
	gsub(/\\\|/, "\001", line)
	sub(/^[ \t]*\|/, "", line)
	sub(/\|[ \t]*$/, "", line)
	n = split(line, arr, "|")
	for (i = 1; i <= n; i++) {
		gsub(/\001/, "|", arr[i])
		gsub(/\t/, " ", arr[i])
	}
	return n
}
function header(line,   h, n, i, k, j) {
	idc = depc = stc = prc = 0
	for (j in titlec) delete titlec[j]
	n = cells(line, h)
	for (i = 1; i <= n; i++) {
		k = tolower(clean(h[i]))
		if (!idc && k ~ /^(#|id|row|no\.?|key|item)$/) idc = i
		else if (!depc && k ~ /^(depends|depends on|depends-on|deps|dependencies|after|needs|requires|blocked by|prereqs|prerequisites)$/) depc = i
		else if (!stc && k ~ /^(status|state)$/) stc = i
		else {
			if (!prc && k ~ /^(pr|prs|pull request|pr link)$/) prc = i
			for (j = 1; j <= ntp; j++) if (k == tp[j] && !(j in titlec)) titlec[j] = i
		}
	}
	return idc && (depc || stc)
}
BEGIN {
	ntp = split("title name feature task pr scope summary description what goal", tp, " ")
}
/^[ \t]*(```|~~~)/ { fence = !fence; prev = ""; intable = 0; next }
fence { next }
/^[ \t]*\|/ {
	if (!intable && prev != "" && $0 ~ /^[ \t]*\|?[ \t]*:?-+/ && $0 !~ /[^-|: \t]/) {
		intable = header(prev)
		if (intable) tables++
		prev = ""
		next
	}
	if (intable) {
		delete c
		cells($0, c)
		id = clean(c[idc])
		sub(/\.$/, "", id)
		if (id !~ /^[A-Za-z0-9][A-Za-z0-9._-]*$/ || (toupper(id) in seen)) next
		seen[toupper(id)] = 1
		st = stc ? klass(clean(c[stc])) : "open"
		r = (prc ? refs(c[prc]) : "") (stc ? refs(c[stc]) : "")
		title = ""
		for (j = 1; j <= ntp && title == ""; j++) {
			if (!(j in titlec)) continue
			t = clean(c[titlec[j]])
			if (t !~ /^[ #0-9,]*$/ && t !~ /^https?:/) title = t
		}
		if (length(title) > 80) {
			title = substr(title, 1, 80)
			sub(/ [^ ]*$/, "", title)
			title = title "..."
		}
		print id "\t" st "\t" (depc ? clean(c[depc]) : "") "\t" r "\t" title
		next
	}
	prev = $0
	next
}
{ prev = ""; intable = 0 }
END { exit tables ? 0 : 3 }
' "$plan" > "$tmp/rows" || {
	rc=$?
	[ "$rc" = 3 ] && {
		echo "no-plan $plan"
		exit 3
	}
	echo "plan-ready: could not read $plan" >&2
	exit 1
}

filter='.[] | [(.number | tostring), .state, (.title // "" | gsub("[\t\n]"; " ")), (.headRefName // "")] | @tsv'
if [ -n "$prs" ]; then
	command -v jq > /dev/null 2>&1 || {
		echo "plan-ready: --prs-json needs jq" >&2
		exit 6
	}
	jq -r "$filter" "$prs" > "$tmp/prs" 2> /dev/null || {
		echo "plan-ready: could not read $prs" >&2
		exit 6
	}
else
	bash "$(dirname -- "${BASH_SOURCE[0]}")/../../maestro-working-principles/scripts/on-github.sh" plan-ready || exit
	source "$(dirname -- "${BASH_SOURCE[0]}")/../../maestro-working-principles/scripts/pr.sh"
	GH_PROMPT_DISABLED=1 maestro_pr list --state all --limit 1000 --json number,state,title,headRefName --jq "$filter" > "$tmp/prs" 2> "$tmp/gh-err" || {
		echo "plan-ready: gh could not list pull requests: $(head -n 1 "$tmp/gh-err")" >&2
		exit 6
	}
fi

awk -F'\t' -v verbose="$verbose" '
function word(text, id,   t, u, p, b, a, off) {
	t = toupper(text); u = toupper(id); off = 0
	while ((p = index(substr(t, off + 1), u)) > 0) {
		p += off
		b = p > 1 ? substr(t, p - 1, 1) : ""
		a = substr(t, p + length(u), 1)
		if (b !~ /[A-Z0-9]/ && a !~ /[A-Z0-9]/ && !(a == "." && substr(t, p + length(u) + 1, 1) ~ /[0-9]/)) return 1
		off = p
	}
	return 0
}
function cover(i,   n, k, r, m, s, best) {
	best = ""
	n = split(ref[i], r, " ")
	for (k = 1; k <= n; k++) {
		s = (r[k] in state) ? state[r[k]] : "OPEN"
		if (s == "MERGED") return "merged"
		if (s == "OPEN") best = "open"
	}
	if (id[i] ~ /[A-Za-z]/ && id[i] ~ /[0-9]/)
		for (m = 1; m <= npr; m++)
			if (word(prtitle[m] " " prhead[m], id[i])) {
				if (prstate[m] == "MERGED") return "merged"
				if (prstate[m] == "OPEN") best = "open"
			}
	return best
}
FILENAME == ARGV[1] {
	npr++; state[$1] = $2; prstate[npr] = $2; prtitle[npr] = $3; prhead[npr] = $4
	next
}
{
	n++; id[n] = $1; st[n] = $2; dep[n] = $3; ref[n] = $4; title[n] = $5
	row[toupper($1)] = n
}
END {
	for (i = 1; i <= n; i++) {
		cov[i] = cover(i)
		done[i] = st[i] == "done" || cov[i] == "merged"
	}
	for (i = 1; i <= n; i++) {
		if (done[i] || cov[i] == "open" || st[i] == "busy" || st[i] == "dropped") continue
		wait = ""
		for (k in got) delete got[k]
		d = dep[i]
		gsub(/[^A-Za-z0-9._-]+/, " ", d)
		m = split(d, t, " ")
		for (k = 1; k <= m; k++) {
			sub(/[._-]+$/, "", t[k])
			u = toupper(t[k])
			if (u == "" || (u in got)) continue
			if (u in row) { if (row[u] != i && !done[row[u]]) { got[u] = 1; wait = wait " " id[row[u]] } }
			else if (t[k] ~ /^[A-Za-z]+[-_]?[0-9]+$/) { got[u] = 1; wait = wait " " t[k] }
		}
		if (st[i] == "blocked" && wait == "") wait = " status"
		if (wait != "") { blocked = blocked "blocked " id[i] " waiting-on" wait "\n"; continue }
		ready++
		print "ready " id[i] (title[i] == "" ? "" : " " title[i])
	}
	if (!ready) print "none"
	if (verbose) printf "%s", blocked
}
' "$tmp/prs" "$tmp/rows"
