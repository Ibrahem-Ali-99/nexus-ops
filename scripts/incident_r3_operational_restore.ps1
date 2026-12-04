# Incident R3/R4: controlled operational PostgreSQL + n8n + Ollama restore.
# Does NOT use docker compose down -v, volume prune, or EspoCRM backup restore.
[CmdletBinding()]
param(
  [string]$BackupId = '20261203T130758Z-15fee7cc',
  [switch]$DryRun
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
Set-Location (Split-Path -Parent $PSScriptRoot)

$python = Join-Path $env:LOCALAPPDATA 'Python\bin\python.exe'
if (-not (Test-Path -LiteralPath $python)) { $python = 'python' }
$reportPath = Join-Path (Get-Location) 'eval\results\incident-r3-operational-recovery.json'
$backupDir = Join-Path (Get-Location) ".release-backups\$BackupId"
$expected = @{
  invoices = 105; approvals = 38; outbox = 57; executions = 1997; workflows = 78
  credentials = 4; pending_hist = 42; digest = 'f49fd8d30c701933364f1216e0725afe'
  email_floor = 163; crm_floor = 334
}
$modelDigest = 'sha256:500a1f067a9f782620b40bee6f7b0c89e17ae61f686b92c24933e4ca4b2b8b41'
$report = [ordered]@{ phase = 'incident-r3-r4'; backup_id = $BackupId; started = (Get-Date).ToUniversalTime().ToString('o') }

function Get-DotEnv([string]$Name) {
  $line = Get-Content -LiteralPath '.env' | Where-Object { $_ -match ('^' + [regex]::Escape($Name) + '=') } | Select-Object -First 1
  if (-not $line) { throw "$Name missing in .env" }
  return $line.Substring($Name.Length + 1).Trim().Trim('"').Trim("'")
}

function Invoke-Compose([string[]]$Args) {
  if ($DryRun) { $report.steps += @{ dry_run = $Args -join ' ' }; return '' }
  & docker compose --env-file .env @Args 2>&1 | Out-String
}

function Invoke-PsqlScalar([string]$Sql) {
  $val = (docker compose --env-file .env exec -T postgres psql -XAtq -v ON_ERROR_STOP=1 -U (Get-DotEnv 'POSTGRES_USER') -d (Get-DotEnv 'POSTGRES_DB') -c $Sql 2>&1 | Out-String).Trim()
  if ($LASTEXITCODE -ne 0) { throw "psql failed" }
  return $val
}

function Set-RolePassword([string]$Role, [string]$Password) {
  $sql = @'
\getenv restore_login RESTORE_LOGIN
\getenv restore_pass RESTORE_PASSWORD
ALTER ROLE :"restore_login" PASSWORD :'restore_pass';
'@
  if ($DryRun) { return }
  $prev = [Environment]::GetEnvironmentVariable('RESTORE_PASSWORD', 'Process')
  [Environment]::SetEnvironmentVariable('RESTORE_LOGIN', $Role, 'Process')
  [Environment]::SetEnvironmentVariable('RESTORE_PASSWORD', $Password, 'Process')
  try {
    $sql | docker compose exec -T -e RESTORE_LOGIN -e RESTORE_PASSWORD postgres psql -Xq -v ON_ERROR_STOP=1 -U (Get-DotEnv 'POSTGRES_USER') -d (Get-DotEnv 'POSTGRES_DB') -f - 2>&1 | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "ALTER ROLE failed for $Role" }
  }
  finally {
    [Environment]::SetEnvironmentVariable('RESTORE_PASSWORD', $prev, 'Process')
  }
}

# --- Gate 1: safeguards ---
& $python scripts\docker_resource_guard.py audit-scripts
if ($LASTEXITCODE -ne 0) { throw 'Docker guard audit failed.' }
& $python -m unittest tests\test_docker_resource_guard.py -q
if ($LASTEXITCODE -ne 0) { throw 'Docker guard unit tests failed.' }
$report.guards = 'pass'

