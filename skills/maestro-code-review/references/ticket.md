# On a ticket

Read each section on a ticket, where [SKILL.md](../SKILL.md) points to it. A review with no ticket skips this file.

## Phase A step 1

On a ticket, an `Answer:` on the ticket board posted after review's latest verdict or `Escalation:` that drops findings counts as `--drop`; cite its comment id.

## Phase A step 4

Refuse, with the reason and writing nothing, if the ticket on the ticket board shows a live claim (name the holder) or, outside report-only, isn't in `in_review`: both clear without you. Else, outside report-only, on a ticket, claim it so the board shows your run; a claim that fails, or a ticket that moved first, is the same refusal. Every way out lets the ticket go, by a move that releases it or, with no move, by a release. Follow **Claims** in **maestro-working-principles** if you lose the claim.

## Phase A step 5

Before reusing a verdict, check the latest ruling on a legacy `Escalation: review at <H>`. Treat the caller's ruling or a trusted `Answer:` as `--approved <H>` only if it explicitly says yes to that escalation. On `Answer: no` or a ruling that leaves a finding standing, skip the GO shortcut and carry the blocker to Phase F, even if the prompt includes the flag. Never resume GO on a missing, unclear or conflicting ruling.

On a ticket, if the latest review verdict (`Review:`, or review's `Kickback:` or `Rereview:`) is at `H` and newer than the latest `Handoff:`, it stands unless a ruling resumes review at `H` or the prompt or a later `Answer:` (step 1) drops findings. If it stands, clean up as Phase G step 5 says and reply with that verdict's first line; if a `Rereview: QA at <H>` came after it, first post it again on the PR and the ticket as Phase G step 2 says, since QA couldn't read it.

If the latest `Handoff:` names a head other than the PR's, give NO-GO and ask for a fresh handoff at the PR head.

## Phase B step 1

Read the ticket: each acceptance criterion word for word, `areas`, the latest `Handoff:` note, review's latest `Kickback:` and the latest `Kickback: QA fail`, whole, and the first line of every other comment.

## Phase F

If the latest comment is an `Answer:` to your other `Escalation: review at <H>`, give GO or NO-GO. An answer that says no or leaves a finding standing is a blocker.

## Phase G step 1

On a ticket, read it again: if its claim is no longer yours, stop and report it as **Claims** says. If it left `in_review`, refuse as in Phase A step 4.

## Phase G step 2

On a ticket, add the same note to the ticket and make its move: a GO or `Rereview: pass` moves nothing, a Kickback or a `Rereview:` with blockers sends the ticket back to `in_progress`, an Escalation blocks it, and both let it go. On a failed move, try it again.
