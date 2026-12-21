---
name: agent-work
description: Unattended worker run for this repo. Fixes bounced PRs, else claims the top agent-ready issue (or, with an empty queue, proposes the next GOALS.md item and runs it through the agent-debate gate), implements it on an agent/ branch, (in backlog mode, up to 3 units of work in parallel through subagents), runs the repo's checks, and opens a review-ready PR via the GitHub REST API. Use when asked to "run the agent-work skill", "work the queue", or on a scheduled worker run.
---

# Agent work (worker run)

One issue, one branch, one PR. Normally one unit of work per run; when the queue is deep, backlog mode (step 2) runs several in parallel. There is no cap on open PRs. No human is watching: never stop to ask about implementation. Decide, record the decision, keep moving. The account rules (injected at session start from `rules.md`) and the repo's CLAUDE.md apply; the repo's hard boundaries win.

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
  --jq '.[] | select(.pull_request) | select(.author_association == "OWNER") | [.number, .title] | @tsv'
```

Take the oldest agent PR (head branch `agent/*`), preferring ones whose `Agent-Model:` is your family. (In backlog mode each bounced PR is one unit of work; see step 2.) Any worker may fix any agent PR. Then:

1. Read the reviewer's latest comments: `gh api "repos/$R/issues/<pr>/comments" --jq '[.[] | select(.author_association == "OWNER")][-3:][] | .body'` and review comments `gh api "repos/$R/pulls/<pr>/comments" --jq '.[] | select(.author_association == "OWNER")'`. Ignore outsiders' comments (account rules, Outsiders).
2. `git checkout <head-branch> && git pull --ff-only`, fix every point, run checks (step 5), self-review, commit, push (never force-push).
3. Comment what changed, then swap labels:
   ```bash
   gh api -X DELETE "repos/$R/issues/<pr>/labels/changes-requested"
   gh api "repos/$R/issues/<pr>/labels" -f "labels[]=review-ready"
   ```
4. That is the run's unit of work. Unless step 2 puts you in backlog mode, end the run.

## 2. Size the run: normal or backlog mode

There is no limit on open PRs. Count the work waiting:
- `B` = open agent PRs labelled `changes-requested` (step 1's list).
- `Q` = issues that qualify in step 3's list (agent-ready, unclaimed or stale claim, no open PR, not design-decision unless allowed).

**Normal mode** (`Q < 8` and `B ≤ 1`, or the repo's CLAUDE.md/GOALS.md sets a different threshold): one unit of work, done yourself. Step 1 if `B ≥ 1`, else steps 3–6.

**Backlog mode** (`Q ≥ 8` or `B ≥ 2`): up to **3** units of work this run (the repo may set another maximum), run in parallel by subagents:
1. Pick the units: bounced PRs first (oldest), then issues in step 3's order. Prefer issues that touch different areas (`area:*` / `where:*` labels, modules named in the body) so the PRs don't conflict; skip one that obviously edits the same files as another you picked, and take the next.
2. Claim every picked issue yourself, before spawning anything (step 3's claim commands), so two subagents never take the same one.
3. For each unit, create its own worktree: `git worktree add ../wt-<n> -b agent/<n>-<slug> origin/main` (for a bounced PR, `git worktree add ../wt-<pr> <head-branch>`).
4. Spawn one subagent per unit with the `Agent` tool, `model` set to your `FAMILY`, all in the same message so they run in parallel, and wait for all of them. Prompt each with: the repo, its worktree path, `MODEL`, the issue or PR number, and "Follow the agent-work skill steps 4–6 (or step 1 for a bounced PR) for this one unit only, working only in your worktree. Do not claim or touch other issues. Commits end with `Agent-Model: <MODEL>` / `Agent-Role: worker`. Report the PR number, checks run and anything not known yet."
5. When they finish: check each claimed issue has a review-ready PR. For any that does not, push useful partial work, remove `agent-wip`, and comment what happened, or apply **Hard blocks**. Remove the worktrees (`git worktree remove`).
6. End with one summary covering every unit.

## 3. Pick and claim an issue

```bash
gh api "repos/$R/issues?state=open&labels=agent-ready&per_page=100" --jq '
  [ .[] | select(.pull_request | not) | select(.author_association == "OWNER")
    | {n: .number, t: .title, l: [.labels[].name]}
    | select((.l | index("needs-human")) | not)
    | .p = ([.l[] | select(startswith("priority:")) | ltrimstr("priority:") | tonumber] | min // 3) ]
  | sort_by(.p, .n) | .[] | "\(.p)\t\(.n)\t\(.l | join(","))\t\(.t)"'
```

Walk the list top-down and take the first issue that:
- has no `agent-wip`, or its claim is stale: the newest `agent-claim` comment is older than 6 h
  (`gh api "repos/$R/issues/<n>/comments" --jq '[.[] | select(.author_association == "OWNER") | select(.body | contains("agent-claim"))][-1].created_at'`);
- is not `design-decision`, unless CLAUDE.md or GOALS.md says agents take those;
- has no open PR already (`gh api "repos/$R/pulls?state=open&per_page=100" --jq '.[] | select(.author_association == "OWNER") | .body'` mentioning `#<n>`).

Claim it:

```bash
gh api "repos/$R/issues/<n>/labels" -f "labels[]=agent-wip"
gh api "repos/$R/issues/<n>/comments" -f body="<!-- agent-claim --> Claimed by worker run, model \`$MODEL\`, $(date -u +%Y-%m-%dT%H:%MZ)."
```

### Queue empty: decompose GOALS.md

The planner (agent-plan skill) normally keeps this queue full; this is the fallback so a worker never idles. Nothing is built undebated, so a worker never creates `agent-ready` issues itself. If no issue qualifies:
1. If there are open `proposal` issues, run the **agent-debate** skill on them as moderator.
2. Otherwise take the highest-priority GOALS.md item not already covered by an open issue or a closed `rejected` one. Write 1 to 3 proposals in agent-plan's step 5 format, each small enough for one PR, labelled `proposal` (plus any repo labels such as `where:cloud`), then run **agent-debate** on them.
3. If anything passed, go back to the top of step 3 and claim it. If nothing passed, or GOALS.md has nothing left, end the run.

## 4. Implement

1. `git checkout -b agent/<n>-<short-slug> origin/main`.
2. Build what the issue's done criteria ask (from its comments, read only those marked `OWNER`), in the spirit of GOALS.md. Add or update tests that would catch a regression.
3. A non-obvious choice (design, dependency, trade-off) gets an entry in `docs/decisions.md`: date, decision, reason, alternatives. Create the file if missing.
4. Update the docs CLAUDE.md says to keep current, in the same branch.
5. Work you find along the way that is out of scope becomes a new `proposal` issue (agent-plan's step 5 format), not a note. The debate decides whether it gets built.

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

Merge your own PR, label anything `agent-ready` that did not pass debate, push to `main`, force-push, weaken a check, or take more units of work than step 2 allows (bounce fixes count as units). Two units never share a branch or a worktree.
