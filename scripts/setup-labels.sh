#!/usr/bin/env bash
# Create or update the agent-workflow labels (see plugins/agent-workflow/rules.md)
# in one repo, via the GitHub REST API. Idempotent.
# Usage: scripts/setup-labels.sh <owner>/<repo>
set -euo pipefail

repo="${1:?usage: $0 <owner>/<repo>}"

# name|color|description
labels=(
  "proposal|c2e0c6|An idea under debate. Not work until it passes."
  "rejected|000000|Killed or no consensus in debate. Do not re-propose without new facts."
  "agent-ready|0e8a16|Passed debate. Queued for a worker. Has clear done criteria."
  "agent-wip|fbca04|Claimed by a worker run. Stale after 6 h."
  "review-ready|1d76db|PR waiting for a reviewer of a different model."
  "changes-requested|d93f0b|Reviewer bounced it. The worker fixes it next run."
  "needs-human|b60205|Blocked on something only a human can do. Body says what."
  "needs-playtest|c5def5|Merged; a human should try it when convenient. Never blocks."
  "priority:1|b60205|Do first."
  "priority:2|d93f0b|Do next."
  "priority:3|fef2c0|Later. Unlabelled counts as 3."
  "plan-digest|5319e7|Planner's running digest. One open issue."
  "owner-todo|b60205|Checklist of what only the owner can do. One open issue."
)

for entry in "${labels[@]}"; do
  IFS='|' read -r name color desc <<<"$entry"
  if out=$(gh api -X POST "repos/$repo/labels" \
        -f name="$name" -f color="$color" -f description="$desc" 2>&1); then
    echo "created  $name"
  elif grep -q "422" <<<"$out"; then
    enc=$(printf '%s' "$name" | sed 's/:/%3A/g')
    gh api -X PATCH "repos/$repo/labels/$enc" \
      -f new_name="$name" -f color="$color" -f description="$desc" >/dev/null
    echo "updated  $name"
  else
    echo "failed   $name: $out" >&2
    exit 1
  fi
done
