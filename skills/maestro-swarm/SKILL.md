---
name: maestro-swarm
description: "Run N parallel workers on slices inside one task, on a batch of Maestro tickets or on rival approaches to one problem, rerun every proof they return, and write one report. Use for /maestro-swarm, 'swarm this', 'fan this out', 'race these approaches', a task whose slices need their own branches, or a batch of tickets to run at once. Not for a one-file change, a quick lookup or parts that write the same file."
argument-hint: "<task> [--n 3] [--race] [--slices a,b,c]"
---

# Swarm

You split the work, launch the workers, check what they return, and write one report. You never do a worker's share, and you never merge, push or delete a worker's branch. Follow the **maestro-working-principles** skill.

## Phase A: Frame

1. State what done looks like and what the swarm hands back.
2. Pick the shape:

   | Shape | Rule |
   |---|---|
   | Slices: separate parts of one job | No two slices write the same file. Two paths clash if they match or one sits inside the other. Merge clashing slices or run them one after the other. |
   | Race (`--race`): one task, rival approaches | Before any worker starts, name each approach and the benchmark, output or rule that picks the winner. |

3. Set N: 3 by default, 8 at most. Say the cost before you start: workers times the expected session size.
4. If the slices are Maestro tickets, give each worker one ticket id whose role is `engineer` or unset; a `Design:` scout is the designer's. It claims the ticket on the ticket board, as the **maestro-working-principles** skill says.
5. Told to build every unblocked row of a build plan doc, run [plan-ready.sh](../maestro-software-engineer/scripts/plan-ready.sh) on the doc before you read the plan or any PR. If it prints `none` or exits 3, launch nothing and reply with that one line. Else each `ready` row is one slice.
6. If the slices are rows of a plan with no ticket each, claim each row before you brief its worker, as [Plan rows](#plan-rows) says. Drop a row that is held and name it under `Left to do`.

## Phase B: Launch

1. Write each brief to stand alone. Workers share no chat, scratch file or branch. Each brief names:
   - the goal and its one slice or approach
   - the files it owns and the files it must not touch
   - its own worktree and branch: for a ticket, a worktree of its own on branch `maestro/<ticket-id>`, so QA and review find its PR; else `maestro/swarm-<tag>-<k>`, cut from one base sha, with `<tag>` a short slug and 4 random letters, so no other swarm or earlier run has the branch
   - done criteria and the proof to return: command, exit code, paths
   - that every run uses sandboxed data through [sandbox-guard.sh](../maestro-working-principles/scripts/sandbox-guard.sh), never production's, as **maestro-working-principles** says
   - with no ticket, a `Not handled:` list of the cases it should leave, or `Not handled: none`; pass the same list in the prompt that starts its review and QA, since they never take one from the PR
   - the reply shape: `done`, `partial` or `blocked`; branch and sha; files; proof; open questions
2. Launch them all in one message: use parallel subagents, each at the effort **Model and effort** in **maestro-working-principles** sets. Use the harness's worktree isolation only for slices that aren't tickets, since it names its own branch. If one drops out, go on with N-1 and say so.
3. Find each worker's worktree path from the launch or Git's worktree list.

## Phase C: Check

1. When a worker ends, even on timeout or an early stop, use [server.sh](../maestro-working-principles/scripts/server.sh) from its worktree to stop all servers there. A shared harness can outlive the worker. Do this while the worktree still belongs to that worker alone. For a ticket, skip the stop if the worker no longer holds its claim. Then release any claim it still holds as **Claims** says. Release the row claim of a worker that returns no PR. If a worker returns no sha or no proof, relaunch it once unless its ticket is `blocked`. After a second miss, record a gap. A gap is not a pass.
2. Rerun each worker's proof in your own detached worktree in a fresh temp folder outside the repo. Record the path and check its head matches the worker's SHA. Follow the **maestro-working-principles** shell rule. Remove the worktree and folder when done. Mark a claim you can't reproduce `unverified`.
3. Look across workers for files more than one changed, duplicate work, and claims that contradict each other.
4. For a race, score every finished entry by the chosen measure under the same conditions and record the numbers.

## Plan rows

Two sessions must never build the same plan row. [scripts/claim.sh](scripts/claim.sh) makes a claim on `origin` that only one session can win, with or without a ticket board:

- `claim.sh claim <row> --plan <path>` prints `claimed <row> in <plan>` and exits 0, or prints `held <row> by <holder> since <time> in <plan>` and exits 1. Skip a held row. `<row>` is the row's id in lower case, such as `b5`, matching `^[a-z0-9][a-z0-9._-]*$`; anything else, or a `<path>` that is no file, exits 2.
- A claim is keyed by the plan's path inside the repo plus the row, so row `b5` of one plan never blocks `b5` of another. Pass the plan file the brief names, from any folder or worktree.
- `claim.sh release <row> --plan <path>` deletes your claim and prints `released <row> in <plan>`, or `free <row> in <plan>` if none exists. Another holder's claim stays: it prints `held` and exits 1.
- `claim.sh list` prints a `held` line for each claim, `none` if none exist, and marks one older than 24 hours `stale` with the release a person or the planner may run. Nothing deletes a claim on its own.
- `--holder <role/hex>` names the holder; it defaults to what [holder.sh](../maestro-working-principles/scripts/holder.sh) prints in your worktree, so a ticket claim and a row claim share one holder. Exit 3 means git or `origin` failed.

Claim each row before you build it, and keep the claim while its PR is open. Release it when you stop without a PR. The session that merges or closes the row's PR releases it with `--plan` and `--holder` set to what `list` shows.

## Phase D: Report

```
Swarm: <task> (<slices | race | tickets>, n=<N>, base <sha>)
| # | slice / approach / ticket | status | branch @ sha | proof | verified |
Findings: <merged, deduplicated, each with its source worker>
Race: <measure>: <scores>; winner <k>, because <reason>
Conflicts: <files, workers>, or none
Merge order: <k, k, ...>, or "none: pick the winner"
Left to do: <gaps, blocked workers and their questions>
Can delete: <branches the user may remove, never a ticket's>
```

**Reply:** the report above, filled in, with no raw worker output.
