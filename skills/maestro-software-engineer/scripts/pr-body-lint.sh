#!/usr/bin/env bash
# pr-body-lint.sh: check a PR body for the screenshot and revert rules in
# maestro-working-principles references/build.md, "Pull requests",
# before the handoff.
#
#   pr-body-lint.sh <pr> [--diff-from <main>]
#     Reads the PR's body, head sha and changed files with gh.
#   pr-body-lint.sh --file <body.md> [--diff-from <main>]
#     Reads the body from the file; the head is HEAD, and the changed
#     files are HEAD's diff from <main>.
#   With --diff-from, the changed files come from git, <main>...<head>;
#   without it, from gh for a PR and, for a file, from the project's
#   base branch (resolve-base.sh).
#
# Every body needs the line "No visible UI change" or the line
# "Screenshots: at <full head sha>" with 4 or more embedded images
# (before and after, phone and desktop). With Screen proof set, embed
# an image or link the report at that head. A changed .html, .htm, .css,
# .scss, .sass, .less, .tsx, .jsx, .vue or .svelte file, other than a
# test or story, is a UI file: with neither line, the fail names it;
# with "No visible UI change", a warn line does. Any other file under
# an email, emails, templates, pages, app or components folder, or a
# UI test or story, may be one: a warn line names it. Every body also
# needs a line that opens "Revert: " and says how to undo the change.
#
# Prints any warn lines, then ok, exit 0; or a fail line per problem,
# then any warn lines, exit 1. Exit 2: usage; 6: gh or git couldn't
# read the PR, body or diff; 7: for a PR, origin isn't on GitHub or gh
# is missing (on-github.sh), so pass --file. Exit 9 means the script
# could not read a trusted Screen proof setting.
set -uo pipefail

die() { echo "pr-body-lint: $2" >&2; exit "$1"; }
usage() { die 2 "usage: pr-body-lint.sh <pr|--file body.md> [--diff-from <main>]"; }

pr='' file='' base='' trusted=''
principles=$(dirname -- "${BASH_SOURCE[0]}")/../../maestro-working-principles/scripts
while [ $# -gt 0 ]; do
	case $1 in
	--file) [ $# -ge 2 ] && [ -n "$2" ] || usage; file=$2; shift 2 ;;
	--diff-from) [ $# -ge 2 ] && [ -n "$2" ] || usage; base=$2; shift 2 ;;
	-*) usage ;;
	*) [ -z "$pr" ] || usage; pr=$1; shift ;;
	esac
done
if [ -n "$file" ]; then
	[ -z "$pr" ] || usage
	[ -f "$file" ] && [ -r "$file" ] || die 6 "can't read $file"
else
	[ -n "$pr" ] || usage
fi

if [ -n "$pr" ]; then
	bash "$(dirname -- "${BASH_SOURCE[0]}")/../../maestro-working-principles/scripts/on-github.sh" pr-body-lint || exit
	source "$(dirname -- "${BASH_SOURCE[0]}")/../../maestro-working-principles/scripts/pr.sh"
	view=$(maestro_pr view "$pr" --json headRefOid,body --jq '.headRefOid, .body') || die 6 "gh couldn't read PR $pr"
	head=${view%%$'\n'*}
	case $view in
	*$'\n'*) body=${view#*$'\n'} ;;
	*) body='' ;;
	esac
	[ -n "$head" ] || die 6 "gh gave no head sha for PR $pr"
	if [ -z "$base" ]; then
		files=$(maestro_pr diff "$pr" --name-only) || die 6 "gh couldn't read PR $pr's diff; on a large diff, pass --diff-from <main>"
	fi
else
	body=$(cat "$file") || die 6 "can't read $file"
	head=$(git rev-parse --verify -q HEAD) || die 6 "git couldn't read HEAD"
	if [ -z "$base" ]; then
		trusted=$(bash "$principles/resolve-base.sh") || {
			[ $? != 2 ] || die 6 "the agent notes' Base branch: line names no valid branch"
			die 6 "no trusted base branch; pass --diff-from <main>"
		}
		base=origin/${trusted%% *}
	fi
fi
if [ -n "$base" ]; then
	files=$(git diff --name-only "$base...$head" --) || die 6 "git couldn't diff $base...$head"
fi
body=$(printf '%s\n' "$body" | tr -d '\r')

