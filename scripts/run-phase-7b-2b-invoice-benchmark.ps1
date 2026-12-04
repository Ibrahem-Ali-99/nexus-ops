# Phase 7B.2B: isolated invoice processing and rollback reconciliation.
# Does not open the live gate, call Gmail/Telegram, execute payments, or change prompts.
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
Set-Location (Split-Path -Parent $PSScriptRoot)

$python = Join-Path $env:LOCALAPPDATA 'Python\bin\python.exe'
if (-not (Test-Path -LiteralPath $python)) { $python = 'python' }
$manifest = Join-Path (Get-Location) 'eval\datasets\invoice-fixture-manifest-v1.json'
$runner = Join-Path (Get-Location) 'eval\invoice_benchmark.js'
$reconSql = Join-Path (Get-Location) 'eval\invoice_reconciliation_benchmark.sql'
$expectedDigest = 'sha256:500a1f067a9f782620b40bee6f7b0c89e17ae61f686b92c24933e4ca4b2b8b41'
$outDir = Join-Path (Get-Location) 'eval\results'
$rawDir = Join-Path $outDir 'raw'
New-Item -ItemType Directory -Force -Path $rawDir | Out-Null

function Get-Sha256File([string]$Path) {
  return (& $python -c "import hashlib,pathlib,sys; print(hashlib.sha256(pathlib.Path(sys.argv[1]).read_bytes()).hexdigest())" $Path).Trim()
}

function Invoke-PostgresSql([string]$Sql) {
  $output = $Sql | docker compose exec -T postgres sh -c 'psql -XqAt -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -f -'
  if ($LASTEXITCODE -ne 0) { throw "PostgreSQL command failed: $Sql" }
  return $output
}

function Get-InvoiceCount {
  $value = Invoke-PostgresSql 'SELECT count(*) FROM nexus_ops.invoices;'
  return [int]([string]$value).Trim()
}

function Get-OutboxPending {
  $value = Invoke-PostgresSql "SELECT count(*) FROM nexus_ops.notification_outbox WHERE status IN ('pending','claimed');"
  return [int]([string]$value).Trim()
}

$manifestHash = Get-Sha256File $manifest
Write-Output "MANIFEST_SHA256=$manifestHash"

$rootPath = (Get-Location).Path
$mismatch = & $python -c @"
import hashlib, json, pathlib, sys
root = pathlib.Path(sys.argv[1])
manifest = json.loads((root / 'eval/datasets/invoice-fixture-manifest-v1.json').read_text(encoding='utf-8'))
failed = []
for doc in manifest['documents']:
    path = root / doc['path']
    digest = hashlib.sha256(path.read_bytes()).hexdigest()
    if digest != doc['sha256']:
        failed.append(f'{doc["id"]}:{digest}')
sys.stdout.write('\n'.join(failed))
sys.exit(1 if failed else 0)
"@ $rootPath
if ($LASTEXITCODE -ne 0) { throw "Fixture hash mismatch: $mismatch" }

$tags = docker compose exec -T n8n node -e "fetch('http://ollama:11434/api/tags').then(r=>r.json()).then(j=>{const m=(j.models||[]).find(x=>x.name==='qwen3:8b'||x.name==='qwen3:8b:latest'||(x.model||'').startsWith('qwen3:8b')); if(!m) throw new Error('qwen3:8b missing'); process.stdout.write(String(m.digest||''));})"
if ($LASTEXITCODE -ne 0) { throw 'Unable to read Ollama model tags from n8n.' }
$observedDigest = ([string]$tags).Trim()
if ($observedDigest -notlike 'sha256:*') { $observedDigest = "sha256:$observedDigest" }
if ($observedDigest -ne $expectedDigest) { throw "Ollama digest mismatch: $observedDigest" }

$invoicesBefore = Get-InvoiceCount
$outboxBefore = Get-OutboxPending

$previous = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
docker compose exec -T ollama ollama stop qwen3:8b 2>$null | Out-Null
$ErrorActionPreference = $previous

$samplePath = Join-Path $rawDir 'phase-7b-2b-resource-sample.csv'
$sampler = Start-Job -ScriptBlock {
  param($OutFile)
  'utc,gpu_util,vram_used_mib,vram_total_mib,cpu_pct' | Set-Content -LiteralPath $OutFile -Encoding ascii
  while ($true) {
    $gpu = (nvidia-smi --query-gpu=utilization.gpu,memory.used,memory.total --format=csv,noheader,nounits 2>$null | Select-Object -First 1)
    $cpu = 'NA'
    try {
      $load = Get-CimInstance Win32_Processor | Measure-Object -Property LoadPercentage -Average
      if ($null -ne $load.Average) { $cpu = [string]([int]$load.Average) }
    } catch {}
    $parts = @('NA', 'NA', 'NA')
    if ($gpu) { $parts = @($gpu.Split(',').ForEach({ $_.Trim() })) }
    $line = '{0},{1},{2},{3},{4}' -f ([datetime]::UtcNow.ToString('o')), $parts[0], $parts[1], $parts[2], $cpu
    Add-Content -LiteralPath $OutFile -Value $line -Encoding ascii
    Start-Sleep -Seconds 2
  }
} -ArgumentList $samplePath

