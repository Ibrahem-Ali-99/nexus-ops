param([string]$BaseUrl = 'http://127.0.0.1:5690')
$ErrorActionPreference = 'Stop'
Set-Location (Split-Path -Parent $PSScriptRoot)
. (Join-Path $PSScriptRoot 'invoke-dashboard-http.ps1')
$session = [Microsoft.PowerShell.Commands.WebRequestSession]::new()
$headers = @{ Origin = $BaseUrl }

function Request([string]$Path) {
  Invoke-DashboardRequest "$BaseUrl/api/$Path" -WebSession $session
}
function Read-Report([string]$Path) {
  $response = Request $Path
  if ($response.StatusCode -ne 200) { throw "$Path returned $($response.StatusCode)." }
  if ($response.Content -match '(?i)"(?:sender|recipient|subject|body|draft_body|payload|password|token_hash|callback_token|error_summary|failure_description)"\s*:') {
    throw "Unapproved field in $Path."
  }
  $response.Content | ConvertFrom-Json
}

if ((Request 'workspace/ticket/42').StatusCode -ne 401) { throw 'Detail does not require authentication.' }
$body = @{ password = [IO.File]::ReadAllText((Resolve-Path '.dashboard-local/operator-password.txt').Path).Trim() } | ConvertTo-Json -Compress
$login = Invoke-DashboardRequest "$BaseUrl/api/session" -Method POST -ContentType application/json -Headers $headers -WebSession $session -Body $body
if ($login.StatusCode -ne 204) { throw "Sign-in returned $($login.StatusCode)." }

try {
  $ground = @'
BEGIN READ ONLY;
SELECT 'email',count(*) FROM nexus_ops.incoming_emails
UNION ALL SELECT 'invoice',count(*) FROM nexus_ops.invoices
UNION ALL SELECT 'sale',count(*) FROM nexus_ops.sales_lead_inquiries
UNION ALL SELECT 'ticket',count(*) FROM nexus_ops.support_tickets
UNION ALL SELECT 'crm',count(*) FROM nexus_ops.sales_crm_sync_queue
UNION ALL SELECT 'notification',count(*) FROM nexus_ops.notification_outbox
UNION ALL SELECT 'approval',count(*) FROM nexus_ops.approval_requests;
COMMIT;
'@ | docker compose exec -T postgres sh -lc 'psql -qAt -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -f -'
  if ($LASTEXITCODE -ne 0) { throw 'Ground truth query failed.' }
  foreach ($line in $ground) {
    $resource, $count = $line -split '\|', 2
    $ids = [Collections.Generic.HashSet[long]]::new()
    $number = 1
    do {
      $result = Read-Report "workspace/${resource}?origin=all&days=0&limit=100&page=$number"
      foreach ($item in $result.items) { if (-not $ids.Add($item.record_id)) { throw "Duplicate $resource ID" } }
      $number++
    } while ($result.has_next)
    if ($ids.Count -ne [int]$count) { throw "Count mismatch for $resource." }
    Write-Output "$resource $count"
  }

  $ticket = Read-Report 'workspace/ticket/42'
  if ($ticket.record.attributes.customer -ne 'Mira Calder' -or $ticket.record.attributes.crm_case -ne '6b0ebcc6f0e3b7cb3' -or
      $ticket.record.attributes.priority -ne 'critical' -or -not ($ticket.sections.section -contains 'conversation') -or
      -not ($ticket.sections.section -contains 'drafts')) { throw 'Ticket details or associations are incorrect.' }
  $inbox = Read-Report 'workspace/email/211'
  if ($inbox.record.attributes.ticket -ne 42 -or $inbox.record.attributes.attachments -ne 'none') { throw 'Intake correlation mismatch.' }
  $invoices = Read-Report 'workspace/invoice/102?section=line_items'
  if (-not $invoices.events.items.Count -or $invoices.record.origin -ne 'synthetic') { throw 'Invoice lines or origin missing.' }
  $sales = Read-Report 'workspace/sale?search=Silverfen&origin=live'
  if ($sales.items.Count -ne 1 -or $sales.items[0].record_id -ne 50) { throw 'Live sales search returned an unexpected record.' }
  $sale = Read-Report 'workspace/sale/50'
  if ($sale.record.attributes.budget -ne '18000.00' -or $sale.record.attributes.currency -ne 'USD') { throw 'Declared budget mismatch.' }
  $totals = Read-Report 'opportunities?origin=live'
  if ($totals.items.Count -ne 1 -or $totals.items[0].declared_budget -ne '18000.00') { throw 'Opportunity summary mismatch.' }
  $review = Read-Report 'workspace/review?origin=live'
  if (-not ($review.items.title -contains 'Support response draft')) { throw 'Support review draft missing.' }
  $audit = Read-Report 'workspace/audit?origin=live&search=new_issue'
  if (-not ($audit.items.attributes.related_id -contains 42)) { throw 'Audit correlation missing.' }
  $crm = Read-Report 'workspace/crm/498'
  if ($crm.record.status -ne 'succeeded' -or -not ($crm.sections.section -contains 'crm_attempts')) { throw 'Case synchronization evidence missing.' }
  $notice = Read-Report 'workspace/notification/133'
  if ($notice.record.status -ne 'sent' -or $notice.record.attributes.eligibility -ne 'terminal') { throw 'Delivery state mismatch.' }
  $errors = Read-Report 'workspace/error?origin=synthetic&days=0'
  $page1 = Read-Report 'workspace/email?origin=synthetic&days=0&limit=2'
  $page2 = Read-Report 'workspace/email?origin=synthetic&days=0&limit=2&page=2'
  if (-not $page1.has_next -or $page2.items.Count -ne 2 -or @($page1.items.record_id | Where-Object { $_ -in $page2.items.record_id }).Count) { throw 'Paging overlap.' }
  foreach ($case in @(@('workspace/ticket/999999999',404), @('workspace/invoice?origin=invalid',422), @('workspace/invoice?limit=101',422))) {
    if ((Request $case[0]).StatusCode -ne $case[1]) { throw "Unexpected error response for $($case[0])." }
  }
  Write-Output "Workspace routes, details, sanitized fields, filters and errors passed. Synthetic failure records on first page: $($errors.items.Count)."
} finally {
  Invoke-DashboardRequest "$BaseUrl/api/session" -Method DELETE -Headers $headers -WebSession $session | Out-Null
}
