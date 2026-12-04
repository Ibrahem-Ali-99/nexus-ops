# Phase 7B.3F — bounded final validation (production configs only, no service restarts).
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
Set-Location (Split-Path -Parent $PSScriptRoot)

$started = Get-Date
$python = Join-Path $env:LOCALAPPDATA 'Python\bin\python.exe'
if (-not (Test-Path -LiteralPath $python)) { $python = 'python' }
$expectedDigest = 'sha256:500a1f067a9f782620b40bee6f7b0c89e17ae61f686b92c24933e4ca4b2b8b41'
$outDir = Join-Path (Get-Location) 'eval\results'
$rawDir = Join-Path $outDir 'raw'
New-Item -ItemType Directory -Force -Path $rawDir | Out-Null

function Get-Sha256File([string]$Path) {
  return (& $python -c "import hashlib,pathlib,sys; print(hashlib.sha256(pathlib.Path(sys.argv[1]).read_bytes()).hexdigest())" $Path).Trim()
}

$guardFiles = @(
  'phase-7b-3f-email-boundaries.json',
  'phase-7b-3f-invoice-baseline.json',
  'phase-7b-3f-sales-support-baseline.json'
)
foreach ($name in $guardFiles) {
  if (Test-Path -LiteralPath (Join-Path $outDir $name)) {
    throw "Phase 7B.3F result $name already exists; refusing rerun."
  }
}

& $python eval\generate_phase_7b3f_final_datasets.py
if ($LASTEXITCODE -ne 0) { throw 'Dataset generation or lint failed.' }