try {
  docker compose cp $manifest 'n8n:/tmp/invoice-fixture-manifest-v1.json'
  docker compose cp $runner 'n8n:/tmp/invoice_benchmark.js'
  docker compose exec -T -e OLLAMA_DIGEST=$expectedDigest n8n node /tmp/invoice_benchmark.js /tmp/invoice-fixture-manifest-v1.json /tmp/phase-7b-2b-cold.json cold /opt/nexus-ops/test-fixtures
  if ($LASTEXITCODE -ne 0) { throw 'Cold-start invoice extraction failed.' }
  docker compose exec -T -e OLLAMA_DIGEST=$expectedDigest n8n node /tmp/invoice_benchmark.js /tmp/invoice-fixture-manifest-v1.json /tmp/phase-7b-2b-invoice-cases.json full /opt/nexus-ops/test-fixtures
  if ($LASTEXITCODE -ne 0) { throw 'Full invoice benchmark failed.' }
} finally {
  Stop-Job -Job $sampler -ErrorAction SilentlyContinue
  Receive-Job -Job $sampler -ErrorAction SilentlyContinue | Out-Null
  Remove-Job -Job $sampler -Force -ErrorAction SilentlyContinue
}

docker compose cp 'n8n:/tmp/phase-7b-2b-cold.json' (Join-Path $outDir 'phase-7b-2b-cold.json')
docker compose cp 'n8n:/tmp/phase-7b-2b-invoice-cases.json' (Join-Path $outDir 'phase-7b-2b-invoice-cases.json')

$reconOut = Join-Path $outDir 'phase-7b-2b-reconciliation.json'
$reconRawPath = Join-Path $rawDir 'phase-7b-2b-reconciliation.psql.txt'
$reconText = Get-Content -LiteralPath $reconSql -Raw
$reconJson = $reconText | docker compose exec -T postgres sh -c 'psql -Xq -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -f -'
if ($LASTEXITCODE -ne 0) { throw 'Isolated reconciliation benchmark failed.' }
Set-Content -LiteralPath $reconRawPath -Value ($reconJson -join "`n") -Encoding ascii
& $python (Join-Path (Get-Location) 'eval\parse_psql_json.py') $reconRawPath last $reconOut
if ($LASTEXITCODE -ne 0) { throw 'Unable to parse reconciliation JSON.' }

& $python (Join-Path (Get-Location) 'eval\build_extracted_recon_sql.py') `
  (Join-Path $outDir 'phase-7b-2b-invoice-cases.json') `
  (Join-Path $rawDir 'phase-7b-2b-extracted-recon.sql')
if ($LASTEXITCODE -ne 0) { throw 'Extracted reconciliation SQL generation failed.' }

$extractedSql = Get-Content -LiteralPath (Join-Path $rawDir 'phase-7b-2b-extracted-recon.sql') -Raw
$extractedRaw = $extractedSql | docker compose exec -T postgres sh -c 'psql -Xq -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -f -'
if ($LASTEXITCODE -ne 0) { throw 'Extracted reconciliation failed.' }
$extractedRawPath = Join-Path $rawDir 'phase-7b-2b-extracted-recon.psql.txt'
Set-Content -LiteralPath $extractedRawPath -Value ($extractedRaw -join "`n") -Encoding ascii
$extractedPath = Join-Path $outDir 'phase-7b-2b-extracted-reconciliation.json'
& $python (Join-Path (Get-Location) 'eval\parse_psql_json.py') $extractedRawPath many $extractedPath
if ($LASTEXITCODE -ne 0) { throw 'Unable to parse extracted reconciliation JSON.' }

$invoicesAfter = Get-InvoiceCount
$outboxAfter = Get-OutboxPending
if ($invoicesAfter -ne $invoicesBefore) { throw "Invoice table changed: $invoicesBefore -> $invoicesAfter" }
if ($outboxAfter -ne $outboxBefore) { throw "Notification outbox pending/claimed changed: $outboxBefore -> $outboxAfter" }

& $python (Join-Path (Get-Location) 'eval\summarize_invoice_benchmark.py') `
  (Join-Path $outDir 'phase-7b-2b-invoice-cases.json') `
  $reconOut `
  $extractedPath `
  (Join-Path $outDir 'phase-7b-2b-invoice-summary.json') `
  (Join-Path $outDir 'phase-7b-2b-cold.json') `
  $samplePath `
  $observedDigest
if ($LASTEXITCODE -ne 0) { throw 'Summarize failed.' }

$invariants = Get-Content -LiteralPath (Join-Path (Get-Location) 'tests\phase-7a-invariants.sql') -Raw
$null = $invariants | docker compose exec -T postgres sh -c 'psql -Xq -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -f -'
if ($LASTEXITCODE -ne 0) { throw 'Phase 7A security invariants failed after the benchmark.' }

Write-Output 'Phase 7B.2B invoice benchmark finished. Direct processing only; n8n workflows and payments were not executed.'
