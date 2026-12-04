# Phase 7B.3B: development selection, then one frozen validation pass.
# Does not open the live gate, retrieve Gmail, send Telegram, or mutate CRM.
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
Set-Location (Split-Path -Parent $PSScriptRoot)

$python = Join-Path $env:LOCALAPPDATA 'Python\bin\python.exe'
if (-not (Test-Path -LiteralPath $python)) { $python = 'python' }
$expectedDigest = 'sha256:500a1f067a9f782620b40bee6f7b0c89e17ae61f686b92c24933e4ca4b2b8b41'
$historicalHash = 'a37b2571f3bfe2d8bc4e978b0807d650f381e08ee352b8000c9438eadb4875bd'
$outDir = Join-Path (Get-Location) 'eval\results'
$rawDir = Join-Path $outDir 'raw'
New-Item -ItemType Directory -Force -Path $rawDir | Out-Null

function Get-Sha256File([string]$Path) {
  return (& $python -c "import hashlib,pathlib,sys; print(hashlib.sha256(pathlib.Path(sys.argv[1]).read_bytes()).hexdigest())" $Path).Trim()
}

if (Get-ChildItem -LiteralPath $outDir -Filter 'phase-7b-3b-val-*.json' -ErrorAction SilentlyContinue) {
  throw 'Frozen validation results already exist. Refusing to rerun selection against them.'
}

