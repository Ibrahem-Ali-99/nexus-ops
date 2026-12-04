[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
Set-Location $repoRoot

if (-not (Test-Path -LiteralPath (Join-Path $repoRoot '.env'))) { throw '.env is required' }
$fixturePath = Join-Path $repoRoot 'tests/phase-3d-business-integration.sql'
if (-not (Test-Path -LiteralPath $fixturePath)) { throw 'Phase 3D regression SQL is missing' }

Get-Content -LiteralPath $fixturePath -Raw |
  docker compose --env-file .env exec -T postgres sh -lc 'psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -f -'

if ($LASTEXITCODE -ne 0) { throw 'Phase 3D synthetic business integration regression failed' }
Write-Output 'Phase 3D synthetic business integration regression passed; transaction rolled back.'
