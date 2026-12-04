$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$repoRoot = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
Set-Location -LiteralPath $repoRoot

$model = if ($env:OLLAMA_MODEL) { $env:OLLAMA_MODEL } else { 'qwen3:8b' }

Write-Host "Starting the NEXUS OPS Ollama service without publishing port 11434..."
docker compose up -d ollama
if ($LASTEXITCODE -ne 0) { throw 'Could not start the NEXUS OPS Ollama service.' }

$deadline = (Get-Date).AddMinutes(3)
do {
    $health = docker inspect --format '{{.State.Health.Status}}' nexus-ops-ollama-1 2>$null
    if ($health -eq 'healthy') { break }
    if ((Get-Date) -ge $deadline) { throw "Ollama did not become healthy. Last status: $health" }
    Start-Sleep -Seconds 5
} while ($true)

Write-Host "Pulling $model into the persistent NEXUS OPS model volume..."
docker compose exec -T ollama ollama pull $model
if ($LASTEXITCODE -ne 0) { throw "Could not pull $model." }

Write-Host 'Installed model metadata:'
docker compose exec -T ollama ollama show $model --modelfile
if ($LASTEXITCODE -ne 0) { throw "Could not inspect $model." }

Write-Host 'Installed model list:'
docker compose exec -T ollama ollama list
if ($LASTEXITCODE -ne 0) { throw 'Could not list installed Ollama models.' }

Write-Host 'Ollama initialization completed.'