ui='' maybe=''
while IFS= read -r f; do
	[ -n "$f" ] || continue
	low=$(printf '%s' "$f" | tr '[:upper:]' '[:lower:]')
	case $low in
	*.html | *.htm | *.css | *.scss | *.sass | *.less | *.tsx | *.jsx | *.vue | *.svelte)
		case /$low in
		*/test/* | */tests/* | */__tests__/* | *.test.* | *.spec.* | *.stories.*) maybe="$maybe $f" ;;
		*) ui="$ui $f" ;;
		esac ;;
	*.md | *.txt) ;;
	*)
		case /$low in
		*/email/* | */emails/* | */templates/* | */pages/* | */app/* | */components/*) maybe="$maybe $f" ;;
		esac ;;
	esac
done <<EOF
$files
EOF

fails=0 why=''
fail() { echo "fail $*$why"; fails=$((fails + 1)); }

noui=$(printf '%s\n' "$body" | grep -cx 'No visible UI change')
shotlines=$(printf '%s\n' "$body" | grep '^Screenshots: at ')
images=$(printf '%s\n' "$body" | grep -oiE '!\[[^]]*\]\([^)]+\)|<img[[:space:]][^>]*src=' | grep -c .)

screen=''
case $trusted in
'') screen=$(bash "$principles/setting.sh" get 'Screen proof') || exit 9 ;;
*' settings') screen=$(bash "$principles/setting.sh" get --base "${trusted%% *}" 'Screen proof') || exit 9 ;;
esac

shots() {
	if [ -n "$screen" ]; then
		if [ "$images" -eq 0 ] && ! printf '%s\n' "$body" | grep -qE '\[[^]]+\]\([^)]+\)'; then
			fail "embed or link the project's Screen proof at this head"
		fi
	elif [ "$images" -lt 4 ]; then
		fail "$images screenshots embedded; each changed screen needs 4 images: before and after, phone and desktop"
	fi
	if [ -z "$shotlines" ]; then
		fail "no line 'Screenshots: at $head' on its own line"
		return
	fi
	while IFS= read -r l; do
		sha=${l#Screenshots: at }
		if [ "$sha" = "$head" ]; then
			continue
		elif [ "$(printf '%s' "$sha" | tr -d '[:space:]')" = "$head" ]; then
			fail "'$l' has spaces around the sha; the line must be exactly 'Screenshots: at $head'"
		elif [ -n "$sha" ] && [ "${head#"$sha"}" != "$head" ]; then
			fail "'$l' names a short sha; write the full head $head"
		else
			fail "'$l' isn't the head $head; retake the after shots there"
		fi
	done <<EOF
$shotlines
EOF
}

warn=''
if [ -n "$shotlines" ]; then
	[ -z "$ui" ] || why=" (UI files changed:$ui)"
	shots
elif [ "$noui" -gt 0 ]; then
	[ -z "$ui$maybe" ] || warn="says No visible UI change, but these files may change a screen:$ui$maybe; if one looks or acts different, embed screenshots and 'Screenshots: at $head' instead"
elif printf '%s\n' "$body" | grep -q 'No visible UI change'; then
	fail "'No visible UI change' must be the whole line: no backticks, bullet, other words or spaces"
elif [ -n "$screen" ]; then
	fail "include Screen proof and 'Screenshots: at $head', or 'No visible UI change'"
elif [ -n "$ui" ]; then
	fail "UI files changed:$ui; embed 4 or more screenshots and the line 'Screenshots: at $head', or, if no screen looks or acts different, the line 'No visible UI change'"
else
	fail "no line 'No visible UI change'; if a screen looks or acts different, embed screenshots and 'Screenshots: at $head' instead"
	[ -z "$maybe" ] || warn="these files may change a screen:$maybe; if one looks or acts different, embed screenshots instead"
fi
why=''
if ! printf '%s\n' "$body" | grep -qE '^Revert:[[:space:]]*[^[:space:]]'; then
	if printf '%s\n' "$body" | grep -q 'Revert:'; then
		fail "'Revert:' must open its own line, with how to undo the change after it: no bullet, backticks or bold"
	else
		fail "no line 'Revert: <how to undo this change>', such as 'Revert: git revert -m1 <merge>', plus each migration, data change or flag to undo"
	fi
fi
[ -z "$warn" ] || echo "warn $warn"

[ "$fails" -eq 0 ] || exit 1
echo ok
