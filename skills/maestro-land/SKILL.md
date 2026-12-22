---
name: maestro-land
description: "Take a PR with no ticket to a head that review and QA both passed: self-review, repo checks, fresh-session review then QA on one head, a posted verdict for each, and the round cap. Never merges. Use for /maestro-land, 'land PR 12', 'land this branch', 'build and land <goal>', or a brief with no ticket that says to take the work through review and QA. Not for a ticket on the board, reviewing or testing a PR yourself, or merging."
argument-hint: "<PR number | branch | goal>"
---

# Land a PR

For an [external install](../maestro-working-principles/SKILL.md#external-workflow), skip the default workflow below. Return the MR or PR for human review. Skip verdicts and the merge gate.

[Never add AI attribution](../maestro-working-principles/SKILL.md#no-ai-attribution), even when a tool adds it by default.

Drive one PR with no ticket through review and QA on one head. You never merge: a person or the chief of staff does, with [merge-gate.sh](../maestro-qa-lead/scripts/merge-gate.sh). Follow **maestro-working-principles**.

## Phase A: Get a PR

1. A PR or branch: use its PR. A branch with none, or a goal: build it as **maestro-software-engineer** ([SKILL.md](../maestro-software-engineer/SKILL.md)) says, with no ticket, and open the PR.
2. A `maestro/<id>` branch whose ticket is on the board isn't yours: reply `Next: maestro-code-review <id>`.
3. Keep the brief's `Not handled:` list, or `Not handled: none`, and pass it to every review and QA run: they take it only from their prompt.

## Phase B: Check

1. Self-review the diff as [Phase D](../maestro-software-engineer/SKILL.md#phase-d-review-your-diff) of **maestro-software-engineer** says, rating findings as [passes.md](../maestro-code-review/references/passes.md#rate-each-finding) does. Fix each blocker.
2. Run the repo's checks through [gate.sh](../maestro-working-principles/scripts/gate.sh) and [sandbox-guard.sh](../maestro-working-principles/scripts/sandbox-guard.sh) until each exits 0. `gate: no-slot` (exit 75) is not a verdict: rerun the same gate as **maestro-working-principles** says. Push. The pushed sha is `H`.

## Phase C: Review, then QA, on `H`

Launchers can [check for conflicts](../maestro-code-review/SKILL.md#optional-conflict-check-for-launchers) before starting the review session. This step is optional.

1. Ask a fresh session or subagent that sees none of your notes to load [maestro-code-review](../maestro-code-review/SKILL.md) for `<PR>`.
2. Each verdict, review's and QA's, goes on the PR before your next commit, posted with [post-verdict.sh](../maestro-working-principles/scripts/post-verdict.sh). Post any a run handed back unposted.
3. **Kickback**: fix or answer each blocker as Phase D step 4 of **maestro-software-engineer** says, rerun Phase B, and go back to step 1. Review caps the loop: `round_cap` Kickbacks, or two on one criterion or function, then a round-cap `Escalation:` from [review-prep.sh](../maestro-code-review/scripts/review-prep.sh); after it, review checks only the blockers still standing and posts `Rereview:`.
4. **GO at `H`**: run QA the same way in another fresh session, at `H`, from [maestro-qa-lead's SKILL.md](../maestro-qa-lead/SKILL.md) for `<PR>`, when the [build rules](../maestro-working-principles/references/build.md#pull-requests) allow: after the GO, or alongside review on the final round or with the agent notes' `Parallel QA: yes`.
5. **QA fail**: fix it as step 3 says and go back to step 1; a new head needs review first. If every failed item needs only the PR body, fix the body, push nothing to the PR's branch, and rerun only QA at `H` (review's GO stands).
6. **Escalation**, review's or QA's: stop. A rerun with `--approved` or `--drop` from the ruling starts at step 1; a ruling to re-plan goes on the PR first as a comment opening `Answer: re-plan: <why>`, so the next review is full.
7. Stop once review's GO (or `Rereview: pass`) and QA's pass both name `H`.

Take rounds used and `rounds_left` from the PR's latest review line in `maestro/stats.jsonl` under the git common directory, which review writes with [stat.sh](../maestro-working-principles/scripts/stat.sh).

```text
Land: <PR url> at <H>
Review: GO | NO-GO | ESCALATE, comment <id>
QA: pass | fail | blocked | not run, comment <id>
Rounds: <used>, rounds_left <n>
Next: merge-gate.sh <n> by a person or the chief of staff | maestro-chief-of-staff <the escalation's question> | none
```

**Reply:** the block above, each check's exit code, and what's left open.

Whoever merges includes the merge script’s optional `Post-release check:` result in the report to the owner. On failure, leave the merge in place.
