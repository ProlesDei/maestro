#!/usr/bin/env bash
set -eu
dir=docs/maestro/verification
[ -e "$dir" ] || exit 0
[ -d "$dir" ] || { echo "$dir must be a directory" >&2; exit 1; }

for path in "$dir"/*.md; do
  [ -e "$path" ] || continue
  awk '
    /^[[:space:]]*$/ { next }
    { n++ }
    n == 1 && /^# [^[:space:]]/ { next }
    n == 2 && /^Reach: [^[:space:]]/ { next }
    n == 3 && /^Run: [^[:space:]]/ { next }
    n == 4 && /^Expect: [^[:space:]]/ { next }
    { bad = 1 }
    END { exit (bad || n != 4) }
  ' "$path" || { echo "$path: expected # area, Reach:, Run:, Expect: with a value on each line" >&2; exit 1; }
done
