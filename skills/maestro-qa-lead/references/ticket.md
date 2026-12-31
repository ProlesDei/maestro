# On a ticket

Read each section on a ticket, where [test-a-pr.md](test-a-pr.md) points to it. A test with no ticket skips this file.

## Phase A step 1

A `Kickback:` moves the ticket to `in_progress`, and an `Escalation:` moves it to `blocked`.

## Phase A step 2

Refuse without writing if the ticket is outside `in_review` or already claimed. Name the holder if claimed. Otherwise claim it. Refuse if the claim fails or the ticket moved first. Follow **Claims** in **maestro-working-principles** if you lose the claim.

When the PR merged and step 2 skips the test: on a ticket, post `Escalation: QA at <H>: PR <url> merged as <merge commit>` with a last line `Blocked-from: in_review`. The planner closes it.

## Phase A step 3

On a ticket, post `Kickback: QA fail at <H> (PR <url>): not tested: <why>` and send it back.

On a ticket, require `review_go=H` from prep, or, on a direct QA ticket (its `route` is `qa`, or on an older ticket any value the planner set other than `review` or `review-only`), a `Handoff:` at `H` and `tier2_paths=0`. For a reviewed PR, read the reviewer's `For QA:` leads. For direct QA, check the route still fits before using even an earlier QA pass. If neither matches, or the diff needs review, post `Rereview: QA at <H>: <reason>`, set the ticket's `route` to `review` and release the claim.

On a ticket, the claim keeps review and QA apart and the `review_go=H` rule above applies.

**Direct QA check.** Read the full change, its callers, and the paths the agent notes at `G` call sensitive. The change must meet the `qa` rule in the `route` row of [maestro-create-ticket](../../maestro-create-ticket/SKILL.md); else it needs review.

## Phase A step 4

A latest `Answer:` to `Escalation: QA at <H>`, or one after a `Retest: planner at <H>` that drops an item, binds later steps. Mark each check it waives `waived: <answer comment id>`. If what it says is now there is still missing, escalate once more and say so. Escalate a settled issue at `H` only if an `outside step:` is undone again.

## Phase B step 2

Plan only to prove each criterion in `R` through the changed path and run main’s project checks. For docs, inspect the changed artifact directly. For a screen, inspect the result and try its changed interaction at the affected sizes. For a CLI or API, invoke the changed command or endpoint. Record that proof. Skip unrelated journeys, exploratory passes and extra tier angles. If a new risk appears, return the ticket to review as in Phase A.

## Phase E step 1

For direct QA, fail a broken requested outcome, a required check that fails in `R` but not on `G`, or a regression that prevents use of the changed path. Escalate a missing prerequisite as in Phase D. Record small defects that leave the requested behavior working under `New tickets:` and pass. If the defect shows wider or lasting harm, return it to review as in Phase A.

## Phase F steps 1 to 4

1. Before each attempt, check your claim and ticket as **Claims** says. Stop and report a lost claim or a ticket that left `in_review`. Set `SKILL_DIR` to this QA skill’s absolute path. Run [merge-reviewed.sh](../scripts/merge-reviewed.sh) with the PR, tested head, main branch from prep and base SHA from the pass. Follow the exit and the script's `action=` on stderr. Never try another merge method, squash, rebase, force-push or use `--no-verify`.

   ```bash
   M=$("$SKILL_DIR/scripts/merge-reviewed.sh" <n> "$H" "$main" "$G")
   ```

2. **Exit 3.** Fetch main, set `G` to its new SHA and retest. Do this twice at most. On a third move or if you can't get the base, skip the merge, clean up as in step 5 and stop. Merge `G` into the worktree if needed. Rerun Phase D step 5 and each criterion or critical flow the new commits reach. For direct QA, recheck the route and changed path. Return to review as in Phase A if needed. A conflict, red check or failed outcome means a QA fail per Phase E step 4. On success post a fresh pass naming `G` and repeat step 1.
3. **Exit 0 or 4.** On 4, repeat the checks and affected tests from step 2 in a detached worktree at the printed merge commit `M`. If they fail or can't run, escalate with `merge <M>: <reason>` as below and stop. On 0 or a passing retest, move the ticket to `done` with `Merged: <M> (QA pass at <H>)`, or `Merged: <M> (review GO at <H>)` for a spec PR.
4. **Other exits.** Follow the table. Finish every path with step 5. To escalate, post `Escalation: QA at <H>: <reason>` with a last line `Blocked-from: in_review` and reply `test: blocked`. To wait, keep the pass and ticket in `in_review` and reply `Next: maestro-qa-lead <id> after <UTC time, as 2026-11-25T16:20Z>`.

