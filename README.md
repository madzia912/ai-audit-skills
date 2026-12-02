# ai-audit-skills

Production-readiness audit skills for AI-built applications. Four quick, read-only checks that explain what they find in plain language:

| Skill | Looks at |
|---|---|
| `/ai-audit:security-audit` | Secrets, env files, unauthenticated endpoints, vulnerable dependencies, open database rules |
| `/ai-audit:infrastructure-audit` | Pipeline and tests, containers, environment files, error tracking, health checks |
| `/ai-audit:scalability-audit` | Queries with no limit, queries in loops, database client per request, in-memory state, missing indexes |
| `/ai-audit:architecture-audit` | Oversized files, most-changed files, tests, database access in UI code, README |

## Install (Claude Code)

```
/plugin marketplace add madzia912/ai-audit-skills
/plugin install ai-audit@magdalena-furman
```

Then, in your project, run for example:

```
/ai-audit:security-audit
```

Claude Code 2.1.275 or later also accepts: `/plugin install ai-audit --marketplace madzia912/ai-audit-skills`

## Install without the plugin

Copy a folder from `plugins/ai-audit/skills/` to `~/.claude/skills/` (all projects) or `.claude/skills/` (one project).

## What is in the repo

- `plugins/ai-audit/skills/` – the four skills, each with a `SKILL.md` and a read-only scanner in `scripts/`
- `examples/` – example output
- `docs/` – how the skills work

## Free and full versions

These are the free versions: a handful of automated checks each, no ratings and no report. The full versions run 20 to 40 automated checks plus a manual checklist, score findings with a fixed rubric and write a report with a fix prompt for every finding. They are available at https://magdalenafurman.com.

## Use at your own risk

The skills give guidance only and are not a guarantee. The scripts read files, but you run them and your AI assistant acts on the results. Use them only on projects you own or have permission to examine, keep a backup or version control, and review every change. AI can make mistakes. Licensed under Apache 2.0, which includes a disclaimer of warranty and liability.

By [Magdalena Furman](https://magdalenafurman.com).
