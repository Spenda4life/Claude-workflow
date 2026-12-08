# Account-wide agent rules (Spenda4life/claude-workflow)

These apply in every repo that enables this plugin. The repo's own CLAUDE.md and GOALS.md add to them; where they conflict, the repo's hard boundaries win.

## Commander's intent
- Humans set direction in GOALS.md and in issues. A planner agent turns that direction into proposals; critics on two other models debate each one; only what survives becomes the queue; workers implement; a reviewer merges. Agents own implementation. Do not stop to ask for implementation decisions: interpret the intent, decide, record the decision and its reason in `docs/decisions.md`, and keep moving. Git is the safety net; a wrong call gets reverted or reworked, not avoided.
- **Nothing gets built until it has been fiercely debated.** Every new idea, whoever raises it (planner, worker follow-up, or an owner issue he did not label `agent-ready` himself), enters as a `proposal`. Two critic agents on different models take turns in its comments trying to kill it, or failing that, make it better. It becomes `agent-ready` only when both support the same version back to back. Killed, or no agreement within 6 turns: closed as `rejected`, never built. The agent-debate skill runs this.
- Ship working increments. Say in the PR what is not known yet and open an issue for the follow-up instead of waiting.
- `needs-human` only for what no agent can do (the planner also lists it in the `owner-todo` issue): a missing secret or credential, an action on hardware or a game client, a money or budget limit the repo says only the owner moves.

## Labels (same in every repo)
| Label | Meaning |
| --- | --- |
| `proposal` | An idea under debate. Not work. Nobody builds it. |
| `rejected` | Killed in debate or no consensus. Closed. Not re-proposed without new facts. |
| `agent-ready` | Passed debate (or the owner labelled it). Queued for a worker. Has clear done criteria. |
| `agent-wip` | Claimed. A comment names the run, model and UTC time. Stale after 6 h. |
| `review-ready` | PR waiting for a reviewer of a different model. |
| `changes-requested` | Reviewer bounced it. The worker fixes it next run. |
| `needs-human` | Blocked on something only a human can do. Body says what. |
| `needs-playtest` | Merged; a human should try it when convenient. Never blocks. |
| `priority:1` / `priority:2` / `priority:3` | Order. Unlabelled counts as 3. |
| `plan-digest` | The planner's one open digest issue: a short comment per run. |
| `owner-todo` | The one open issue listing only what the owner must do. Planner keeps it current. |

Repos may add their own labels (e.g. `where:*`).

## Separation of duties
- Four roles: `planner` proposes, grooms issues and moderates debates, never writes code and never votes; `critic` argues one side of a debate in issue comments, on a different model from the other critic, and never edits anything; `worker` implements issues, one per branch and PR (one per run normally, up to 3 in parallel in backlog mode); `reviewer` merges. The planner runs on a different model from the workers where possible, so the model that scopes work is not the one that builds it.
- The worker never merges its own PR. The reviewer never pushes code to the PR it reviews.
- Out-of-date branches and merge conflicts are not a reason to bounce. The reviewer merges main into the branch (GitHub's update-branch when there are no conflicts; otherwise a resolver subagent on the author's model, acting as a worker), re-runs the checks, reviews the resolution and carries on. Merge main in; never rebase.
- Reviewer model must differ from the author model (read the `Agent-Model:` trailer / PR body). Opus work is reviewed by Sonnet or Fable, and vice versa.
- No agent labels its own idea `agent-ready`; only a passed debate does.
- Every commit or comment an agent makes ends with `Agent-Model: <model>` and `Agent-Role: worker|reviewer|planner|critic|moderator`.

## GitHub mechanics
- Use `gh api` (REST) for issues, labels and PRs. GraphQL (`gh pr create`, `gh pr merge`, `gh issue list`) may be blocked in cloud sessions.
- No GitHub Actions. The gate is the reviewer re-running the repo's checks on a fresh checkout.
- Never force-push, never push to `main` directly, never weaken or delete a check to get through.

## Hygiene
- One PR per issue (a worker run takes one issue, or up to 3 in parallel through subagents when the queue is deep), branch `agent/<issue>-<slug>`, PR body `Closes #<issue>`.
- Keep docs current in the same PR (the repo's CLAUDE.md says which).
- No cap on open agent PRs: a deep backlog is worked down, not waited on. Workers fix `changes-requested` PRs before taking new issues. The reviewer merges oldest first, so later PRs are brought up to date against the newest main.
