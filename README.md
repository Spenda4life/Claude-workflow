# claude-workflow

A Claude Code plugin marketplace with one plugin, `agent-workflow`: account-wide rules and skills for solo projects run by unattended agents. Humans set direction in each repo's `GOALS.md` and issues; a planner turns it into proposals; two critics on different models fight over each proposal in its comments, and only what they both support gets queued; workers implement; a reviewer on a different model re-runs the checks and merges. No GitHub Actions: the reviewer is the gate.

## Layout

```
.claude-plugin/marketplace.json        marketplace "spenda4life"
plugins/agent-workflow/
  .claude-plugin/plugin.json
  rules.md                             the account-wide rules (the spec)
  hooks/hooks.json                     SessionStart: prints rules.md into every session
  skills/agent-plan/SKILL.md           planner loop: GOALS.md + backlog -> groomed queue, owner to-do, digest
  skills/agent-debate/SKILL.md         idea gate: two critics on different models try to kill or improve each proposal
  skills/agent-work/SKILL.md           worker loop: issue -> branch -> checks -> PR
  skills/agent-review/SKILL.md         reviewer loop: fresh checkout -> checks -> merge or bounce
scripts/setup-labels.sh, .ps1          create/update the shared labels in a repo
templates/GOALS.md                     starting point for a repo's GOALS.md
```

## Install interactively

```
/plugin marketplace add Spenda4life/claude-workflow
/plugin install agent-workflow@spenda4life
```

## Enable in a repo

**Cloud sessions (scheduled tasks, claude.ai/code):** they ignore marketplaces a repo declares. Add this marketplace once to your account at claude.ai/customize/plugins and enable `agent-workflow` there.

**Local sessions:** commit `.claude/settings.json` so anyone running Claude Code on the repo gets the plugin:

```json
{
  "extraKnownMarketplaces": {
    "spenda4life": {
      "source": { "source": "github", "repo": "Spenda4life/claude-workflow" }
    }
  },
  "enabledPlugins": { "agent-workflow@spenda4life": true }
}
```

Then:

1. Copy `templates/GOALS.md` to the repo root and fill it in.
2. Make sure `CLAUDE.md` lists the check commands, hard boundaries and docs to keep current.
3. Create the labels: `scripts/setup-labels.sh <owner>/<repo>` (Git Bash / Linux) or `.\scripts\setup-labels.ps1 <owner>/<repo>` (PowerShell). Safe to re-run.

## Enable on the PC

Put the same two keys in `~/.claude/settings.json` (Windows: `%USERPROFILE%\.claude\settings.json`) to get the rules and skills in every local session.

## Scheduled tasks

One planner, one worker and one reviewer per repo, on different models (e.g. worker on Opus, reviewer on Sonnet or Fable; swap freely, the skills check the `Agent-Model:` trailer either way).

| Task | Model | Prompt | Trigger |
| --- | --- | --- | --- |
| Planner | Fable (or Sonnet) | `Run the agent-plan skill for this repo.` | schedule, twice a day, an hour or so before a worker run |
| Worker | Opus | `Run the agent-work skill for this repo.` | schedule, every 4 h |
| Reviewer | Sonnet (or Fable) | `Run the agent-review skill for this repo.` | GitHub trigger: pull request labeled `review-ready` (plus a daily schedule as a sweep) |

Set each task's model in its model selector. The GitHub trigger needs the Claude GitHub App installed on the repo. Avoid scheduling exactly on the hour (runs can start late). If a reviewer ever lands on the same model as a PR's author, the skill falls back to a subagent on another model (the `Agent` tool's model override) for the verdict. Conflicted or out-of-date PRs are not bounced: the reviewer updates the branch from main, and for conflicts spawns a resolver subagent on the author's model, then reviews the result. (`claude -p` is not signed in inside cloud sessions, so the skills use subagents instead.)

## Rules in brief

Nothing is built until it survives debate: every new idea is a `proposal`; critic subagents on two different models take turns in its comments trying to kill it or improve it; both must support the same version back to back for it to become `agent-ready`, and a kill or no agreement within 6 turns closes it as `rejected`. The planner moderates a debate every run (workers do too if they find the queue empty), so no extra scheduled task is needed; `Run the agent-debate skill for this repo.` also works on its own.

The planner never writes code: it grooms the queue against GOALS.md, turns blocked or PC-only work into cloud-doable issues where it can, keeps one `owner-todo` issue with only what the owner must do, and posts a short digest on the `plan-digest` issue each run. Workers that find the queue empty propose and debate rather than build straight from GOALS.md.

See `plugins/agent-workflow/rules.md`. Worker never merges; reviewer never pushes code (conflicts are resolved by a subagent on the author's model and then reviewed); no cap on open agent PRs (workers switch to backlog mode, up to 3 issues in parallel, when 8 or more are queued); `needs-human` only for what no agent can do; `gh api` REST only, since GraphQL may be blocked in cloud sessions.
