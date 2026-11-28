#!/usr/bin/env bash
# gate.sh: run a repo-wide gate (check.sh, a full test run, a build) in
# one of N slots the clone's sessions share, so a swarm runs N at once,
# not one per session.
#
#   gate.sh -- <command> [<arg>...]
#
# Slots live in maestro/gate/ under the git common dir. N is
# MAESTRO_GATE_SLOTS, else a quarter of the cpus, at most 4 and never
# below 1. It waits up to MAESTRO_GATE_WAIT seconds (default 1200) for a
# slot, prints "gate: slot <k>/<N> waited <s>s" on stderr, runs the
# command under nice and prints its output, stderr merged into stdout.
# The last stderr line is the verdict:
#   gate: pass                  the command exited 0
#   gate: load-timeout <name>   it failed while the 1-minute load was
#                               above twice the cpus, and it exited 124
#                               (timeout(1); name "timeout") or its
#                               output matches a line of
#                               maestro/gate/load-signatures (one regex
#                               per line, # for comments; name: that line)
#   gate: fail                  any other failure
#   gate: no-slot waited <s>s   no slot came free; the command never ran
# Exit: the command's own code; 75 on no-slot; 2 on bad usage; 1 when
# git or the slot folder fails. MAESTRO_GATE_LOADAVG names a file read
# in place of /proc/loadavg.
set -u

die() { echo "gate: $2" >&2; exit "$1"; }

[ "${1-}" = -- ] && [ $# -ge 2 ] || die 2 "usage: gate.sh -- <command> [<arg>...]"
shift
common=$(git rev-parse --git-common-dir 2>/dev/null) && common=$(cd "$common" && pwd -P) ||
	die 1 "not in a git repo"
dir=$common/maestro/gate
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
wait_max=${MAESTRO_GATE_WAIT:-1200}
case $wait_max in *[!0-9]*) die 2 "MAESTRO_GATE_WAIT must be whole seconds" ;; esac

# A slot is a symlink whose target is the holder's pid: ln -s makes it
# and names its holder in one step. A holder that died leaves its link;
# a waiter removes it under the reclaim folder, so two waiters can't
# both remove one and take the slot a third just made.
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
		if [ -n "$p" ] && ! kill -0 "$p" 2>/dev/null; then
			if mkdir "$dir/reclaim" 2>/dev/null; then
				[ "$(readlink "$dir/slot-$k" 2>/dev/null)" != "$p" ] || rm -f -- "$dir/slot-$k"
				rmdir "$dir/reclaim"
				continue
			fi
			# A reclaimer killed inside that step leaves the folder.
			[ -z "$(find "$dir/reclaim" -maxdepth 0 -mmin +1 2>/dev/null)" ] || rmdir "$dir/reclaim" 2>/dev/null
		fi
		k=$((k + 1))
	done
	return 1
}
release() {
	[ -z "$slot" ] || [ "$(readlink "$dir/slot-$slot" 2>/dev/null)" != "$$" ] || rm -f -- "$dir/slot-$slot"
	[ -z "${tmp-}" ] || rm -rf -- "$tmp"
}
trap release EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

start=$SECONDS
until take; do
	if [ $((SECONDS - start)) -ge "$wait_max" ]; then
		echo "gate: no-slot waited $((SECONDS - start))s" >&2
		exit 75
	fi
	sleep 1
done
echo "gate: slot $slot/$n waited $((SECONDS - start))s" >&2

tmp=$(mktemp -d "${TMPDIR:-/tmp}/maestro-gate.XXXXXXXX") || die 1 "can't make a temp folder"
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
