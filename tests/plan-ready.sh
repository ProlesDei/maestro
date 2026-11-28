#!/usr/bin/env bash
set -u

repo=$(cd "$(dirname "$0")/.." && pwd -P)
script=$repo/skills/maestro-software-engineer/scripts/plan-ready.sh
s=$(mktemp -d)
trap 'rm -rf "$s"' EXIT
fail=0
ok() { echo "ok   $*"; }
bad() { echo "FAIL $*"; sed 's/^/     /' "$s/out"; fail=1; }

git init -q "$s/t" && cd "$s/t" || exit 1
mkdir -p docs/design bin

cat > docs/design/plan.md <<'EOF'
# Build plan

```
| # | PR | Depends on |
|---|---|---|
| X1 | in a fence, not a row | — |
```

| # | PR | Scope | Depends on | Status |
|---|---|---|---|---|
| D1 | **Base** | first | — (can start now) | done |
| D2 | Second row | uses `a \| b` | D1 | |
| D3 | Third | | D2 | todo |
| D4 | Covered by an open PR | | D1 | |
| D5 | Needs an unknown row | | D9 | |
| D6 | [#7](https://github.com/o/r/pull/7) | Sixth, merged | | |
| D7 | Seventh | | brains 4, D6 | |
| D8 | Waits on D4 | | D4, D1 | |
| B1 | Parked | | | on hold |
| B2 | In flight | | | in progress |
EOF

cat > prs.json <<'EOF'
[
  {"number": 7, "state": "MERGED", "title": "Sixth", "headRefName": "feat/six"},
  {"number": 9, "state": "OPEN", "title": "[app] D4: covered", "headRefName": "build/x"},
  {"number": 10, "state": "CLOSED", "title": "D2 first try", "headRefName": "build/d2"},
  {"number": 11, "state": "OPEN", "title": "D20 other plan", "headRefName": "build/d20"}
]
EOF

run() { "$@" > "$s/out" 2>&1; echo $? > "$s/rc"; }
is() { [ "$(cat "$s/rc")" = "$1" ] && [ "$(cat "$s/out")" = "$2" ]; }

run bash "$script" --prs-json prs.json docs/design/plan.md
if is 0 "ready D2 Second row
ready D7 Seventh"; then ok "ready rows: dep merged, closed PR ignored, D20 is not D2"; else bad "ready rows"; fi
cp "$s/out" "$s/first"
run bash "$script" --prs-json prs.json docs/design/plan.md
if cmp -s "$s/out" "$s/first"; then ok "same state, same output"; else bad "same state, same output"; fi

run bash "$script" --verbose --prs-json prs.json docs/design/plan.md
if is 0 "ready D2 Second row
ready D7 Seventh
blocked D3 waiting-on D2
blocked D5 waiting-on D9
blocked D8 waiting-on D4
blocked B1 waiting-on status"; then ok "verbose: dep not merged, open PR dep, unknown dep, status"; else bad "verbose"; fi

sed 's/"CLOSED", "title": "D2/"OPEN", "title": "D2/; s/"feat\/six"/"x"/; s/"MERGED"/"OPEN"/' prs.json > open.json
run bash "$script" --prs-json open.json docs/design/plan.md
if is 0 none; then ok "rows covered by open PRs: none"; else bad "rows covered by open PRs"; fi

printf '# Plan\n\n| ID | Title | Deps |\n|----|-------|------|\n' > empty.md
run bash "$script" --prs-json prs.json empty.md
if is 0 none; then ok "empty table: none"; else bad "empty table"; fi

run bash "$script" --prs-json prs.json docs/design/missing.md
if is 3 "no-plan docs/design/missing.md"; then ok "missing doc: exit 3"; else bad "missing doc"; fi

printf '# Plan\n\nProse only.\n\n| Name | Owner |\n|---|---|\n| a | b |\n\n| Step | Status |\n|---|---|\n| 1 analyze | running |\n' > prose.md
run bash "$script" --prs-json prs.json prose.md
if is 3 "no-plan prose.md"; then ok "no plan table: exit 3"; else bad "no plan table"; fi

run bash "$script" --prs-json
if [ "$(cat "$s/rc")" = 2 ]; then ok "bad usage: exit 2"; else bad "bad usage"; fi

echo '{' > broken.json
run bash "$script" --prs-json broken.json docs/design/plan.md
if [ "$(cat "$s/rc")" = 6 ]; then ok "unreadable PR JSON: exit 6"; else bad "unreadable PR JSON"; fi

printf '#!/bin/sh\necho "no auth" >&2\nexit 1\n' > bin/gh && chmod +x bin/gh
run env PATH="$s/t/bin:$PATH" bash "$script" docs/design/plan.md
if [ "$(cat "$s/rc")" = 6 ]; then ok "gh fails: exit 6"; else bad "gh fails"; fi

printf '#!/bin/sh\nprintf "7\\tMERGED\\tSixth\\tx\\n9\\tOPEN\\tD4 covered\\tx\\n"\n' > bin/gh
run env PATH="$s/t/bin:$PATH" bash "$script" docs/design/plan.md
if is 0 "ready D2 Second row
ready D7 Seventh"; then ok "reads PRs from gh"; else bad "reads PRs from gh"; fi

exit "$fail"
