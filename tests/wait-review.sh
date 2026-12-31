#!/usr/bin/env bash
# Runs skills/maestro-qa-lead/scripts/wait-review.sh in a throwaway repo
# with a stub gh, once for each exit code.
set -u

repo=$(cd "$(dirname "$0")/.." && pwd -P)
script=$repo/skills/maestro-qa-lead/scripts/wait-review.sh
s=$(mktemp -d)
trap 'rm -rf "$s"' EXIT
fail=0
H=1111111111111111111111111111111111111111
O=2222222222222222222222222222222222222222

mkdir "$s/bin" "$s/state"
git init -q "$s/t" && git -C "$s/t" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
cat > "$s/bin/gh" <<'EOF'
#!/usr/bin/env bash
st=$GH_STATE
[ ! -f "$st/fail" ] || exit 1
case "$*" in
"pr view"*) cat "$st/head" ;;
"api user"*) echo qa-bot ;;
"api --paginate"*)
	n=$(($(cat "$st/n" 2>/dev/null || echo 0) + 1)); echo "$n" > "$st/n"
	if [ -f "$st/comments.$n.json" ]; then cat "$st/comments.$n.json"; else cat "$st/comments.json"; fi ;;
*) exit 1 ;;
esac
EOF
chmod +x "$s/bin/gh"
export PATH="$s/bin:$PATH" GH_STATE=$s/state WAIT_REVIEW_INTERVAL=0

# comments <file> <login:association:first line>...: a comment list as gh prints it.
comments() {
	local out=$1 c u a b
	shift
	for c in "$@"; do
		u=${c%%:*} c=${c#*:} a=${c%%:*} b=${c#*:}
		jq -n --arg u "$u" --arg a "$a" --arg b "$b" '{user: {login: $u}, author_association: $a, body: ($b + "\nVerified: none")}'
	done | jq -s . > "$out"
}
reset() { rm -f "$s/state/"*; echo "$H" > "$s/state/head"; comments "$s/state/comments.json" "$@"; }
# check <name> <exit> <text in output> <args>...
check() {
	local name=$1 want=$2 text=$3 rc out
	shift 3
	out=$(cd "$s/t" && bash "$script" "$@" 2>&1); rc=$?
	if [ "$rc" = "$want" ] && [[ $out == *"$text"* ]] && [ "$(wc -l <<<"$out")" -eq 1 ]; then
		echo "ok   $name"
	else
		echo "FAIL $name: exit $rc, want $want: $out"; fail=1
	fi
}

check "usage: no head" 2 usage 7
check "usage: short head" 2 "bad argument" 7 1111111
check "usage: bad flag" 2 usage 7 "$H" --wait 3

reset "qa-bot:CONTRIBUTOR:Review: GO at $H (PR u), tier 2, gated on $O"
check "GO at the head" 0 "GO at $H" 7 "$H"
reset "qa-bot:NONE:Review: pass ${H:0:12}"
check "Review: pass with a short sha" 0 "GO at $H" 7 "$H"
reset "x:MEMBER:Kickback: 2 blockers at $O" "x:MEMBER:Review: GO at $H (PR u), tier 1, gated on $O"
check "GO after an old kickback" 0 "GO at $H" 7 "$H"

reset "x:MEMBER:Escalation: review at $O: round cap" "x:MEMBER:Rereview: pass at $H (PR u), gated on $O"
check "Rereview: pass at the head" 0 "GO at $H" 7 "$H"
reset "x:MEMBER:Rereview: QA at $H: needs review" "x:MEMBER:Rereview: 1 blockers at $H"
check "NO-GO Rereview with blockers" 1 "NO-GO at $H: Rereview: 1 blockers" 7 "$H"

reset "x:MEMBER:Kickback: 2 blockers at $H"
check "NO-GO kickback" 1 "NO-GO at $H: Kickback: 2 blockers" 7 "$H"
reset "x:OWNER:Escalation: review at $H: round cap"
check "NO-GO escalation" 1 "Escalation: review at $H" 7 "$H"
reset "x:COLLABORATOR:Review: GO at $H (PR u), tier 2, gated on $O" "x:COLLABORATOR:Escalation: review at $H: PR u merged as $O"
check "latest verdict at the head wins" 1 "NO-GO at $H" 7 "$H"

reset "x:MEMBER:Kickback: QA fail at $H (PR u), tier 2, on main at $O" "x:MEMBER:Review: GO at $O (PR u), tier 2, gated on $O" "stranger:NONE:Review: GO at $H (PR u), tier 0, gated on $O"
check "timeout: QA's kickback, another sha, an untrusted GO" 3 "after 0 min" 7 "$H" --timeout-min 0

reset
comments "$s/state/comments.3.json" "x:MEMBER:Review: GO at $H (PR u), tier 2, gated on $O"
check "GO posted on the third poll" 0 "GO at $H" 7 "$H" --timeout-min 1

reset
echo "$O" > "$s/state/head"
check "head moved" 4 "moved off $H to $O" 7 "$H"

reset
touch "$s/state/fail"
check "gh fails" 6 "three times" 7 "$H" --timeout-min 1

[ "$fail" = 0 ] && echo "ok: wait-review passed"
exit "$fail"
