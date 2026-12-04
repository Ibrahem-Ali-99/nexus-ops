param([string]$BaseUrl = 'http://127.0.0.1:5690')

$ErrorActionPreference = 'Stop'
Set-Location (Split-Path -Parent $PSScriptRoot)
. (Join-Path $PSScriptRoot 'invoke-dashboard-http.ps1')
$session = [Microsoft.PowerShell.Commands.WebRequestSession]::new()
$headers = @{ Origin = $BaseUrl }
$paths = @('monitoring/summary','monitoring/queues','monitoring/traces','monitoring/traces/email:1',
  'monitoring/failures','monitoring/executions','monitoring/incidents','monitoring/workflows','health')
foreach ($path in $paths) {
  if ((Invoke-DashboardRequest "$BaseUrl/api/$path").StatusCode -ne 401) {
    throw "$path did not require authentication."
  }
}

function Read-Report([string]$Path, [int]$Status = 200) {
  $result = Invoke-DashboardRequest "$BaseUrl/api/$Path" -WebSession $session
  if ($result.StatusCode -ne $Status) { throw "$Path returned $($result.StatusCode)." }
  if ($result.Content -match '(?i)"(?:sender|recipient|message_id|thread_id|body|subject|payload|password|extraction_evidence|headers|token|failure_description|last_error)"\s*:') {
    throw "Private field in $Path."
  }
  return $result.Content | ConvertFrom-Json
}

function Assert-Equal($Actual, $Expected, [string]$Label) {
  if ($Actual -ne $Expected) { throw "$Label. Expected $Expected, observed $Actual." }
}

