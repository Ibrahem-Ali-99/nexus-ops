param([string]$BaseUrl = 'http://127.0.0.1:5690')

$ErrorActionPreference = 'Stop'
Set-Location (Split-Path -Parent $PSScriptRoot)
. (Join-Path $PSScriptRoot 'invoke-dashboard-http.ps1')
$BaseUrl = $BaseUrl.TrimEnd('/')
$session = [Microsoft.PowerShell.Commands.WebRequestSession]::new()
$headers = @{ Origin = $BaseUrl }

function Assert-Status($Response, [int]$Expected) {
  if ($Response.StatusCode -ne $Expected) {
    throw "Expected HTTP $Expected, observed $($Response.StatusCode)."
  }
}

Assert-Status (Invoke-DashboardRequest "$BaseUrl/healthz") 200
Assert-Status (Invoke-DashboardRequest "$BaseUrl/api/overview") 401
Assert-Status (Invoke-DashboardRequest "$BaseUrl/api/session" -Method POST -ContentType application/json -Body '{"password":"invalid"}' -Headers @{ Origin = 'http://example.invalid' }) 403
Assert-Status (Invoke-DashboardRequest "$BaseUrl/api/session" -Method POST -ContentType application/json -Body '{"password":"invalid"}' -Headers $headers) 401
Assert-Status (Invoke-DashboardRequest "$BaseUrl/api/session" -Method POST -ContentType application/json -Body '{"password":"invalid"}' -Headers $headers) 429

Start-Sleep -Milliseconds 2100
$login = Invoke-DashboardRequest "$BaseUrl/api/session" -Method POST -ContentType application/json -Headers $headers -WebSession $session -Body (
  @{ password = [IO.File]::ReadAllText((Resolve-Path '.dashboard-local/operator-password.txt').Path).Trim() } | ConvertTo-Json -Compress
)
Assert-Status $login 204
$cookie = $login.Headers['Set-Cookie'] -join ' '
if ($cookie -notmatch 'HttpOnly' -or $cookie -notmatch 'SameSite=strict') { throw 'Missing cookie protections.' }

try {
  $response = Invoke-DashboardRequest "$BaseUrl/api/overview?days=0" -WebSession $session
  Assert-Status $response 200
  if (($response.Headers['Cache-Control'] -join ' ') -notmatch 'no-store') { throw 'Missing no-store header.' }
  if ($response.Content -match '(?i)"(?:sender|recipient|subject|body|draft_body|payload|password|total_amount|budget_amount)"s*:') {
    throw 'Unexpected sensitive field in the overview payload.'
  }
  $overview = $response.Content | ConvertFrom-Json
  $observed = @{}
  foreach ($row in $overview.groups) {
    $observed[$row.metric] += $row.count
    $observed["$($row.metric).$($row.status)"] += $row.count
  }
  $observed.overdue_tickets = $overview.overdue.tickets
  $observed.overdue_milestones = $overview.overdue.milestones

  $ground = @'
BEGIN READ ONLY;
SELECT 'email',count(*) FROM nexus_ops.incoming_emails
UNION ALL SELECT 'classification',count(*) FROM nexus_ops.classification_results
UNION ALL SELECT 'routing',count(*) FROM nexus_ops.business_routing_attempts
UNION ALL SELECT 'sales',count(*) FROM nexus_ops.sales_lead_inquiries
UNION ALL SELECT 'invoices',count(*) FROM nexus_ops.invoices
UNION ALL SELECT 'approvals',count(*) FROM nexus_ops.approval_requests
UNION ALL SELECT 'support',count(*) FROM nexus_ops.support_tickets
UNION ALL SELECT 'crm',count(*) FROM nexus_ops.sales_crm_sync_queue
UNION ALL SELECT 'notifications',count(*) FROM nexus_ops.notification_outbox
UNION ALL SELECT 'sales.qualified',count(*) FROM nexus_ops.sales_leads WHERE inquiry_id IS NOT NULL AND qualification_status='qualified'
UNION ALL SELECT 'approvals.pending',count(*) FROM nexus_ops.approval_requests WHERE state='pending' AND expires_at>CURRENT_TIMESTAMP
UNION ALL SELECT 'classification.'||category,count(*) FROM nexus_ops.classification_results GROUP BY category;
WITH late AS (
  SELECT support_ticket_id,
         (first_responded_at IS NULL AND first_response_due_at<CURRENT_TIMESTAMP)::int AS response,
         (resolved_at IS NULL AND resolution_due_at<CURRENT_TIMESTAMP)::int AS resolution
  FROM nexus_ops.support_tickets WHERE ticket_status IN ('open','in_progress')
)
SELECT 'overdue_tickets',count(*) FROM late WHERE response=1 OR resolution=1
UNION ALL SELECT 'overdue_milestones',coalesce(sum(response),0)+coalesce(sum(resolution),0) FROM late;
COMMIT;
'@ | docker compose exec -T postgres sh -lc 'psql -qAt -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -f -'
  if ($LASTEXITCODE -ne 0) { throw 'Failed to read PostgreSQL ground truth.' }
  foreach ($line in $ground) {
    $metric, $expected = $line -split '\|', 2
    if ([int]$observed[$metric] -ne [int]$expected) { throw "Count mismatch for $metric." }
    Write-Output "$metric $expected"
  }

  $first = Invoke-RestMethod "$BaseUrl/api/activity?origin=synthetic&topic=email&limit=2&page=1&days=0" -WebSession $session
  $second = Invoke-RestMethod "$BaseUrl/api/activity?origin=synthetic&topic=email&limit=2&page=2&days=0" -WebSession $session
  if ($first.items.Count -ne 2 -or -not $first.has_next -or $second.items.Count -ne 2) { throw 'Unexpected pagination.' }
  foreach ($row in @($first.items) + @($second.items)) {
    if ($row.origin -ne 'synthetic' -or $row.metric -ne 'email') { throw 'Activity filter mismatch.' }
    if ($row.PSObject.Properties.Name.Count -ne 5) { throw 'Activity includes unapproved fields.' }
  }
  if (@($first.items.record_id | Where-Object { $_ -in $second.items.record_id }).Count) { throw 'Pages overlap.' }

  $empty = Invoke-RestMethod "$BaseUrl/api/activity?origin=live&topic=email&limit=2&page=1000&days=0" -WebSession $session
  if ($empty.items.Count -or $empty.has_next) { throw 'Expected an empty page.' }
  Assert-Status (Invoke-DashboardRequest "$BaseUrl/api/activity?limit=101" -WebSession $session) 422
  Assert-Status (Invoke-DashboardRequest "$BaseUrl/api/overview?origin=invalid" -WebSession $session) 422
  Assert-Status (Invoke-DashboardRequest "$BaseUrl/api/overview" -WebSession $session -Method POST) 405
  Assert-Status (Invoke-DashboardRequest "$BaseUrl/api/health" -WebSession $session) 200
} finally {
  Assert-Status (Invoke-DashboardRequest "$BaseUrl/api/session" -WebSession $session -Method DELETE -Headers $headers) 204
}

Assert-Status (Invoke-DashboardRequest "$BaseUrl/api/overview" -WebSession $session) 401
Write-Output 'Dashboard HTTP, authentication, filtering, pagination and PostgreSQL count checks passed.'
