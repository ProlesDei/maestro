#!/usr/bin/env bash
# gate.sh: run a repo-wide gate (check.sh, a full test run, a build) in
# one of N slots the clone's sessions share, so a swarm runs N at once,
# not one per session.
#
#   gate.sh -- <command> [<arg>...]
#
# Slots live in maestro/gate/ under the git common dir. N is
# MAESTRO_GATE_SLOTS, else a quarter of the cpus, at most 4 and never
# below 1. Waiters queue first come, first served, and wait as long as
# the holders run: a dead holder's slot or a dead waiter's place is freed.
# While it waits it prints "gate: queued <pos>/<len>, holder <age>s,
# waited <s>s" on stderr, at once and then every MAESTRO_GATE_PROGRESS
# seconds (default 60); <age> is the oldest slot's. MAESTRO_GATE_WAIT, when
# set, caps the wait in seconds; with no cap set it never gives up. Then it
# prints "gate: slot <k>/<N> waited <s>s" on stderr, runs the command
# under nice and prints its output, stderr merged into stdout.
# The last stderr line is the verdict:
#   gate: pass                  the command exited 0
#   gate: load-timeout <name>   it failed while the 1-minute load was
#                               above twice the cpus, and it exited 124
#                               (timeout(1); name "timeout") or its
#                               output matches a line of
#                               maestro/gate/load-signatures (one regex
#                               per line, # for comments; name: that line)
#   gate: fail                  any other failure
#   gate: no-slot waited <s>s   MAESTRO_GATE_WAIT ran out; the command
#                               never ran. Not a verdict: run the same
#                               gate again, never its suites piecemeal.
# Exit: the command's own code; 75 on no-slot; 2 on bad usage; 1 when
# git or the slot folder fails. MAESTRO_GATE_LOADAVG names a file read
# in place of /proc/loadavg.
set -u

die() { echo "gate: $2" >&2; exit "$1"; }

[ "${1-}" = -- ] && [ $# -ge 2 ] || die 2 "usage: gate.sh -- <command> [<arg>...]"
shift
common=$(git rev-parse --git-common-dir 2>/dev/null) && common=$(cd "$common" && pwd -P) ||
	die 1 "not in a git repo"
scripts=$(dirname "$0") || exit 1
if [[ $(<"$scripts/workflow") == default ]]; then
	dir=$common/maestro/gate
	scratch=${TMPDIR:-/tmp}
else
	state=$(bash "$scripts/workflow.sh" state) || exit
	dir=$state/gate
	scratch=$dir
fi
mkdir -p -- "$dir" || die 1 "can't make $dir"

cpus=$(getconf _NPROCESSORS_ONLN 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 1)
case $cpus in '' | *[!0-9]*) cpus=1 ;; esac
[ "$cpus" -ge 1 ] || cpus=1
n=${MAESTRO_GATE_SLOTS-}
case $n in
'' | *[!0-9]*)
	n=$((cpus / 4))
	[ "$n" -le 4 ] || n=4
	;;
esac
[ "$n" -ge 1 ] || n=1
wait_max=${MAESTRO_GATE_WAIT-}
case $wait_max in *[!0-9]*) die 2 "MAESTRO_GATE_WAIT must be whole seconds" ;; esac
every=${MAESTRO_GATE_PROGRESS:-60}
case $every in *[!0-9]*) die 2 "MAESTRO_GATE_PROGRESS must be whole seconds" ;; esac

# A slot is a symlink whose target is the holder's pid: ln -s makes it
# and names its holder in one step. So is a waiter's place in the queue,
# q-<ticket>. A process that died leaves its link; reap removes it under
# the reclaim folder, so two waiters can't both remove one and the link a
# third just made.
reap() { # reap <link> <dead pid>
	if mkdir "$dir/reclaim" 2>/dev/null; then
		[ "$(readlink "$1" 2>/dev/null)" != "$2" ] || rm -f -- "$1"
		rmdir "$dir/reclaim"
		return 0
	fi
	# A reclaimer killed inside that step leaves the folder.
	[ -z "$(find "$dir/reclaim" -maxdepth 0 -mmin +1 2>/dev/null)" ] || rmdir "$dir/reclaim" 2>/dev/null
	return 1
}
slot=
take() {
	local k p
	k=1
	while [ "$k" -le "$n" ]; do
		if ln -s "$$" "$dir/slot-$k" 2>/dev/null; then
			slot=$k
			return 0
		fi
		p=$(readlink "$dir/slot-$k" 2>/dev/null) || p=
		if [ -n "$p" ] && ! kill -0 "$p" 2>/dev/null && reap "$dir/slot-$k" "$p"; then
			continue
		fi
		k=$((k + 1))
	done
	return 1
}

