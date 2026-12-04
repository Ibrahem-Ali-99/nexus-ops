# Generate disposable Phase 7B.3E isolated EspoCRM secrets (never committed).
[CmdletBinding()]
param([switch]$Force)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
Set-Location (Split-Path -Parent $PSScriptRoot)

function New-Secret([int]$Bytes = 24) {
  $b = New-Object byte[] $Bytes
  [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($b)
  return [Convert]::ToBase64String($b).TrimEnd('=').Replace('+', 'x').Replace('/', 'y').Replace('=', '')
}

$path = Join-Path (Get-Location) '.integration-7b3e.local.env'
if ((Test-Path -LiteralPath $path) -and -not $Force) {
  Write-Output "Using existing $path"
  exit 0
}

$lines = @(
  '# Generated for isolated integration only — do not commit.',
  "INTEGRATION_7B3E_DB_ROOT_PASSWORD=$(New-Secret 24)",
  "INTEGRATION_7B3E_DB_USER=espocrm_7b3e",
  "INTEGRATION_7B3E_DB_PASSWORD=$(New-Secret 24)",
  "INTEGRATION_7B3E_ADMIN_USER=integration_admin",
  "INTEGRATION_7B3E_ADMIN_PASSWORD=$(New-Secret 24)",
  "INTEGRATION_7B3E_API_USER=nexus_ops_7b3e_api",
  "INTEGRATION_7B3E_ESPO_API_KEY=$(New-Secret 32)"
)
$utf8 = New-Object System.Text.UTF8Encoding($false)
[System.IO.File]::WriteAllText($path, ($lines -join "`n") + "`n", $utf8)
Write-Output "Wrote $path (secrets not displayed)."