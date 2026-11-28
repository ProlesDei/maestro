#!/usr/bin/env bash
# pr-body-lint.sh: check a PR body for the screenshot rule in
# maestro-working-principles references/build.md, "Pull requests",
# before the handoff.
#
#   pr-body-lint.sh <pr> [--diff-from <main>]
#     Reads the PR's body, head sha and changed files with gh.
#   pr-body-lint.sh --file <body.md> [--diff-from <main>]
#     Reads the body from the file; the head is HEAD, and the changed
#     files are HEAD's diff from <main>.
#   With --diff-from, the changed files come from git, <main>...<head>;
#   without it, from gh for a PR and from the remote's default branch
#   for a file.
#
# A changed .html, .css, .scss, .sass, .less, .tsx, .jsx, .vue or
# .svelte file, other than a test or story, is a UI file: the body
# needs 4 or more embedded images (before and after, phone and desktop)
# and the line "Screenshots: at <full head sha>". Any other file under
# an email, emails, templates, pages, app or components folder, or a
# UI test or story, may be one: it gets a warn line. Every PR with no
# UI file needs the line "No visible UI change", or the screenshots.
#
# Prints warn lines, then ok, exit 0; or a fail line per problem, exit
# 1. Exit 2: usage; 6: gh or git couldn't read the PR, body or diff.
set -uo pipefail

die() { echo "pr-body-lint: $2" >&2; exit "$1"; }
usage() { die 2 "usage: pr-body-lint.sh <pr|--file body.md> [--diff-from <main>]"; }

pr='' file='' base=''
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
	view=$(gh pr view "$pr" --json headRefOid,body --jq '.headRefOid, .body') || die 6 "gh couldn't read PR $pr"
	head=${view%%$'\n'*}
	case $view in
	*$'\n'*) body=${view#*$'\n'} ;;
	*) body='' ;;
	esac
	[ -n "$head" ] || die 6 "gh gave no head sha for PR $pr"
	if [ -z "$base" ]; then
		files=$(gh pr diff "$pr" --name-only) || die 6 "gh couldn't read PR $pr's diff; on a large diff, pass --diff-from <main>"
	fi
else
	body=$(cat "$file") || die 6 "can't read $file"
	head=$(git rev-parse --verify -q HEAD) || die 6 "git couldn't read HEAD"
	if [ -z "$base" ]; then
		base=$(git symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null) || base=origin/main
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

shots() {
	if [ "$images" -lt 4 ]; then
		fail "$images screenshots embedded; each changed screen needs 4 images: before and after, phone (375) and desktop (1280)"
	fi
	if [ -z "$shotlines" ]; then
		fail "no line 'Screenshots: at $head' on its own line"
		return
	fi
	while IFS= read -r l; do
		sha=${l#Screenshots: at }
		if [ "$sha" = "$head" ]; then
			continue
		elif [ -n "$sha" ] && [ "${head#"$sha"}" != "$head" ]; then
			fail "'$l' names a short sha; write the full head $head"
		else
			fail "'$l' isn't the head $head; retake the after shots there"
		fi
	done <<EOF
$shotlines
EOF
}

if [ -n "$ui" ]; then
	why=" (UI files changed:$ui)"
	shots
elif [ -n "$shotlines" ]; then
	shots
elif [ "$noui" -eq 0 ]; then
	if printf '%s\n' "$body" | grep -q 'No visible UI change'; then
		fail "'No visible UI change' must stand alone on a line of its own"
	else
		fail "no line 'No visible UI change'; if a screen looks or acts different, embed screenshots and 'Screenshots: at $head' instead"
	fi
fi
if [ -n "$maybe" ] && [ -z "$ui" ] && [ -z "$shotlines" ]; then
	echo "warn these files may change a screen:$maybe; if one looks or acts different, embed screenshots instead"
fi

[ "$fails" -eq 0 ] || exit 1
echo ok
