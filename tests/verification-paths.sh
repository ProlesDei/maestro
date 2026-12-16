#!/usr/bin/env bash
set -eu
lint="$(cd "$(dirname "$0")/.." && pwd)/skills/maestro-qa-lead/scripts/check-paths.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
bash "$lint"
echo 'ok: no path'
dir=docs/maestro/verification
mkdir -p "$dir"
printf '%s\n' '# Search' 'Reach: Open search.' 'Run: Search for a seeded record.' 'Expect: The record appears.' > "$dir/search.md"
bash "$lint"
echo 'ok: path exists'
sed 's/^Expect:.*/Expect: /' "$dir/search.md" > "$dir/broken.md"
if bash "$lint" > log 2>&1; then exit 1; fi
grep -Fq "$dir/broken.md:" log
echo 'ok: malformed path'
