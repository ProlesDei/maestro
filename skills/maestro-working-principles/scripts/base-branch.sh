#!/usr/bin/env bash
# base-branch.sh: print the base branch the project declares, or nothing.
#
# A project whose PRs target an integration branch, not the remote's
# default, declares it in its agent notes with one line:
#   Base branch: development
# (a "- " or "* " bullet and backticks allowed). resolve-base.sh holds the
# rules for which notes count, and any script that needs the base calls that:
# nothing here means the remote's default branch, which it asks for and this
# drops. Exit codes are those of resolve-base.sh. Bash 3.2 safe.
set -u

found=$(bash "$(dirname "$0")/resolve-base.sh") || exit
case ${found#* } in default | "default settings") ;; *) echo "${found%% *}" ;; esac
