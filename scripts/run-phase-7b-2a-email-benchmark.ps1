# Phase 7B.2A: isolated email classification reproducibility run.
# Does not open the live gate, call Gmail/Telegram, write CRM, or change prompts.
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
Set-Location (Split-Path -Parent $PSScriptRoot)

$python = Join-Path $env:LOCALAPPDATA 'Python\bin\python.exe'
if (-not (Test-Path -LiteralPath $python)) { $python = 'python' }
$dataset = Join-Path (Get-Location) 'benchmarks\data\phase-2.3b-evaluation.jsonl'
$devset = Join-Path (Get-Location) 'benchmarks\data\phase-2.3b-prompt-development.jsonl'
$runner = Join-Path (Get-Location) 'eval\email_classify_benchmark.js'
$expectedDataset = 'a37b2571f3bfe2d8bc4e978b0807d650f381e08ee352b8000c9438eadb4875bd'
$expectedDigest = 'sha256:500a1f067a9f782620b40bee6f7b0c89e17ae61f686b92c24933e4ca4b2b8b41'
$outDir = Join-Path (Get-Location) 'eval\results'
$rawDir = Join-Path $outDir 'raw'
New-Item -ItemType Directory -Force -Path $rawDir | Out-Null

function Get-Sha256File([string]$Path) {
  return (& $python -c "import hashlib,pathlib,sys; print(hashlib.sha256(pathlib.Path(sys.argv[1]).read_bytes()).hexdigest())" $Path).Trim()
}

$datasetHash = Get-Sha256File $dataset
if ($datasetHash -ne $expectedDataset) {
  throw "Evaluation dataset hash mismatch: $datasetHash"
}
$devHash = Get-Sha256File $devset
if ($devHash -ne '43589510f5e58317ca46345c678885cadb63f14561760bc70987cc03e278d408') {
  throw 'Prompt-development file hash changed unexpectedly.'
}

$tags = docker compose exec -T n8n node -e "fetch('http://ollama:11434/api/tags').then(r=>r.json()).then(j=>{const m=(j.models||[]).find(x=>x.name==='qwen3:8b'||x.name==='qwen3:8b:latest'||(x.model||'').startsWith('qwen3:8b')); if(!m) throw new Error('qwen3:8b missing'); process.stdout.write(String(m.digest||m.details&&m.details.parameter_size||''));})"
if ($LASTEXITCODE -ne 0) { throw 'Unable to read Ollama model tags from n8n.' }
$observedDigest = ([string]$tags).Trim()
if ($observedDigest -notlike 'sha256:*') { $observedDigest = "sha256:$observedDigest" }
if ($observedDigest -ne $expectedDigest) {
  throw "Ollama digest mismatch: $observedDigest"
}

$previous = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
docker compose exec -T ollama ollama stop qwen3:8b 2>$null | Out-Null
$ErrorActionPreference = $previous

$samplePath = Join-Path $rawDir 'phase-7b-2a-resource-sample.csv'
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
  docker compose cp $dataset 'n8n:/tmp/phase-2.3b-evaluation.jsonl'
  docker compose cp $runner 'n8n:/tmp/email_classify_benchmark.js'
  docker compose exec -T -e OLLAMA_DIGEST=$expectedDigest n8n node /tmp/email_classify_benchmark.js /tmp/phase-2.3b-evaluation.jsonl /tmp/phase-7b-2a-cold.json cold
  if ($LASTEXITCODE -ne 0) { throw 'Cold-start classification failed.' }
  docker compose exec -T -e OLLAMA_DIGEST=$expectedDigest n8n node /tmp/email_classify_benchmark.js /tmp/phase-2.3b-evaluation.jsonl /tmp/phase-7b-2a-email-cases.json full
  if ($LASTEXITCODE -ne 0) { throw 'Full email benchmark failed.' }
} finally {
  Stop-Job -Job $sampler -ErrorAction SilentlyContinue
  Receive-Job -Job $sampler -ErrorAction SilentlyContinue | Out-Null
  Remove-Job -Job $sampler -Force -ErrorAction SilentlyContinue
}

docker compose cp 'n8n:/tmp/phase-7b-2a-cold.json' (Join-Path $outDir 'phase-7b-2a-cold.json')
docker compose cp 'n8n:/tmp/phase-7b-2a-email-cases.json' (Join-Path $outDir 'phase-7b-2a-email-cases.json')

& $python (Join-Path (Get-Location) 'eval\summarize_email_benchmark.py') `
  (Join-Path $outDir 'phase-7b-2a-email-cases.json') `
  (Join-Path $outDir 'phase-7b-2a-email-summary.json') `
  (Join-Path $outDir 'phase-7b-2a-cold.json') `
  $samplePath `
  $observedDigest
if ($LASTEXITCODE -ne 0) { throw 'Summarize failed.' }

Write-Output 'Phase 7B.2A email benchmark finished. Direct Ollama inference only; n8n workflow latency was not included.'
