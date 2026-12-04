# Phase 7B.3E: isolated integration, performance, and reliability verification.
# Does not open the live gate, retrieve Gmail, deliver Telegram, mutate operational EspoCRM, or optimize prompts.
[CmdletBinding()]
param(
  [switch]$SkipIsolatedCrm,
  [switch]$SkipPerformance,
  [switch]$SkipRegressions
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
Set-Location (Split-Path -Parent $PSScriptRoot)

$python = Join-Path $env:LOCALAPPDATA 'Python\bin\python.exe'
if (-not (Test-Path -LiteralPath $python)) { $python = 'python' }
$outDir = Join-Path (Get-Location) 'eval\results'
$rawDir = Join-Path $outDir 'raw'
New-Item -ItemType Directory -Force -Path $rawDir | Out-Null
$dbAdmin = ((Get-Content -LiteralPath '.env') | Where-Object { $_ -match '^POSTGRES_USER=' } | Select-Object -First 1).Substring('POSTGRES_USER='.Length)
$disposable = "nexus_ops_7b3e_$(Get-Date -Format 'yyyyMMddHHmmss')_$PID"
$composeFiles = @('-f', 'compose.yaml')
$composeIso = @('--project-name', 'nexus-ops-7b3e', '-f', 'compose.integration-7b3e.yaml')

function Invoke-OpsSql([string]$Sql) {
  $output = $Sql | docker compose exec -T postgres sh -c 'psql -XqAt -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -f -'
  if ($LASTEXITCODE -ne 0) { throw 'Operational PostgreSQL command failed.' }
  return $output
}
function Invoke-AdminSql([string]$Database, [string]$Sql) {
  $output = docker compose exec -T postgres psql -XqAt -v ON_ERROR_STOP=1 -U $dbAdmin -d $Database -c $Sql
  if ($LASTEXITCODE -ne 0) { throw "Admin SQL failed on $Database" }
  return $output
}
function Invoke-RollbackSqlFile([string]$RelativePath) {
  $sql = Get-Content -LiteralPath (Join-Path 'tests' $RelativePath) -Raw
  if ($sql -notmatch '(?im)^ROLLBACK;' -or $sql -match '(?im)^COMMIT;') { throw "Refusing non-rollback suite: $RelativePath" }
  $null = $sql | docker compose exec -T postgres sh -c 'psql -Xq -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -f -'
  if ($LASTEXITCODE -ne 0) { throw "$RelativePath failed." }
}

$pendingBefore = [int]([string](Invoke-OpsSql "SELECT count(*) FROM nexus_ops.sales_crm_sync_queue WHERE crm_sync_id<=64 AND sync_status='pending';")).Trim()
$digestBefore = ([string](Invoke-OpsSql "SELECT md5(string_agg(crm_sync_id::text||sync_status, ',' ORDER BY crm_sync_id)) FROM nexus_ops.sales_crm_sync_queue WHERE crm_sync_id<=64;")).Trim()

$invariants = Get-Content -LiteralPath 'tests\phase-7a-invariants.sql' -Raw
$null = $invariants | docker compose exec -T postgres sh -c 'psql -Xq -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -f -'
if ($LASTEXITCODE -ne 0) { throw 'Phase 7A invariants failed before 7B.3E.' }

# 1) Retry-limit root cause + lease matrix on disposable DB
$leaseOperational = Get-Content -LiteralPath 'tests\phase-7b-3a-crm-lease-recovery.sql' -Raw
$opRaw = $leaseOperational | docker compose exec -T postgres sh -c 'psql -Xq -t -A -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -f -'
$opJson = ($opRaw | Where-Object { $_ -match '^\{' }) | Select-Object -Last 1 | ConvertFrom-Json

Invoke-AdminSql 'postgres' "CREATE DATABASE $disposable;" | Out-Null
try {
  powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\apply-nexus-ops-migrations.ps1 -DatabaseName $disposable
  if ($LASTEXITCODE -ne 0) { throw 'Disposable migration failed.' }
  $leaseRawPath = Join-Path $rawDir 'phase-7b-3e-lease-disposable.psql.txt'
  $dispOut = $leaseOperational | docker compose exec -T -e "POSTGRES_DB=$disposable" postgres sh -c 'psql -Xq -t -A -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -f -'
  Set-Content -LiteralPath $leaseRawPath -Value ($dispOut -join "`n") -Encoding utf8
  & $python eval\parse_psql_json.py $leaseRawPath last (Join-Path $outDir 'phase-7b-3e-lease.json')
  if ($LASTEXITCODE -ne 0) { throw 'Unable to parse lease JSON.' }
} finally {
  Invoke-AdminSql 'postgres' "DROP DATABASE IF EXISTS $disposable WITH (FORCE);" | Out-Null
}

$rootCause = @{
  phase = '7B.3E'
  issue = 'retry_limit_enforced discrepancy between phase-7b-3a-lease.json (11/11) and phase-7b-3d-lease.json (10/11)'
  root_cause = 'Fixture status probe used ORDER BY crm_sync_id LIMIT 1 with an OR filter across inquiry payload/entity rows. On the operational database this selected an unrelated historical succeeded queue row (lowest crm_sync_id), not the synthetic retry fixture row.'
  production_defect = $false
  fix = 'tests/phase-7b-3a-crm-lease-recovery.sql now tracks target_crm_sync_id from the bootstrap claim and asserts status on that row only.'
  verification = @{
    operational_rollback_transaction = @{ passed = $opJson.passed; failed = $opJson.failed; retry_limit = ($opJson.tests | Where-Object { $_.id -eq 'retry_limit_enforced' }) }
    disposable_database = (Get-Content -LiteralPath (Join-Path $outDir 'phase-7b-3e-lease.json') -Raw | ConvertFrom-Json)
    phase_7b_3a_historical = @{ passed = 11; note = 'Ran on disposable DB in 7B.3A campaign' }
    phase_7b_3d_operational_misread = @{ passed = 10; failed_test = 'retry_limit_enforced'; misread_status = 'succeeded' }
  }
}
Set-Content -LiteralPath (Join-Path $outDir 'phase-7b-3e-retry-limit-root-cause.json') -Value ($rootCause | ConvertTo-Json -Depth 8) -Encoding utf8

# 7) Support lockout narrow policy probe
node eval\support_lockout_7b3e_policy.js eval\datasets\support-lockout-7b3e-val-v1.jsonl (Join-Path $outDir 'phase-7b-3e-support-lockout-policy.json')
if ($LASTEXITCODE -ne 0) { throw 'Support lockout policy evaluation failed.' }

# 5-6) Performance / inference characterization (container)
if (-not $SkipPerformance) {
  docker compose cp eval\integration_7b3e_e2e_performance.mjs n8n:/tmp/integration_7b3e_e2e_performance.mjs
  docker compose cp eval\datasets\email-classification-dev-v1.jsonl n8n:/tmp/email-classification-dev-v1.jsonl
  $samples = if ($env:INTEGRATION_7B3E_SAMPLES) { $env:INTEGRATION_7B3E_SAMPLES } else { '20' }
  docker compose exec -T -e INTEGRATION_7B3E_PERF_OUT=/tmp/phase-7b-3e-e2e-performance.json -e INTEGRATION_7B3E_SAMPLES=$samples n8n node /tmp/integration_7b3e_e2e_performance.mjs
  if ($LASTEXITCODE -ne 0) { throw 'E2E performance collection failed.' }
  docker compose cp n8n:/tmp/phase-7b-3e-e2e-performance.json (Join-Path $outDir 'phase-7b-3e-e2e-performance.json')
  $vram = nvidia-smi --query-gpu=memory.used,memory.total --format=csv,noheader,nounits 2>$null | Select-Object -First 1
  if ($vram) {
    $perf = Get-Content (Join-Path $outDir 'phase-7b-3e-e2e-performance.json') -Raw | ConvertFrom-Json
    $parts = $vram.Split(',').ForEach({ $_.Trim() })
    if (-not $perf.resource) { $perf | Add-Member -NotePropertyName resource -NotePropertyValue (@{}) }
    $perf.resource | Add-Member -NotePropertyName idle_vram_mib -NotePropertyValue ([int]$parts[0]) -Force
    $perf.resource | Add-Member -NotePropertyName vram_total_mib -NotePropertyValue ([int]$parts[1]) -Force
    Set-Content -LiteralPath (Join-Path $outDir 'phase-7b-3e-e2e-performance.json') -Value ($perf | ConvertTo-Json -Depth 8) -Encoding utf8
  }
}

# 4) Isolated EspoCRM HTTP verification (optional)
$crmHttpPath = Join-Path $outDir 'phase-7b-3e-crm-http.json'
if (-not $SkipIsolatedCrm) {
  $envFiles = @('--env-file', (Join-Path (Get-Location) '.env'))
  if (Test-Path (Join-Path (Get-Location) '.integration-7b3e.local.env')) {
    $envFiles += @('--env-file', (Join-Path (Get-Location) '.integration-7b3e.local.env'))
  }
  $hasIso = $false
  foreach ($key in @('INTEGRATION_7B3E_DB_ROOT_PASSWORD', 'INTEGRATION_7B3E_DB_PASSWORD', 'INTEGRATION_7B3E_ADMIN_PASSWORD')) {
    if ([Environment]::GetEnvironmentVariable($key)) { $hasIso = $true }
  }
  if ($hasIso) {
    $isoNet = 'nexus-ops-7b3e-isolated'
    if (-not (docker network inspect $isoNet 2>$null)) {
      docker network create --driver bridge --subnet 10.253.77.0/24 $isoNet | Out-Null
    }
    docker compose @composeIso @envFiles --profile integration-7b3e up -d espocrm-7b3e-db espocrm-7b3e espocrm-7b3e-daemon
    $deadline = (Get-Date).AddMinutes(12)
    while ((Get-Date) -lt $deadline) {
      $hc = docker inspect --format '{{.State.Health.Status}}' nexus-ops-espocrm-7b3e-1 2>$null
      if ($hc -eq 'healthy') { break }
      Start-Sleep -Seconds 5
    }
    docker compose cp eval\integration_7b3e_crm_http.mjs n8n:/tmp/integration_7b3e_crm_http.mjs
    docker compose exec -T -e INTEGRATION_7B3E_HTTP_OUT=/tmp/phase-7b-3e-crm-http.json -e INTEGRATION_7B3E_ESPO_BASE=http://espocrm-7b3e/api/v1 -e INTEGRATION_7B3E_ESPO_API_KEY=$env:INTEGRATION_7B3E_ESPO_API_KEY n8n node /tmp/integration_7b3e_crm_http.mjs
    docker compose cp n8n:/tmp/phase-7b-3e-crm-http.json $crmHttpPath
    docker compose @composeIso @envFiles --profile integration-7b3e stop espocrm-7b3e-daemon espocrm-7b3e espocrm-7b3e-db
    docker compose @composeIso @envFiles --profile integration-7b3e rm -fv espocrm-7b3e-daemon espocrm-7b3e espocrm-7b3e-db
  } else {
    @{ phase = '7B.3E'; blocked = $true; blocker = 'Set INTEGRATION_7B3E_* passwords and INTEGRATION_7B3E_ESPO_API_KEY to enable isolated CRM HTTP suite.'; operational_espocrm = $false } |
      ConvertTo-Json | Set-Content -LiteralPath $crmHttpPath -Encoding utf8
  }
}

if (-not (Test-Path (Join-Path $outDir 'phase-7b-3e-native-executions.json'))) {
  node eval\integration_7b3e_native_runner.mjs eval\configs\integration-7b3e-native-manifest.json (Join-Path $outDir 'phase-7b-3e-native-executions.json')
}

if (-not $SkipRegressions) {
  node --test tests\phase-7b-3a-untrusted-text.test.cjs tests\phase-7b-3d-support-priority.test.cjs tests\phase-7b-3c-1-invoice-trust.test.cjs tests\phase-5d-4-gmail-routing.test.cjs tests\phase-7b-3e-support-lockout.test.cjs
  foreach ($suite in @('phase-5b-3-crm-sync-regression.sql', 'phase-5d-1-orchestration-regression.sql', 'phase-6c-2-monitoring-regression.sql', 'phase-7b-3a-crm-lease-recovery.sql')) {
    Invoke-RollbackSqlFile $suite
  }
  $parityPath = Join-Path $outDir 'phase-7b-3e-workflow-parity.json'
  & $python scripts\verify-workflow-parity.py | Tee-Object -FilePath $parityPath | Out-Null
  $parityExit = $LASTEXITCODE
  if ($parityExit -ne 0) {
    Write-Warning 'Workflow parity reported drift (see phase-7b-3e-workflow-parity.json); continuing 7B.3E evidence collection.'
  }
}

$null = $invariants | docker compose exec -T postgres sh -c 'psql -Xq -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -f -'
if ($LASTEXITCODE -ne 0) { throw 'Phase 7A invariants failed after 7B.3E.' }
$pendingAfter = [int]([string](Invoke-OpsSql "SELECT count(*) FROM nexus_ops.sales_crm_sync_queue WHERE crm_sync_id<=64 AND sync_status='pending';")).Trim()
$digestAfter = ([string](Invoke-OpsSql "SELECT md5(string_agg(crm_sync_id::text||sync_status, ',' ORDER BY crm_sync_id)) FROM nexus_ops.sales_crm_sync_queue WHERE crm_sync_id<=64;")).Trim()
if ($pendingBefore -ne $pendingAfter -or $digestBefore -ne $digestAfter) { throw 'Operational CRM pending digest changed during 7B.3E.' }

Set-Content -LiteralPath (Join-Path $outDir 'phase-7b-3e-health-after.json') -Value ('{"services":[' + ((docker compose ps --format json) -join ',') + ']}') -Encoding utf8
Write-Output 'Phase 7B.3E integration verification finished.'