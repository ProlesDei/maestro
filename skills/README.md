# Skills

Maestro ships 18 skills. Each has the `maestro-` prefix, so none clashes with a team's own skills. Call any of them by name: `/maestro-sharpen` in Claude Code, `$maestro-sharpen` in Codex.

| Group | Skills |
|---|---|
| Ticket to merge | `maestro-create-ticket` (one ticket), `maestro-code-review` (record a verdict against the reviewed head and criteria), `maestro-land` (take a PR with no ticket through review and QA on one head) |
| Roles | `maestro-planner`, `maestro-qa-lead` (direct or full QA before merge), `maestro-chief-of-staff`, `maestro-designer` (formal design when requested or justified) |
| Working tools | `maestro-swarm`, `maestro-sharpen`, `maestro-recall`, `maestro-prune`, `maestro-refactor-code`, `maestro-technical-writing`, `maestro-create-edit-skill` |
| How to build | `maestro-working-principles`, `maestro-software-engineer`, `maestro-prove-complete`, `maestro-tdd` (only when a person asks for tests) |

The skills live here in `skills/`. [INSTALL.md](../INSTALL.md) says how a team installs them and where its own skills go.

See [maestro-create-edit-skill](maestro-create-edit-skill/SKILL.md) for the skill format.

## Orchestrating workers

People and agents can load any skill. An orchestrator can send `/maestro-<name>` to a Claude Code session or ask a worker to load the skill. For example, send `/maestro-planner split T-12` or “Load maestro-planner and split T-12.”

Loading a skill grants no approval. Ask the owner before changing their goals, spending money, speaking for them, approving a design or taking a step that's hard to undo. These choices commit the owner or depend on their judgment. Follow [the owner’s decision rules](maestro-chief-of-staff/SKILL.md#whose-call), including standing approvals and review of dependency, CI, hook and agent setting changes. Keep all claim, cleanup and merge checks.
