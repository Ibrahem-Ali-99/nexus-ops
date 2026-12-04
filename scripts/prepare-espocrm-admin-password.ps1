# Prepares a replacement EspoCRM administrator password. Does not change the
# installed user, .env, API user, workflows, or ATLAS.
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
Set-Location (Split-Path -Parent $PSScriptRoot)

$protect = Join-Path $PSScriptRoot 'protect-secret-path.ps1'
$utf8 = New-Object System.Text.UTF8Encoding $false
$envPath = Join-Path (Get-Location) '.env'
$store = Join-Path (Get-Location) '.release-backups'
$rollbackEnv = Join-Path $store 'phase-7a-3-pre-espocrm-admin.env'
$rollbackKey = Join-Path $store 'phase-7a-3-espocrm-admin.rollback'
$nextKey = Join-Path $store 'phase-7a-3-espocrm-admin.next'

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

function Test-EspoCrmPassword([string]$UserName, [string]$Password) {
  $pair = '{0}:{1}' -f $UserName, $Password
  $token = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($pair))
  try {
    $response = Invoke-WebRequest -Uri 'http://127.0.0.1:5680/api/v1/App/user' -UseBasicParsing -Headers @{
      Authorization = "Basic $token"
      'Espo-Authorization' = $token
    }
    $body = $response.Content | ConvertFrom-Json
    $principal = [string]$body.user.userName
    $type = [string]$body.user.type
    if ($response.StatusCode -ne 200 -or $principal -ne $UserName -or $type -ne 'admin') {
      return @{ Ok = $false; Status = [int]$response.StatusCode; UserName = $principal; Type = $type }
    }
    return @{ Ok = $true; Status = 200; UserName = $principal; Type = $type }
  } catch {
    $status = 0
    if ($_.Exception.Response) { $status = [int]$_.Exception.Response.StatusCode }
    return @{ Ok = $false; Status = $status; UserName = ''; Type = '' }
  }
}

$config = Read-DotEnv $envPath
foreach ($required in @('ESPOCRM_ADMIN_USERNAME', 'ESPOCRM_ADMIN_PASSWORD', 'ESPOCRM_DB_PASSWORD', 'N8N_ENCRYPTION_KEY', 'NEXUS_OPS_DB_PASSWORD')) {
  if (-not $config[$required]) { throw "Missing $required in .env" }
}
$adminUser = [string]$config['ESPOCRM_ADMIN_USERNAME']
if ($adminUser -ne 'admin') {
  throw "Refusing to prepare a password for unexpected administrator '$adminUser'."
}

$current = Test-EspoCrmPassword $adminUser ([string]$config['ESPOCRM_ADMIN_PASSWORD'])
if (-not $current.Ok) {
  throw "Current EspoCRM administrator password in .env was rejected (HTTP $($current.Status))."
}

$oldAdmin = [string]$config['ESPOCRM_ADMIN_PASSWORD']
$newAdmin = New-UrlSecret 24
if ($newAdmin -eq $oldAdmin) { throw 'Generated password matched the current value.' }

$replacementProbe = Test-EspoCrmPassword $adminUser $newAdmin
if ($replacementProbe.Ok) {
  throw 'Generated replacement password unexpectedly authenticated before the UI change.'
}

if (-not (Test-Path -LiteralPath $store)) {
  New-Item -ItemType Directory -Path $store | Out-Null
}
& $protect -Path $store
Copy-Item -LiteralPath $envPath -Destination $rollbackEnv -Force
& $protect -Path $rollbackEnv
[IO.File]::WriteAllText($rollbackKey, "ESPOCRM_ADMIN_PASSWORD=$oldAdmin`n", $utf8)
& $protect -Path $rollbackKey
[IO.File]::WriteAllText($nextKey, "ESPOCRM_ADMIN_PASSWORD=$newAdmin`n", $utf8)
& $protect -Path $nextKey

$afterEnv = Read-DotEnv $envPath
if ((Get-Utf8Sha256Hex ([string]$afterEnv['ESPOCRM_ADMIN_PASSWORD'])) -ne (Get-Utf8Sha256Hex $oldAdmin)) {
  throw '.env ESPOCRM_ADMIN_PASSWORD changed during preparation.'
}
if ((Get-Utf8Sha256Hex ([string]$afterEnv['N8N_ENCRYPTION_KEY'])) -ne (Get-Utf8Sha256Hex ([string]$config['N8N_ENCRYPTION_KEY']))) {
  throw 'N8N_ENCRYPTION_KEY changed during preparation.'
}
if ((Get-Utf8Sha256Hex ([string]$afterEnv['NEXUS_OPS_DB_PASSWORD'])) -ne (Get-Utf8Sha256Hex ([string]$config['NEXUS_OPS_DB_PASSWORD']))) {
  throw 'NEXUS_OPS_DB_PASSWORD changed during preparation.'
}

Write-Output "Current EspoCRM administrator '$adminUser' authenticated over HTTP $($current.Status) as type $($current.Type)."
Write-Output "Replacement password is not yet valid (HTTP $($replacementProbe.Status)). Installed password was not changed."
Write-Output 'Retrieve the current password from the ESPOCRM_ADMIN_PASSWORD line in the repository .env file.'
Write-Output 'Retrieve the replacement from the ESPOCRM_ADMIN_PASSWORD line in .release-backups/phase-7a-3-espocrm-admin.next. Paste only the substring after the first equals sign.'
Write-Output 'Rollback copy: .release-backups/phase-7a-3-pre-espocrm-admin.env and phase-7a-3-espocrm-admin.rollback.'
Write-Output 'After the EspoCRM UI password change succeeds, run scripts/sync-espocrm-admin-password.ps1. Do not run it before then.'
Write-Output 'Do not commit .env or .release-backups. Do not change nexus_ops_api or n8n credentials in this step.'