| Exit | Action | Do |
|---|---|---|
| 1 | `rereview` | Post the `Rereview:` for a moved head per Phase E step 3. |
| 1 | `escalate-merged` | Follow Phase A step 2 for an already merged PR. |
| 1 | `refuse` | Follow Phase A step 3 for a PR you can't test. |
| 2 | | Correct the call. |
| 5 | `red` | Take the first matching row below for the red checks. |
| 5 | `wait` | Wait 15 minutes. If GitHub shows over 2 hours pending, escalate as for a second refusal with `outside step: required checks <names> never finished`. |
| 5 | `retry` | Repeat step 1 once. On a second refusal, escalate with `merge: <the reason>`. Lead with `auto-merge off: false` if present. Add `outside step: <repo setting that stopped it>: repo owner: owner's call`. |
| 6 | | Repeat step 1 once to reread the PR. On a second 6, escalate with `merge: <the reason>`. |
| 8 | | `Merged by` assigns the merge outside QA. Keep the pass in `in_review`, report the handoff and skip to step 5. Never try another merge. |
| 9 | | Settings error. Merge nothing. Report the error and escalate for a settings fix. |
| 10 | | Stop. Keep the pass in `in_review` and reply `test: blocked`. Report the conflict and ask the caller to unset or fix `GH_REPO`. Never merge by hand. |
| 7 | | Make the same checks and merge by hand per **Off GitHub** in **maestro-working-principles**. |

| Red checks | Do |
|---|---|
| Main's latest run also fails, or main has no run, still points to `G` and failed the same way in Phase D step 5 | Wait 30 minutes. Unless an open ticket covers it, post `New tickets: urgent: required check <names> red on <main>` on the ticket and add `Next: maestro-planner follow-ups <id>`. Once the pass is over a day old, escalate with `merge: required check <names> red on <main>` instead. |
| GitHub can rerun the first attempt at `H` | Rerun its failed jobs once and wait 15 minutes. |
| Any earlier `Kickback: QA fail` named the same check and you haven't posted `required check <names> red again` at `H` | Escalate with `required check <names> red again`. |
| Otherwise | Send it back with `Kickback: QA fail at <H> (PR <url>), tier <n>, on <main> at <G>: required check <names> red: read its failed log, merge <main>, and push a new commit (an empty one if the merge brings nothing) so CI runs fresh`. |

### Merge states

Phase A checks the ticket's review basis. The script checks Git and the PR. With no ticket, only a person or the chief of staff runs [merge-gate.sh](../scripts/merge-gate.sh). Follow its result. Exit 1 names the missing verdict (`review` or `qa`) or says `stop`.

| State | Condition | Next state or exit |
|---|---|---|
| Start | Wrong argument count or invalid PR, head, base name (empty) or tested SHA | 2, correct the call |
| Start | Off GitHub or missing gh | 7, manual checks |
| Start | Arguments and host check pass | Read PR |
| Read PR | gh fails | 6, reread |
| Read PR | Head, target branch, open state or fork status differs | 1, stop |
| Read PR | Open PR matches QA | Read remote base |
| Read remote base | Git cannot read origin | 6, reread |
| Read remote base | Base disappeared, history diverged, comparison failed or changed paths overlap | 3, recheck base |
| Read remote base | Base equals G or advanced with disjoint changes | Attempt merge at H |
| Attempt merge | gh reports success or failure | Reread PR in either case |
| Reread PR | gh fails | 6, state unknown |
| Reread PR | Head, target or fork differs, or PR closed without merging | 1, stop |
| Reread PR | Still open and matches QA | Try to disable auto-merge, reread its setting and read required checks |
| Read checks | Failed or cancelled checks, pending checks, or no usable check result | 5, report refusal and auto-merge status. Report red and pending check names when available. Follow step 4 above |
| Reread PR | Merged at H on the expected branch | Read merge commit M |
| Read merge commit | Missing or invalid SHA | 6, state unknown |
| Read merge commit | Valid SHA | Print M and fetch its first parent |
| Read parent | Fetch or parent lookup fails | 6, merged but parent unknown |
| Read parent | First parent differs from G, even if base matched before the attempt | 4, test M |
| Read parent | First parent equals G | 0, done |

```mermaid
stateDiagram-v2
    [*] --> Start
    Start --> Usage: invalid arguments (2)
    Start --> Manual: off GitHub (7)
    Start --> ReadPR: valid call
    ReadPR --> Unknown: unreadable (6)
    ReadPR --> Stop: changed (1)
    ReadPR --> ReadBase: open and matches QA
    ReadBase --> Unknown: remote read failed (6)
    ReadBase --> Recheck: gone, incomparable or overlap (3)
    ReadBase --> Attempt: unchanged or disjoint
    Attempt --> Reread: merge at H returned
    Reread --> Unknown: unreadable (6)
    Reread --> Stop: changed (1)
    Reread --> DisableAuto: still open at H
    DisableAuto --> ReadChecks: attempted
    ReadChecks --> Refused: report checks and auto-merge (5)
    Reread --> ReadCommit: merged and matches QA
    ReadCommit --> Unknown: missing SHA (6)
    ReadCommit --> ReadParent: print M
    ReadParent --> Unknown: unreadable (6)
    ReadParent --> Retest: first parent differs from G (4)
    ReadParent --> Done: first parent equals G (0)
```
