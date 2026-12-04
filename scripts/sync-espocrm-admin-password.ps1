# Copies the prepared EspoCRM administrator password into .env after the UI
# change. Does not modify EspoCRM, API users, workflows, or other secrets.
param(
  [switch]$ConfirmUiPasswordChanged
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
Set-Location (Split-Path -Parent $PSScriptRoot)

if (-not $ConfirmUiPasswordChanged) {
  throw 'Refusing to write ESPOCRM_ADMIN_PASSWORD. Re-run with -ConfirmUiPasswordChanged only after the EspoCRM UI change succeeds.'
}

$protect = Join-Path $PSScriptRoot 'protect-secret-path.ps1'
$utf8 = New-Object System.Text.UTF8Encoding $false
$envPath = Join-Path (Get-Location) '.env'
$nextKey = Join-Path (Get-Location) '.release-backups\phase-7a-3-espocrm-admin.next'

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

function Test-EspoCrmPassword([string]$UserName, [string]$Password) {
  $pair = '{0}:{1}' -f $UserName, $Password
  $token = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($pair))
  try {
    $response = Invoke-WebRequest -Uri 'http://127.0.0.1:5680/api/v1/App/user' -UseBasicParsing -Headers @{
      Authorization = "Basic $token"
      'Espo-Authorization' = $token
    }
    $body = $response.Content | ConvertFrom-Json
    return @{ Ok = ($response.StatusCode -eq 200 -and [string]$body.user.userName -eq $UserName -and [string]$body.user.type -eq 'admin'); Status = [int]$response.StatusCode; Type = [string]$body.user.type }
  } catch {
    $status = 0
    if ($_.Exception.Response) { $status = [int]$_.Exception.Response.StatusCode }
    return @{ Ok = $false; Status = $status; Type = '' }
  }
}

if (-not (Test-Path -LiteralPath $nextKey)) {
  throw 'Prepared replacement file is missing. Run scripts/prepare-espocrm-admin-password.ps1 first.'
}

$prepared = Read-DotEnv $nextKey
$newAdmin = [string]$prepared['ESPOCRM_ADMIN_PASSWORD']
if (-not $newAdmin) { throw 'Prepared replacement file has no ESPOCRM_ADMIN_PASSWORD.' }

$config = Read-DotEnv $envPath
$adminUser = [string]$config['ESPOCRM_ADMIN_USERNAME']
if ($adminUser -ne 'admin') {
  throw "Refusing to sync a password for unexpected administrator '$adminUser'."
}

$probe = Test-EspoCrmPassword $adminUser $newAdmin
if (-not $probe.Ok) {
  throw "Prepared password is not yet accepted by EspoCRM (HTTP $($probe.Status)). Change it in the EspoCRM UI first."
}

$oldEnv = [string]$config['ESPOCRM_ADMIN_PASSWORD']
$encryptionBefore = Get-Utf8Sha256Hex ([string]$config['N8N_ENCRYPTION_KEY'])
$appBefore = Get-Utf8Sha256Hex ([string]$config['NEXUS_OPS_DB_PASSWORD'])
$dbBefore = Get-Utf8Sha256Hex ([string]$config['ESPOCRM_DB_PASSWORD'])

Set-DotEnvValues $envPath @{ ESPOCRM_ADMIN_PASSWORD = $newAdmin }
$after = Read-DotEnv $envPath
if ((Get-Utf8Sha256Hex ([string]$after['ESPOCRM_ADMIN_PASSWORD'])) -eq (Get-Utf8Sha256Hex $oldEnv)) {
  throw '.env still contains the previous ESPOCRM_ADMIN_PASSWORD.'
}
if ((Get-Utf8Sha256Hex ([string]$after['N8N_ENCRYPTION_KEY'])) -ne $encryptionBefore) {
  throw 'N8N_ENCRYPTION_KEY changed unexpectedly.'
}
if ((Get-Utf8Sha256Hex ([string]$after['NEXUS_OPS_DB_PASSWORD'])) -ne $appBefore) {
  throw 'NEXUS_OPS_DB_PASSWORD changed unexpectedly.'
}
if ((Get-Utf8Sha256Hex ([string]$after['ESPOCRM_DB_PASSWORD'])) -ne $dbBefore) {
  throw 'ESPOCRM_DB_PASSWORD changed unexpectedly.'
}

Write-Output 'ESPOCRM_ADMIN_PASSWORD in .env now matches the prepared replacement that EspoCRM already accepted.'
Write-Output 'Compose was not recreated. The installed admin password is not taken from this variable after first install.'
Write-Output 'nexus_ops_api and other Compose secrets were left unchanged.'
