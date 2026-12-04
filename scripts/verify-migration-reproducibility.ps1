[CmdletBinding()]
param([switch]$RunReleaseFixtures)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
$repoRoot = Split-Path -Parent $PSScriptRoot
Set-Location $repoRoot

$envPath = Join-Path $repoRoot '.env'
function Get-DotEnvValue([string]$Name) {
  $line = Get-Content -LiteralPath $envPath |
    Where-Object { $_ -match ('^' + [regex]::Escape($Name) + '=') } |
    Select-Object -First 1
  if (-not $line) { throw "$Name is required in .env" }
  return $line.Substring($Name.Length + 1).Trim()
}

$dbAdmin = Get-DotEnvValue 'POSTGRES_USER'
$databaseSuffix = "$(Get-Date -Format 'yyyyMMddHHmmss')_$PID"
$freshDb = "nexus_ops_mig_f_$databaseSuffix"
$upgradeDb = "nexus_ops_mig_u_$databaseSuffix"
$databaseNames = @($freshDb, $upgradeDb)
$migrationVersions = @(Get-ChildItem -LiteralPath (Join-Path $repoRoot 'database/migrations') -Filter '*.sql' -File |
  ForEach-Object { if ($_.BaseName -match '^(\d+)_') { [int]$Matches[1] } } | Sort-Object -Unique)
if ($migrationVersions.Count -eq 0) { throw 'No migration versions found' }
$latestMigrationVersion = $migrationVersions[-1]
$expectedMigrationCount = $migrationVersions.Count
foreach ($name in $databaseNames) {
  if ($name -notmatch '^[a-z][a-z0-9_]{0,50}$') { throw "Unsafe temporary database name: $name" }
}

function Invoke-AdminQuery([string]$Database, [string]$Sql) {
  $args = @(
    'compose', '--env-file', '.env', 'exec', '-T', '-e', "POSTGRES_DB=$Database",
    'postgres', 'psql', '-Atq', '-v', 'ON_ERROR_STOP=1', '-U', $dbAdmin, '-d', $Database, '-c', $Sql
  )
  $stderrPath = [System.IO.Path]::GetTempFileName()
  try {
    $output = & docker @args 2> $stderrPath
    $exitCode = $LASTEXITCODE
    if ($exitCode -ne 0) { throw ((Get-Content -LiteralPath $stderrPath -Raw).Trim()) }
    return (($output | Out-String).Trim())
  }
  finally { Remove-Item -LiteralPath $stderrPath -Force -ErrorAction SilentlyContinue }
}

function New-TestDatabase([string]$Database) {
  Invoke-AdminQuery 'postgres' "CREATE DATABASE $Database;" | Out-Null
  Write-Output "Created isolated temporary database $Database."
}

function Remove-TestDatabase([string]$Database) {
  try {
    if ((Invoke-AdminQuery 'postgres' "SELECT CASE WHEN EXISTS (SELECT 1 FROM pg_database WHERE datname = '$Database') THEN 1 ELSE 0 END;") -eq '1') {
      Invoke-AdminQuery 'postgres' "DROP DATABASE $Database WITH (FORCE);" | Out-Null
    }
  } catch { Write-Warning "Temporary database cleanup failed for ${Database}: $($_.Exception.Message)" }
}

function Invoke-MigrationRunner([string]$Database, [int]$UpToVersion = 0) {
  $args = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', '.\scripts\apply-nexus-ops-migrations.ps1', '-DatabaseName', $Database)
  if ($UpToVersion -gt 0) { $args += @('-UpToVersion', $UpToVersion) }
  $stderrPath = [System.IO.Path]::GetTempFileName()
  try {
    $output = & powershell.exe @args 2> $stderrPath
    $exitCode = $LASTEXITCODE
    if ($exitCode -ne 0) { throw ((Get-Content -LiteralPath $stderrPath -Raw).Trim()) }
  }
  finally { Remove-Item -LiteralPath $stderrPath -Force -ErrorAction SilentlyContinue }
  $output | ForEach-Object { Write-Output $_ }
}