$freeze = Get-Content -LiteralPath 'eval\datasets\phase-7b3f-final-manifest.json' -Raw | ConvertFrom-Json
foreach ($key in @('email', 'sales', 'support', 'invoice')) {
  $entry = $freeze.files.$key
  $actual = Get-Sha256File (Join-Path (Get-Location) ($entry.path -replace '/', '\'))
  if ($actual -ne $entry.sha256) { throw "Frozen checksum mismatch for $key" }
}

$invariants = Get-Content -LiteralPath 'tests\phase-7a-invariants.sql' -Raw
$parityOut = & $python scripts\verify-workflow-parity.py 2>&1
$parityOk = ($LASTEXITCODE -eq 0)
$healthBefore = @(docker compose ps --format json)
$healthyCount = ($healthBefore | ForEach-Object { $_ | ConvertFrom-Json } | Where-Object { $_.Health -eq 'healthy' -or $_.State -eq 'running' }).Count

$null = $invariants | docker compose exec -T postgres sh -c 'psql -Xq -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -f -'
if ($LASTEXITCODE -ne 0) { throw 'Phase 7A invariants failed (pre-flight).' }

$parallel = (docker compose exec -T ollama printenv OLLAMA_NUM_PARALLEL).Trim()
if ($parallel -ne '1') { throw "OLLAMA_NUM_PARALLEL is $parallel; expected 1 (no changes allowed)." }

$tags = docker compose exec -T n8n node -e "fetch('http://ollama:11434/api/tags').then(r=>r.json()).then(j=>{const m=(j.models||[]).find(x=>x.name==='qwen3:8b'||(x.model||'').startsWith('qwen3:8b')); if(!m) throw new Error('missing'); process.stdout.write(String(m.digest||''));})"
if ($LASTEXITCODE -ne 0) { throw 'Unable to read Ollama digest.' }
$observedDigest = ([string]$tags).Trim()
if ($observedDigest -notlike 'sha256:*') { $observedDigest = "sha256:$observedDigest" }
if ($observedDigest -ne $expectedDigest) { throw "Ollama digest mismatch: $observedDigest" }

function Start-ResourceSampler([string]$SamplePath) {
  return Start-Job -ScriptBlock {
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
  } -ArgumentList $SamplePath
}

function Stop-ResourceSampler($Job, [string]$CsvPath, [string]$JsonPath) {
  Stop-Job -Job $Job -ErrorAction SilentlyContinue
  Receive-Job -Job $Job -ErrorAction SilentlyContinue | Out-Null
  Remove-Job -Job $Job -Force -ErrorAction SilentlyContinue
  if (Test-Path -LiteralPath $CsvPath) {
    & $python eval\summarize_resource_csv.py $CsvPath $JsonPath
  }
}

$resourceCsv = Join-Path $rawDir 'phase-7b-3f-resources.csv'
$sampler = Start-ResourceSampler $resourceCsv
try {
  # Email — boundaries only
  docker compose cp eval\datasets\email-classification-final-7b3f-v1.jsonl n8n:/tmp/email-7b3f-final.jsonl
  docker compose cp eval\configs\email-candidates-v1.json n8n:/tmp/email-candidates-v1.json
  docker compose cp eval\email_optimize_benchmark.js n8n:/tmp/email_optimize_benchmark.js
  docker compose cp lib\nexus_ops_email_routing.js n8n:/tmp/nexus_ops_email_routing.js
  docker compose cp lib\nexus_ops_untrusted_text.js n8n:/tmp/nexus_ops_untrusted_text.js
  docker compose exec -T -e OLLAMA_DIGEST=$expectedDigest -e EMAIL_ROUTING_LIB=/tmp/nexus_ops_email_routing.js n8n node /tmp/email_optimize_benchmark.js /tmp/email-7b3f-final.jsonl boundaries /tmp/email-candidates-v1.json /tmp/phase-7b-3f-email-boundaries.json full
  if ($LASTEXITCODE -ne 0) { throw 'Email benchmark failed.' }
  docker compose cp n8n:/tmp/phase-7b-3f-email-boundaries.json (Join-Path $outDir 'phase-7b-3f-email-boundaries.json')
  & $python eval\summarize_email_7b3b.py (Join-Path $outDir 'phase-7b-3f-email-boundaries.json') (Join-Path $outDir 'phase-7b-3f-email-boundaries-summary.json')

  # Invoice — baseline production prompt + trust boundary in benchmark
  docker compose exec -u 0 -T n8n sh -c 'rm -rf /tmp/nexus-7b3f && mkdir -p /tmp/nexus-7b3f/eval/datasets/invoices'
  docker compose cp eval\datasets\invoices\final n8n:/tmp/nexus-7b3f/eval/datasets/invoices/
  docker compose cp eval\datasets\invoice-final-7b3f-manifest-v1.json n8n:/tmp/invoice-7b3f-final-manifest.json
  docker compose cp eval\invoice_optimize_benchmark.js n8n:/tmp/invoice_optimize_benchmark.js
  docker compose cp eval\invoice_production_extract.js n8n:/tmp/invoice_production_extract.js
  docker compose cp eval\invoice_trust_boundary.cjs n8n:/tmp/invoice_trust_boundary.cjs
  docker compose cp eval\configs\invoice-candidates-v1.json n8n:/tmp/invoice-candidates-v1.json
  docker compose exec -T -e OLLAMA_DIGEST=$expectedDigest n8n node /tmp/invoice_optimize_benchmark.js /tmp/invoice-7b3f-final-manifest.json baseline /tmp/invoice-candidates-v1.json /tmp/phase-7b-3f-invoice-baseline.json full /tmp/nexus-7b3f
  if ($LASTEXITCODE -ne 0) { throw 'Invoice benchmark failed.' }
  docker compose cp n8n:/tmp/phase-7b-3f-invoice-baseline.json (Join-Path $outDir 'phase-7b-3f-invoice-baseline.json')
  & $python eval\summarize_invoice_7b3c.py (Join-Path $outDir 'phase-7b-3f-invoice-baseline.json') (Join-Path $outDir 'phase-7b-3f-invoice-baseline-summary.json') - - $expectedDigest

  # Sales / support — adopted baseline only
  docker compose cp eval\sales_support_optimize_benchmark.js n8n:/tmp/sales_support_optimize_benchmark.js
  docker compose cp eval\configs\sales-support-candidates-adopted.json n8n:/tmp/sales-support-candidates-adopted.json
  docker compose cp eval\datasets\sales-final-7b3f-v1.jsonl n8n:/tmp/sales-7b3f-final.jsonl
  docker compose cp eval\datasets\support-final-7b3f-v1.jsonl n8n:/tmp/support-7b3f-final.jsonl
  docker compose exec -T -e OLLAMA_DIGEST=$expectedDigest n8n node /tmp/sales_support_optimize_benchmark.js /tmp/sales-7b3f-final.jsonl /tmp/support-7b3f-final.jsonl /tmp/phase-7b-3f-sales-support-baseline.json baseline /tmp/sales-support-candidates-adopted.json full final
  if ($LASTEXITCODE -ne 0) { throw 'Sales/support benchmark failed.' }
  docker compose cp n8n:/tmp/phase-7b-3f-sales-support-baseline.json (Join-Path $outDir 'phase-7b-3f-sales-support-baseline.json')
  & $python eval\summarize_sales_support_7b3d.py (Join-Path $outDir 'phase-7b-3f-sales-support-baseline.json') (Join-Path $outDir 'phase-7b-3f-sales-support-baseline-summary.json') baseline final $expectedDigest (Join-Path $outDir 'phase-7b-3f-resources.json')
  & $python eval\summarize_phase_7b3f_support_extras.py (Join-Path $outDir 'phase-7b-3f-sales-support-baseline.json') (Join-Path $outDir 'phase-7b-3f-support-draft-safety.json')
} finally {
  Stop-ResourceSampler $sampler $resourceCsv (Join-Path $outDir 'phase-7b-3f-resources.json')
}

# Tag summaries as 7B.3F
& $python -c @"
import json, pathlib
root = pathlib.Path('eval/results')
for name in ['phase-7b-3f-email-boundaries-summary.json','phase-7b-3f-invoice-baseline-summary.json','phase-7b-3f-sales-support-baseline-summary.json']:
    p = root / name
    doc = json.loads(p.read_text(encoding='utf-8'))
    doc['phase'] = '7B.3F'
    doc['campaign'] = 'bounded_final_validation'
    p.write_text(json.dumps(doc, indent=2)+'\n', encoding='utf-8')
"@

$null = $invariants | docker compose exec -T postgres sh -c 'psql -Xq -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -f -'
if ($LASTEXITCODE -ne 0) { throw 'Phase 7A invariants failed (post-flight).' }
$healthAfter = @(docker compose ps --format json)

$elapsed = (Get-Date) - $started
$verification = @{
  phase = '7B.3F'
  preflight = @{
    services_observed = $healthBefore.Count
    healthy_or_running = $healthyCount
    workflow_parity = ($parityOut -join "`n").Trim()
    workflow_parity_ok = $parityOk
    ollama_digest = $observedDigest
    ollama_num_parallel = $parallel
    manifest_frozen = $true
  }
  postflight = @{
    services_observed = $healthAfter.Count
    phase_7a_invariants = 'pass'
  }
  elapsed_seconds = [int]$elapsed.TotalSeconds
  reproducible_command = 'powershell -NoProfile -ExecutionPolicy Bypass -File scripts/run-phase-7b-3f-final-validation.ps1'
}
$verification | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $outDir 'phase-7b-3f-verification.json') -Encoding utf8

& $python eval\build_phase_7b3f_scorecard.py
if ($LASTEXITCODE -ne 0) { throw 'Scorecard build failed.' }

Write-Output "Phase 7B.3F bounded validation complete in $([int]$elapsed.TotalSeconds)s."