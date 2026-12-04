[CmdletBinding()]
param(
  [switch]$RestartOllama
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
Set-Location $repoRoot
$container = 'nexus-ops-n8n-1'
$remoteDataset = '/tmp/phase-2.3b-evaluation.jsonl'
$remoteScript = '/tmp/phase-2.3b-benchmark.js'
$remoteReport = '/tmp/phase-2.3b-benchmark.json'
$localReportDirectory = Join-Path $repoRoot 'benchmarks/results'
$localReport = Join-Path $localReportDirectory 'phase-2.3b-benchmark.json'

if ($RestartOllama) {
  docker compose restart ollama | Out-Null
  docker compose up -d --wait ollama | Out-Null
}
New-Item -ItemType Directory -Force -Path $localReportDirectory | Out-Null
docker cp (Join-Path $repoRoot 'benchmarks/data/phase-2.3b-evaluation.jsonl') "${container}:$remoteDataset"
docker cp (Join-Path $repoRoot 'benchmarks/phase-2.3b-benchmark.js') "${container}:$remoteScript"
docker compose exec -T n8n node $remoteScript $remoteDataset $remoteReport
if ($LASTEXITCODE -ne 0) { throw 'Benchmark process failed.' }
docker cp "${container}:$remoteReport" $localReport
if ($LASTEXITCODE -ne 0) { throw 'Benchmark report copy failed.' }
Write-Output "Saved benchmark report to benchmarks/results/phase-2.3b-benchmark.json."
