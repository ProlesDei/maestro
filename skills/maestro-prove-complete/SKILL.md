---
name: maestro-prove-complete
description: "Prove each acceptance criterion on running code at one commit. Use for /maestro-prove-complete, 'is it done?' or 'prove it works' on Maestro work, or when the agent notes say engineers prove their own. Not for a person's own work outside Maestro, an engineer handing off to QA, or fixing failures."
---

# Prove it's complete

"Done" is a claim; the proof is a set of outputs a skeptic can check, tied to one commit. Reading the code or a summary is not proof. You prove and never fix: a failure goes back to the build with its evidence.

For PRs, apply [project settings](../maestro-working-principles/SKILL.md#project-settings) before the proof table. Use `Screen proof` for changed screens. With `App in PR: no`, use unit and interaction results and rendered stories in place of live HTTP and browser runs. Record deferred `E2E tests` under `RC checks` when `E2E runs on: release`.

## Phase A: Pin what you prove

1. Check that the worktree is clean and record its head SHA. Prove the change at that commit, except for proof carried in step 4.
2. Number each acceptance criterion from the ticket on the ticket board.
3. Read how the project runs in the agent notes. Then check each step there that needs a person and that this proof needs, as **maestro-working-principles** says; one not done: prove each claim that doesn't need it, mark the rest `not checked: outside step`, and write the block up as it says. Run every proof on sandboxed data, as its **Never touch production data** rule says.
4. On a rerun after a `Kickback:`, prove only what changed: each item it names, and each criterion whose code, or anything it calls, changed since the sha of the latest `Handoff:`. Mark the rest `carried: <that sha>`; it counts as a pass. Never prove a criterion again that nothing touched.
5. Save each file as `<n>-<slug>.<ext>` in `maestro/evidence/<id>/<sha>/` under the Git common directory, so a rerun's proof never mixes with an older commit's.

## Phase B: Prove each claim

Pick the strongest proof for each:

| Claim is about | Proof | Keep |
|---|---|---|
| logic | the changed path run for real on the base commit and on yours: the command or request that reaches it, or a throwaway script in a temp folder that calls it | the command, both outputs, exit codes |
| a bug | the repro failing on the base commit and passing on yours | both outputs |
| a CLI | the real command against the built binary | command, output excerpt, exit code |
| an HTTP API | a request to the running app that captures the response headers | request, status, the headers that matter, body excerpt |
| a UI | drive the real page as [browser.md](../maestro-qa-lead/references/browser.md#open-a-browser-of-your-own) says; a run with no `<run>` of its own names one `eng-<id>-<6 random letters from the OS>` and uses Phase A step 5's folder | screenshot of the state the criterion names, URL, steps to get there |
| data or a migration | a query before and after, on a scratch database | both results, row counts |
| speed | one benchmark run 5 or more times before and after, on one machine | median and spread of each |
| background work | the log lines that show it ran, with timestamps | excerpt, never the whole log |

## Phase C: Try to break it

1. Feed it empty input, wrong input, each limit and one past it, error paths, a restart (does state survive?) and a double submit.
2. Check one nearby feature that worked before and must still work.
3. Run a check that looks flaky 3 times and report each result, not the best.

## Phase D: Report

1. Write one line per claim: `n. <claim>: pass | fail | carried: <sha> | not checked: <evidence>`.
2. Give `not checked` its reason; it is never a pass. A criterion nobody can check as written blocks the work.
3. Give each failure its steps, expected result, actual result and error line.
4. Name a problem outside the criteria on its own line; it doesn't fail the work. That includes a Phase C break on an input no criterion names, unless it loses or leaks data.

**Reply:** the sha, one line per claim (n, pass | fail | carried | not checked, evidence), one line per failure (steps, expected, actual), problems outside the criteria, and the evidence folder.