$oracle = @'
SELECT jsonb_build_object(
  'all_email',(SELECT count(*) FROM nexus_ops.incoming_emails),
  'live_email',(SELECT count(*) FROM nexus_reporting.email_origin WHERE origin='live'),
  'classification_n',(SELECT count(*) FROM nexus_ops.classification_attempts WHERE latency_ms>0 AND completed_at IS NOT NULL),
  'classification_median',(SELECT round((percentile_cont(.5) WITHIN GROUP (ORDER BY latency_ms))::numeric,1)
    FROM nexus_ops.classification_attempts WHERE latency_ms>0 AND completed_at IS NOT NULL),
  'classification_p95',(SELECT round((percentile_cont(.95) WITHIN GROUP (ORDER BY latency_ms))::numeric,1)
    FROM nexus_ops.classification_attempts WHERE latency_ms>0 AND completed_at IS NOT NULL),
  'classification_p99',(SELECT round((percentile_cont(.99) WITHIN GROUP (ORDER BY latency_ms))::numeric,1)
    FROM nexus_ops.classification_attempts WHERE latency_ms>0 AND completed_at IS NOT NULL),
  'historic_crm',(SELECT count(*) FROM nexus_ops.sales_crm_sync_queue WHERE crm_sync_id<=334 AND sync_status<>'succeeded'),
  'historical_digest',(SELECT md5(string_agg(to_jsonb(q)::text,'|' ORDER BY crm_sync_id))
     FROM nexus_ops.sales_crm_sync_queue q WHERE q.crm_sync_id<=64 AND q.sync_status='pending'),
  'support_trace',(SELECT 'email:'||incoming_email_id FROM nexus_ops.support_tickets WHERE support_ticket_id=42),
  'recent_trace',(SELECT trace FROM nexus_reporting.monitor_traces ORDER BY occurred_at DESC NULLS LAST,trace LIMIT 1),
  'incidents',(SELECT count(*) FROM nexus_monitor.incidents),
  'rule_count',(SELECT count(*) FROM nexus_monitor.thresholds),
  'live_gate',(SELECT live_enabled FROM nexus_ops.phase5d_orchestration_policy)
);
'@ | docker compose exec -T postgres sh -lc 'psql -qAt -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -f -'
if ($LASTEXITCODE -ne 0) { throw 'Reading the local PostgreSQL ground truth failed.' }
$ground = $oracle | ConvertFrom-Json
$body = @{password=[IO.File]::ReadAllText((Resolve-Path '.dashboard-local/operator-password.txt').Path).Trim()} | ConvertTo-Json -Compress
$login = Invoke-DashboardRequest "$BaseUrl/api/session" -Method POST -ContentType application/json -Headers $headers -WebSession $session -Body $body
Assert-Equal $login.StatusCode 204 'Reporting sign-in'
try {
  $all = Read-Report 'monitoring/summary?origin=all&days=0'
  $live = Read-Report 'monitoring/summary?origin=live&days=0'
  Assert-Equal ($all.outcomes | Where-Object metric -eq 'email').count $ground.all_email 'Total email receipts'
  Assert-Equal ($live.outcomes | Where-Object metric -eq 'email').count $ground.live_email 'Live email receipts'
  Assert-Equal (($all.throughput | Where-Object metric -eq 'email' | Measure-Object -Property count -Sum).Sum) $ground.all_email 'Daily email sum'
  $classification = $all.latency | Where-Object metric -eq 'classification_inference'
  Assert-Equal $classification.samples $ground.classification_n 'Classification sample count'
  Assert-Equal $classification.median_ms $ground.classification_median 'Classification median'
  if ($ground.classification_n -ge 20) { Assert-Equal $classification.p95_ms $ground.classification_p95 'Classification p95' }
  if ($ground.classification_n -ge 100) { Assert-Equal $classification.p99_ms $ground.classification_p99 'Classification p99' }
  foreach ($row in @($live.latency) + @($all.latency)) {
    if (($row.samples -lt 3 -and $null -ne $row.median_ms) -or
        ($row.samples -lt 20 -and $null -ne $row.p95_ms) -or
        ($row.samples -lt 100 -and $null -ne $row.p99_ms)) { throw 'An insufficient percentile was published.' }
  }
  if ($live.outcomes.Count -ge $all.outcomes.Count) { throw 'Origin filtering did not restrict outcomes.' }
  $recent = Read-Report 'monitoring/summary?origin=all&days=1'
  if (($recent.outcomes | Where-Object metric -eq 'email').count -ge $ground.all_email) { throw 'Date filtering did not restrict receipts.' }
  $queue = Read-Report 'monitoring/queues?origin=historical&days=0'
  $held = $queue.items | Where-Object {$_.queue -eq 'crm' -and $_.eligibility -eq 'held_historical'}
  Assert-Equal $held.count $ground.historic_crm 'Historical CRM eligibility'
  Assert-Equal $ground.historical_digest 'f49fd8d30c701933364f1216e0725afe' 'Historic queue checksum'
  Assert-Equal $ground.live_gate $false 'Live gate'
  $first = Read-Report 'monitoring/traces?origin=all&days=0&limit=1&page=1'
  $second = Read-Report 'monitoring/traces?origin=all&days=0&limit=1&page=2'
  Assert-Equal $first.items[0].trace $ground.recent_trace 'Trace ordering'
  if (!$first.has_next -or $first.items[0].trace -eq $second.items[0].trace) { throw 'Trace pagination failed.' }
  $target = [uri]::EscapeDataString($ground.support_trace)
  $trace = Read-Report "monitoring/traces/$target"
  Assert-Equal $trace.trace.trace $ground.support_trace 'Trace identity'
  foreach ($stage in @('gmail_intake','classification','routing','crm','notification')) {
    if ($stage -notin $trace.events.items.stage) { throw "Live support trace is missing $stage." }
  }
  if (!(($trace.links | Where-Object resource -eq 'ticket').record_id -contains 42)) { throw 'Support link is missing.' }
  Assert-Equal (Read-Report 'monitoring/traces?origin=all&days=0&search=email:9999999999999999').items.Count 0 'Empty trace search'
  $null = Read-Report 'monitoring/traces/invalid' 422
  $null = Read-Report 'monitoring/traces/email:9999999999999999' 404
  $failed = Read-Report 'monitoring/failures?origin=synthetic&days=0&stage=crm&limit=100'
  if (!$failed.items.Count -or @($failed.items | Where-Object stage -ne 'crm').Count) { throw 'Failure filtering failed.' }
  if (!($failed.items | Where-Object record_id -eq 499)) { throw 'Known synthetic CRM failure is missing.' }
  $executions = Read-Report 'monitoring/executions?origin=all&days=0&state=abandoned&limit=100'
  foreach ($id in @(1776,1777)) {
    if ($id -notin $executions.items.execution_id) { throw "Abandoned execution $id is missing." }
  }
  $incidents = Read-Report 'monitoring/incidents?limit=100'
  Assert-Equal @($incidents.incidents.items).Count $ground.incidents 'Incident reporting'
  Assert-Equal @($incidents.thresholds).Count $ground.rule_count 'Threshold reporting'
  Assert-Equal $incidents.external_delivery 'disabled' 'External alert isolation'
  $workflow = Read-Report 'monitoring/workflows'
  Assert-Equal $workflow.status 'current' 'CLI snapshot freshness'
  foreach ($id in @('8Slynt5QWZyRplji','ewD5oN27OCwcmPAv','Pk4eQueT4LwS4ce7','NxOpsPh5D1CrmJob','NxOpsPh5C2SlaMon','NxOpsPh6C2Mon')) {
    Assert-Equal ($workflow.workflows | Where-Object id -ceq $id).state 'inactive' "Activation of $id"
  }
  $services = (Read-Report 'health').services
  Assert-Equal ($services | Where-Object name -eq 'PostgreSQL').status 'healthy' 'PostgreSQL health'
  Assert-Equal ($services | Where-Object name -eq 'EspoCRM database').status 'not_probed' 'Unprobed service'
  if (!($services | Where-Object name -eq 'n8n').last_success_at) { throw 'Missing successful n8n check timestamp.' }
  Write-Output "All nine authenticated reporting checks passed. Email total $($ground.all_email), live $($ground.live_email), classification samples $($ground.classification_n)."
} finally {
  $null = Invoke-DashboardRequest "$BaseUrl/api/session" -Method DELETE -Headers $headers -WebSession $session
}
