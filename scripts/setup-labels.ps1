# Create or update the agent-workflow labels (see plugins/agent-workflow/rules.md)
# in one repo, via the GitHub REST API. Idempotent. Windows PowerShell 5.1+.
# Usage: .\scripts\setup-labels.ps1 <owner>/<repo>
param([Parameter(Mandatory = $true)][string]$Repo)
$ErrorActionPreference = 'Stop'

$labels = @(
  @('proposal', 'c2e0c6', 'An idea under debate. Not work until it passes.'),
  @('rejected', '000000', 'Killed or no consensus in debate. Do not re-propose without new facts.'),
  @('agent-ready', '0e8a16', 'Passed debate. Queued for a worker. Has clear done criteria.'),
  @('agent-wip', 'fbca04', 'Claimed by a worker run. Stale after 6 h.'),
  @('review-ready', '1d76db', 'PR waiting for a reviewer of a different model.'),
  @('changes-requested', 'd93f0b', 'Reviewer bounced it. The worker fixes it next run.'),
  @('needs-human', 'b60205', 'Blocked on something only a human can do. Body says what.'),
  @('needs-playtest', 'c5def5', 'Merged; a human should try it when convenient. Never blocks.'),
  @('priority:1', 'b60205', 'Do first.'),
  @('priority:2', 'd93f0b', 'Do next.'),
  @('priority:3', 'fef2c0', 'Later. Unlabelled counts as 3.'),
  @('plan-digest', '5319e7', 'Planner''s running digest. One open issue.'),
  @('owner-todo', 'b60205', 'Checklist of what only the owner can do. One open issue.')
)

foreach ($l in $labels) {
  $name, $color, $desc = $l
  $ErrorActionPreference = 'Continue'
  $out = gh api -X POST "repos/$Repo/labels" -f "name=$name" -f "color=$color" -f "description=$desc" 2>&1
  $code = $LASTEXITCODE
  $ErrorActionPreference = 'Stop'
  if ($code -eq 0) { "created  $name"; continue }
  if ("$out" -match '422') {
    $enc = $name -replace ':', '%3A'
    gh api -X PATCH "repos/$Repo/labels/$enc" -f "new_name=$name" -f "color=$color" -f "description=$desc" | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "failed to update $name" }
    "updated  $name"
  } else {
    throw "failed $name : $out"
  }
}
