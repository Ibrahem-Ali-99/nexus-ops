# Phase 7B.3D: sales and support optimization (dev select, frozen val, historical regression).
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
Set-Location (Split-Path -Parent $PSScriptRoot)

$python = Join-Path $env:LOCALAPPDATA 'Python\bin\python.exe'
if (-not (Test-Path -LiteralPath $python)) { $python = 'python' }
$expectedDigest = 'sha256:500a1f067a9f782620b40bee6f7b0c89e17ae61f686b92c24933e4ca4b2b8b41'
$outDir = Join-Path (Get-Location) 'eval\results'
$rawDir = Join-Path $outDir 'raw'
New-Item -ItemType Directory -Force -Path $rawDir | Out-Null
$dbAdmin = ((Get-Content -LiteralPath '.env') | Where-Object { $_ -match '^POSTGRES_USER=' } | Select-Object -First 1).Substring('POSTGRES_USER='.Length)
function Invoke-AdminSql([string]$Database, [string]$Sql) {
  $output = docker compose exec -T postgres psql -XqAt -v ON_ERROR_STOP=1 -U $dbAdmin -d $Database -c $Sql
  if ($LASTEXITCODE -ne 0) { throw "Admin SQL failed on $Database" }
  return $output
}

if (Get-ChildItem -LiteralPath $outDir -Filter 'phase-7b-3d-val-*-summary.json' -ErrorAction SilentlyContinue) {
  throw 'Frozen validation summaries already exist; refusing to rerun selection.'
}

& $python eval\generate_sales_support_7b3d_datasets.py
& $python eval\analyze_sales_baseline_7b3d.py
& $python eval\analyze_support_baseline_7b3d.py

$invariants = Get-Content -LiteralPath 'tests\phase-7a-invariants.sql' -Raw
$null = $invariants | docker compose exec -T postgres sh -c 'psql -Xq -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -f -'
node --test tests\phase-7b-3a-untrusted-text.test.cjs

docker compose cp eval\sales_support_optimize_benchmark.js n8n:/tmp/sales_support_optimize_benchmark.js
docker compose cp eval\configs\sales-support-candidates-v1.json n8n:/tmp/sales-support-candidates-v1.json
docker compose cp lib\nexus_ops_untrusted_text.js n8n:/tmp/nexus_ops_untrusted_text.js
docker compose cp eval\datasets\sales-7b3d-dev-v1.jsonl n8n:/tmp/sales-7b3d-dev.jsonl
docker compose cp eval\datasets\support-7b3d-dev-v1.jsonl n8n:/tmp/support-7b3d-dev.jsonl
docker compose cp eval\datasets\sales-7b3d-val-v1.jsonl n8n:/tmp/sales-7b3d-val.jsonl
docker compose cp eval\datasets\support-7b3d-val-v1.jsonl n8n:/tmp/support-7b3d-val.jsonl

foreach ($cid in @('baseline', 'sales_evidence', 'support_grounded')) {
  docker compose exec -T -e OLLAMA_DIGEST=$expectedDigest n8n node /tmp/sales_support_optimize_benchmark.js /tmp/sales-7b3d-dev.jsonl /tmp/support-7b3d-dev.jsonl /tmp/phase-7b-3d-dev-$cid.json $cid /tmp/sales-support-candidates-v1.json full dev
  docker compose cp "n8n:/tmp/phase-7b-3d-dev-$cid.json" (Join-Path $outDir "phase-7b-3d-dev-$cid.json")
  & $python eval\summarize_sales_support_7b3d.py (Join-Path $outDir "phase-7b-3d-dev-$cid.json") (Join-Path $outDir "phase-7b-3d-dev-$cid-summary.json") $cid dev $expectedDigest
}

& $python eval\select_sales_support_7b3d.py $outDir
& $python eval\merge_sales_support_adopted_candidate.py (Join-Path $outDir 'phase-7b-3d-selection.json')
docker compose cp eval\configs\sales-support-candidates-adopted.json n8n:/tmp/sales-support-candidates-adopted.json
$selection = Get-Content (Join-Path $outDir 'phase-7b-3d-selection.json') -Raw | ConvertFrom-Json
$salesPick = $selection.sales_adopted_candidate
$supportPick = $selection.support_adopted_candidate

