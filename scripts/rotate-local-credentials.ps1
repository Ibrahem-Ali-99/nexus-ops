# Rotates locally exposed Compose and dashboard secrets. Preserves N8N_ENCRYPTION_KEY
# and does not change n8n-stored provider credentials or NEXUS_OPS_DB_PASSWORD.
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
Set-Location (Split-Path -Parent $PSScriptRoot)

$compose = @('compose', '--profile', 'dashboard', '--profile', 'crm')
$protect = Join-Path $PSScriptRoot 'protect-secret-path.ps1'
$utf8 = New-Object System.Text.UTF8Encoding $false
$envPath = Join-Path (Get-Location) '.env'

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

function Invoke-Compose([string[]]$ComposeArgs) {
  & docker @compose @ComposeArgs
  if ($LASTEXITCODE -ne 0) { throw "docker compose $($ComposeArgs -join ' ') failed." }
}

function Wait-Healthy([string[]]$Services, [int]$Seconds = 120) {
  $until = [datetime]::UtcNow.AddSeconds($Seconds)
  do {
    $rows = docker @compose ps --format '{{.Service}} {{.Health}}'
    if ($LASTEXITCODE -ne 0) { throw 'Unable to read Compose health.' }
    $pending = @()
    foreach ($name in $Services) {
      $row = @($rows | Where-Object { $_ -like "$name *" } | Select-Object -First 1)
      if (-not $row -or $row -notlike '* healthy') { $pending += $name }
    }
    if (-not $pending) { return }
    Start-Sleep -Seconds 2
  } while ([datetime]::UtcNow -lt $until)
  throw "Services did not become healthy: $($pending -join ', ')"
}

function Test-PostgresPassword([string]$User, [string]$Password, [string]$Database) {
  docker run --rm --network nexus-ops_default -e "PGPASSWORD=$Password" postgres:18.7-alpine `
    psql -XAtq -h postgres -U $User -d $Database -c 'SELECT 1' 2>$null
  return ($LASTEXITCODE -eq 0)
}

function Test-MariaPassword([string]$User, [string]$Password) {
  docker run --rm --network nexus-ops-espocrm-internal -e "MYSQL_PWD=$Password" mariadb:11.8.10 `
    mariadb -h espocrm-db -u $User -N -e 'SELECT 1' 2>$null
  return ($LASTEXITCODE -eq 0)
}

$config = Read-DotEnv $envPath
foreach ($required in @(
    'POSTGRES_USER', 'POSTGRES_PASSWORD', 'POSTGRES_DB', 'POSTGRES_NON_ROOT_USER', 'POSTGRES_NON_ROOT_PASSWORD',
    'NEXUS_OPS_DB_ROLE', 'NEXUS_OPS_DB_PASSWORD', 'N8N_ENCRYPTION_KEY',
    'ESPOCRM_DB_USER', 'ESPOCRM_DB_ROOT_PASSWORD', 'ESPOCRM_DB_PASSWORD', 'ESPOCRM_ADMIN_PASSWORD'
  )) {
  if (-not $config[$required]) { throw "Missing $required in .env" }
}

$encryptionBefore = Get-Utf8Sha256Hex ([string]$config['N8N_ENCRYPTION_KEY'])
$opsPasswordBefore = Get-Utf8Sha256Hex ([string]$config['NEXUS_OPS_DB_PASSWORD'])
$adminPasswordBefore = Get-Utf8Sha256Hex ([string]$config['ESPOCRM_ADMIN_PASSWORD'])

$old = @{
  POSTGRES_PASSWORD            = [string]$config['POSTGRES_PASSWORD']
  POSTGRES_NON_ROOT_PASSWORD   = [string]$config['POSTGRES_NON_ROOT_PASSWORD']
  ESPOCRM_DB_ROOT_PASSWORD     = [string]$config['ESPOCRM_DB_ROOT_PASSWORD']
  ESPOCRM_DB_PASSWORD          = [string]$config['ESPOCRM_DB_PASSWORD']
}
$oldDashboardOperator = [IO.File]::ReadAllText((Join-Path (Get-Location) '.dashboard-local\operator-password.txt')).Trim()
$oldActionOperator = [IO.File]::ReadAllText((Join-Path (Get-Location) '.dashboard-local\action-operator-password.txt')).Trim()

$new = @{
  POSTGRES_PASSWORD          = New-UrlSecret 24
  POSTGRES_NON_ROOT_PASSWORD = New-UrlSecret 24
  ESPOCRM_DB_ROOT_PASSWORD   = New-UrlSecret 24
  ESPOCRM_DB_PASSWORD        = New-UrlSecret 24
}

Write-Output 'Stopping application services for local secret rotation.'
Invoke-Compose @('stop', 'n8n', 'dashboard', 'espocrm', 'espocrm-daemon')

