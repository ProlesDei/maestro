#!/usr/bin/env bash
set -eu
base=$1
sha=$2
base_remote='' default='' default_oid=''
source "$(dirname "$0")/resolve-base.sh"
learn_default && valid_branch "$default" || exit 1
[[ $base != "$default" ]] || exit 0

main=$default_oid
if [[ ${3-} == --fetch ]]; then
	if ! git cat-file -e "$main^{commit}" 2>/dev/null; then
		GIT_TERMINAL_PROMPT=0 git fetch --quiet --no-tags --no-write-fetch-head --recurse-submodules=no --refmap= "$base_remote" "$main" || exit 1
	fi
fi
shared=$(git merge-base --all HEAD "$main") || {
	[[ $? == 1 && $(git rev-parse --is-shallow-repository) == false ]] || exit 1
	exit 0
}
for commit in $shared; do
	if ! git merge-base --is-ancestor "$commit" "$sha"; then
		printf '%s-only commits on this branch. Start a fresh branch with git checkout -b <new-branch> %s and git cherry-pick <ticket-commits> oldest first.\n' "$default" "$sha"
		exit 3
	fi
done
