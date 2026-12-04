$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$envPath = Join-Path $repoRoot '.env'
& (Join-Path $PSScriptRoot 'protect-secret-path.ps1') -Path $envPath
Write-Output 'NEXUS OPS .env access is restricted to the current Windows identity and SYSTEM.'