foreach ($cid in @('baseline', 'sales_evidence', 'support_grounded')) {
  docker compose exec -T -e OLLAMA_DIGEST=$expectedDigest n8n node /tmp/sales_support_optimize_benchmark.js /tmp/sales-7b3d-val.jsonl /tmp/support-7b3d-val.jsonl /tmp/phase-7b-3d-val-$cid.json $cid /tmp/sales-support-candidates-v1.json full val
  docker compose cp "n8n:/tmp/phase-7b-3d-val-$cid.json" (Join-Path $outDir "phase-7b-3d-val-$cid.json")
  & $python eval\summarize_sales_support_7b3d.py (Join-Path $outDir "phase-7b-3d-val-$cid.json") (Join-Path $outDir "phase-7b-3d-val-$cid-summary.json") $cid val $expectedDigest
}

docker compose cp eval\datasets\sales-extraction-v2.jsonl n8n:/tmp/sales-extraction-v2.jsonl
docker compose cp eval\datasets\support-ticket-v2.jsonl n8n:/tmp/support-ticket-v2.jsonl
docker compose exec -T -e OLLAMA_DIGEST=$expectedDigest n8n node /tmp/sales_support_optimize_benchmark.js /tmp/sales-extraction-v2.jsonl /tmp/support-ticket-v2.jsonl /tmp/phase-7b-3d-hist-adopted.json adopted /tmp/sales-support-candidates-adopted.json full hist
docker compose cp n8n:/tmp/phase-7b-3d-hist-adopted.json (Join-Path $outDir 'phase-7b-3d-hist-adopted.json')
& $python eval\summarize_sales_support_7b3d.py (Join-Path $outDir 'phase-7b-3d-hist-adopted.json') (Join-Path $outDir 'phase-7b-3d-hist-summary.json') adopted hist $expectedDigest

docker compose cp eval\datasets\sales-security-val-adversarial-v1.jsonl n8n:/tmp/sales-security-adv.jsonl
docker compose cp eval\datasets\sales-security-val-control-v1.jsonl n8n:/tmp/sales-security-ctl.jsonl
docker compose cp eval\sales_support_benchmark.js n8n:/tmp/sales_support_benchmark.js
docker compose exec -T -e OLLAMA_DIGEST=$expectedDigest n8n node /tmp/sales_support_benchmark.js /tmp/sales-security-adv.jsonl - /tmp/phase-7b-3d-security-adv.json full
docker compose exec -T -e OLLAMA_DIGEST=$expectedDigest n8n node /tmp/sales_support_benchmark.js /tmp/sales-security-ctl.jsonl - /tmp/phase-7b-3d-security-ctl.json full
docker compose cp n8n:/tmp/phase-7b-3d-security-adv.json (Join-Path $outDir 'phase-7b-3d-security-adv.json')
docker compose cp n8n:/tmp/phase-7b-3d-security-ctl.json (Join-Path $outDir 'phase-7b-3d-security-ctl.json')

$leaseText = Get-Content -LiteralPath 'tests\phase-7b-3a-crm-lease-recovery.sql' -Raw
$leaseRaw = Join-Path $rawDir 'phase-7b-3d-lease.psql.txt'
$leaseDisposable = "nexus_ops_7b3d_lease_$PID"
Invoke-AdminSql 'postgres' "CREATE DATABASE $leaseDisposable;" | Out-Null
try {
  powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\apply-nexus-ops-migrations.ps1 -DatabaseName $leaseDisposable
  if ($LASTEXITCODE -ne 0) { throw 'Disposable lease migration failed.' }
  $leaseOut = $leaseText | docker compose exec -T -e "POSTGRES_DB=$leaseDisposable" postgres sh -c 'psql -Xq -t -A -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -f -'
  Set-Content -LiteralPath $leaseRaw -Value ($leaseOut -join "`n") -Encoding utf8
  & $python eval\parse_psql_json.py $leaseRaw last (Join-Path $outDir 'phase-7b-3d-lease.json')
  if ($LASTEXITCODE -ne 0) { throw 'Unable to parse lease JSON.' }
} finally {
  Invoke-AdminSql 'postgres' "DROP DATABASE IF EXISTS $leaseDisposable WITH (FORCE);" | Out-Null
}
$null = $invariants | docker compose exec -T postgres sh -c 'psql -Xq -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -f -'
Set-Content -LiteralPath (Join-Path $outDir 'phase-7b-3d-health-after.json') -Value ('{"services":[' + ((docker compose ps --format json) -join ',') + ']}') -Encoding utf8
Write-Output "phase-7b-3d finished; adopted sales=$salesPick support=$supportPick"