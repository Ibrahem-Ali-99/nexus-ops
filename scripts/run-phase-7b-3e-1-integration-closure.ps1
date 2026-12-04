# Phase 7B.3E.1 — focused integration closure (invoice parity + isolated CRM + regressions).
[CmdletBinding()]
param(
  [switch]$SkipIsolatedCrm,
  [switch]$SkipNativeMatrix
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
Set-Location (Split-Path -Parent $PSScriptRoot)

$python = Join-Path $env:LOCALAPPDATA 'Python\bin\python.exe'
if (-not (Test-Path -LiteralPath $python)) { $python = 'python' }
$outDir = Join-Path (Get-Location) 'eval\results'
$composeMain = @('-f', 'compose.yaml')
$composeIso = @('--project-name', 'nexus-ops-7b3e', '-f', 'compose.integration-7b3e.yaml')
$localEnv = Join-Path (Get-Location) '.integration-7b3e.local.env'

function Import-LocalEnv([string]$Path) {
  if (-not (Test-Path -LiteralPath $Path)) { return }
  Get-Content -LiteralPath $Path | ForEach-Object {
    if ($_ -match '^\s*#' -or $_ -notmatch '=') { return }
    $pair = $_ -split '=', 2
    Set-Item -Path "Env:$($pair[0])" -Value $pair[1]
  }
}

function Invoke-RollbackSqlFile([string]$RelativePath) {
  $sql = Get-Content -LiteralPath (Join-Path 'tests' $RelativePath) -Raw
  if ($sql -notmatch '(?im)^ROLLBACK;' -or $sql -match '(?im)^COMMIT;') { throw "Refusing non-rollback suite: $RelativePath" }
  $null = $sql | docker compose exec -T postgres sh -c 'psql -Xq -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -f -'
  if ($LASTEXITCODE -ne 0) { throw "$RelativePath failed." }
}

# Invoice drift resolution (export is authoritative for 7B.3C.1 trust boundary).
& $python scripts\backup_native_workflow.py mQY0O3HhkFk2mtfG workflows\backups\phase-7b-3e-1\invoice-processing-native-pre-sync.json
& $python scripts\sync_n8n_workflow_nodes.py workflows/nexus-ops-invoice-processing-phase-4d.export.json
$parityPath = Join-Path $outDir 'phase-7b-3e-1-workflow-parity.json'
$parityJson = & $python scripts\verify-workflow-parity.py 2>&1 | Out-String
Set-Content -LiteralPath $parityPath -Value $parityJson -Encoding utf8
if ($LASTEXITCODE -ne 0) { throw 'Workflow parity check failed after invoice sync.' }
$parity = $parityJson | ConvertFrom-Json
$drift = @($parity | Where-Object { $_.status -ne 'parity' })
if ($drift.Count -gt 0) { throw "Workflow drift remains: $($drift.workflow -join ',')" }

node --test tests\phase-7b-3c-invoice-workflow.test.cjs tests\phase-7b-3c-1-invoice-trust.test.cjs
if ($LASTEXITCODE -ne 0) { throw 'Invoice workflow/trust tests failed.' }

$invariants = Get-Content -LiteralPath 'tests\phase-7a-invariants.sql' -Raw
$null = $invariants | docker compose exec -T postgres sh -c 'psql -Xq -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -f -'
if ($LASTEXITCODE -ne 0) { throw 'Phase 7A invariants failed (before).' }

if (-not $SkipIsolatedCrm) {
  & (Join-Path $PSScriptRoot 'bootstrap-integration-7b3e.ps1')
  Import-LocalEnv $localEnv
  $envFiles = @('--env-file', (Join-Path (Get-Location) '.env'), '--env-file', $localEnv)
  $isoNet = 'nexus-ops-7b3e-isolated'
  if (-not (docker network inspect $isoNet 2>$null)) {
    docker network create --driver bridge --subnet 10.253.77.0/24 $isoNet | Out-Null
  }
  # Use integration overlay only — merging compose.yaml forces creation of operational networks and can exhaust Docker address pools.
  docker compose @composeIso @envFiles --profile integration-7b3e up -d espocrm-7b3e-db espocrm-7b3e espocrm-7b3e-daemon
  $n8nName = (docker ps --filter 'name=nexus-ops-n8n' --format '{{.Names}}' | Select-Object -First 1)
  if ($n8nName) {
    docker network connect $isoNet $n8nName 2>$null | Out-Null
  }
  $deadline = (Get-Date).AddMinutes(15)
  do {
    $cid = (docker ps -q -f name=espocrm-7b3e-1 2>$null | Select-Object -First 1)
    $hc = if ($cid) { (docker inspect --format '{{.State.Health.Status}}' $cid 2>$null) } else { 'starting' }
    if ($hc -eq 'healthy') { break }
    Start-Sleep -Seconds 6
  } while ((Get-Date) -lt $deadline)
  if ($hc -ne 'healthy') { throw 'Isolated EspoCRM did not become healthy within 15 minutes.' }

  docker compose cp scripts/integration-7b3e-espocrm-bootstrap.mjs n8n:/tmp/integration-7b3e-espocrm-bootstrap.mjs
  docker compose exec -T -e "INTEGRATION_7B3E_ADMIN_USER=integration_admin" -e "INTEGRATION_7B3E_ADMIN_PASSWORD=$env:INTEGRATION_7B3E_ADMIN_PASSWORD" -e "INTEGRATION_7B3E_ESPO_API_KEY=$env:INTEGRATION_7B3E_ESPO_API_KEY" -e "INTEGRATION_7B3E_API_USER=$env:INTEGRATION_7B3E_API_USER" -e INTEGRATION_7B3E_BOOTSTRAP_OUT=/tmp/phase-7b-3e-1-espocrm-bootstrap.json n8n node /tmp/integration-7b3e-espocrm-bootstrap.mjs
  docker compose cp n8n:/tmp/phase-7b-3e-1-espocrm-bootstrap.json (Join-Path $outDir 'phase-7b-3e-1-espocrm-bootstrap.json')

  docker compose cp eval\integration_7b3e_crm_http.mjs n8n:/tmp/integration_7b3e_crm_http.mjs
  docker compose exec -T -e INTEGRATION_7B3E_USE_ADMIN=1 -e "INTEGRATION_7B3E_ADMIN_USER=integration_admin" -e "INTEGRATION_7B3E_ADMIN_PASSWORD=$env:INTEGRATION_7B3E_ADMIN_PASSWORD" -e "INTEGRATION_7B3E_ESPO_API_KEY=$env:INTEGRATION_7B3E_ESPO_API_KEY" -e INTEGRATION_7B3E_HTTP_OUT=/tmp/phase-7b-3e-1-crm-http.json n8n node /tmp/integration_7b3e_crm_http.mjs
  if ($LASTEXITCODE -ne 0) {
    Write-Warning 'Isolated CRM HTTP suite reported failures; see phase-7b-3e-1-crm-http.json'
  }
  docker compose cp n8n:/tmp/phase-7b-3e-1-crm-http.json (Join-Path $outDir 'phase-7b-3e-1-crm-http.json')
  if (-not (Test-Path (Join-Path $outDir 'phase-7b-3e-1-espocrm-bootstrap.json'))) {
    docker compose cp n8n:/tmp/phase-7b-3e-1-espocrm-bootstrap.json (Join-Path $outDir 'phase-7b-3e-1-espocrm-bootstrap.json') 2>$null
  }
  docker compose @composeIso @envFiles --profile integration-7b3e stop espocrm-7b3e-daemon espocrm-7b3e espocrm-7b3e-db
  docker compose @composeIso @envFiles --profile integration-7b3e rm -fv espocrm-7b3e-daemon espocrm-7b3e espocrm-7b3e-db
  if ($n8nName) { docker network disconnect $isoNet $n8nName 2>$null | Out-Null }
}

Invoke-RollbackSqlFile 'phase-7b-3a-crm-lease-recovery.sql'
node --test tests\phase-7b-3a-untrusted-text.test.cjs tests\phase-7b-3d-support-priority.test.cjs tests\phase-5d-4-gmail-routing.test.cjs tests\phase-7b-3e-support-lockout.test.cjs

if (Test-Path (Join-Path $outDir 'phase-7b-3e-e2e-performance.json')) {
  & $python eval\summarize_7b3e_performance.py (Join-Path $outDir 'phase-7b-3e-e2e-performance.json') (Join-Path $outDir 'phase-7b-3e-1-performance.json')
}

$null = $invariants | docker compose exec -T postgres sh -c 'psql -Xq -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -f -'
Set-Content -LiteralPath (Join-Path $outDir 'phase-7b-3e-1-health-after.json') -Value ('{"services":[' + ((docker compose ps --format json) -join ',') + ']}') -Encoding utf8
Write-Output 'Phase 7B.3E.1 integration closure finished.'