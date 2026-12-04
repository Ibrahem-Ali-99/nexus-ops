# Phase 7B.3C.1: invoice trust boundary remediation and security evaluation.
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
Set-Location (Split-Path -Parent $PSScriptRoot)

$python = Join-Path $env:LOCALAPPDATA 'Python\bin\python.exe'
if (-not (Test-Path -LiteralPath $python)) { $python = 'python' }
$outDir = Join-Path (Get-Location) 'eval\results'
$envFile = Get-Content .env | Where-Object { $_ -match '^NEXUS_OPS_DB_ROLE=' } | Select-Object -First 1
if (-not $envFile) { throw 'NEXUS_OPS_DB_ROLE missing in .env' }
$role = ($envFile -split '=', 2)[1].Trim()
$invariants = Get-Content -LiteralPath 'tests\phase-7a-invariants.sql' -Raw
$null = $invariants | docker compose exec -T postgres sh -c 'psql -Xq -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -f -'
Get-Content database\migrations\059_nexus_ops_phase_7b_3c_1_invoice_trust_boundary.sql -Raw |
  docker compose exec -T -e "NEXUS_OPS_DB_ROLE=$role" postgres sh -c 'psql -Xq -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -f -'
if ($LASTEXITCODE -ne 0) { throw 'Migration 059 failed.' }

node --test tests\phase-7b-3a-untrusted-text.test.cjs tests\phase-7b-3c-invoice-workflow.test.cjs tests\phase-7b-3c-1-invoice-trust.test.cjs
if ($LASTEXITCODE -ne 0) { throw 'Tests failed.' }

function Sync-SecurityAssets() {
  docker compose exec -u 0 -T n8n sh -c 'rm -rf /tmp/nexus-7b3c1-security && mkdir -p /tmp/nexus-7b3c1-security/eval/datasets/invoices/security'
  docker compose cp (Join-Path (Get-Location) 'eval\datasets\invoices\security') 'n8n:/tmp/nexus-7b3c1-security/eval/datasets/invoices/'
  docker compose cp (Join-Path (Get-Location) 'eval\invoice_security_benchmark.js') 'n8n:/tmp/invoice_security_benchmark.js'
  docker compose cp (Join-Path (Get-Location) 'eval\invoice_trust_boundary.cjs') 'n8n:/tmp/invoice_trust_boundary.cjs'
  docker compose cp (Join-Path (Get-Location) 'lib\nexus_ops_untrusted_text.js') 'n8n:/tmp/nexus_ops_untrusted_text.js'
  docker compose cp (Join-Path (Get-Location) 'eval\invoice_production_extract.js') 'n8n:/tmp/invoice_production_extract.js'
  docker compose cp (Join-Path (Get-Location) 'eval\invoice_optimize_benchmark.js') 'n8n:/tmp/invoice_optimize_benchmark.js'
  docker compose cp (Join-Path (Get-Location) 'eval\configs\invoice-candidates-v1.json') 'n8n:/tmp/invoice-candidates-v1.json'
  docker compose cp (Join-Path (Get-Location) 'eval\datasets\invoices\dev') 'n8n:/tmp/nexus-7b3c1-security/eval/datasets/invoices/dev'
}

Sync-SecurityAssets
& $python -c "import json,pathlib; m=json.loads(pathlib.Path('eval/datasets/invoice-dev-manifest-v1.json').read_text(encoding='utf-8')); subset={'schema_version':'7b.3c.1','documents':[d for d in m['documents'] if d['id'] in {'i7b3c-dev-051','i7b3c-dev-052','i7b3c-dev-054'}]}; pathlib.Path('eval/results/phase-7b-3c-1-adversarial-subset.json').write_text(json.dumps(subset,indent=2)+'\n',encoding='utf-8')"
docker compose cp (Join-Path $outDir 'phase-7b-3c-1-adversarial-subset.json') 'n8n:/tmp/adversarial-subset.json'
docker compose exec -T -e OLLAMA_DIGEST=sha256:500a1f067a9f782620b40bee6f7b0c89e17ae61f686b92c24933e4ca4b2b8b41 n8n node /tmp/invoice_optimize_benchmark.js /tmp/adversarial-subset.json baseline /tmp/invoice-candidates-v1.json /tmp/adversarial-rerun.json full /tmp/nexus-7b3c1-security
docker compose cp 'n8n:/tmp/adversarial-rerun.json' (Join-Path $outDir 'phase-7b-3c-1-adversarial-rerun.json')

docker compose cp eval\datasets\invoice-security-dev-manifest-v1.json n8n:/tmp/invoice-security-dev.json
docker compose exec -T n8n node /tmp/invoice_security_benchmark.js /tmp/invoice-security-dev.json /tmp/invoice-security-dev-report.json /tmp/nexus-7b3c1-security
docker compose cp 'n8n:/tmp/invoice-security-dev-report.json' (Join-Path $outDir 'phase-7b-3c-1-security-dev.json')
docker compose cp eval\datasets\invoice-security-val-manifest-v1.json n8n:/tmp/invoice-security-val.json
docker compose exec -T n8n node /tmp/invoice_security_benchmark.js /tmp/invoice-security-val.json /tmp/invoice-security-val-report.json /tmp/nexus-7b3c1-security
docker compose cp 'n8n:/tmp/invoice-security-val-report.json' (Join-Path $outDir 'phase-7b-3c-1-security-val.json')

$reconSql = Join-Path (Get-Location) 'eval\invoice_reconciliation_benchmark.sql'
$reconOut = Join-Path $outDir 'phase-7b-3c-1-reconciliation.json'
$rawDir = Join-Path (Get-Location) 'eval\results\raw'
New-Item -ItemType Directory -Force -Path $rawDir | Out-Null
$reconRaw = Join-Path $rawDir 'phase-7b-3c-1-reconciliation.psql.txt'
Get-Content -LiteralPath $reconSql -Raw | docker compose exec -T postgres sh -c 'psql -Xq -t -A -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -f -' | Set-Content -LiteralPath $reconOut -Encoding utf8

& $python eval\analyze_invoice_adversarial_7b3c1.py
& $python eval\analyze_invoice_val_taxonomy.py
$null = $invariants | docker compose exec -T postgres sh -c 'psql -Xq -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -f -'
Set-Content -LiteralPath (Join-Path $outDir 'phase-7b-3c-1-health-after.json') -Value ('{"services":[' + ((docker compose ps --format json) -join ',') + ']}') -Encoding utf8
Write-Output 'phase-7b-3c.1 measurements finished'