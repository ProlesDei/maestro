#!/usr/bin/env bash
set -eu
base=$1
sha=$2
[[ $base != main ]] || exit 0

main=
if [[ ${3-} == --fetch ]]; then
	export GIT_TERMINAL_PROMPT=0
	remote=$(git ls-remote --refs origin refs/heads/main) || exit 1
	main=${remote%%[[:space:]]*}
	if [[ -n $main ]] && ! git cat-file -e "$main^{commit}" 2>/dev/null; then
		git fetch --quiet --no-tags --no-write-fetch-head --recurse-submodules=no --refmap= origin "$main" || exit 1
	fi
else
	main=$(git rev-parse --verify -q refs/remotes/origin/main) || main=
fi
if [[ -z $main ]]; then
	main=$(git rev-parse --verify -q refs/heads/main) || exit 0
fi
shared=$(git merge-base --all HEAD "$main") || {
	[[ $? == 1 && $(git rev-parse --is-shallow-repository) == false ]] || exit 1
	exit 0
}
for commit in $shared; do
	if ! git merge-base --is-ancestor "$commit" "$sha"; then
		printf 'main-only commits on this branch. Start a fresh branch with git checkout -b <new-branch> %s and git cherry-pick <ticket-commits> oldest first.\n' "$sha"
		exit 3
	fi
done
