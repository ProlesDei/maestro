# Install Maestro

Maestro adds 18 `maestro-*` skills to your repo for Claude Code and Codex: a planner that turns a goal into tickets, engineers that take a ticket to a PR, a reviewer, and QA that tests the PR in your running app. One script installs them into `.maestro/` and links them for both tools. The install adds about 80 files to your repo. If your repo can't take them, [install for yourself only](#install-for-yourself-only). Sessions run with full permissions. By default, QA merges to your base branch with your `gh` account.

```mermaid
flowchart LR
  G[Your goal] --> P[maestro-planner] --> T[Tickets]
  T --> E[maestro-software-engineer] --> PR[PR]
  PR --> R[maestro-code-review] --> Q[maestro-qa-lead] --> M[Merged]
```

`.maestro/` is the only copy. `.claude/skills/` and `.agents/skills/` hold symlinks into it. Your own files in `.maestro/`, such as mobile.dev Maestro flows, stay yours (if your mobile.dev config picks up flows from every subfolder, leave out `skills/`: its YAML files aren't flows):

```
your-repo/
├── .maestro/
│   ├── install.sh               # update and uninstall from here
│   ├── manifest                 # every path Maestro placed, with its hash
│   ├── VERSION                  # Maestro commit installed
│   ├── .gitattributes           # keeps line endings as shipped
│   └── skills/maestro-*/        # SKILL.md, references/, scripts/
├── .claude/skills/maestro-*  -> ../../.maestro/skills/maestro-*   (Claude Code)
└── .agents/skills/maestro-*  -> ../../.maestro/skills/maestro-*   (Codex)
```

If your team owns tickets and merges, use [external workflow](#external-workflow) instead of the GitHub and board setup below.

## What you need

| Need | For |
|---|---|
| Bash 4.4+ (macOS ships 3.2: `brew install bash`), Git 2.38+, jq 1.5+ | the skills' scripts |
| `gh`, signed in to an account that can push, comment on PRs and merge | engineers open PRs; review and QA comment; QA merges |
| A GitHub `origin`; PRs from branches in the same repo into its default branch, or the base branch your agent notes declare; branch rules that allow a merge commit without a merge queue | review and QA refuse anything else |
| Branch rules that don't require an approving review or an up-to-date branch | verdicts are PR comments, and every session posts as one account |
| Required status checks green on the PR's head before QA merges | QA merges without admin rights, so a red check stops the merge |
| Node 18+ and `playwright-cli` with Playwright's Chromium | checking anything a user sees |
| A ticket board the agents can reach | planning, claiming and tracking work |
| Linux, macOS or WSL (Windows needs WSL for the symlinks), and git's `core.symlinks` not set to false | the install, and the links in every worktree |

**Not on GitHub?** On GitLab or another forge, or without `gh`, each script that needs GitHub exits 7 with one line, `<script>: not on GitHub: <why>; do this step by hand`. The agents then do that step with your forge's own tool and post the same verdict lines.

**The board** can be GitHub Issues, Beads, Linear or any tracker the agents can read and write. It needs these statuses: `backlog`, `todo`, `in_progress`, `in_review`, `blocked`, `done`, `cancelled`. It also needs ordered notes on each ticket, a claim only one agent can hold at a time, and these fields: deps, areas, priority, goal and a parked reason for `backlog`, plus type (`ship` or `scout`), tier and route (`review` or `qa`), which the planner sets. GitHub Issues and Linear have no claim only one agent can hold, and every session posts as one account, so your agent notes must name one: a dispatcher that hands each ticket to one session, say, or a claim tool. A board kept in the repo's tracked files can't hold a claim across worktrees. [maestro-create-ticket](skills/maestro-create-ticket/SKILL.md) sets the ticket's shape; [maestro-working-principles](skills/maestro-working-principles/SKILL.md) sets claims and notes.

**Running the sessions** is yours: a dispatcher, a scheduler or a person. Apart from `maestro-swarm` for its own workers, Maestro's skills never start a session or free another's claim. Your outer layer:

- frees a claim once the session that held it ended, and at once a claim on a `blocked` ticket whose latest comment is an `Escalation:`, unless a `planner/` holder holds it;
- runs each `Next:` line a reply gives, as written, as a new session's first message (`/<line>` in Claude Code, `$<line>` in Codex), since some carry flags such as `--approved <H>` (`after <time>` gives a UTC time such as `2026-11-25T16:20Z`: start it no sooner, without that part); a `maestro-chief-of-staff <id>` line runs naming each card still waiting on the owner, as the `blocked` row says;
- runs one `maestro-chief-of-staff` at a time: ids and `up:` lines that come up while one runs wait, then go to the next run together, naming each card still waiting, so one cause gets one card;
- sends a reply's `up:` lines together, with the call that gave them, to one `maestro-chief-of-staff` run, starting one once none is going and naming each card still waiting, then again with each next run, starting one for them as soon as no card waits on the owner, until a card, a `joins` line or a Send line carries that call, and each `Send:` line of a chief-of-staff run you started to whom it names;
- shows each owner's card to the owner. When the owner picks an option, runs its decision for each id on the card's `Tickets` (the relayed decision as `maestro-planner rule <id>: <answer>` if no option fits). For a plan that created no ticket, runs the picked option's plan call, or reruns the latest call for that goal with `; owner ruled: <answer>` added. A `joins <What>` reply adds its tickets and plan calls to that card: on the pick, the decision runs for each ticket, with its own picks added, and each plan call reruns with `; owner ruled: <answer>`. Drops a card once the owner's pick has run for it, or, for a card that lists tickets, once every one has left `blocked`;
- reruns a run after 15 minutes when it left its ticket's status and notes as they were, with no reply, no `Next:` line or `Next: none`, and the ticket is still unclaimed (a full disk, GitHub down, a stopped ruling), and tells the owner after 3 tries. A chief-of-staff run, a run whose reply has an `up:` line, and a planner job that only reads (a draft, Check, Board or Answer) never count: they change nothing by design or wait on the owner. Nor does a run with no ticket, such as a goal's plan;
- after each run ends, and every 15 minutes, starts from this table each unclaimed ticket that no run you started is still working on and no `Next:` line holds for later, such as one a `Next: none`, a ruling or a `Start now:` line leaves, unless its own last run left it as it was (the rule above applies):

| Ticket | Start |
|---|---|
| `todo` with every dep `done` and no area shared with a claimed ticket, or `in_progress` with no claim | `maestro-software-engineer <id>` on the model and effort its `tier` names, or `maestro-designer design <id>` for a `Design:` scout |
| `in_review` with route `qa`, or whose latest `Review: GO at` names the PR's head with no `Rereview:` after it | `maestro-qa-lead <id>` |
| any other `in_review` | `maestro-code-review <id>` |
| `blocked`, once per `Escalation:` (a run counts once a card, a `joins` line, a Send line or an Answer names the ticket), unless a card waiting on the owner names it | `maestro-chief-of-staff <id>`, naming each card still waiting on the owner, so one cause joins its card |

## Install

From anywhere inside your repo:

```bash
(src=$(mktemp -d) && trap 'rm -rf "$src"' EXIT && git clone -q --depth 1 https://github.com/ProlesDei/maestro.git "$src" && bash "$src/install.sh")
```

To pin a version, add `--ref <tag, branch or full 40-character sha>` after `install.sh`.

The script places only `maestro-*` skills, their links and its own files in `.maestro/`, and stages exactly those, even if `.gitignore` ignores `.claude/` or `.agents/`. It changes nothing and exits 1 if:
- a path it would place already exists and it didn't place it;
- `.maestro/`, `.claude/` or `.agents/` (or a `skills/` folder in them) is a symlink, except one `skills/` folder linked to the other;
- a file it placed has changed since the last install, or has staged changes;
- `.maestro/manifest` comes from a newer Maestro, or names a path outside `.maestro/`, `.claude/skills/maestro-*` and `.agents/skills/maestro-*`;
- git's `core.symlinks` is false, or a sparse checkout leaves out `.maestro/`, `.claude/` or `.agents/`;
- git is busy (`index.lock` exists).

If it fails or you stop it (Ctrl-C) partway, it puts every file back as it was.

In every repo where the owner merges, set `Merged by: outside` in `.maestro/project.conf`. Sessions must open PRs for the owner to merge instead of committing directly to the owner's branches. This includes both setup steps below.

1. Create the base branch first if it does not exist, and publish it to `origin`. Add your [agent notes](#tell-the-agents-about-your-project), the staged files and any `.maestro/project.conf` to it. If Git ignores your settings file, stage it with `git add -f .maestro/project.conf`.
2. If the base differs from the default branch, publish identical agent notes and `.maestro/project.conf` on the default branch, with the `Base branch:` line in them. Maestro reads that line there to find the base, and identical files keep the first promotion free of conflicts in them.

First exclude `.maestro/`, `.claude/skills/maestro-*` and `.agents/skills/maestro-*` from formatters and pre-commit hooks: prettier and the like rewrite the skills' tables, and every later update then refuses. Each ticket runs in its own git worktree, which holds only committed files.

## Install for yourself only

If your repo can't hold Maestro's files, install it in a folder of your own. It writes nothing in any repo, so there is nothing to commit:

```bash
(src=$(mktemp -d) && trap 'rm -rf "$src"' EXIT && git clone -q --depth 1 https://github.com/ProlesDei/maestro.git "$src" && bash "$src/install.sh" --home)
```

It places the skills in `~/.maestro/` (or the folder you name after `--home`), with `install.sh`, `VERSION` and a `manifest`, and links each skill from `~/.claude/skills/` and `~/.agents/skills/`. Each person who runs the agents installs and [updates their own copy](#update). Run `bash ~/.maestro/install.sh --uninstall` to remove it. Like the repo install, it refuses to replace a path it didn't place or a file you edited since.

## External workflow

Use this for an existing brief (such as Jira) and a human-reviewed MR or PR. Skip the board, dispatcher and GitHub requirements above. From the project worktree, run the [home install](#install-for-yourself-only) with a separate directory outside any repo. With `$src` set to the path of your Maestro source clone, run

```bash
tools="$HOME/.maestro-project"
bash "$src/install.sh" --home "$tools" --external
bash "$tools/skills/maestro-working-principles/scripts/preflight.sh"
```

Expect `workflow=external`. This install creates no global links. It binds to the clone's shared Git directory and origin fetch and push URLs, so linked worktrees work. A different clone or changed origin needs its own install. Run the install in each environment that handles the project, including cloud sessions.

In each session message, name the absolute path to this copy of the role's `SKILL.md`, the ticket ID and brief, and the project's rules and review tool. Use this copy for every role. A slash command can select a different install. For example, ask the engineer to read the installed `skills/maestro-software-engineer/SKILL.md`, build the supplied brief and return the MR for human review.

[External workflow rules](skills/maestro-working-principles/SKILL.md#external-workflow) take the place of Maestro's board and merge steps. Project rules come first. Maestro refuses manual and scripted merges, including on GitHub. This controls these skills and scripts only. Use forge permissions to enforce the same limit on other tools and accounts.

From the project, run `bash "$tools/install.sh"` to update or `bash "$tools/install.sh" --uninstall` to remove the skills. Each run keeps its evidence in a new directory under `$tools`. Uninstall leaves that evidence in place. Ordinary home and repo installs keep their existing workflow.

## Tell the agents about your project

The skills read your repo's `AGENTS.md` or `CLAUDE.md` for what's specific to your project. Add:

- **The board**: which one, how agents reach it, and how they claim and release a ticket, and where each status and field lives (say, a `status:in_review` label or a `Route:` line in the body).
- **Start the app**: the command, its port, where a worktree gets its env file and its own database, and how to run several copies at once without a clash; or that there is no app, and which commands show a change works.
- **Sandbox and production data**: a line `Sandbox env: <vars>` naming each env var that points a run at data (or `Sandbox env: none`), and a line `Production data: <entries>` listing each real data path, database host and name, and bucket, space-separated. Every test, QA and demo run sets those vars to its own fresh state and goes through `sandbox-guard.sh`, which refuses a production entry. Without the lines, review and QA run nothing that could write data and ask you to add them.
- **Production file paths**: must be absolute, such as `/srv/app/data/prod.db`. `setting.sh` and `sandbox-guard.sh` refuse entries that start with `./` or `../`.
- **Separate `DB_HOST` and `DB_NAME` variables**: list the bare production host, such as `db.internal`, under `Production data`. An entry like `db.internal/app` does not match a variable that holds only the host.
- **Base branch**, if PRs target an integration branch rather than the default branch: a line `Base branch: development`. Review, QA, prune and the merge gate then use it as the main branch.
- **Post-release check** (optional). Add `Post-release check: <URL>` to the same agent notes. Use a read-only HTTP or HTTPS health endpoint that needs no credentials. After a confirmed merge, Maestro sends one GET with a 15-second timeout. Only a 2xx response passes. The merge report flags failures for the owner. Maestro never reverts the merge. Leave the line out to skip the request.
- **Regenerable files**: ignored files a finished worktree may lose, such as build outputs and copied env files.
- **Harness branch prefixes**: list existing prefixes so `maestro-prune` can clean up merged branches. Use neutral names for new branches.
- **Outside steps**: anything a person must do first, such as a VPN, a login or a feature flag.
- **Sensitive paths**: code that needs a closer look, such as auth, billing or migrations.
- **Critical flows**: the user journeys QA always checks.
- **Browser tool**, if not `playwright-cli`.
- **Screenshots**: where PR screenshots go so the PR page shows them (else one orphan `maestro-shots/<branch>` branch per PR, deleted after merge), and how to load made-up data for them. Every PR with a visible UI change embeds before and after shots, phone and desktop; every other PR says `No visible UI change`.
- **Who proves the work**, if engineers prove their own instead of QA.
- **Models and effort**, if not the defaults: the model each `tier` runs on, and any effort other than high.

## Check a new project

Run this optional check from the project checkout. It prints Markdown ticket drafts. It never files tickets, changes the checkout or runs project commands.

```bash
tools=.maestro/skills/maestro-working-principles
bash "$tools/scripts/onboard-check.sh" --template
bash "$tools/scripts/onboard-check.sh"
```

Review the [starter settings](skills/maestro-working-principles/references/project.conf) that `--template` prints. It adds the base branch and any check and test commands it finds in package scripts or a Makefile. The starter requires tests, bans paid APIs and bars agents from pushing or merging into `main`. By default it also bans PRs into `main` and suggests `development` when the base is `main`.

If the owner merges, run `bash "$tools/scripts/onboard-check.sh" --template --owner-merges`. This sets `Merged by: outside` and keeps the detected base. When the base is `main`, it allows PRs into `main`.

Save the settings in `.maestro/project.conf` on the base. Copy the project ID, base and check command from `projects/<id>/PROJECT.md` into `Project`, `Base branch` and `Check`. Use `Merged by: qa` only if QA should merge. Without a settings file, existing installs keep their defaults.

The [release example](skills/maestro-working-principles/references/release.conf) moves app checks to staging and leaves fleet merges to a batch verifier. For another project, replace `Project: bltz` and the example's project-specific rules with your own. Replace the fleet marker and staging URL, check the data settings and review each accepted gap before use.

The check reads local settings and notes so you can check edits before committing. Use lines headed `Board:`, `Start the app:`, `Sensitive paths:` and `Critical flows:` alongside the two data settings above. It looks for PR workflows or other CI config, a test command and file, and staging access details. It reads branch protection with GitHub GET requests and compares the notes at both remote tips. Fetch both branches first. Missing commits and denied reads count as `unknown`.

Each item prints `ok`, `missing`, `unknown` or `accepted`. To omit a draft for a known gap, repeat its exact name in the settings, for example `Accepted gap: hosted CI`. This affects only the report. Exit 0 means no open gaps, 1 means drafts to review and 2 means bad usage.

## Give sessions full permissions

Maestro's sessions never stop to ask. In T3, set each session to Full access. Outside T3, each person sets it once:

| Tool | Setting |
|---|---|
| Claude Code | `"permissions": {"defaultMode": "bypassPermissions"}` in `~/.claude/settings.json`, or `--dangerously-skip-permissions`. A repo's `.claude/settings.json` can't turn it on. |
| Codex | `approval_policy = "never"` and `sandbox_mode = "danger-full-access"` in `~/.codex/config.toml`. Both are needed. |

## Turn off automatic attribution

Disable automatic credits in each tool that commits or opens PRs. In Claude Code settings, set `"attribution": {"commit": "", "pr": "", "sessionUrl": false}` to omit commit trailers, PR credits and session links. On older versions without `attribution`, set `"includeCoAuthoredBy": false`. Check Git templates and hooks for automatic AI trailers and inspect `git log -1 --format=%B` before pushing.

## Run it

Call each skill by name: `/maestro-planner` in Claude Code, `$maestro-planner` in Codex.

1. `maestro-planner <goal>`: writes ordered tickets on the board and names the ones that can start now.
2. `maestro-software-engineer <ticket id>`: claims the ticket, builds it in its own worktree, opens a PR and moves the ticket to `in_review`. `maestro-swarm` runs several at once.
3. `maestro-code-review <ticket id>`: reviews the PR in a fresh session and posts its verdict. A single session that runs review in-process, itself or in a subagent, still posts it as a PR comment: later reviews read it from there.
4. `maestro-qa-lead <ticket id>`: tests the PR in the running app, merges it if it passes and marks the ticket `done`.

`maestro-chief-of-staff` checks facts and weighs calls for you along the way; it doesn't start work. [skills/README.md](skills/README.md) lists every skill.

Merged worktrees, branches and QA evidence pile up across a swarm. Run `maestro-prune --safe-only` on a schedule, daily say, from your own scheduler or by hand: it removes only what is merged and idle. Run `maestro-planner board` on the same schedule: it lifts holds whose fact came true and finishes splits and drops that waited on another session.

Teams can record [verification paths](skills/maestro-qa-lead/references/test-a-pr.md#verification-paths) for QA in `docs/maestro/verification/`. Create the directory when you keep your first path.

## Update

To **change Maestro itself**, edit the source in `ProlesDei/maestro` and open a PR there. To **update an installed copy**, run that copy's installer.

Check the path of the skill your session loaded, especially if both copies exist. Use `readlink` on the skill directory under `.claude/skills/` or `.agents/skills/` to see where it points.

| Where the link points | Check the Maestro commit | Update |
|---|---|---|
| Your project's `.maestro/skills/` | `cat .maestro/VERSION` | From the project root on a new branch, run `bash .maestro/install.sh` |
| Your own `~/.maestro/skills/` | `cat ~/.maestro/VERSION` | Run `bash ~/.maestro/install.sh` from anywhere. Nothing to commit. |

If you gave `--home` a folder, use that folder in place of `~/.maestro`. Its `manifest` starts with `home 1`.

The installer fetches Maestro's latest `main` unless you pass `--ref` with a tag, branch or full commit SHA. It replaces only what it placed and removes what Maestro dropped. Read `VERSION` again and check that the full SHA matches the Maestro commit you wanted.

For a repo install, commit the changes the installer staged and open a PR in your project. This keeps other sessions from seeing a partial update. If `.maestro/install.sh` breaks, the [install command](#install) runs the newest installer.

Check your project's `AGENTS.md` or `CLAUDE.md` for sync rules. Follow the usual review and QA policy unless those rules explicitly let you skip a step for routine install updates. Use that exception only for PRs that contain just the install update. It never applies to changes in Maestro itself.

Updating past the version that made the planner a product owner? Your outer layer now runs the sessions as **Running the sessions** says: it frees claims, including the ones older engineers kept on escalated tickets, and schedules `maestro-prune --safe-only` and `maestro-planner board`.

Don't edit the files Maestro placed (`.maestro/manifest` lists them): the update stops until you undo the edit. Keep them out of formatters and pre-commit hooks, as Install says. Put your own skills straight in `.claude/skills/` and `.agents/skills/`, named without `maestro-`.

Review never sends an update back over what it finds in the files Maestro placed. It lists those findings as `upstream` follow-ups for you to raise with Maestro, and asks you before it passes one it rates a blocker.

## Uninstall

```bash
bash .maestro/install.sh --uninstall
```

It removes only what it placed, stages the removal, and leaves your own skills and files alone. Commit to finish.