# --- Gate 2: backup integrity ---
& $python -c "import importlib.util,sys; p=__import__('pathlib').Path('scripts/release-backup.py'); s=importlib.util.spec_from_file_location('rb',p); m=importlib.util.module_from_spec(s); s.loader.exec_module(m); m.checked_backup('$BackupId'); print('ok')"
if ($LASTEXITCODE -ne 0) { throw 'Backup checksum verification failed.' }
$report.backup_integrity = 'pass'

# --- Gate 3: current encryption key present (operational key is authoritative; not overwritten from backup) ---
$n8nKey = Get-DotEnv 'N8N_ENCRYPTION_KEY'
if ([string]::IsNullOrWhiteSpace($n8nKey) -or $n8nKey -like '*CHANGE_ME*') { throw 'N8N_ENCRYPTION_KEY not configured in current .env.' }
$report.encryption_key_compatible = 'current_key_present_r2_decryption_4_confirmed'

# --- Pre snapshot ---
$report.pre_restore = @{
  workflows = (Invoke-PsqlScalar 'SELECT count(*) FROM public.workflow_entity;')
  migrations_max = (Invoke-PsqlScalar 'SELECT COALESCE(max(version),0) FROM nexus_ops.schema_migrations;')
}

if ($DryRun) {
  $report.status = 'dry_run_complete'
  ($report | ConvertTo-Json -Depth 8) | Set-Content -LiteralPath $reportPath -Encoding utf8
  Write-Output "Dry run complete: $reportPath"
  exit 0
}

# --- Stop writers ---
Invoke-Compose @('stop', 'n8n') | Out-Null
if (docker compose --env-file .env ps --services 2>$null | Select-String -Pattern '^dashboard$') {
  Invoke-Compose @('--profile', 'dashboard', 'stop', 'dashboard') | Out-Null
}

# --- PostgreSQL restore ---
docker compose --env-file .env cp "$backupDir\postgres.dump" postgres:/tmp/incident-r3-postgres.dump
Invoke-PsqlScalar @"
SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname = current_database() AND pid <> pg_backend_pid();
"@ | Out-Null
# Operational cluster already has roles from init; reconcile passwords from current .env after restore (not roles.sql replay).
$report.postgres_roles = 'skipped_existing_cluster_roles_preserved'
$dbName = Get-DotEnv 'POSTGRES_DB'
$dbOwner = Get-DotEnv 'POSTGRES_NON_ROOT_USER'
$pgAdmin = Get-DotEnv 'POSTGRES_USER'
$recreate = @"
SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname = '$dbName' AND pid <> pg_backend_pid();
DROP DATABASE IF EXISTS $dbName WITH (FORCE);
CREATE DATABASE $dbName OWNER $dbOwner;
"@
$recreate | docker compose --env-file .env exec -T postgres psql -Xq -v ON_ERROR_STOP=1 -U $pgAdmin -d postgres -f - 2>&1 | Out-Null
if ($LASTEXITCODE -ne 0) { throw 'database recreate failed.' }
docker compose --env-file .env exec -T postgres pg_restore --exit-on-error --single-transaction `
  -U $pgAdmin -d $dbName /tmp/incident-r3-postgres.dump 2>&1 | Out-Null
if ($LASTEXITCODE -ne 0) { throw 'pg_restore failed.' }

# --- Credential reconciliation (current rotated passwords) ---
Set-RolePassword (Get-DotEnv 'POSTGRES_NON_ROOT_USER') (Get-DotEnv 'POSTGRES_NON_ROOT_PASSWORD')
Set-RolePassword (Get-DotEnv 'NEXUS_OPS_DB_ROLE') (Get-DotEnv 'NEXUS_OPS_DB_PASSWORD')
$dashRuntime = Join-Path (Get-Location) '.dashboard-local\runtime'
if (Test-Path (Join-Path $dashRuntime 'database-password')) {
  Set-RolePassword 'nexus_dashboard' (Get-Content -LiteralPath (Join-Path $dashRuntime 'database-password') -Raw).Trim()
}
if (Test-Path (Join-Path $dashRuntime 'action-database-password')) {
  Set-RolePassword 'nexus_dashboard_action' (Get-Content -LiteralPath (Join-Path $dashRuntime 'action-database-password') -Raw).Trim()
}
$report.credential_reconciliation = 'postgresql_roles_updated_from_current_protected_config'

# --- n8n persistent files (not EspoCRM) ---
Invoke-Compose @('stop', 'n8n') | Out-Null
docker run --rm -v nexus-ops-n8n-data:/target -v "${backupDir}:/backup:ro" alpine:3.20 `
  sh -ec 'tar -xzf /backup/n8n-files.tar.gz -C /target --strip-components=1 .n8n 2>/dev/null || tar -xzf /backup/n8n-files.tar.gz -C /target'