Write-Output 'Rotating PostgreSQL and MariaDB logins through the database clients.'
$python = Join-Path $env:LOCALAPPDATA 'Python\bin\python.exe'
if (-not (Test-Path -LiteralPath $python)) { $python = 'python' }
$previous = @{}
foreach ($name in @(
    'POSTGRES_USER', 'POSTGRES_NON_ROOT_USER', 'POSTGRES_DB', 'ESPOCRM_DB_USER',
    'NEW_POSTGRES_PASSWORD', 'NEW_POSTGRES_NON_ROOT_PASSWORD', 'NEW_ESPOCRM_DB_ROOT_PASSWORD',
    'NEW_ESPOCRM_DB_PASSWORD', 'OLD_POSTGRES_PASSWORD', 'OLD_POSTGRES_NON_ROOT_PASSWORD',
    'OLD_ESPOCRM_DB_ROOT_PASSWORD', 'OLD_ESPOCRM_DB_PASSWORD', 'CURRENT_MARIADB_ROOT'
  )) {
  $previous[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
}
try {
  [Environment]::SetEnvironmentVariable('POSTGRES_USER', $config['POSTGRES_USER'], 'Process')
  [Environment]::SetEnvironmentVariable('POSTGRES_NON_ROOT_USER', $config['POSTGRES_NON_ROOT_USER'], 'Process')
  [Environment]::SetEnvironmentVariable('POSTGRES_DB', $config['POSTGRES_DB'], 'Process')
  [Environment]::SetEnvironmentVariable('ESPOCRM_DB_USER', $config['ESPOCRM_DB_USER'], 'Process')
  [Environment]::SetEnvironmentVariable('NEW_POSTGRES_PASSWORD', $new.POSTGRES_PASSWORD, 'Process')
  [Environment]::SetEnvironmentVariable('NEW_POSTGRES_NON_ROOT_PASSWORD', $new.POSTGRES_NON_ROOT_PASSWORD, 'Process')
  [Environment]::SetEnvironmentVariable('NEW_ESPOCRM_DB_ROOT_PASSWORD', $new.ESPOCRM_DB_ROOT_PASSWORD, 'Process')
  [Environment]::SetEnvironmentVariable('NEW_ESPOCRM_DB_PASSWORD', $new.ESPOCRM_DB_PASSWORD, 'Process')
  [Environment]::SetEnvironmentVariable('OLD_POSTGRES_PASSWORD', $old.POSTGRES_PASSWORD, 'Process')
  [Environment]::SetEnvironmentVariable('OLD_POSTGRES_NON_ROOT_PASSWORD', $old.POSTGRES_NON_ROOT_PASSWORD, 'Process')
  [Environment]::SetEnvironmentVariable('OLD_ESPOCRM_DB_ROOT_PASSWORD', $old.ESPOCRM_DB_ROOT_PASSWORD, 'Process')
  [Environment]::SetEnvironmentVariable('OLD_ESPOCRM_DB_PASSWORD', $old.ESPOCRM_DB_PASSWORD, 'Process')
  [Environment]::SetEnvironmentVariable('CURRENT_MARIADB_ROOT', $old.ESPOCRM_DB_ROOT_PASSWORD, 'Process')
  & $python (Join-Path $PSScriptRoot 'apply-rotated-db-logins.py')
  if ($LASTEXITCODE -ne 0) { throw 'Database login rotation failed.' }
} finally {
  foreach ($name in $previous.Keys) {
    [Environment]::SetEnvironmentVariable($name, $previous[$name], 'Process')
  }
}

Write-Output 'Writing protected Compose environment replacements.'
Set-DotEnvValues $envPath $new

if (Test-PostgresPassword $config['POSTGRES_NON_ROOT_USER'] $old.POSTGRES_NON_ROOT_PASSWORD $config['POSTGRES_DB']) {
  throw 'Previous n8n database password was still accepted over the Compose network.'
}
if (-not (Test-PostgresPassword $config['POSTGRES_NON_ROOT_USER'] $new.POSTGRES_NON_ROOT_PASSWORD $config['POSTGRES_DB'])) {
  throw 'Replacement n8n database password was rejected over the Compose network.'
}
if (Test-PostgresPassword $config['POSTGRES_USER'] $old.POSTGRES_PASSWORD $config['POSTGRES_DB']) {
  throw 'Previous PostgreSQL administrator password was still accepted over the Compose network.'
}
if (-not (Test-PostgresPassword $config['POSTGRES_USER'] $new.POSTGRES_PASSWORD $config['POSTGRES_DB'])) {
  throw 'Replacement PostgreSQL administrator password was rejected over the Compose network.'
}
if (Test-MariaPassword 'root' $old.ESPOCRM_DB_ROOT_PASSWORD) {
  throw 'Previous MariaDB root password was still accepted over the CRM network.'
}
if (-not (Test-MariaPassword 'root' $new.ESPOCRM_DB_ROOT_PASSWORD)) {
  throw 'Replacement MariaDB root password was rejected over the CRM network.'
}
if (Test-MariaPassword $config['ESPOCRM_DB_USER'] $old.ESPOCRM_DB_PASSWORD) {
  throw 'Previous EspoCRM database password was still accepted over the CRM network.'
}
if (-not (Test-MariaPassword $config['ESPOCRM_DB_USER'] $new.ESPOCRM_DB_PASSWORD)) {
  throw 'Replacement EspoCRM database password was rejected over the CRM network.'
}

$after = Read-DotEnv $envPath
$encryptionAfter = Get-Utf8Sha256Hex ([string]$after['N8N_ENCRYPTION_KEY'])
$opsPasswordAfter = Get-Utf8Sha256Hex ([string]$after['NEXUS_OPS_DB_PASSWORD'])
$adminPasswordAfter = Get-Utf8Sha256Hex ([string]$after['ESPOCRM_ADMIN_PASSWORD'])
if ($encryptionBefore -ne $encryptionAfter) { throw 'N8N_ENCRYPTION_KEY changed unexpectedly.' }
if ($opsPasswordBefore -ne $opsPasswordAfter) { throw 'NEXUS_OPS_DB_PASSWORD changed unexpectedly.' }
if ($adminPasswordBefore -ne $adminPasswordAfter) { throw 'ESPOCRM_ADMIN_PASSWORD changed unexpectedly.' }
if (-not (Test-PostgresPassword $config['NEXUS_OPS_DB_ROLE'] $after['NEXUS_OPS_DB_PASSWORD'] $config['POSTGRES_DB'])) {
  throw 'Unchanged business-role password was rejected after administrator rotation.'
}

Write-Output 'Recreating database containers so process environment matches the new logins.'
Invoke-Compose @('up', '-d', '--force-recreate', '--no-deps', 'postgres', 'espocrm-db')
Wait-Healthy @('postgres', 'espocrm-db') 90

Write-Output 'Rotating dashboard reporting and action logins.'
& (Join-Path $PSScriptRoot 'init-dashboard.ps1') -Rotate
if ($LASTEXITCODE -ne 0) { throw 'Dashboard reporting rotation failed.' }
& (Join-Path $PSScriptRoot 'init-dashboard-actions.ps1') -Rotate
if ($LASTEXITCODE -ne 0) { throw 'Dashboard action rotation failed.' }

Write-Output 'Recreating application containers.'
Invoke-Compose @('up', '-d', '--force-recreate', '--no-deps', 'n8n', 'dashboard', 'espocrm', 'ollama')
$until = [datetime]::UtcNow.AddSeconds(60)
do {
  docker @compose exec -T espocrm true 2>$null
  if ($LASTEXITCODE -eq 0) { break }
  Start-Sleep -Seconds 2
} while ([datetime]::UtcNow -lt $until)
docker @compose cp (Join-Path $PSScriptRoot 'espocrm-sync-db-password.php') 'espocrm:/tmp/espocrm-sync-db-password.php'
if ($LASTEXITCODE -ne 0) { throw 'Could not copy the EspoCRM password sync helper.' }
docker @compose exec -T espocrm php /tmp/espocrm-sync-db-password.php
$syncExit = $LASTEXITCODE
if ($syncExit -eq 2) {
  Invoke-Compose @('up', '-d', '--no-deps', '--force-recreate', 'espocrm')
} elseif ($syncExit -ne 0) {
  throw 'EspoCRM config-internal password sync failed.'
}
Wait-Healthy @('espocrm') 180
Invoke-Compose @('up', '-d', '--no-deps', 'espocrm-daemon')
Wait-Healthy @('postgres', 'n8n', 'ollama', 'dashboard', 'espocrm', 'espocrm-daemon', 'espocrm-db') 180

if (-not (Test-PostgresPassword $config['POSTGRES_NON_ROOT_USER'] $new.POSTGRES_NON_ROOT_PASSWORD $config['POSTGRES_DB'])) {
  throw 'n8n database login failed after container recreate.'
}
if (-not (Test-MariaPassword $config['ESPOCRM_DB_USER'] $new.ESPOCRM_DB_PASSWORD)) {
  throw 'EspoCRM database login failed after container recreate.'
}

docker @compose exec -T espocrm php -r '$c=include "/var/www/html/data/config-internal.php"; exit((($c["database"]["password"] ?? "") === getenv("ESPOCRM_DATABASE_PASSWORD")) ? 0 : 1);'
if ($LASTEXITCODE -ne 0) { throw 'EspoCRM config-internal database password does not match the rotated environment.' }

$newDashboardOperator = [IO.File]::ReadAllText((Join-Path (Get-Location) '.dashboard-local\operator-password.txt')).Trim()
if ($newDashboardOperator -eq $oldDashboardOperator) { throw 'Dashboard operator password was not replaced.' }
$newActionOperator = [IO.File]::ReadAllText((Join-Path (Get-Location) '.dashboard-local\action-operator-password.txt')).Trim()
if ($newActionOperator -eq $oldActionOperator) { throw 'Dashboard action password was not replaced.' }

Write-Output 'Local Compose and dashboard credentials were rotated. N8N_ENCRYPTION_KEY, NEXUS_OPS_DB_PASSWORD, and ESPOCRM_ADMIN_PASSWORD were preserved.'
