#!/usr/bin/env bash
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1
fail=0
bad() { echo "FAIL $*"; fail=1; }

scripts=$(git ls-files --cached --others --exclude-standard '*.sh' | while read -r f; do [ -f "$f" ] && echo "$f"; done)
for f in $scripts; do bash -n "$f" || bad "bash -n $f"; done
if command -v shellcheck >/dev/null 2>&1; then
  shellcheck -S warning $scripts || bad shellcheck
else
  echo "skip shellcheck: not installed"
fi
shipped=$(printf '%s\n' $scripts | grep -E '^(install\.sh|skills/)')
bash4='\$\{[#!]?[A-Za-z0-9_@*]+(\[[^]]*\])?(\^|,)|\b(declare|local|typeset)[[:space:]]+-[A-Za-z]*A|\b(mapfile|readarray)\b|\|&'
if grep -nE "$bash4" $shipped | grep -vE '^[^:]+:[0-9]+:[[:space:]]*#'; then
  bad "bash 4 only constructs above (\${x,,}, \${x^^}, declare -A, mapfile, readarray, |&); stock macOS bash is 3.2"
fi
out=$(bash tests/wait-review.sh 2>&1) || { echo "$out"; bad tests/wait-review.sh; }

if git ls-files -z | xargs -0 grep -lP '[\x{200B}-\x{200F}\x{202A}-\x{202E}\x{2066}-\x{2069}\x{FEFF}]' 2>/dev/null; then
  bad "zero-width or bidi characters in the files above"
fi

python3 -I - <<'EOF' || fail=1
import os, re, subprocess, sys
files = [f for f in subprocess.run(['git', 'ls-files', '--cached', '--others', '--exclude-standard', '*.md'], capture_output=True, text=True).stdout.split() if os.path.isfile(f)]
def anchors(path):
    out = set()
    for line in open(path, encoding='utf-8'):
        m = re.match(r'#+\s+(.*)', line)
        if m:
            a = re.sub(r'[^\w\- ]', '', m.group(1).strip().lower()).replace(' ', '-')
            out.add(a)
    return out
bad = 0
for f in files:
    text = open(f, encoding='utf-8').read()
    for target in re.findall(r'\]\(([^)\s]+)\)', text):
        if re.match(r'[a-z]+:', target):
            continue
        path, _, anchor = target.partition('#')
        full = os.path.normpath(os.path.join(os.path.dirname(f), path)) if path else f
        if not os.path.exists(full):
            print(f'FAIL {f}: missing link {target}'); bad = 1
        elif anchor and full.endswith('.md') and anchor not in anchors(full):
            print(f'FAIL {f}: missing anchor {target}'); bad = 1
with_args = set()
for d in sorted(os.listdir('skills')):
    skill = os.path.join('skills', d, 'SKILL.md')
    if not os.path.isfile(skill):
        continue
    head = open(skill, encoding='utf-8').read().split('---')[1]
    if not d.startswith('maestro-') or f'name: {d}\n' not in head:
        print(f'FAIL {skill}: name must be {d} and start with maestro-'); bad = 1
    yaml = os.path.join('skills', d, 'agents', 'openai.yaml')
    if re.search(r"""^\s*['"]?disable-model-invocation['"]?\s*:""", head, re.M):
        print(f'FAIL {skill}: omit disable-model-invocation so agents can load the skill'); bad = 1
    if os.path.isfile(yaml) and re.search(r'allow_implicit_invocation\s*:\s*false\b', open(yaml).read(), re.M | re.I):
        print(f'FAIL {yaml}: allow Codex to load the skill'); bad = 1
    if 'argument-hint:' in head:
        with_args.add(d)
if not bad:
    print('ok: all Maestro skills allow agent invocation')
for f in files:
    if not f.startswith('skills/') or f == 'skills/README.md':
        continue
    text = open(f, encoding='utf-8').read()
    own = f.split('/')[1]
    for name in sorted(set(re.findall(r'\*\*(maestro-[a-z-]+)\*\*', text)) & with_args - {own}):
        if not re.search(r'\]\([^)]*' + re.escape(name) + r'/', text):
            print(f'FAIL {f}: names {name} without a link into its folder'); bad = 1
call = re.compile(r'\b(?:start|run|invoke|launch|call|spawn)s?\s+(?:a |an |the )?[`*/$]*(maestro-[a-z-]+)', re.I)
for f in files:
    if not f.startswith('skills/') or f == 'skills/README.md':
        continue
    own = f.split('/')[1]
    for i, line in enumerate(open(f, encoding='utf-8'), 1):
        for name in sorted({m.group(1) for m in call.finditer(line)} & with_args - {own}):
            if not re.search(r'\]\([^)]*' + re.escape(name) + r'/SKILL\.md', line):
                print(f'FAIL {f}:{i}: calls {name} without a link to its SKILL.md'); bad = 1
sys.exit(bad)
EOF

bash skills/maestro-qa-lead/scripts/check-paths.sh || bad "verification paths"
bash tests/attribution.sh || bad "tests/attribution.sh"
bash tests/verification-paths.sh || bad "tests/verification-paths.sh"
bash tests/post-release.sh || bad "tests/post-release.sh"
bash tests/scripts.sh || bad "tests/scripts.sh"
out=$(bash tests/settings.sh 2>&1) || { echo "$out" | grep -v '^ok '; bad tests/settings.sh; }
out=$(bash tests/base.sh 2>&1) || { echo "$out" | grep -v '^ok '; bad tests/base.sh; }
out=$(bash tests/parity.sh 2>&1) || { echo "$out" | grep -v '^ok '; bad tests/parity.sh; }
bash tests/onboard.sh || bad "tests/onboard.sh"
bash tests/preflight.sh || bad "tests/preflight.sh"
bash tests/external.sh || bad "tests/external.sh"
out=$(bash tests/pr-body-lint.sh 2>&1) || { echo "$out" | grep -v '^ok '; bad tests/pr-body-lint.sh; }
out=$(bash tests/plan-ready.sh 2>&1) || { echo "$out" | grep -v '^ok '; bad tests/plan-ready.sh; }
out=$(bash tests/pr-rest.sh 2>&1) || { echo "$out"; bad tests/pr-rest.sh; }
out=$(bash tests/verdict.sh 2>&1) || { echo "$out" | grep -v '^ok '; bad tests/verdict.sh; }
bash tests/repeat-findings.sh || bad tests/repeat-findings.sh
bash tests/project-rules.sh || bad "tests/project-rules.sh"
bash tests/isolation.sh || bad "tests/isolation.sh"
bash tests/merge-reviewed.sh || bad "tests/merge-reviewed.sh"

[ "$fail" = 0 ] && echo "ok: all checks passed"
exit "$fail"
