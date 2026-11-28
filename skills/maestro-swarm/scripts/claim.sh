#!/usr/bin/env bash
set -eu

usage='usage: claim.sh claim <row> [--holder <role/hex>] | release <row> [--holder <role/hex>] | list'
die() {
	printf 'claim.sh: %s\n' "$2" >&2
	exit "$1"
}
cmd=${1-}
[[ $cmd == claim || $cmd == release || $cmd == list ]] || die 2 "$usage"
shift
row='' holder=''
while [[ $# -gt 0 ]]; do
	case $1 in
		--holder)
			[[ $# -ge 2 ]] || die 2 "$usage"
			holder=$2
			shift
			;;
		-*) die 2 "$usage" ;;
		*)
			[[ -z $row && $cmd != list ]] || die 2 "$usage"
			row=$1
			;;
	esac
	shift
done

prefix=refs/heads/maestro/claim
track=refs/remotes/origin/maestro/claim
export GIT_TERMINAL_PROMPT=0
git rev-parse --git-dir >/dev/null 2>&1 || die 3 'not inside a git repo'

if [[ $cmd != list ]]; then
	if ! [[ $row =~ ^[a-z0-9][a-z0-9._-]*$ ]] || ! git check-ref-format "$prefix/$row"; then
		die 2 "bad row: $row"
	fi
	if [[ -z $holder ]]; then
		holder=$("$(dirname "$0")/../../maestro-working-principles/scripts/holder.sh" engineer) ||
			die 2 'no holder: pass --holder <role/8 random letters>'
	fi
	[[ $holder =~ ^[a-z0-9-]+/[a-z0-9]+$ ]] || die 2 "bad holder: $holder"
fi

# show <sha>: print "<holder> <since> <unix time>" for a claim commit
show() {
	local h t u
	h=$(git log -1 --format=%B "$1" | sed -n 's/^holder: //p' | head -n 1)
	t=$(TZ=UTC git log -1 --date=format-local:%Y-%m-%dT%H:%M:%SZ --format=%cd "$1")
	u=$(git log -1 --format=%ct "$1")
	echo "${h:-unknown} $t $u"
}

# remote <row>: print the claim's sha on origin and fetch it; exit 4 if no claim
remote() {
	local out rc=0
	out=$(git ls-remote --exit-code origin "$prefix/$1" 2>&1) || rc=$?
	[[ $rc != 2 ]] || return 4
	[[ $rc == 0 ]] || die 3 "git ls-remote origin failed: $(head -n 1 <<<"$out")"
	out=$(git fetch --quiet --no-tags origin "+$prefix/$1:$track/$1" 2>&1) || die 3 "git fetch origin failed: $(head -n 1 <<<"$out")"
	git rev-parse --verify "$track/$1^{commit}"
}

case $cmd in
	claim)
		from=$(git rev-parse -q --verify 'HEAD^{commit}' || echo none)
		tree=$(git mktree </dev/null)
		sha=$(printf 'maestro claim %s\n\nholder: %s\nfrom: %s\n' "$row" "$holder" "$from" |
			GIT_AUTHOR_NAME=maestro-claim GIT_AUTHOR_EMAIL=maestro-claim@invalid \
				GIT_COMMITTER_NAME=maestro-claim GIT_COMMITTER_EMAIL=maestro-claim@invalid git commit-tree "$tree")
		if err=$(git push --quiet --no-verify origin "$sha:$prefix/$row" 2>&1); then
			echo "claimed $row"
			exit 0
		fi
		rc=0
		cur=$(remote "$row") || rc=$?
		[[ $rc == 0 ]] || die 3 "git push origin failed: $(head -n 1 <<<"$err")"
		read -r h t _ <<<"$(show "$cur")"
		if [[ $h == "$holder" ]]; then
			echo "claimed $row"
			exit 0
		fi
		echo "held $row by $h since $t"
		exit 1
		;;
	release)
		rc=0
		cur=$(remote "$row") || rc=$?
		if [[ $rc == 4 ]]; then
			echo "free $row"
			exit 0
		fi
		[[ $rc == 0 ]] || exit "$rc"
		read -r h t _ <<<"$(show "$cur")"
		if [[ $h != "$holder" ]]; then
			echo "held $row by $h since $t"
			exit 1
		fi
		err=$(git push --quiet --no-verify --force-with-lease="$prefix/$row:$cur" origin ":$prefix/$row" 2>&1) ||
			die 3 "release of $row refused or failed: $(head -n 1 <<<"$err")"
		echo "released $row"
		;;
	list)
		err=$(git fetch --quiet --prune --no-tags origin "+$prefix/*:$track/*" 2>&1) || die 3 "git fetch origin failed: $(head -n 1 <<<"$err")"
		now=$(date +%s) n=0
		while read -r ref <&3; do
			r=${ref#"$track"/}
			read -r h t u <<<"$(show "$ref")"
			if ((now - u > 86400)); then
				echo "held $r by $h since $t stale: a person or the planner may run claim.sh release $r --holder $h"
			else
				echo "held $r by $h since $t"
			fi
			n=$((n + 1))
		done 3< <(git for-each-ref --format='%(refname)' "$track/")
		[[ $n -gt 0 ]] || echo none
		;;
esac
