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

1. Read the PR's head and the ticket again. If you lost the claim, stop and report it as **Claims** says. If the ticket left `in_review`, stop and say so in the reply. If the head isn't `H`, merge nothing and post the `Rereview:` as Phase E step 3 says.
2. Fetch. If main moved past the `G` your pass names but its new commits touch none of the PR's files, go to step 3: the script merges and returns exit 4, and you test `M`. Else, if the main branch isn't at that `G`, set `G` to its new sha, merge it into the worktree if it isn't in yet, and rerun Phase D step 5 and each criterion or critical flow main's new commits reach, twice at most. For direct QA, recheck the route and the changed path on the new merge before merging. If it now needs review, return it as in Phase A. If an outcome fails, post a QA fail. A conflict or a red check is now a fail: post it as Phase E step 4 says, then do step 5 below and stop. After a successful retest, post a new Phase E pass naming the tested `G`. On a third move, merge nothing and say so. Clean up as in step 5.
3. Check your claim again as **Claims** says. Set `SKILL_DIR` to this QA skill’s absolute path. Pass the PR, `H`, the main branch from QA prep and the `G` your pass names. The script checks the PR and remote main before merging, then checks the merge commit's first parent against `G`. On exit 4, rerun Phase D step 5 and each criterion or critical flow main's new commits reach, in a detached worktree at the printed merge commit `M`. If it fails or you can't test it, escalate as in step 4. Once the script or that test passes, move the ticket to `done` with the note `Merged: <M> (QA pass at <H>)`, or `Merged: <M> (review GO at <H>)` for a spec PR. Never squash, rebase, force-push or `--no-verify`.
   ```bash
   M=$("$SKILL_DIR/scripts/merge-reviewed.sh" <n> "$H" "$main" "$G")
   ```
4. Each other exit names its reason on stderr. Exit 7: make the same checks and the same merge by hand, as **Off GitHub** in **maestro-working-principles** says. Exit 3, main moved and touched the PR's files: return to step 2 within its retry limit. Exit 1, the PR changed: if it now shows merged, escalate as Phase A step 2 says for a merged PR; if its head is no longer `H`, do as step 1 says; if it closed or its base changed, do as Phase A step 3 says. For an untested merge from step 3 that fails or can't be tested, post `Escalation: QA at <H>: merge <M>: <reason>` with a last line `Blocked-from: in_review`, do step 5 and reply `test: blocked`. Exit 6, gh or git couldn't read the state: reread the PR and go on as step 1 says, or as Phase A step 2 says if it shows merged; after a second exit 6, post `Escalation: QA at <H>: merge: <the reason>` with a last line `Blocked-from: in_review`, do step 5 and reply `test: blocked`. Exit 5 with `required checks red: <names>`: a PR's check run, and any rerun of it, tests `H` merged with main as main stood when it ran; only a new push makes a fresh one. Take the first that fits. (1) Main's latest run of those checks is red too, or main has no run of them, is still at `G`, and Phase D step 5 found them red the same way there: keep your pass, leave the ticket in `in_review`, post `New tickets: urgent: required check <names> red on <main>` on the ticket unless an open ticket covers it, do step 5 and reply `Next: maestro-qa-lead <id> after <UTC time 30 minutes from now, as 2026-11-25T16:20Z>`, plus `Next: maestro-planner follow-ups <id>` on the run that posted the note; once the pass is over a day old, escalate as `Escalation: QA at <H>: merge: required check <names> red on <main>` with a last line `Blocked-from: in_review` instead. (2) GitHub shows the failed run at `H` on its first attempt and can rerun it: rerun its failed jobs once, keep your pass, do step 5 and reply `Next: maestro-qa-lead <id> after <UTC time 15 minutes from now, as 2026-11-25T16:20Z>`. (3) An earlier `Kickback: QA fail`, at any sha, `H` included, named the same check and you haven't posted `required check <names> red again` at `H`: post `Escalation: QA at <H>: required check <names> red again` with a last line `Blocked-from: in_review`, do step 5 and reply `test: blocked`. (4) Else post `Kickback: QA fail at <H> (PR <url>), tier <n>, on <main> at <G>: required check <names> red: read its failed log, merge <main>, and push a new commit (an empty one if the merge brings nothing) so CI runs fresh`, send the ticket back and do step 5; the engineer fixes it, not the owner. Exit 5 with only `required checks pending: <names>`: CI hasn't finished on `H`, so keep your pass, leave the ticket in `in_review`, do step 5 and reply `Next: maestro-qa-lead <id> after <UTC time 15 minutes from now, as 2026-11-25T16:20Z>`; the next run reuses the pass as Phase A step 4 says. Once those checks have been pending over 2 hours (GitHub shows when the run started), treat it as a second exit 5 below, with `outside step: required checks <names> never finished`. Any other exit 5, not merged: run step 3 once more, since a dropped connection looks the same; on a second exit 5 (gh refused, only queued it or turned on auto-merge; the script turns auto-merge off so GitHub never merges a later push no one tested): skip the move to `done` and post `Escalation: QA at <H>: merge: <the reason>`, saying first if it printed `auto-merge off: false`, with `outside step: <the repo setting that stopped it, such as a merge queue, required checks or the up-to-date rule>: repo owner: owner's call` and a last line `Blocked-from: in_review`, then go to step 5; the reply opens `test: blocked`. Never try another merge method.

### Merge states

Ticketed QA calls [merge-reviewed.sh](../scripts/merge-reviewed.sh) with the head `H` and base commit `G` it tested. QA checks the review basis, claim and ticket state before the call. The script reads Git and the PR, including required checks after a refused merge. It does not read verdict comments. With no ticket, QA leaves the PR for a person or the chief of staff to run [merge-gate.sh](../scripts/merge-gate.sh). That separate entry point checks trusted review and QA verdicts at the current head (review alone for a spec) and later stop notes before it attempts a head-matched merge.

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