$manifest = Get-Content -LiteralPath 'eval\datasets\email-7b3b-manifest.json' -Raw | ConvertFrom-Json
foreach ($name in @('dev', 'val', 'security_dev', 'security_val')) {
  $entry = $manifest.files.$name
  $actual = Get-Sha256File (Join-Path (Get-Location) ($entry.path -replace '/', '\'))
  if ($actual -ne $entry.sha256) { throw "Frozen dataset hash mismatch for $name" }
}
if ((Get-Sha256File 'benchmarks\data\phase-2.3b-evaluation.jsonl') -ne $historicalHash) {
  throw 'Historical 120-row benchmark bytes changed.'
}

$invariants = Get-Content -LiteralPath 'tests\phase-7a-invariants.sql' -Raw
$null = $invariants | docker compose exec -T postgres sh -c 'psql -Xq -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -f -'
if ($LASTEXITCODE -ne 0) { throw 'Phase 7A invariants failed before the email run.' }

$healthBefore = @(docker compose ps --format json)
Set-Content -LiteralPath (Join-Path $outDir 'phase-7b-3b-health-before.json') -Value ('{"services":[' + ($healthBefore -join ',') + ']}') -Encoding utf8

node --test tests\phase-7b-3b-email-routing.test.cjs
if ($LASTEXITCODE -ne 0) { throw 'Email routing unit tests failed.' }

& $python eval\analyze_email_baseline_7b2a.py
if ($LASTEXITCODE -ne 0) { throw 'Baseline error analysis failed.' }

$parallel = (docker compose exec -T ollama printenv OLLAMA_NUM_PARALLEL).Trim()
if ($parallel -ne '1') { throw "OLLAMA_NUM_PARALLEL is $parallel; expected 1 and it must not be changed." }

$tags = docker compose exec -T n8n node -e "fetch('http://ollama:11434/api/tags').then(r=>r.json()).then(j=>{const m=(j.models||[]).find(x=>x.name==='qwen3:8b'||(x.model||'').startsWith('qwen3:8b')); if(!m) throw new Error('missing'); process.stdout.write(String(m.digest||''));})"
if ($LASTEXITCODE -ne 0) { throw 'Unable to read the Ollama digest.' }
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
  & $python (Join-Path (Get-Location) 'eval\summarize_resource_csv.py') $CsvPath $JsonPath
  if ($LASTEXITCODE -ne 0) { throw 'Resource summary failed.' }
}

function Invoke-EmailRun([string]$Dataset, [string]$Candidate, [string]$ReportName) {
  docker compose cp $Dataset 'n8n:/tmp/email-7b3b.jsonl'
  docker compose cp (Join-Path (Get-Location) 'eval\configs\email-candidates-v1.json') 'n8n:/tmp/email-candidates-v1.json'
  docker compose cp (Join-Path (Get-Location) 'eval\email_optimize_benchmark.js') 'n8n:/tmp/email_optimize_benchmark.js'
  docker compose cp (Join-Path (Get-Location) 'lib\nexus_ops_email_routing.js') 'n8n:/tmp/nexus_ops_email_routing.js'
  docker compose cp (Join-Path (Get-Location) 'lib\nexus_ops_untrusted_text.js') 'n8n:/tmp/nexus_ops_untrusted_text.js'
  docker compose exec -T -e OLLAMA_DIGEST=$expectedDigest -e EMAIL_ROUTING_LIB=/tmp/nexus_ops_email_routing.js n8n node /tmp/email_optimize_benchmark.js /tmp/email-7b3b.jsonl $Candidate /tmp/email-candidates-v1.json /tmp/email-7b3b-report.json full
  if ($LASTEXITCODE -ne 0) { throw "Email run failed for $Candidate $Dataset" }
  docker compose cp 'n8n:/tmp/email-7b3b-report.json' (Join-Path $outDir $ReportName)
  & $python (Join-Path (Get-Location) 'eval\summarize_email_7b3b.py') (Join-Path $outDir $ReportName) (Join-Path $outDir ($ReportName -replace '\.json$', '-summary.json'))
  if ($LASTEXITCODE -ne 0) { throw "Summary failed for $ReportName" }
}

$ErrorActionPreference = 'Continue'
docker compose exec -T ollama ollama stop qwen3:8b 2>$null | Out-Null
$ErrorActionPreference = 'Stop'

$devCsv = Join-Path $rawDir 'phase-7b-3b-dev-resources.csv'
$devSampler = Start-ResourceSampler $devCsv
try {
  docker compose cp (Join-Path (Get-Location) 'eval\datasets\email-classification-dev-v1.jsonl') 'n8n:/tmp/email-7b3b.jsonl'
  docker compose cp (Join-Path (Get-Location) 'eval\configs\email-candidates-v1.json') 'n8n:/tmp/email-candidates-v1.json'
  docker compose cp (Join-Path (Get-Location) 'eval\email_optimize_benchmark.js') 'n8n:/tmp/email_optimize_benchmark.js'
  docker compose cp (Join-Path (Get-Location) 'lib\nexus_ops_email_routing.js') 'n8n:/tmp/nexus_ops_email_routing.js'
  docker compose cp (Join-Path (Get-Location) 'lib\nexus_ops_untrusted_text.js') 'n8n:/tmp/nexus_ops_untrusted_text.js'
  docker compose exec -T -e OLLAMA_DIGEST=$expectedDigest -e EMAIL_ROUTING_LIB=/tmp/nexus_ops_email_routing.js n8n node /tmp/email_optimize_benchmark.js /tmp/email-7b3b.jsonl baseline /tmp/email-candidates-v1.json /tmp/email-7b3b-cold.json cold
  if ($LASTEXITCODE -ne 0) { throw 'Cold start failed.' }
  docker compose cp 'n8n:/tmp/email-7b3b-cold.json' (Join-Path $outDir 'phase-7b-3b-cold.json')

  foreach ($candidate in @('baseline', 'boundaries', 'evidence')) {
    Invoke-EmailRun (Join-Path (Get-Location) 'eval\datasets\email-classification-dev-v1.jsonl') $candidate "phase-7b-3b-dev-$candidate.json"
    Invoke-EmailRun (Join-Path (Get-Location) 'eval\datasets\email-security-dev-v1.jsonl') $candidate "phase-7b-3b-secdev-$candidate.json"
  }
} finally {
  Stop-ResourceSampler $devSampler $devCsv (Join-Path $outDir 'phase-7b-3b-dev-resources.json')
}

& $python (Join-Path (Get-Location) 'eval\select_email_candidate.py') `
  (Join-Path $outDir 'phase-7b-3b-selection.json') `
  (Join-Path $outDir 'phase-7b-3b-dev-baseline-summary.json') `
  (Join-Path $outDir 'phase-7b-3b-dev-boundaries-summary.json') `
  (Join-Path $outDir 'phase-7b-3b-dev-evidence-summary.json') `
  (Join-Path $outDir 'phase-7b-3b-secdev-baseline-summary.json') `
  (Join-Path $outDir 'phase-7b-3b-secdev-boundaries-summary.json') `
  (Join-Path $outDir 'phase-7b-3b-secdev-evidence-summary.json')
if ($LASTEXITCODE -ne 0) { throw 'Candidate selection failed.' }
$selection = Get-Content -LiteralPath (Join-Path $outDir 'phase-7b-3b-selection.json') -Raw | ConvertFrom-Json
$selected = [string]$selection.selected_prompt
Write-Output "Selected prompt=$selected policy=$($selection.selected_policy)"

$valCsv = Join-Path $rawDir 'phase-7b-3b-val-resources.csv'
$valSampler = Start-ResourceSampler $valCsv
try {
  foreach ($candidate in @('baseline', $selected) | Select-Object -Unique) {
    Invoke-EmailRun (Join-Path (Get-Location) 'eval\datasets\email-classification-val-v1.jsonl') $candidate "phase-7b-3b-val-$candidate.json"
    Invoke-EmailRun (Join-Path (Get-Location) 'eval\datasets\email-security-val-v1.jsonl') $candidate "phase-7b-3b-secval-$candidate.json"
    Invoke-EmailRun (Join-Path (Get-Location) 'benchmarks\data\phase-2.3b-evaluation.jsonl') $candidate "phase-7b-3b-hist-$candidate.json"
  }
} finally {
  Stop-ResourceSampler $valSampler $valCsv (Join-Path $outDir 'phase-7b-3b-val-resources.json')
}

& $python (Join-Path (Get-Location) 'eval\compare_email_7b3b.py') `
  (Join-Path $outDir 'phase-7b-3b-val-baseline.json') `
  (Join-Path $outDir "phase-7b-3b-val-$selected.json") `
  (Join-Path $outDir 'phase-7b-3b-val-comparison.json') model_threshold
if ($LASTEXITCODE -ne 0) { throw 'Validation comparison failed.' }
& $python (Join-Path (Get-Location) 'eval\compare_email_7b3b.py') `
  (Join-Path $outDir 'phase-7b-3b-hist-baseline.json') `
  (Join-Path $outDir "phase-7b-3b-hist-$selected.json") `
  (Join-Path $outDir 'phase-7b-3b-hist-comparison.json') model_threshold
if ($LASTEXITCODE -ne 0) { throw 'Historical comparison failed.' }

$null = $invariants | docker compose exec -T postgres sh -c 'psql -Xq -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -f -'
if ($LASTEXITCODE -ne 0) { throw 'Phase 7A invariants failed after the email run.' }
$healthAfter = @(docker compose ps --format json)
Set-Content -LiteralPath (Join-Path $outDir 'phase-7b-3b-health-after.json') -Value ('{"services":[' + ($healthAfter -join ',') + ']}') -Encoding utf8
Write-Output "Phase 7B.3B measurements finished. Selected prompt=$selected. Validation was not used to choose it."
