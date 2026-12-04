# Phase 7B.3C: development selection then frozen validation and historical regression.
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
Set-Location (Split-Path -Parent $PSScriptRoot)

$python = Join-Path $env:LOCALAPPDATA 'Python\bin\python.exe'
if (-not (Test-Path -LiteralPath $python)) { $python = 'python' }
$expectedDigest = 'sha256:500a1f067a9f782620b40bee6f7b0c89e17ae61f686b92c24933e4ca4b2b8b41'
$historicalManifest = 'eval\datasets\invoice-fixture-manifest-v1.json'
$manifestFreeze = 'eval\datasets\invoice-7b3c-manifest.json'
$outDir = Join-Path (Get-Location) 'eval\results'
$rawDir = Join-Path $outDir 'raw'
New-Item -ItemType Directory -Force -Path $rawDir | Out-Null

function Get-Sha256File([string]$Path) {
  return (& $python -c "import hashlib,pathlib,sys; print(hashlib.sha256(pathlib.Path(sys.argv[1]).read_bytes()).hexdigest())" $Path).Trim()
}

if (Get-ChildItem -LiteralPath $outDir -Filter 'phase-7b-3c-val-*.json' -ErrorAction SilentlyContinue) {
  throw 'Frozen validation results already exist.'
}

$freeze = Get-Content -LiteralPath $manifestFreeze -Raw | ConvertFrom-Json
foreach ($name in @('dev', 'val')) {
  $entry = $freeze.files.$name
  $actual = Get-Sha256File (Join-Path (Get-Location) ($entry.path -replace '/', '\'))
  if ($actual -ne $entry.sha256) { throw "Frozen manifest hash mismatch for $name" }
}
$histHash = Get-Sha256File $historicalManifest
if ($histHash -ne $freeze.historical_regression.sha256) {
  throw 'Historical invoice manifest hash mismatch.'
}

$invariants = Get-Content -LiteralPath 'tests\phase-7a-invariants.sql' -Raw
$null = $invariants | docker compose exec -T postgres sh -c 'psql -Xq -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -f -'
if ($LASTEXITCODE -ne 0) { throw 'Phase 7A invariants failed.' }

$healthBefore = @(docker compose ps --format json)
Set-Content -LiteralPath (Join-Path $outDir 'phase-7b-3c-health-before.json') -Value ('{"services":[' + ($healthBefore -join ',') + ']}') -Encoding utf8

& $python eval\analyze_invoice_baseline_7b2b.py
node --test tests\phase-7b-3b-email-routing.test.cjs
node --test tests\phase-7b-3c-invoice-workflow.test.cjs
if ($LASTEXITCODE -ne 0) { throw 'Sanity tests failed.' }

$parallel = (docker compose exec -T ollama printenv OLLAMA_NUM_PARALLEL).Trim()
if ($parallel -ne '1') { throw "OLLAMA_NUM_PARALLEL is $parallel" }

$tags = docker compose exec -T n8n node -e "fetch('http://ollama:11434/api/tags').then(r=>r.json()).then(j=>{const m=(j.models||[]).find(x=>x.name==='qwen3:8b'||(x.model||'').startsWith('qwen3:8b')); if(!m) throw new Error('missing'); process.stdout.write(String(m.digest||''));})"
$observedDigest = ([string]$tags).Trim()
if ($observedDigest -notlike 'sha256:*') { $observedDigest = "sha256:$observedDigest" }
if ($observedDigest -ne $expectedDigest) { throw "Ollama digest mismatch: $observedDigest" }

function Sync-7b3cAssets() {
  docker compose exec -u 0 -T n8n sh -c 'rm -rf /tmp/nexus-7b3c && mkdir -p /tmp/nexus-7b3c/eval/datasets/invoices'
  docker compose cp (Join-Path (Get-Location) 'eval\datasets\invoices\dev') 'n8n:/tmp/nexus-7b3c/eval/datasets/invoices/dev'
  docker compose cp (Join-Path (Get-Location) 'eval\datasets\invoices\val') 'n8n:/tmp/nexus-7b3c/eval/datasets/invoices/val'
  docker compose cp (Join-Path (Get-Location) 'eval\invoice_optimize_benchmark.js') 'n8n:/tmp/invoice_optimize_benchmark.js'
  docker compose cp (Join-Path (Get-Location) 'eval\invoice_production_extract.js') 'n8n:/tmp/invoice_production_extract.js'
  docker compose cp (Join-Path (Get-Location) 'eval\configs\invoice-candidates-v1.json') 'n8n:/tmp/invoice-candidates-v1.json'
}

function Invoke-InvoiceRun([string]$Manifest, [string]$Candidate, [string]$ResultName, [string]$Mode) {
  docker compose cp $Manifest 'n8n:/tmp/invoice-manifest.json'
  docker compose exec -T -e OLLAMA_DIGEST=$expectedDigest n8n node /tmp/invoice_optimize_benchmark.js /tmp/invoice-manifest.json $Candidate /tmp/invoice-candidates-v1.json /tmp/invoice-report.json $Mode /tmp/nexus-7b3c
  if ($LASTEXITCODE -ne 0) { throw "Invoice run failed $Candidate $Manifest" }
  docker compose cp 'n8n:/tmp/invoice-report.json' (Join-Path $outDir $ResultName)
  if ($Mode -ne 'cold') {
    & $python eval\summarize_invoice_7b3c.py (Join-Path $outDir $ResultName) (Join-Path $outDir ($ResultName -replace '\.json$', '-summary.json')) (Join-Path $outDir 'phase-7b-3c-cold.json') - $expectedDigest
    if ($LASTEXITCODE -ne 0) { throw "Summary failed $ResultName" }
  }
}

Sync-7b3cAssets
docker compose cp (Join-Path (Get-Location) 'eval\invoice_native_extract_measurement.js') 'n8n:/tmp/invoice_native_extract_measurement.js'
docker compose cp $historicalManifest 'n8n:/tmp/historical-invoice-manifest.json'
docker compose exec -T n8n node /tmp/invoice_native_extract_measurement.js /tmp/historical-invoice-manifest.json /tmp/phase-7b-3c-native-extract.json /opt/nexus-ops/test-fixtures
docker compose cp 'n8n:/tmp/phase-7b-3c-native-extract.json' (Join-Path $outDir 'phase-7b-3c-native-extract.json')

$devCsv = Join-Path $rawDir 'phase-7b-3c-dev-resources.csv'
$sampler = Start-Job -ScriptBlock {
  param($OutFile)
  'utc,gpu_util,vram_used_mib,vram_total_mib,cpu_pct' | Set-Content -LiteralPath $OutFile -Encoding ascii
  while ($true) {
    $gpu = (nvidia-smi --query-gpu=utilization.gpu,memory.used,memory.total --format=csv,noheader,nounits 2>$null | Select-Object -First 1)
    $cpu = 'NA'
    try { $load = Get-CimInstance Win32_Processor | Measure-Object -Property LoadPercentage -Average; if ($load.Average) { $cpu = [string]([int]$load.Average) } } catch {}
    $parts = @('NA', 'NA', 'NA')
    if ($gpu) { $parts = @($gpu.Split(',').ForEach({ $_.Trim() })) }
    Add-Content -LiteralPath $OutFile -Value (([datetime]::UtcNow.ToString('o')) + ',' + ($parts -join ',') + ',' + $cpu) -Encoding ascii
    Start-Sleep -Seconds 2
  }
} -ArgumentList $devCsv

try {
  $ErrorActionPreference = 'Continue'
  docker compose exec -T ollama ollama stop qwen3:8b 2>$null | Out-Null
  $ErrorActionPreference = 'Stop'
  Invoke-InvoiceRun 'eval\datasets\invoice-dev-manifest-v1.json' 'baseline' 'phase-7b-3c-cold.json' 'cold'
  Invoke-InvoiceRun 'eval\datasets\invoice-dev-manifest-v1.json' 'baseline' 'phase-7b-3c-dev-baseline.json' 'full'
  Invoke-InvoiceRun 'eval\datasets\invoice-dev-manifest-v1.json' 'boundaries' 'phase-7b-3c-dev-boundaries.json' 'full'
} finally {
  Stop-Job $sampler -ErrorAction SilentlyContinue
  Remove-Job $sampler -Force -ErrorAction SilentlyContinue
  & $python eval\summarize_resource_csv.py $devCsv (Join-Path $outDir 'phase-7b-3c-dev-resources.json')
}

& $python eval\select_invoice_candidate.py
$selection = Get-Content (Join-Path $outDir 'phase-7b-3c-selection.json') -Raw | ConvertFrom-Json
$selected = [string]$selection.selected_prompt

$valCsv = Join-Path $rawDir 'phase-7b-3c-val-resources.csv'
$sampler2 = Start-Job -ScriptBlock {
  param($OutFile)
  'utc,gpu_util,vram_used_mib,vram_total_mib,cpu_pct' | Set-Content -LiteralPath $OutFile -Encoding ascii
  while ($true) {
    $gpu = (nvidia-smi --query-gpu=utilization.gpu,memory.used,memory.total --format=csv,noheader,nounits 2>$null | Select-Object -First 1)
    $cpu = 'NA'
    try { $load = Get-CimInstance Win32_Processor | Measure-Object -Property LoadPercentage -Average; if ($load.Average) { $cpu = [string]([int]$load.Average) } } catch {}
    $parts = @('NA', 'NA', 'NA')
    if ($gpu) { $parts = @($gpu.Split(',').ForEach({ $_.Trim() })) }
    Add-Content -LiteralPath $OutFile -Value (([datetime]::UtcNow.ToString('o')) + ',' + ($parts -join ',') + ',' + $cpu) -Encoding ascii
    Start-Sleep -Seconds 2
  }
} -ArgumentList $valCsv

try {
  Invoke-InvoiceRun 'eval\datasets\invoice-val-manifest-v1.json' 'baseline' 'phase-7b-3c-val-baseline.json' 'full'
  Invoke-InvoiceRun 'eval\datasets\invoice-val-manifest-v1.json' $selected 'phase-7b-3c-val-selected.json' 'full'
  Invoke-InvoiceRun $historicalManifest 'baseline' 'phase-7b-3c-hist-baseline.json' 'full'
  Invoke-InvoiceRun $historicalManifest $selected 'phase-7b-3c-hist-boundaries.json' 'full'
} finally {
  Stop-Job $sampler2 -ErrorAction SilentlyContinue
  Remove-Job $sampler2 -Force -ErrorAction SilentlyContinue
  & $python eval\summarize_resource_csv.py $valCsv (Join-Path $outDir 'phase-7b-3c-val-resources.json')
}

& $python eval\compare_invoice_7b3c.py (Join-Path $outDir 'phase-7b-3c-val-baseline.json') (Join-Path $outDir 'phase-7b-3c-val-candidate.json') (Join-Path $outDir 'phase-7b-3c-val-comparison.json')
& $python eval\compare_invoice_7b3c.py (Join-Path $outDir 'phase-7b-3c-hist-baseline.json') (Join-Path $outDir 'phase-7b-3c-hist-candidate.json') (Join-Path $outDir 'phase-7b-3c-hist-comparison.json')

$null = $invariants | docker compose exec -T postgres sh -c 'psql -Xq -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -f -'
$healthAfter = @(docker compose ps --format json)
Set-Content -LiteralPath (Join-Path $outDir 'phase-7b-3c-health-after.json') -Value ('{"services":[' + ($healthAfter -join ',') + ']}') -Encoding utf8
Write-Output 'phase-7b-3c measurements finished'