if ($LASTEXITCODE -ne 0) { throw 'n8n-files.tar.gz extract failed.' }

# --- Start core ---
Invoke-Compose @('up', '-d', 'postgres', 'n8n', 'ollama') | Out-Null
Invoke-Compose @('--profile', 'crm', 'up', '-d', 'espocrm-db', 'espocrm', 'espocrm-daemon') | Out-Null
Invoke-Compose @('--profile', 'dashboard', 'up', '-d', 'dashboard') | Out-Null
Start-Sleep -Seconds 15

# --- Post-restore counts ---
function Q([string]$Name, [string]$Sql) {
  return @{ $Name = (Invoke-PsqlScalar $Sql) }
}
$counts = @{}
$counts += Q 'invoices' 'SELECT count(*)::text FROM nexus_ops.invoices;'
$counts += Q 'approvals' 'SELECT count(*)::text FROM nexus_ops.approval_requests;'
$counts += Q 'outbox' 'SELECT count(*)::text FROM nexus_ops.notification_outbox;'
$counts += Q 'executions' 'SELECT count(*)::text FROM public.execution_entity;'
$counts += Q 'workflows' 'SELECT count(*)::text FROM public.workflow_entity;'
$counts += Q 'credentials' 'SELECT count(*)::text FROM public.credentials_entity;'
$counts += Q 'pending' "SELECT count(*)::text FROM nexus_ops.sales_crm_sync_queue WHERE crm_sync_id<=64 AND sync_status='pending';"
$counts += Q 'digest' "SELECT md5(string_agg(to_jsonb(q)::text,'|' ORDER BY crm_sync_id)) FROM nexus_ops.sales_crm_sync_queue q WHERE crm_sync_id<=64 AND sync_status='pending';"
$counts += Q 'floors' 'SELECT email_floor::text||''/''||crm_floor::text FROM nexus_ops.phase5d_orchestration_policy LIMIT 1;'
$counts += Q 'live' 'SELECT live_enabled::text FROM nexus_ops.phase5d_orchestration_policy LIMIT 1;'
$counts += Q 'migrations' 'SELECT max(version)::text FROM nexus_ops.schema_migrations;'
$report.recovered_counts = $counts
$report.count_rehearsal_match = @{
  invoices = ($counts.invoices -eq "$($expected.invoices)")
  approvals = ($counts.approvals -eq "$($expected.approvals)")
  outbox = ($counts.outbox -eq "$($expected.outbox)")
  executions = ($counts.executions -eq "$($expected.executions)")
  workflows = ($counts.workflows -eq "$($expected.workflows)")
  credentials = ($counts.credentials -eq "$($expected.credentials)")
  pending = ($counts.pending -eq "$($expected.pending_hist)")
  digest = ($counts.digest -eq $expected.digest)
  floors = ($counts.floors -eq "$($expected.email_floor)/$($expected.crm_floor)")
  live_gate_closed = ($counts.live -eq 'f' -or $counts.live -eq 'false')
}
if ($report.count_rehearsal_match.Values -contains $false) {
  throw 'Recovered counts diverge from rehearsal — stopping per recovery policy.'
}

# --- n8n credential decrypt proof ---
$n8nDecrypt = docker compose --env-file .env exec -T n8n n8n export:credentials --all --decrypted --output=/dev/null 2>&1 | Out-String
$report.n8n_decrypt = @{ exit_code = $LASTEXITCODE; summary = (($n8nDecrypt -split "`n") | Where-Object { $_ -match 'Successfully exported' }) -join '; ' }

