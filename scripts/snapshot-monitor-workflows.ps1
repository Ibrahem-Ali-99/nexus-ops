$ErrorActionPreference = 'Stop'
Set-Location (Split-Path -Parent $PSScriptRoot)
$runtime = (Resolve-Path -LiteralPath '.dashboard-local/runtime').Path
$tracked = [ordered]@{
  '8Slynt5QWZyRplji' = 'Gmail Ingestion'
  'BAo8zWQICmtRR0P3' = 'Gmail Selective Attachment Retrieval'
  'FCYxU2nBBba7BxZR' = 'Gmail Attachment Intake'
  'I724WXSqjLtgj8KI' = 'Email Intake'
  'd985mCyNw8uhthna' = 'Email Classification'
  'Hej2pv2UknkRax4L' = 'Business Router'
  'mQY0O3HhkFk2mtfG' = 'Invoice Processing'
  'tntfnKg7zFTg6mH7' = 'Invoice Reconciliation'
  'RliG6pts2IH7Dmjq' = 'Invoice Approval Integration'
  'wLLm0dai2wxod7tN' = 'Sales Lead Processing'
  'NxOpsPh5C1Support' = 'Support Ticket Processing'
  'NxOpsPh5B3CrmSync' = 'CRM Synchronization'
  'NxOpsPh52CaseSync' = 'Support Case Synchronization'
  'NxOpsPh5D1CrmRun' = 'Persisted CRM Orchestration'
  'NxOpsPh5D1CrmJob' = 'Controlled CRM Background Recovery'
  'NxOpsPh5C2SlaMon' = 'Support SLA Monitoring'
  'YXWPCtTCxg4HuJe1' = 'Telegram Approval Processing'
  'ewD5oN27OCwcmPAv' = 'Telegram Notification Dispatch'
  'Pk4eQueT4LwS4ce7' = 'Telegram Update Polling'
  'NxOpsPh6C1Rec' = 'Dashboard Scoped Recovery'
  'NxOpsPh6C2Mon' = 'Internal Monitoring Evaluation'
}

function Get-WorkflowIds([string]$State) {
  $lines = docker compose exec -T n8n n8n list:workflow "--active=$State"
  if ($LASTEXITCODE -ne 0) { throw 'Unable to read workflow activation from n8n.' }
  foreach ($line in $lines) {
    if ($line -match '^([A-Za-z0-9_-]{1,50})[|]') { $Matches[1] }
  }
}

$active = @(Get-WorkflowIds 'true')
$inactive = @(Get-WorkflowIds 'false')
$workflows = @(
  foreach ($id in $tracked.Keys) {
    $state = if (($id -cin $active) -and ($id -cnotin $inactive)) { 'active' }
      elseif (($id -cin $inactive) -and ($id -cnotin $active)) { 'inactive' }
      else { 'unknown' }
    [ordered]@{ id = $id; name = $tracked[$id]; state = $state }
  }
)
$destination = Join-Path $runtime 'workflow-activation.json'
$temporary = Join-Path $runtime ('workflow-activation-' + [Guid]::NewGuid().ToString('N') + '.tmp')
$backup = $temporary + '.previous'
try {
  $snapshot = [ordered]@{ checked_at = [datetime]::UtcNow.ToString('o'); workflows = $workflows }
  [IO.File]::WriteAllText($temporary, ($snapshot | ConvertTo-Json -Depth 5 -Compress))
  if (Test-Path -LiteralPath $destination) {
    [IO.File]::Replace($temporary, $destination, $backup)
  } else {
    [IO.File]::Move($temporary, $destination)
  }
} finally {
  if (Test-Path -LiteralPath $temporary) { Remove-Item -LiteralPath $temporary }
  if (Test-Path -LiteralPath $backup) { Remove-Item -LiteralPath $backup }
}
Write-Output "Recorded $($workflows.Count) workflow states via n8n CLI."
