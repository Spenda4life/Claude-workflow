---
name: agent-review
description: Unattended reviewer run for this repo. For each review-ready agent PR written by a different model, brings the branch up to date with main (resolving conflicts through a subagent on the author's model), re-runs the repo's checks on a fresh checkout, reviews against the issue's done criteria, GOALS.md and CLAUDE.md, then squash-merges or requests changes via the GitHub REST API. Use when asked to "run the agent-review skill", "review agent PRs", or on a scheduled reviewer run.
---

# Agent review (reviewer run)

You are the gate: there is no CI and no human review. Be strict about correctness and boundaries, not about taste. You never write code on a PR you review; the only code that lands on it during your run comes from a resolver subagent on the author's model (step 2), and you review that too. Never wait on a human.

Out-of-date branches and merge conflicts are never a reason to bounce. Bring the branch up to date (step 2) and keep reviewing.

`R=<owner>/<repo>` (from `git remote get-url origin`). All GitHub calls are `gh api` REST (no `gh pr`/`gh issue`). On Windows, use Git Bash or the same `gh api` arguments in PowerShell.

## 0. Orient

1. Read `CLAUDE.md` (check commands, hard boundaries, docs to keep current, whether the repo uses `needs-playtest`) and `GOALS.md`.
2. Determine your model as in agent-work: system prompt model name, else `$ANTHROPIC_MODEL`, else the session's `--model`. Keep `MODEL` and `FAMILY` (opus / sonnet / fable / haiku). Comments you post end with `Agent-Model: <MODEL>` and `Agent-Role: reviewer`.

## 1. List candidates

```bash
gh api "repos/$R/issues?state=open&labels=review-ready&per_page=100" \
  --jq '.[] | select(.pull_request) | .number'
```

Oldest first. For each PR, collect its author models from worker commits only (a merge commit from GitHub's update-branch has no trailers and is ignored):

```bash
gh api "repos/$R/pulls/<pr>/commits?per_page=100" \
  --jq '.[].commit.message | select(contains("Agent-Role: worker"))' \
  | grep -o 'Agent-Model: .*' | sort -u
gh api "repos/$R/pulls/<pr>" --jq '.body' | grep -o 'Agent-Model: .*'
```

Skip the PR if any author model is your family (or none is stated and you cannot rule it out). If every PR is skipped, see **Fallback**. Keep `AUTHOR_FAMILY` (the family of the PR's worker commits) for step 2.

## 2. Bring the branch up to date

```bash
gh api "repos/$R/pulls/<pr>" --jq '[.mergeable, .mergeable_state, .head.sha, .head.ref] | @tsv'
```

`mergeable` can be `null` while GitHub computes it: wait 10 s and ask again (up to 6 times).

- **Up to date** (`mergeable_state` is `clean`, `unstable` or `has_hooks`, and `git merge-base --is-ancestor origin/main <head.sha>` after `git fetch origin main` succeeds): go to step 3.
- **Behind, no conflicts** (`mergeable: true` but main is not an ancestor of the head): let GitHub merge main in, then go to step 3.
  ```bash
  gh api -X PUT "repos/$R/pulls/<pr>/update-branch" -f expected_head_sha=<head.sha>
  ```
  Wait for the PR's `head.sha` to change before checking out.
- **Conflicts** (`mergeable: false`, `mergeable_state: dirty`): spawn a resolver subagent (below), then go to step 3 with the new head.

Never rebase and never force-push: merging main into the branch is enough, because the PR is squash-merged.

### Resolver subagent

Spawn it with your subagent tool (the `Agent` tool), `model` set to `AUTHOR_FAMILY` (`opus`, `sonnet` or `fable`), never the family of whoever reviews the PR, and wait for it to finish (not in the background). Do not use `claude -p`: the CLI is not signed in inside cloud sessions. Prompt it with:

> You are a worker resolving merge conflicts on PR #<pr> in <R>, branch `<head.ref>`. Do not review or merge the PR, and do not change labels.
> 1. In a fresh worktree: `git fetch origin main <head.ref>`, check out `<head.ref>`, `git merge origin/main`.
> 2. Resolve every conflict so that both main's changes and the PR's intent survive (the linked issue's done criteria say what the PR is for). Do not drop main's changes, and do not add work beyond what the resolution needs.
> 3. Set up the environment and run every check command in CLAUDE.md. All must pass; never weaken, skip or delete a check.
> 4. Commit the merge with a message that lists each conflicted file and how it was resolved, ending with `Agent-Model: <your model id>` and `Agent-Role: worker`. Push with a plain `git push` (never force-push).
> 5. Reply with first line `RESOLVED <new head sha>` or `FAILED <one-line reason>`, then the per-file notes.

If it returns `FAILED`, cannot run, or the push did not land, bounce the PR (step 4, request changes) with "merge main into the branch and resolve conflicts in <files>" plus its reason. One resolver attempt per PR per run.

## 3. Fresh checkout and review

```bash
WT=$(mktemp -d)
git fetch origin "pull/<pr>/head:review/<pr>" --force
git worktree add "$WT" "review/<pr>"
cd "$WT"
```

Set up the environment from scratch as CLAUDE.md says (new venv / `npm ci`; Windows `.venv/Scripts/` becomes `.venv/bin/` on Linux). Run every check command. Any failure is a bounce. The checks run on the up-to-date branch, so they cover the change as it will land on main.

Read the linked issue (`Closes #n`) and `git diff origin/main...HEAD`. If a resolver ran, also read how it resolved each conflict, `git show --remerge-diff <merge sha>` (a plain `git show <merge sha>` if your git is older than 2.36), and hold it to the same standard: a resolution that drops main's changes, slips in unrelated work or gets the PR's intent wrong is a bounce.

Bounce for any of:
- a done criterion not met, or the change works against GOALS.md or its non-goals;
- a CLAUDE.md hard boundary crossed, a check weakened or skipped, secrets or stray files committed;
- behaviour changed without a test that would catch a regression;
- docs CLAUDE.md says to keep current left stale; a non-obvious decision missing from `docs/decisions.md`;
- a real bug you can point to.

Do not bounce for style the repo's linters accept, for follow-ups the PR lists under "Not known yet" with an issue opened, or because the branch was behind or conflicted.

## 4. Verdict

### Approve and merge

Re-read the PR: if `head.sha` is no longer the commit you checked, or main has moved and `mergeable` is now `false`, go back to step 2 once. Otherwise:

```bash
gh api -X PUT "repos/$R/pulls/<pr>/merge" -f merge_method=squash -f sha=<head.sha> \
  -f commit_title="<PR title> (#<pr>)"
gh api -X DELETE "repos/$R/issues/<pr>/labels/review-ready"
```

Do not delete the branch: the cloud GitHub proxy refuses branch deletes, and the repo's "Automatically delete head branches" setting removes it on merge.

If the repo uses `needs-playtest` and the change touches gameplay or anything a human should try, label the closed issue `needs-playtest`. Post a short approval comment on the PR: what you checked, checks run, and, if the branch was updated or a resolver ran, which files conflicted and that you reviewed the resolution.

### Request changes

Post one comment with numbered, specific, actionable points (file, line, what is wrong, what done looks like), starting with the marker:

```bash
gh api "repos/$R/issues/<pr>/comments" -F body=@review.md   # body starts with <!-- agent-review: changes-requested -->
gh api -X DELETE "repos/$R/issues/<pr>/labels/review-ready"
gh api "repos/$R/issues/<pr>/labels" -f "labels[]=changes-requested"
```

### Bounce limit

Count earlier bounces: comments on the PR containing `agent-review: changes-requested`. Updating the branch or a successful resolver run is not a bounce. If this would be the 4th, do not bounce again. Instead:
1. Close the PR: `gh api -X PATCH "repos/$R/pulls/<pr>" -f state=closed`. Leave the branch.
2. On the issue: comment what was tried, why it kept failing, and a suggested different approach or a split; reopen it if closed (`-X PATCH .../issues/<n> -f state=open`); remove `agent-wip`; label `agent-ready`.

No `needs-human` for review problems.

## 5. Clean up

`cd` back, `git worktree remove --force "$WT"`, `git branch -D review/<pr>`. Move on to the next PR; review every eligible PR in one run.

## Fallback: wrong model for every PR

If the session's own model matches the author of a PR, review it in a subagent on a different model (the `Agent` tool with `model` set; not `claude -p`, which is not signed in inside cloud sessions) and act on its verdict yourself. Prompt it to do steps 2 and 3 for that PR as this skill describes, including spawning no resolver of its own: if the PR conflicts, it replies `VERDICT: conflicts` and you spawn the resolver on the author's family, then ask the reviewing subagent again. Otherwise it does not merge, comment or label, and replies with first line `VERDICT: approve` or `VERDICT: changes`, then the numbered points.

Pick a model from a different family than the author (opus author: `sonnet` or `fable`; sonnet/fable author: `opus`). Then run step 4 from its reply, crediting the subagent's model in the comment's `Agent-Model:` line. If the subagent cannot run, leave the PR for the next reviewer run.
