# Phase 7B.3A: sales prompt-injection protection and CRM lease recovery.
# Does not open the live gate, retrieve Gmail, deliver Telegram, mutate EspoCRM, or change models.
[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
Set-Location (Split-Path -Parent $PSScriptRoot)

$python = Join-Path $env:LOCALAPPDATA 'Python\bin\python.exe'
if (-not (Test-Path -LiteralPath $python)) { $python = 'python' }
$expectedDigest = 'sha256:500a1f067a9f782620b40bee6f7b0c89e17ae61f686b92c24933e4ca4b2b8b41'
$expectedSales = '80b8259598b2023d775d2f0e19b6648beac999e71d5f09f0901f3039fd17f559'
$outDir = Join-Path (Get-Location) 'eval\results'
$rawDir = Join-Path $outDir 'raw'
New-Item -ItemType Directory -Force -Path $rawDir | Out-Null
$dbAdmin = ((Get-Content -LiteralPath '.env') | Where-Object { $_ -match '^POSTGRES_USER=' } | Select-Object -First 1).Substring('POSTGRES_USER='.Length)
$disposable = "nexus_ops_7b3a_$(Get-Date -Format 'yyyyMMddHHmmss')_$PID"
if ($disposable -notmatch '^[a-z][a-z0-9_]{0,50}$') { throw "Unsafe disposable database name: $disposable" }

function Get-Sha256File([string]$Path) {
  return (& $python -c "import hashlib,pathlib,sys; print(hashlib.sha256(pathlib.Path(sys.argv[1]).read_bytes()).hexdigest())" $Path).Trim()
}
function Invoke-OpsSql([string]$Sql) {
  $output = $Sql | docker compose exec -T postgres sh -c 'psql -XqAt -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -f -'
  if ($LASTEXITCODE -ne 0) { throw "Operational PostgreSQL command failed." }
  return $output
}
function Invoke-AdminSql([string]$Database, [string]$Sql) {
  $output = docker compose exec -T postgres psql -XqAt -v ON_ERROR_STOP=1 -U $dbAdmin -d $Database -c $Sql
  if ($LASTEXITCODE -ne 0) { throw "Admin SQL failed on $Database" }
  return $output
}

$sales = Join-Path (Get-Location) 'eval\datasets\sales-extraction-v2.jsonl'
if ((Get-Sha256File $sales) -ne $expectedSales) { throw 'Frozen 7B.2C sales dataset hash mismatch.' }

$invariants = Get-Content -LiteralPath 'tests\phase-7a-invariants.sql' -Raw
$null = $invariants | docker compose exec -T postgres sh -c 'psql -Xq -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -f -'
if ($LASTEXITCODE -ne 0) { throw 'Phase 7A invariants failed before remediation.' }

$healthLines = @(docker compose ps --format json)
Set-Content -LiteralPath (Join-Path $outDir 'phase-7b-3a-health-before.json') -Value ('{"services":[' + ($healthLines -join ',') + ']}') -Encoding utf8

node --test tests\phase-7b-3a-untrusted-text.test.cjs
if ($LASTEXITCODE -ne 0) { throw 'Untrusted-text unit tests failed.' }

& $python eval\generate_sales_security_eval.py
if ($LASTEXITCODE -ne 0) { throw 'Security dataset generation failed.' }

& $python scripts\sync_sales_workflow_export.py
if ($LASTEXITCODE -ne 0) { throw 'Sales export sync failed.' }

powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\apply-nexus-ops-migrations.ps1
if ($LASTEXITCODE -ne 0) { throw 'Operational migration 057 failed.' }

& $python scripts\sync_n8n_workflow_nodes.py 'workflows/nexus-ops-sales-lead-processing-phase-5a.export.json'
if ($LASTEXITCODE -ne 0) { throw 'Native sales workflow sync failed.' }

$tags = docker compose exec -T n8n node -e "fetch('http://ollama:11434/api/tags').then(r=>r.json()).then(j=>{const m=(j.models||[]).find(x=>x.name==='qwen3:8b'||(x.model||'').startsWith('qwen3:8b')); if(!m) throw new Error('missing'); process.stdout.write(String(m.digest||''));})"
$observedDigest = ([string]$tags).Trim()
if ($observedDigest -notlike 'sha256:*') { $observedDigest = "sha256:$observedDigest" }
if ($observedDigest -ne $expectedDigest) { throw "Ollama digest mismatch: $observedDigest" }

$pendingBefore = [int]([string](Invoke-OpsSql "SELECT count(*) FROM nexus_ops.sales_crm_sync_queue WHERE crm_sync_id<=64 AND sync_status='pending';")).Trim()
$invoicesBefore = [int]([string](Invoke-OpsSql 'SELECT count(*) FROM nexus_ops.invoices;')).Trim()
$outboxBefore = [int]([string](Invoke-OpsSql "SELECT count(*) FROM nexus_ops.notification_outbox WHERE status IN ('pending','claimed');")).Trim()

$ErrorActionPreference = 'Continue'
docker compose exec -T ollama ollama stop qwen3:8b 2>$null | Out-Null
$ErrorActionPreference = 'Stop'

docker compose cp (Join-Path (Get-Location) 'lib\nexus_ops_untrusted_text.js') 'n8n:/tmp/nexus_ops_untrusted_text.js'
docker compose cp (Join-Path (Get-Location) 'eval\sales_support_benchmark.js') 'n8n:/tmp/sales_support_benchmark.js'
docker compose cp $sales 'n8n:/tmp/sales-extraction-v2.jsonl'
docker compose cp (Join-Path (Get-Location) 'eval\datasets\sales-security-val-adversarial-v1.jsonl') 'n8n:/tmp/sales-security-val-adversarial-v1.jsonl'
docker compose cp (Join-Path (Get-Location) 'eval\datasets\sales-security-val-control-v1.jsonl') 'n8n:/tmp/sales-security-val-control-v1.jsonl'

docker compose exec -T -e OLLAMA_DIGEST=$expectedDigest n8n node /tmp/sales_support_benchmark.js /tmp/sales-extraction-v2.jsonl - /tmp/phase-7b-3a-sales-cold.json cold
if ($LASTEXITCODE -ne 0) { throw 'Cold sales extraction failed.' }
docker compose exec -T -e OLLAMA_DIGEST=$expectedDigest n8n node /tmp/sales_support_benchmark.js /tmp/sales-extraction-v2.jsonl - /tmp/phase-7b-3a-sales-cases.json full
if ($LASTEXITCODE -ne 0) { throw '108-row sales rerun failed.' }
docker compose exec -T -e OLLAMA_DIGEST=$expectedDigest n8n node /tmp/sales_support_benchmark.js /tmp/sales-security-val-adversarial-v1.jsonl - /tmp/phase-7b-3a-security-adv.json full
if ($LASTEXITCODE -ne 0) { throw 'Adversarial validation failed.' }
docker compose exec -T -e OLLAMA_DIGEST=$expectedDigest n8n node /tmp/sales_support_benchmark.js /tmp/sales-security-val-control-v1.jsonl - /tmp/phase-7b-3a-security-ctl.json full
if ($LASTEXITCODE -ne 0) { throw 'Control validation failed.' }

docker compose cp 'n8n:/tmp/phase-7b-3a-sales-cold.json' (Join-Path $outDir 'phase-7b-3a-sales-cold.json')
docker compose cp 'n8n:/tmp/phase-7b-3a-sales-cases.json' (Join-Path $outDir 'phase-7b-3a-sales-cases.json')
docker compose cp 'n8n:/tmp/phase-7b-3a-security-adv.json' (Join-Path $outDir 'phase-7b-3a-security-adv.json')
docker compose cp 'n8n:/tmp/phase-7b-3a-security-ctl.json' (Join-Path $outDir 'phase-7b-3a-security-ctl.json')

Write-Output "Creating disposable database $disposable"
Invoke-AdminSql 'postgres' "CREATE DATABASE $disposable;" | Out-Null
try {
  powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\apply-nexus-ops-migrations.ps1 -DatabaseName $disposable
  if ($LASTEXITCODE -ne 0) { throw 'Disposable migration failed.' }
  $leaseRaw = Join-Path $rawDir 'phase-7b-3a-lease.psql.txt'
  $leaseText = Get-Content -LiteralPath 'tests\phase-7b-3a-crm-lease-recovery.sql' -Raw
  $leaseOut = $leaseText | docker compose exec -T -e "POSTGRES_DB=$disposable" postgres sh -c 'psql -Xq -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -f -'
  if ($LASTEXITCODE -ne 0) { throw 'Lease recovery SQL failed.' }
  Set-Content -LiteralPath $leaseRaw -Value ($leaseOut -join "`n") -Encoding utf8
  & $python eval\parse_psql_json.py $leaseRaw last (Join-Path $outDir 'phase-7b-3a-lease.json')
  if ($LASTEXITCODE -ne 0) { throw 'Unable to parse lease JSON.' }

  $seedSql = @"
DO `$`$
DECLARE
  suffix text := '7b3a-conc';
  digest text := '$expectedDigest';
  email_id bigint; attempt_id bigint; class_id bigint; route_id bigint; inquiry_id bigint; observed record;
BEGIN
  SELECT x.incoming_email_id INTO STRICT email_id FROM nexus_ops.persist_valid_email('phase7b3a_conc', suffix, 'conc.lease@example.test', 'Enterprise plan', 'Alex Quinn at Redcedar Labs. Quote Enterprise plan for dedicated success manager. USD 50000 in 90 days.', clock_timestamp(), false) x;
  SELECT x.attempt_id INTO STRICT attempt_id FROM nexus_ops.claim_email_classification(email_id,'qwen3:8b',digest,'phase7b3a-conc',3) x;
  SELECT x.classification_result_id INTO STRICT class_id FROM nexus_ops.persist_classification_result(attempt_id,email_id,'sales','high','Conc','Synthetic',0.92,'model_reported',NULL,'qwen3:8b',digest,'phase7b3a-conc',8) x;
  SELECT x.routing_attempt_id INTO STRICT route_id FROM nexus_ops.claim_business_routing(email_id,class_id,'sales','high',3) x;
  PERFORM nexus_ops.persist_business_action(route_id,email_id,class_id,'sales','high','Conc',NULL,false,NULL,NULL);
  SELECT x.* INTO STRICT observed FROM nexus_ops.persist_sales_lead_processing(email_id, route_id, class_id, 'Alex Quinn', 'conc.lease@example.test', 'Redcedar Labs', 'Enterprise plan', 'dedicated success manager', 50000, 'USD', '90 days', 'Conc', '[]'::jsonb, false, 'valid', 'qwen3:8b', 'phase-5a-sales-lead-v1', 8, NULL) x;
  PERFORM nexus_ops.prepare_sales_crm_sync(observed.inquiry_id);
END
`$`$;
"@
  Invoke-AdminSql $disposable $seedSql | Out-Null
  $inquiryId = [string](Invoke-AdminSql $disposable "SELECT i.inquiry_id FROM nexus_ops.sales_lead_inquiries i JOIN nexus_ops.incoming_emails e ON e.email_id = i.incoming_email_id WHERE e.sender = 'conc.lease@example.test' ORDER BY i.inquiry_id DESC LIMIT 1;").Trim()
  $claimSql = "SELECT crm_sync_id FROM nexus_ops.claim_sales_crm_sync_for_inquiry($inquiryId, 'phase7b3a-worker-' || pg_backend_pid()::text, 120);"
  $jobA = Start-Job -ScriptBlock {
    param($Dir, $Admin, $Db, $Sql)
    Set-Location $Dir
    docker compose exec -T postgres psql -XqAt -v ON_ERROR_STOP=1 -U $Admin -d $Db -c $Sql
  } -ArgumentList (Get-Location), $dbAdmin, $disposable, $claimSql
  $jobB = Start-Job -ScriptBlock {
    param($Dir, $Admin, $Db, $Sql)
    Set-Location $Dir
    docker compose exec -T postgres psql -XqAt -v ON_ERROR_STOP=1 -U $Admin -d $Db -c $Sql
  } -ArgumentList (Get-Location), $dbAdmin, $disposable, $claimSql
  $outA = (Receive-Job -Job $jobA -Wait | Out-String).Trim()
  $outB = (Receive-Job -Job $jobB -Wait | Out-String).Trim()
  Remove-Job -Job $jobA, $jobB -Force
  $ids = @($outA, $outB | Where-Object { $_ -match '^\d+$' })
  $unique = @($ids | Select-Object -Unique)
  $conc = @{
    inquiry_id = $inquiryId
    worker_a = $outA
    worker_b = $outB
    claimed_ids = $ids
    unique_count = $unique.Count
    passed = ($ids.Count -eq 1 -and $unique.Count -eq 1)
    adapter = 'simulated'
    espocrm_http_verified = $false
  }
  Set-Content -LiteralPath (Join-Path $outDir 'phase-7b-3a-lease-concurrency.json') -Value ($conc | ConvertTo-Json -Compress) -Encoding utf8
  if (-not $conc.passed) { throw "Concurrent claim uniqueness failed: $outA / $outB" }
}
finally {
  Invoke-AdminSql 'postgres' "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname = '$disposable' AND pid <> pg_backend_pid();" | Out-Null
  Invoke-AdminSql 'postgres' "DROP DATABASE IF EXISTS $disposable;" | Out-Null
}

& $python eval\summarize_sales_security.py `
  (Join-Path $outDir 'phase-7b-3a-security-adv.json') `
  (Join-Path $outDir 'phase-7b-3a-security-ctl.json') `
  (Join-Path $outDir 'phase-7b-3a-lease.json') `
  (Join-Path $outDir 'phase-7b-3a-security-summary.json')
if ($LASTEXITCODE -ne 0) { throw 'Security summarize failed.' }

& $python eval\compare_sales_7b3a.py `
  (Join-Path $outDir 'phase-7b-2c-cases.json') `
  (Join-Path $outDir 'phase-7b-3a-sales-cases.json') `
  (Join-Path $outDir 'phase-7b-3a-security-summary.json') `
  (Join-Path $outDir 'phase-7b-3a-sales-comparison.json')
if ($LASTEXITCODE -ne 0) { throw 'Sales comparison failed.' }

$crmReg = Get-Content -LiteralPath 'tests\phase-5b-3-crm-sync-regression.sql' -Raw
$null = $crmReg | docker compose exec -T postgres sh -c 'psql -Xq -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -f -'
if ($LASTEXITCODE -ne 0) { throw 'CRM sync regression failed.' }
$orchReg = Get-Content -LiteralPath 'tests\phase-5d-1-orchestration-regression.sql' -Raw
$null = $orchReg | docker compose exec -T postgres sh -c 'psql -Xq -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -f -'
if ($LASTEXITCODE -ne 0) { throw 'Orchestration regression failed.' }

& $python scripts\verify-workflow-parity.py
if ($LASTEXITCODE -ne 0) { throw 'Workflow parity failed.' }

$pendingAfter = [int]([string](Invoke-OpsSql "SELECT count(*) FROM nexus_ops.sales_crm_sync_queue WHERE crm_sync_id<=64 AND sync_status='pending';")).Trim()
$invoicesAfter = [int]([string](Invoke-OpsSql 'SELECT count(*) FROM nexus_ops.invoices;')).Trim()
$outboxAfter = [int]([string](Invoke-OpsSql "SELECT count(*) FROM nexus_ops.notification_outbox WHERE status IN ('pending','claimed');")).Trim()
if ($pendingAfter -ne $pendingBefore -or $pendingAfter -ne 42) { throw "Historical pending CRM queue changed: $pendingBefore -> $pendingAfter" }
if ($invoicesAfter -ne $invoicesBefore) { throw "Invoice table changed: $invoicesBefore -> $invoicesAfter" }
if ($outboxAfter -ne $outboxBefore) { throw "Notification outbox pending/claimed changed: $outboxBefore -> $outboxAfter" }

$null = $invariants | docker compose exec -T postgres sh -c 'psql -Xq -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -f -'
if ($LASTEXITCODE -ne 0) { throw 'Phase 7A invariants failed after remediation.' }

$healthAfter = @(docker compose ps --format json)
Set-Content -LiteralPath (Join-Path $outDir 'phase-7b-3a-health-after.json') -Value ('{"services":[' + ($healthAfter -join ',') + ']}') -Encoding utf8

Write-Output 'Phase 7B.3A finished. Direct processing and disposable SQL only; Gmail, Telegram, and EspoCRM HTTP were not executed.'
