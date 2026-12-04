# Rotates only NEXUS_OPS_DB_PASSWORD / nexus_ops_app. Does not print secrets.
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
Set-Location (Split-Path -Parent $PSScriptRoot)

$protect = Join-Path $PSScriptRoot 'protect-secret-path.ps1'
$utf8 = New-Object System.Text.UTF8Encoding $false
$envPath = Join-Path (Get-Location) '.env'
$store = Join-Path (Get-Location) '.release-backups'
$rollbackEnv = Join-Path $store 'phase-7a-3-pre-rotation.env'
$rollbackKey = Join-Path $store 'phase-7a-3-nexus-ops-app.rollback'

function New-UrlSecret([int]$ByteCount) {
  $bytes = New-Object byte[] $ByteCount
  $generator = [Security.Cryptography.RandomNumberGenerator]::Create()
  try { $generator.GetBytes($bytes) } finally { $generator.Dispose() }
  return [Convert]::ToBase64String($bytes).TrimEnd('=').Replace('+', '-').Replace('/', '_')
}

function Get-Utf8Sha256Hex([string]$Value) {
  $sha = [Security.Cryptography.SHA256]::Create()
  try {
    return [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($Value)))
  } finally {
    $sha.Dispose()
  }
}

function Read-DotEnv([string]$Path) {
  $map = [ordered]@{}
  foreach ($line in [IO.File]::ReadAllLines($Path)) {
    if ($line -match '^\s*#' -or $line -notmatch '=') { continue }
    $i = $line.IndexOf('=')
    $map[$line.Substring(0, $i)] = $line.Substring($i + 1)
  }
  return $map
}

function Set-DotEnvValues([string]$Path, [hashtable]$Replacements) {
  $lines = [IO.File]::ReadAllLines($Path)
  $written = @{}
  for ($n = 0; $n -lt $lines.Length; $n++) {
    $line = $lines[$n]
    if ($line -match '^\s*#' -or $line -notmatch '=') { continue }
    $i = $line.IndexOf('=')
    $key = $line.Substring(0, $i)
    if ($Replacements.ContainsKey($key)) {
      $lines[$n] = "$key=$($Replacements[$key])"
      $written[$key] = $true
    }
  }
  foreach ($key in $Replacements.Keys) {
    if (-not $written.ContainsKey($key)) { throw "Environment key $key was not present to replace." }
  }
  & $protect -Path $Path
  [IO.File]::WriteAllLines($Path, $lines, $utf8)
  & $protect -Path $Path
}

$config = Read-DotEnv $envPath
foreach ($required in @('POSTGRES_DB', 'NEXUS_OPS_DB_ROLE', 'NEXUS_OPS_DB_PASSWORD', 'N8N_ENCRYPTION_KEY', 'POSTGRES_PASSWORD', 'POSTGRES_NON_ROOT_PASSWORD')) {
  if (-not $config[$required]) { throw "Missing $required in .env" }
}
if ($config['NEXUS_OPS_DB_ROLE'] -ne 'nexus_ops_app') {
  throw 'Refusing to rotate a role other than nexus_ops_app.'
}

$encryptionBefore = Get-Utf8Sha256Hex ([string]$config['N8N_ENCRYPTION_KEY'])
$adminBefore = Get-Utf8Sha256Hex ([string]$config['POSTGRES_PASSWORD'])
$n8nDbBefore = Get-Utf8Sha256Hex ([string]$config['POSTGRES_NON_ROOT_PASSWORD'])
$oldApp = [string]$config['NEXUS_OPS_DB_PASSWORD']
$newApp = New-UrlSecret 24
if ($newApp -eq $oldApp) { throw 'Generated password matched the current value.' }

if (-not (Test-Path -LiteralPath $store)) {
  New-Item -ItemType Directory -Path $store | Out-Null
}
& $protect -Path $store
Copy-Item -LiteralPath $envPath -Destination $rollbackEnv -Force
& $protect -Path $rollbackEnv
[IO.File]::WriteAllText($rollbackKey, "NEXUS_OPS_DB_PASSWORD=$oldApp`n", $utf8)
& $protect -Path $rollbackKey
Write-Output 'Wrote a protected rollback copy of the current Compose environment and the previous nexus_ops_app password.'

$python = Join-Path $env:LOCALAPPDATA 'Python\bin\python.exe'
if (-not (Test-Path -LiteralPath $python)) { $python = 'python' }
$names = @('POSTGRES_DB', 'NEXUS_OPS_DB_ROLE', 'OLD_NEXUS_OPS_DB_PASSWORD', 'NEW_NEXUS_OPS_DB_PASSWORD')
$previous = @{}
foreach ($name in $names) { $previous[$name] = [Environment]::GetEnvironmentVariable($name, 'Process') }
try {
  [Environment]::SetEnvironmentVariable('POSTGRES_DB', [string]$config['POSTGRES_DB'], 'Process')
  [Environment]::SetEnvironmentVariable('NEXUS_OPS_DB_ROLE', 'nexus_ops_app', 'Process')
  [Environment]::SetEnvironmentVariable('OLD_NEXUS_OPS_DB_PASSWORD', $oldApp, 'Process')
  [Environment]::SetEnvironmentVariable('NEW_NEXUS_OPS_DB_PASSWORD', $newApp, 'Process')
  & $python (Join-Path $PSScriptRoot 'rotate-nexus-ops-app-password.py')
  if ($LASTEXITCODE -ne 0) { throw 'nexus_ops_app password rotation failed.' }
} finally {
  foreach ($name in $names) {
    [Environment]::SetEnvironmentVariable($name, $previous[$name], 'Process')
  }
}

Set-DotEnvValues $envPath @{ NEXUS_OPS_DB_PASSWORD = $newApp }
$after = Read-DotEnv $envPath
if ((Get-Utf8Sha256Hex ([string]$after['N8N_ENCRYPTION_KEY'])) -ne $encryptionBefore) {
  throw 'N8N_ENCRYPTION_KEY changed unexpectedly.'
}
if ((Get-Utf8Sha256Hex ([string]$after['POSTGRES_PASSWORD'])) -ne $adminBefore) {
  throw 'POSTGRES_PASSWORD changed unexpectedly.'
}
if ((Get-Utf8Sha256Hex ([string]$after['POSTGRES_NON_ROOT_PASSWORD'])) -ne $n8nDbBefore) {
  throw 'POSTGRES_NON_ROOT_PASSWORD changed unexpectedly.'
}
if ((Get-Utf8Sha256Hex ([string]$after['NEXUS_OPS_DB_PASSWORD'])) -eq (Get-Utf8Sha256Hex $oldApp)) {
  throw '.env still contains the previous nexus_ops_app password.'
}

Write-Output 'NEXUS_OPS_DB_PASSWORD was replaced in the protected .env. N8N_ENCRYPTION_KEY and other Compose secrets were left unchanged.'
Write-Output 'Retrieve the new password locally from the NEXUS_OPS_DB_PASSWORD line in the repository .env file. Paste it into the n8n credential NEXUS OPS PostgreSQL. Do not commit .env.'
Write-Output 'Rollback files are under .release-backups (phase-7a-3-pre-rotation.env and phase-7a-3-nexus-ops-app.rollback).'
