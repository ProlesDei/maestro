#!/usr/bin/env bash
set -eu

usage='usage: claim.sh claim|release <row> --plan <path> [--holder <role/hex>] | list'
die() {
	printf 'claim.sh: %s\n' "$2" >&2
	exit "$1"
}
cmd=${1-}
[[ $cmd == claim || $cmd == release || $cmd == list ]] || die 2 "$usage"
shift
row='' plan='' holder=''
while [[ $# -gt 0 ]]; do
	case $1 in
		--holder | --plan)
			[[ $# -ge 2 && $cmd != list ]] || die 2 "$usage"
			if [[ $1 == --plan ]]; then plan=$2; else holder=$2; fi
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
top=$(git rev-parse --show-toplevel 2>/dev/null) || die 3 'not inside a git worktree'

if [[ $cmd != list ]]; then
	[[ -n $row && -n $plan ]] || die 2 "$usage"
	if ! [[ $row =~ ^[a-z0-9][a-z0-9._-]*$ ]] || ! git check-ref-format "$prefix/$row"; then
		die 2 "bad row: $row"
	fi
	[[ -f $plan && $plan != *[[:cntrl:]]* ]] || die 2 "no plan file: $plan"
	plan=$(cd -- "$(dirname -- "$plan")" && pwd -P)/$(basename -- "$plan")
	top=$(cd -- "$top" && pwd -P)
	plan=${plan#"$top"/}
	key=$(printf '%s' "$plan" | git hash-object --stdin | cut -c1-12)
	if [[ -z $holder ]]; then
		holder=$("$(dirname -- "$0")/../../maestro-working-principles/scripts/holder.sh" engineer) ||
			die 2 'no holder: pass --holder <role/8 random letters>'
	fi
	[[ $holder =~ ^[a-z0-9-]+/[a-z0-9]+$ ]] || die 2 "bad holder: $holder"
	ref=$key/$row
fi

# show <sha>: print "<unix time> <since> <holder>" and then the plan on its own line
show() {
	local msg h p
	msg=$(git log -1 --format=%B "$1")
	TZ=UTC git log -1 --date=format-local:%Y-%m-%dT%H:%M:%SZ --format='%ct %cd ' "$1" | tr -d '\n'
	h=$(sed -n 's/^holder: //p' <<<"$msg" | head -n 1)
	echo "${h:-unknown}"
	p=$(sed -n 's/^plan: //p' <<<"$msg" | head -n 1)
	echo "${p:-unknown}"
}

# remote: print the claim's sha on origin and fetch it; exit 4 if no claim
remote() {
	local out rc=0
	out=$(git ls-remote --exit-code origin "$prefix/$ref" 2>&1) || rc=$?
	[[ $rc != 2 ]] || return 4
	[[ $rc == 0 ]] || die 3 "git ls-remote origin failed: $(head -n 1 <<<"$out")"
	out=$(git fetch --quiet --no-tags origin "+$prefix/$ref:$track/$ref" 2>&1) || die 3 "git fetch origin failed: $(head -n 1 <<<"$out")"
	git rev-parse --verify "$track/$ref^{commit}"
}

case $cmd in
	claim)
		from=$(git rev-parse -q --verify 'HEAD^{commit}' || echo none)
		tree=$(git mktree </dev/null)
		sha=$(printf 'maestro claim %s\n\nplan: %s\nholder: %s\nfrom: %s\n' "$row" "$plan" "$holder" "$from" |
			GIT_AUTHOR_NAME=maestro-claim GIT_AUTHOR_EMAIL=maestro-claim@invalid \
				GIT_COMMITTER_NAME=maestro-claim GIT_COMMITTER_EMAIL=maestro-claim@invalid git commit-tree "$tree")
		if err=$(git push --quiet --no-verify origin "$sha:$prefix/$ref" 2>&1); then
			echo "claimed $row in $plan"
			exit 0
		fi
		rc=0
		cur=$(remote) || rc=$?
		[[ $rc == 0 ]] || die 3 "git push origin failed: $(head -n 1 <<<"$err")"
		read -r _ t h <<<"$(show "$cur" | head -n 1)"
		if [[ $h == "$holder" ]]; then
			echo "claimed $row in $plan"
			exit 0
		fi
		echo "held $row by $h since $t in $plan"
		exit 1
		;;
	release)
		rc=0
		cur=$(remote) || rc=$?
		if [[ $rc == 4 ]]; then
			echo "free $row in $plan"
			exit 0
		fi
		[[ $rc == 0 ]] || exit "$rc"
		read -r _ t h <<<"$(show "$cur" | head -n 1)"
		if [[ $h != "$holder" ]]; then
			echo "held $row by $h since $t in $plan"
			exit 1
		fi
		err=$(git push --quiet --no-verify --force-with-lease="$prefix/$ref:$cur" origin ":$prefix/$ref" 2>&1) ||
			die 3 "release of $row refused or failed: $(head -n 1 <<<"$err")"
		echo "released $row in $plan"
		;;
	list)
		err=$(git fetch --quiet --prune --no-tags origin "+$prefix/*:$track/*" 2>&1) || die 3 "git fetch origin failed: $(head -n 1 <<<"$err")"
		now=$(date +%s) n=0
		while read -r full <&3; do
			r=${full#"$track"/}
			r=${r#*/}
			{
				read -r u t h
				IFS= read -r p
			} < <(show "$full")
			if ((now - u > 86400)); then
				printf 'held %s by %s since %s in %s (stale: a person or the planner may run claim.sh release %s --plan %q --holder %s)\n' "$r" "$h" "$t" "$p" "$r" "$p" "$h"
			else
				echo "held $r by $h since $t in $p"
			fi
			n=$((n + 1))
		done 3< <(git for-each-ref --format='%(refname)' "$track/")
		[[ $n -gt 0 ]] || echo none
		;;
esac