# The ticket is one above the highest live one; ln -s settles a tie.
q=
enqueue() {
	local f t
	t=0
	for f in "$dir"/q-*; do
		f=${f##*/q-}
		case $f in '' | *[!0-9]*) continue ;; esac
		[ "$((10#$f))" -le "$t" ] || t=$((10#$f))
	done
	while :; do
		t=$((t + 1))
		f=$(printf '%s/q-%010d' "$dir" "$t")
		if ln -s "$$" "$f" 2>/dev/null; then
			q=$f
			return 0
		fi
		[ -L "$f" ] || die 1 "can't write $dir"
	done
}
# Sets pos, this ticket's place among the live ones from 1, and len.
place() {
	local f p t me
	me=${q##*/q-}
	me=$((10#$me))
	pos=1 len=0
	for f in "$dir"/q-*; do
		t=${f##*/q-}
		case $t in '' | *[!0-9]*) continue ;; esac
		p=$(readlink "$f" 2>/dev/null) || continue
		if [ "$p" != "$$" ] && ! kill -0 "$p" 2>/dev/null; then
			reap "$f" "$p"
			continue
		fi
		len=$((len + 1))
		[ "$((10#$t))" -ge "$me" ] || pos=$((pos + 1))
	done
}
# The age in seconds of the oldest held slot, 0 when none is held.
age() {
	local f m now old
	now=$(date +%s)
	old=$now
	for f in "$dir"/slot-*; do
		[ -L "$f" ] || continue
		m=$(stat -c %Y "$f" 2>/dev/null || stat -f %m "$f" 2>/dev/null) || continue
		case $m in '' | *[!0-9]*) continue ;; esac
		[ "$m" -ge "$old" ] || old=$m
	done
	echo $((now - old))
}
release() {
	[ -z "$q" ] || [ "$(readlink "$q" 2>/dev/null)" != "$$" ] || rm -f -- "$q"
	[ -z "$slot" ] || [ "$(readlink "$dir/slot-$slot" 2>/dev/null)" != "$$" ] || rm -f -- "$dir/slot-$slot"
	[ -z "${tmp-}" ] || rm -rf -- "$tmp"
}
trap release EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

start=$SECONDS
said=
enqueue
while :; do
	place
	[ "$pos" != 1 ] || ! take || break
	if [ -n "$wait_max" ] && [ $((SECONDS - start)) -ge "$wait_max" ]; then
		echo "gate: no-slot waited $((SECONDS - start))s" >&2
		exit 75
	fi
	if [ -z "$said" ] || [ $((SECONDS - said)) -ge "$every" ]; then
		echo "gate: queued $pos/$len, holder $(age)s, waited $((SECONDS - start))s" >&2
		said=$SECONDS
	fi
	sleep 1
done
rm -f -- "$q"
q=
echo "gate: slot $slot/$n waited $((SECONDS - start))s" >&2

tmp=$(mktemp -d "$scratch/maestro-gate.XXXXXXXX") || die 1 "can't make a temp folder"
nice -n 10 "$@" 2>&1 | tee "$tmp/out"
rc=${PIPESTATUS[0]}
if [ "$rc" = 0 ]; then
	echo "gate: pass" >&2
	exit 0
fi

# The 1-minute load average, from Linux's file, else BSD and macOS.
load=$(awk '{print $1; exit}' "${MAESTRO_GATE_LOADAVG:-/proc/loadavg}" 2>/dev/null) ||
	load=
[ -n "$load" ] || load=$(sysctl -n vm.loadavg 2>/dev/null | tr -d '{}' | awk '{print $1}')
name=
if [ -n "$load" ] && awk -v l="$load" -v c="$cpus" 'BEGIN {exit !(l + 0 > 2 * c)}'; then
	if [ "$rc" = 124 ]; then
		name=timeout
	elif [ -f "$dir/load-signatures" ]; then
		while IFS= read -r re || [ -n "$re" ]; do
			case $re in '' | '#'*) continue ;; esac
			if grep -qE -- "$re" "$tmp/out" 2>/dev/null; then
				name=$re
				break
			fi
		done <"$dir/load-signatures"
	fi
fi
if [ -n "$name" ]; then
	echo "gate: load-timeout $name" >&2
else
	echo "gate: fail" >&2
fi
exit "$rc"
