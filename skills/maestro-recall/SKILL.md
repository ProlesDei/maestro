---
name: maestro-recall
description: "Rebuild your recent context on a topic from chat history, tickets, git and PRs, check it against the repo as it is now, and return a short brief. Use for /maestro-recall, 'recall my work on X', 'catch me up on X' or 'where did I leave off'."
argument-hint: "<topic> [--since <days>]"
---

# Recall

You hand back a brief of where a topic stands now. Read only: change nothing, write no ticket, save no memory. Follow the **maestro-working-principles** skill.

## Phase A: Set the scope

1. Set the window: the last 7 days, or the number `--since` gives.
2. Search the current repo only. Never read another project's history unless asked. Note its identity: the remote URL and the `Project` id from [project settings](../maestro-working-principles/SKILL.md#project-settings), if set.
3. List the search words: the topic, ticket ids, branch names, file names, people.

## Phase B: Search, newest first

Check the repository before you read any exchange or ticket body. Two repos can share one Claude folder, search tool or ticket board. Read a hit's metadata first: a session's recorded `cwd` and remote URL, or a ticket's repo or project field. A hit is this repo's when that names this repo's remote or `Project` id, the session ran in this checkout or one of its worktrees, or the board holds only this repo's tickets. Skip a hit that names another repo or project, or that you can't tie to this one.

1. **Chat history.** Search the harness's session logs, newest file first. Read only the matching exchanges, never whole transcripts. Skip the current session.
   - Claude Code: `~/.claude/projects/<cwd with each character but a letter or digit as ->/*.jsonl`, plus that project's `memory/` folder, unless a session in it belongs to another repo.
   - Codex: `~/.codex/sessions/`. If `codex` or that folder is missing, skip this source and say why under `Sources:`.
2. **Tickets.** List this repo's tickets on the ticket board, filtering by repo or project where the board can. Read each match's body, whole comment trail and history.
3. **Git.** Search commits across all refs in the time window, scoped to the paths that match. Check local and remote branches and linked worktrees.
4. **PRs.** Search PRs for the topic.
5. **Decisions.** The repo's decision log or ADR folder, if it has one.

## Phase C: Check before you trust

1. Chat history and memory say what was true then. For each fact you will repeat, check that the file, flag, branch or ticket still exists and still says that.
2. When two sources disagree, the newer one wins. Cite both and mark the fact `changed`.
3. Put a claim with no source you can open under Unverified, not Decided.

## Phase D: Write the brief

Keep it under 30 lines. Never paste transcripts. If you find a secret, name the file that held it, never the value.

```
Recall: <topic> (as of <date>, window <n>d)
Where it stands: <2 to 4 sentences>
Decided:      - <decision>: <source>
In flight:    - <branch / ticket / PR>: <state, sha, who holds it>
Open:         - <question>: <who can answer>
Unverified:   - <claim>: <why it couldn't be checked>
Next step:    <the one thing to do first>
Sources:      <paths, ticket ids, shas, session files>
```

**Reply:** the brief above, filled in, and nothing else.
