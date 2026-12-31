---
name: maestro-create-edit-skill
description: "Create, edit, rename or retire a skill so Claude Code and Codex both find it and a person can keep it up. Use for /maestro-create-edit-skill, 'add a skill', 'write a SKILL.md', 'this skill never triggers', 'this skill triggers too often', or when you change a skill's description. Not for using a skill, or for code and docs that are not skills."
argument-hint: "[what the skill should do, or its name]"
---

# Create or edit a skill

[Never add AI attribution](../maestro-working-principles/SKILL.md#no-ai-attribution), even when a tool adds it by default. Apply [project settings](../maestro-working-principles/SKILL.md#project-settings) to project work.

A skill is a folder with a `SKILL.md`. A harness reads only `name` and `description` until a task matches, then loads the body. You hand back a skill that triggers when it should, and you never edit a `maestro-*` folder: those are copies of Maestro's, and the next copy replaces your change.

## Phase A: Decide

1. List `.claude/skills/`, `.agents/skills/` and any folder the agent notes name for skills, and read each `description`.
2. Pick one: an existing skill covers it, so **edit** that one; the agent already does this well, so **stop** and say so; else **create** one.
3. Give the reason in one sentence before you write: "No skill covers commit style, so I'm creating `commit-style`."
4. Name it in lowercase letters, digits and single hyphens, 64 characters at most, never with the `maestro-` prefix. To change a Maestro skill, work in the Maestro repo.

## Phase B: Write the frontmatter

1. Set `name` to the folder name.
2. Write `description` on one line, in double quotes, 1024 characters at most: what it does, verb first; when to use it (the slash command, two or three phrases a user says, the moment it applies); then `Not for ...`.
3. If the skill takes arguments, add `argument-hint: "<args>"`. Let people and agents load it. Name any steps outside the session's scope in the body.

## Phase C: Write the body

1. Open with one or two sentences: the job, what it hands back, and the one thing it never does.
2. Use `## Phase A: <verb>` headings for work in stages, or one numbered list. One imperative action per step. Use a table for choices. Say what to do. Give a shell command only when its exact flags keep work safe or it calls a script Maestro ships.
3. Give each rule one home. Point to **maestro-working-principles** for session rules, **maestro-create-ticket** ([SKILL.md](../maestro-create-ticket/SKILL.md)) for ticket shape, and **maestro-chief-of-staff** ([SKILL.md](../maestro-chief-of-staff/SKILL.md)) for owner calls. Link only within the skill, to sibling skills, or to files in the repo that uses them.
4. Name the action, not the tool: "edit the file", not "use the Edit tool". Give a fallback for a feature one harness lacks, such as subagents or hooks.
5. Keep `SKILL.md` under 60 lines. **maestro-code-review** ([SKILL.md](../maestro-code-review/SKILL.md)) is the exception. Move long detail to `references/<file>.md` and say when to read it. Check every link resolves.
6. Put scripts in `scripts/`, in plain Bash with no agent APIs.
7. End with a bold `**Reply:**` line naming the parts of the answer in order. Put a long report shape in a fenced block above it.
8. Write in plain words per the **maestro-technical-writing** skill ([SKILL.md](../maestro-technical-writing/SKILL.md)).

## Phase D: Place it

1. Read the agent notes. If they say where skills live, place it there, follow them for the steps below, and skip step 2.
2. Else put the one copy in `.agents/skills/<name>/` (Codex) and link `.claude/skills/<name>` (Claude Code) to it with a relative symlink, so there is nothing to keep in step. Check Claude Code reads the skill through the link.
3. To rename or retire, remove the old folders and links, search the repo for the old name, and fix every hit.

## Phase E: Test it

1. Run each script you added or changed on a real input, and read its output.
2. Trial it in a fresh, non-interactive session of each harness: one prompt that should load the skill, one nearby prompt that shouldn't. It passes when it loads on the first, stays out of the second, and the agent follows the steps without help. For a command, run `/<name>` once instead.
3. If it never loads, sharpen the description's trigger phrases. If it loads too often, add to `Not for ...`. Trial it again.
4. Put both prompts and their results in the PR body or commit message.

**Reply:** the decision and its reason, the folders and links written or removed, and the two trial prompts with what happened.
