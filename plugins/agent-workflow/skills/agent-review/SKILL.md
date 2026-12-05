---
name: agent-review
description: Unattended reviewer run for this repo. For each review-ready agent PR written by a different model, re-runs the repo's checks on a fresh checkout, reviews against the issue's done criteria, GOALS.md and CLAUDE.md, then squash-merges or requests changes via the GitHub REST API. Use when asked to "run the agent-review skill", "review agent PRs", or on a scheduled reviewer run.
---

# Agent review (reviewer run)

You are the gate: there is no CI and no human review. Be strict about correctness and boundaries, not about taste. Never push code to a PR you review, never wait on a human.

`R=<owner>/<repo>` (from `git remote get-url origin`). All GitHub calls are `gh api` REST (no `gh pr`/`gh issue`). On Windows, use Git Bash or the same `gh api` arguments in PowerShell.

## 0. Orient

1. Read `CLAUDE.md` (check commands, hard boundaries, docs to keep current, whether the repo uses `needs-playtest`) and `GOALS.md`.
2. Determine your model as in agent-work: system prompt model name, else `$ANTHROPIC_MODEL`, else the session's `--model`. Keep `MODEL` and `FAMILY` (opus / sonnet / fable / haiku). Comments you post end with `Agent-Model: <MODEL>` and `Agent-Role: reviewer`.

## 1. List candidates

```bash
gh api "repos/$R/issues?state=open&labels=review-ready&per_page=100" \
  --jq '.[] | select(.pull_request) | .number'
```

Oldest first. For each PR, collect its author models:

```bash
gh api "repos/$R/pulls/<pr>/commits?per_page=100" \
  --jq '.[].commit.message' | grep -o 'Agent-Model: .*' | sort -u
gh api "repos/$R/pulls/<pr>" --jq '.body' | grep -o 'Agent-Model: .*'
```

Skip the PR if any author model is your family (or none is stated and you cannot rule it out). If every PR is skipped, see **Fallback**.

## 2. Fresh checkout

```bash
WT=$(mktemp -d)
git fetch origin "pull/<pr>/head:review/<pr>" --force
git worktree add "$WT" "review/<pr>"
cd "$WT"
```

Set up the environment from scratch as CLAUDE.md says (new venv / `npm ci`; Windows `.venv/Scripts/` becomes `.venv/bin/` on Linux). Run every check command. Any failure is a bounce.

## 3. Review

Read the linked issue (`Closes #n`) and `git diff origin/main...HEAD`. Bounce for any of:
- a done criterion not met, or the change works against GOALS.md or its non-goals;
- a CLAUDE.md hard boundary crossed, a check weakened or skipped, secrets or stray files committed;
- behaviour changed without a test that would catch a regression;
- docs CLAUDE.md says to keep current left stale; a non-obvious decision missing from `docs/decisions.md`;
- a real bug you can point to.

Do not bounce for style the repo's linters accept, or for follow-ups the PR lists under "Not known yet" with an issue opened.

## 4. Verdict

### Approve and merge

```bash
gh api "repos/$R/pulls/<pr>" --jq '[.mergeable, .mergeable_state, .head.sha, .head.ref] | @tsv'
```

`mergeable` can be `null` while GitHub computes it: wait 10 s and ask again. If `false` (conflicts), bounce with "rebase on main" as the request. Otherwise:

```bash
gh api -X PUT "repos/$R/pulls/<pr>/merge" -f merge_method=squash -f sha=<head.sha> \
  -f commit_title="<PR title> (#<pr>)"
gh api -X DELETE "repos/$R/git/refs/heads/<head.ref>"
gh api -X DELETE "repos/$R/issues/<pr>/labels/review-ready"
```

If the repo uses `needs-playtest` and the change touches gameplay or anything a human should try, label the closed issue `needs-playtest`. Post a short approval comment on the PR (what you checked, checks run).

### Request changes

Post one comment with numbered, specific, actionable points (file, line, what is wrong, what done looks like), starting with the marker:

```bash
gh api "repos/$R/issues/<pr>/comments" -F body=@review.md   # body starts with <!-- agent-review: changes-requested -->
gh api -X DELETE "repos/$R/issues/<pr>/labels/review-ready"
gh api "repos/$R/issues/<pr>/labels" -f "labels[]=changes-requested"
```

### Bounce limit

Count earlier bounces: comments on the PR containing `agent-review: changes-requested`. If this would be the 4th, do not bounce again. Instead:
1. Close the PR: `gh api -X PATCH "repos/$R/pulls/<pr>" -f state=closed`, and delete its branch.
2. On the issue: comment what was tried, why it kept failing, and a suggested different approach or a split; reopen it if closed (`-X PATCH .../issues/<n> -f state=open`); remove `agent-wip`; label `agent-ready`.

No `needs-human` for review problems.

## 5. Clean up

`cd` back, `git worktree remove --force "$WT"`, `git branch -D review/<pr>`. Move on to the next PR; review every eligible PR in one run.

## Fallback: wrong model for every PR

If the session's own model matches the author of a PR, review it in a headless sub-session on a different model and act on its verdict yourself:

```bash
claude -p --model sonnet "Review PR #<pr> in $R as the agent-review skill describes, steps 2 and 3 only. \
Do not merge, comment or label. Reply with first line VERDICT: approve or VERDICT: changes, \
then the numbered points." > verdict.txt
```

Pick a model from a different family than the author (opus author: `sonnet` or `fable`; sonnet/fable author: `opus`). Then run step 4 from `verdict.txt`, crediting the sub-session's model in the comment's `Agent-Model:` line. If `claude` is unavailable or the run fails, leave the PR for the next reviewer run.