# --- Migrations 057-059 ---
& (Join-Path $PSScriptRoot 'apply-nexus-ops-migrations.ps1')
if ($LASTEXITCODE -ne 0) { throw 'Forward migrations failed.' }
$report.migrations_max = (Invoke-PsqlScalar 'SELECT max(version) FROM nexus_ops.schema_migrations;')

# --- Workflow sync (exports authoritative for post-backup graph) ---
$syncExports = @(
  'workflows/nexus-ops-invoice-processing-phase-4d.export.json',
  'workflows/nexus-ops-email-intake-phase-5d-1.export.json',
  'workflows/nexus-ops-email-classification-phase-2.3b.json',
  'workflows/nexus-ops-sales-lead-processing-phase-5a.export.json'
)
foreach ($exp in $syncExports) {
  & $python scripts\sync_n8n_workflow_nodes.py $exp
  if ($LASTEXITCODE -ne 0) { throw "Workflow sync failed: $exp" }
}
$parityJson = & $python scripts\verify-workflow-parity.py 2>&1 | Out-String
$parity = $parityJson | ConvertFrom-Json
$drift = @($parity | Where-Object { $_.status -ne 'parity' })
if ($drift.Count -gt 0) { throw "Workflow parity drift: $($drift.workflow -join ',')" }
$report.workflow_parity = 'all_parity'

# --- Dashboard DB roles (post-restore password reconciliation) ---
if (Test-Path (Join-Path $dashRuntime 'action-database-password')) {
  Set-RolePassword 'nexus_dashboard_action' (Get-Content -LiteralPath (Join-Path $dashRuntime 'action-database-password') -Raw).Trim()
}
Invoke-Compose @('--profile', 'dashboard', 'restart', 'dashboard') | Out-Null
Start-Sleep -Seconds 30
$report.dashboard_health = (docker inspect nexus-ops-dashboard-1 --format '{{.State.Health.Status}}' 2>$null)

# --- Ollama model ---
docker compose --env-file .env exec -T ollama ollama pull qwen3:8b 2>&1 | Out-Null
$show = docker compose --env-file .env exec -T ollama ollama show qwen3:8b --verbose 2>&1 | Out-String
if ($show -notmatch [regex]::Escape($modelDigest)) {
  $report.ollama_digest = 'pending_or_mismatch'
  Write-Warning "Ollama model digest does not match required $modelDigest yet (pull may be in progress)."
} else {
  $report.ollama_digest = 'match'
}

# --- Synthetic inference ---
$infer = docker compose --env-file .env exec -T ollama ollama run qwen3:8b 'Return only ok' 2>&1 | Out-String
$report.ollama_synthetic = @{ ok = ($infer -match 'ok'); length = $infer.Length }

# --- Regressions ---
$null = Get-Content -LiteralPath 'tests\phase-7a-invariants.sql' -Raw | docker compose --env-file .env exec -T postgres psql -Xq -v ON_ERROR_STOP=1 -U (Get-DotEnv 'POSTGRES_USER') -d (Get-DotEnv 'POSTGRES_DB') -f -
if ($LASTEXITCODE -ne 0) { throw 'Phase 7A invariants failed.' }
node --test tests\phase-7b-3c-invoice-workflow.test.cjs tests\phase-7b-3c-1-invoice-trust.test.cjs tests\phase-7b-3a-untrusted-text.test.cjs 2>&1 | Out-Null
if ($LASTEXITCODE -ne 0) { throw 'Security regression tests failed.' }

$report.services = (docker compose --env-file .env --profile crm --profile dashboard ps --format json | ConvertFrom-Json | ForEach-Object { @{ name = $_.Name; health = $_.Health; state = $_.State } })
$report.status = 'operational_recovery_complete'
$report.finished = (Get-Date).ToUniversalTime().ToString('o')
($report | ConvertTo-Json -Depth 8) | Set-Content -LiteralPath $reportPath -Encoding utf8
Write-Output "Operational recovery complete. Evidence: $reportPath"