try {
  New-TestDatabase $freshDb
  Invoke-MigrationRunner $freshDb
  $freshState = Invoke-AdminQuery $freshDb "SELECT count(*) || '|' || count(*) FILTER (WHERE checksum ~ '^[0-9a-f]{64}$') || '|' || count(*) FILTER (WHERE applied_mode = 'applied') FROM nexus_ops.schema_migrations;"
  if ($freshState -ne "$expectedMigrationCount|$expectedMigrationCount|$expectedMigrationCount") { throw "Fresh initialization assertion failed: $freshState" }
  Invoke-MigrationRunner $freshDb
  $freshRepeat = Invoke-AdminQuery $freshDb "SELECT count(*) || '|' || count(DISTINCT version) FROM nexus_ops.schema_migrations;"
  if ($freshRepeat -ne "$expectedMigrationCount|$expectedMigrationCount") { throw "Repeated execution assertion failed: $freshRepeat" }
  Write-Output 'PASS fresh initialization and repeated execution.'

  if ($RunReleaseFixtures) {
    foreach ($name in @('phase-3b-telegram-regression.sql','phase-3d-business-integration.sql')) {
      $fixtureSql = Get-Content -LiteralPath (Join-Path $repoRoot "tests/$name") -Raw
      $stderrPath = [IO.Path]::GetTempFileName()
      $previousError = $ErrorActionPreference
      $ErrorActionPreference = 'Continue'
      try {
        $null = $fixtureSql | docker compose --env-file .env exec -T postgres psql -Xq -v ON_ERROR_STOP=1 -v VERBOSITY=sqlstate -U $dbAdmin -d $freshDb -f - 2>$stderrPath
        $exitCode = $LASTEXITCODE
      } finally {
        $ErrorActionPreference = $previousError
      }
      if ($exitCode -ne 0) {
        $details = Get-Content -LiteralPath $stderrPath -Raw -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $stderrPath -Force -ErrorAction SilentlyContinue
        $codes = [regex]::Matches(($details), '\b(?:ERROR|FATAL):\s+([0-9A-Z]{5})\b')
        $safeCodes = @($codes | ForEach-Object { $_.Groups[1].Value }) -join ', '
        throw "$name failed in the disposable database. SQLSTATE $safeCodes"
      }
      Remove-Item -LiteralPath $stderrPath -Force -ErrorAction SilentlyContinue
      Write-Output "PASS $name in disposable database."
    }
  }

  New-TestDatabase $upgradeDb
  Invoke-MigrationRunner $upgradeDb -UpToVersion 3
  Invoke-AdminQuery $upgradeDb "INSERT INTO nexus_ops.incoming_emails (source, message_id, sender, subject, body, received_at, has_attachments) VALUES ('migration-test', 'migration-upgrade-sentinel', 'sentinel@example.invalid', 'sentinel', 'sentinel', CURRENT_TIMESTAMP, FALSE);" | Out-Null
  Invoke-AdminQuery $upgradeDb 'DROP TABLE nexus_ops.schema_migrations;' | Out-Null
  Invoke-MigrationRunner $upgradeDb
  $upgradeState = Invoke-AdminQuery $upgradeDb "SELECT string_agg(version || ':' || applied_mode, ',' ORDER BY version) FROM nexus_ops.schema_migrations;"
  $sentinel = Invoke-AdminQuery $upgradeDb "SELECT count(*) FROM nexus_ops.incoming_emails WHERE message_id = 'migration-upgrade-sentinel';"
  $expectedUpgradeState = (($migrationVersions | ForEach-Object { if ($_ -le 3) { "$_`:baseline" } else { "$_`:applied" } }) -join ',')
  if ($upgradeState -ne $expectedUpgradeState -or $sentinel -ne '1') {
    throw "Existing database upgrade assertion failed: tracking=$upgradeState sentinel=$sentinel"
  }
  Invoke-MigrationRunner $upgradeDb
  $upgradeRepeat = Invoke-AdminQuery $upgradeDb "SELECT count(*) FROM nexus_ops.incoming_emails WHERE message_id = 'migration-upgrade-sentinel';"
  if ($upgradeRepeat -ne '1') { throw "Upgrade repeat changed preserved data: $upgradeRepeat" }
  Write-Output 'PASS legacy upgrade, data preservation and repeated execution.'
}
finally {
  foreach ($database in $databaseNames) { Remove-TestDatabase $database }
}

Write-Output 'Migration reproducibility verification passed.'
