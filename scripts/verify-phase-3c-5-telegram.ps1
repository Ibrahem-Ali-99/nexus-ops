[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
Set-Location $repoRoot

if (-not (Test-Path -LiteralPath (Join-Path $repoRoot '.env'))) { throw '.env is required' }
$fixturePath = Join-Path $repoRoot 'tests/phase-3c-5-telegram-reliability.sql'
if (-not (Test-Path -LiteralPath $fixturePath)) { throw 'Phase 3C.5 regression SQL is missing' }

node (Join-Path $repoRoot 'tests/phase-3c-5-telegram-unit.mjs')
if ($LASTEXITCODE -ne 0) { throw 'Phase 3C.5 workflow export unit regression failed' }

Get-Content -LiteralPath $fixturePath -Raw |
  docker compose --env-file .env exec -T postgres sh -lc 'psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -f -'

if ($LASTEXITCODE -ne 0) { throw 'Phase 3C.5 synthetic reliability regression failed' }
Write-Output 'Phase 3C.5 synthetic reliability regression passed; transaction rolled back.'
