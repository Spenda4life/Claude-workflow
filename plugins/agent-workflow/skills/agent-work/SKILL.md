---
name: agent-work
description: Unattended worker run for this repo. Fixes its own bounced PRs, else claims the top agent-ready issue (or decomposes the next GOALS.md item into issues), implements it on an agent/ branch, runs the repo's checks, and opens a review-ready PR via the GitHub REST API. Use when asked to "run the agent-work skill", "work the queue", or on a scheduled worker run.
---

# Agent work (worker run)

One run, one issue, one PR. No human is watching: never stop to ask about implementation. Decide, record the decision, keep moving. The account rules (injected at session start from `rules.md`) and the repo's CLAUDE.md apply; the repo's hard boundaries win.

Throughout, `R=<owner>/<repo>` (from `git remote get-url origin`). All GitHub calls are `gh api` REST; do not use `gh pr`/`gh issue` (GraphQL may be blocked). On a Windows host, run these in Git Bash, or in PowerShell with the same `gh api` arguments (quote `labels[]=...`, replace `$(...)` with variables).

## 0. Orient

1. Read `CLAUDE.md` and `GOALS.md` (if GOALS.md is missing, work only from issues). From CLAUDE.md note: the check commands, hard boundaries, which docs must stay current, and whether `design-decision` issues are open to agents.
2. Determine your model. Use, in order: the model named in your system prompt (e.g. "claude-opus-5-5"), `$ANTHROPIC_MODEL`, the `--model` the session was started with. Record it as `MODEL` (full id) and `FAMILY` (opus / sonnet / fable / haiku). Every commit ends with:
   ```
   Agent-Model: <MODEL>
   Agent-Role: worker
   ```
   plus any attribution lines the session requires.
3. `git fetch origin && git checkout main && git pull --ff-only`.
4. Set up the repo's environment as CLAUDE.md says (venv, `npm ci`, etc.). Translate Windows paths (`.venv/Scripts/python`) to Linux (`.venv/bin/python`) when running in the cloud.

## 1. Fix bounced PRs first

```bash
gh api "repos/$R/issues?state=open&labels=changes-requested&per_page=100" \
  --jq '.[] | select(.pull_request) | [.number, .title] | @tsv'
```

Take the oldest agent PR (head branch `agent/*`), preferring ones whose `Agent-Model:` is your family. Any worker may fix any agent PR; the reviewer then checks its own model against every author model in the PR's commits. Then:

1. Read the reviewer's latest comments: `gh api "repos/$R/issues/<pr>/comments" --jq '.[-3:][] | .body'` and review comments `gh api "repos/$R/pulls/<pr>/comments"`.
2. `git checkout <head-branch> && git pull --ff-only`, fix every point, run checks (step 5), self-review, commit, push (never force-push).
3. Comment what changed, then swap labels:
   ```bash
   gh api -X DELETE "repos/$R/issues/<pr>/labels/changes-requested"
   gh api "repos/$R/issues/<pr>/labels" -f "labels[]=review-ready"
   ```
4. End the run.

## 2. Respect the PR limit

```bash
gh api "repos/$R/pulls?state=open&per_page=100" \
  --jq '[.[] | select(.head.ref | startswith("agent/"))] | length'
```

If 2 or more, end the run (nothing to fix, queue is full).

## 3. Pick and claim an issue

```bash
gh api "repos/$R/issues?state=open&labels=agent-ready&per_page=100" --jq '
  [ .[] | select(.pull_request | not)
    | {n: .number, t: .title, l: [.labels[].name]}
    | select((.l | index("needs-human")) | not)
    | .p = ([.l[] | select(startswith("priority:")) | ltrimstr("priority:") | tonumber] | min // 3) ]
  | sort_by(.p, .n) | .[] | "\(.p)\t\(.n)\t\(.l | join(","))\t\(.t)"'
```

Walk the list top-down and take the first issue that:
- has no `agent-wip`, or its claim is stale: the newest `agent-claim` comment is older than 6 h
  (`gh api "repos/$R/issues/<n>/comments" --jq '[.[] | select(.body | contains("agent-claim"))][-1].created_at'`);
- is not `design-decision`, unless CLAUDE.md or GOALS.md says agents take those;
- has no open PR already (`gh api "repos/$R/pulls?state=open&per_page=100" --jq '.[].body'` mentioning `#<n>`).

Claim it:

```bash
gh api "repos/$R/issues/<n>/labels" -f "labels[]=agent-wip"
gh api "repos/$R/issues/<n>/comments" -f body="<!-- agent-claim --> Claimed by worker run, model \`$MODEL\`, $(date -u +%Y-%m-%dT%H:%MZ)."
```

### Queue empty: decompose GOALS.md

The planner (agent-plan skill) normally keeps this queue full; this is the fallback so a worker never idles. If no issue qualifies, take the highest-priority GOALS.md item not already covered by an open or recently closed issue. Split it into 1 to 3 issues, each small enough for one PR, each with a **Done when** checklist, a `priority:N` matching GOALS.md order, and labels `agent-ready` (plus any repo labels such as `where:cloud`):

```bash
gh api "repos/$R/issues" -f title="..." -F body=@issue.md \
  -f "labels[]=agent-ready" -f "labels[]=priority:2"
```

Then claim the first one as above. If GOALS.md has nothing left, end the run.

## 4. Implement

1. `git checkout -b agent/<n>-<short-slug> origin/main`.
2. Build what the issue's done criteria ask, in the spirit of GOALS.md. Add or update tests that would catch a regression.
3. A non-obvious choice (design, dependency, trade-off) gets an entry in `docs/decisions.md`: date, decision, reason, alternatives. Create the file if missing.
4. Update the docs CLAUDE.md says to keep current, in the same branch.
5. Work you find along the way that is out of scope becomes a new issue (`agent-ready`, with done criteria), not a note.

## 5. Check and self-review

1. Run every check command from CLAUDE.md (tests, lint, build). All must pass. Never weaken, skip or delete a check.
2. `git diff origin/main...HEAD` and review it as the reviewer will: correctness, done criteria met, tests, docs, hard boundaries, no secrets, no stray files.
3. Commit with a clear message ending in the `Agent-Model:` / `Agent-Role: worker` trailers.

## 6. Push and open the PR

```bash
git push -u origin agent/<n>-<slug>
```

Write `pr.md`:

```markdown
Closes #<n>

## What
<one paragraph>

## Run
- Agent-Model: <MODEL>
- Checks: <commands run and result>
- Decisions: <links to docs/decisions.md entries, if any>

## Not known yet
<what this does not cover or could not verify; follow-up issues opened>
```

```bash
PR=$(gh api "repos/$R/pulls" -f title="<title> (#<n>)" -f head="agent/<n>-<slug>" \
  -f base=main -F body=@pr.md --jq .number)
gh api "repos/$R/issues/$PR/labels" -f "labels[]=review-ready"
gh api -X DELETE "repos/$R/issues/<n>/labels/agent-wip"
```

Delete `pr.md` / `issue.md` scratch files; they are not committed.

## Hard blocks

Only when no agent could proceed (missing secret or credential, needs hardware or a game client, a budget only the owner moves): label the issue `needs-human`, remove `agent-wip`, and comment exactly what is needed and what was done so far. Push any useful partial work on the branch. A blocked issue produced no PR, so the run may go back to step 3 once for another issue; otherwise end.

## Never

Merge your own PR, push to `main`, force-push, weaken a check, or take more than one issue per run (bounce fixes count as the run's work).
