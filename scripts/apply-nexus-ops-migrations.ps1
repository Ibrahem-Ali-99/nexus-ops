[CmdletBinding()]
param(
  [string]$DatabaseName,
  [int]$UpToVersion = 0,
  [string]$MigrationDirectory
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
$repoRoot = Split-Path -Parent $PSScriptRoot
Set-Location $repoRoot

$envPath = Join-Path $repoRoot '.env'
if (-not (Test-Path -LiteralPath $envPath)) { throw '.env is required' }
if (-not $DatabaseName) { $DatabaseName = 'n8n' }
if (-not $MigrationDirectory) { $MigrationDirectory = Join-Path $repoRoot 'database/migrations' }
if (-not (Test-Path -LiteralPath $MigrationDirectory)) { throw "Migration directory is missing: $MigrationDirectory" }

function Get-DotEnvValue([string]$Name) {
  $line = Get-Content -LiteralPath $envPath |
    Where-Object { $_ -match ('^' + [regex]::Escape($Name) + '=') } |
    Select-Object -First 1
  if (-not $line) { throw "$Name is required in .env" }
  return $line.Substring($Name.Length + 1).Trim()
}

$dbAdmin = Get-DotEnvValue 'POSTGRES_USER'
$appRole = Get-DotEnvValue 'NEXUS_OPS_DB_ROLE'
$appPassword = Get-DotEnvValue 'NEXUS_OPS_DB_PASSWORD'
if ([string]::IsNullOrWhiteSpace($dbAdmin) -or [string]::IsNullOrWhiteSpace($appRole) -or [string]::IsNullOrWhiteSpace($appPassword)) {
  throw 'Database administrator or NEXUS OPS role settings are incomplete'
}

function Invoke-PsqlQuery([string]$Sql) {
  $dockerArgs = @(
    'compose', '--env-file', '.env', 'exec', '-T',
    '-e', "POSTGRES_DB=$DatabaseName",
    'postgres', 'psql', '-Atq', '-v', 'ON_ERROR_STOP=1',
    '-U', $dbAdmin, '-d', $DatabaseName, '-c', $Sql
  )
  $stderrPath = [System.IO.Path]::GetTempFileName()
  try {
    $result = & docker @dockerArgs 2> $stderrPath
    $exitCode = $LASTEXITCODE
    if ($exitCode -ne 0) { throw ((Get-Content -LiteralPath $stderrPath -Raw).Trim()) }
    return (($result | Out-String).Trim())
  }
  finally { Remove-Item -LiteralPath $stderrPath -Force -ErrorAction SilentlyContinue }
}

function Invoke-PsqlFile([string]$Sql) {
  $dockerArgs = @(
    'compose', '--env-file', '.env', 'exec', '-T',
    '-e', "POSTGRES_DB=$DatabaseName",
    '-e', "NEXUS_OPS_DB_ROLE=$appRole",
    '-e', 'NEXUS_OPS_DB_PASSWORD',
    'postgres', 'sh', '-lc', 'psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -f - 2>&1'
  )
  $stderrPath = [System.IO.Path]::GetTempFileName()
  $previousPassword = [Environment]::GetEnvironmentVariable('NEXUS_OPS_DB_PASSWORD', 'Process')
  try {
    [Environment]::SetEnvironmentVariable('NEXUS_OPS_DB_PASSWORD', $appPassword, 'Process')
    $result = $Sql | & docker @dockerArgs 2> $stderrPath
    $exitCode = $LASTEXITCODE
    if ($exitCode -ne 0) {
      $details = ((($result | Out-String) + (Get-Content -LiteralPath $stderrPath -Raw)).Trim())
      throw $details.Replace($appPassword, '[redacted]')
    }
  }
  finally {
    [Environment]::SetEnvironmentVariable('NEXUS_OPS_DB_PASSWORD', $previousPassword, 'Process')
    Remove-Item -LiteralPath $stderrPath -Force -ErrorAction SilentlyContinue
  }
}

function Get-MigrationChecksum([string]$Path) {
  $raw = Get-Content -LiteralPath $Path -Raw
  $normalized = $raw -replace "`r`n", "`n" -replace "`r", "`n"
  $bytes = [System.Text.Encoding]::UTF8.GetBytes($normalized)
  $hash = [System.Security.Cryptography.SHA256]::Create()
  try { return ([System.BitConverter]::ToString($hash.ComputeHash($bytes))).Replace('-', '').ToLowerInvariant() }
  finally { $hash.Dispose() }
}

$migrations = @(Get-ChildItem -LiteralPath $MigrationDirectory -Filter '*.sql' -File | Sort-Object Name | ForEach-Object {
  if ($_.Name -notmatch '^(\d+)_') { throw "Migration filename must start with a numeric version: $($_.Name)" }
  [pscustomobject]@{
    Version = [int]$Matches[1]
    Name = $_.Name
    Path = $_.FullName
    Checksum = Get-MigrationChecksum $_.FullName
  }
})
if ($migrations.Count -eq 0) { throw 'No SQL migrations found' }
if (($migrations.Version | Sort-Object -Unique).Count -ne $migrations.Count) { throw 'Duplicate migration versions detected' }
if ($UpToVersion -gt 0) { $migrations = @($migrations | Where-Object Version -le $UpToVersion) }

Invoke-PsqlQuery @"
DO `$`$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_namespace WHERE nspname = 'nexus_ops') THEN
    EXECUTE 'CREATE SCHEMA nexus_ops';
  END IF;
END
`$`$;
"@ | Out-Null

$trackingExists = Invoke-PsqlQuery "SELECT CASE WHEN to_regclass('nexus_ops.schema_migrations') IS NULL THEN 0 ELSE 1 END;"
if ($trackingExists -eq '0') {
  Invoke-PsqlQuery @"
CREATE TABLE nexus_ops.schema_migrations (
  version INTEGER PRIMARY KEY,
  migration_name TEXT NOT NULL UNIQUE,
  checksum CHAR(64) NOT NULL CHECK (checksum ~ '^[0-9a-f]{64}$'),
  applied_mode TEXT NOT NULL CHECK (applied_mode IN ('applied', 'baseline')),
  applied_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  applied_by TEXT NOT NULL DEFAULT CURRENT_USER
);
"@ | Out-Null
}

function Get-DetectedVersion {
  $checks = @(
    "to_regclass('nexus_ops.incoming_emails') IS NOT NULL AND to_regclass('nexus_ops.processing_events') IS NOT NULL",
    "to_regclass('nexus_ops.classification_results') IS NOT NULL AND to_regclass('nexus_ops.classification_attempts') IS NOT NULL",
    "to_regclass('nexus_ops.business_routing_attempts') IS NOT NULL AND to_regclass('nexus_ops.sales_leads') IS NOT NULL",
    "to_regclass('nexus_ops.approval_requests') IS NOT NULL AND to_regclass('nexus_ops.notification_outbox') IS NOT NULL AND to_regclass('nexus_ops.telegram_polling_state') IS NOT NULL",
    "to_regprocedure('nexus_ops.resolve_approval_for_telegram(bigint,text,text,bigint,bigint,text,text)') IS NOT NULL",
    "to_regclass('nexus_ops.telegram_callback_token_policy') IS NOT NULL",
    "to_regclass('nexus_ops.telegram_callback_token_default_policy') IS NOT NULL",
    "to_regclass('nexus_ops.telegram_operational_events') IS NOT NULL AND to_regprocedure('nexus_ops.record_telegram_operational_event(text,bigint,text,bigint,text,text,jsonb)') IS NOT NULL"
  )
  $detected = 0
  for ($i = 0; $i -lt $checks.Count; $i++) {
    $value = Invoke-PsqlQuery "SELECT CASE WHEN $($checks[$i]) THEN 1 ELSE 0 END;"
    if ($value -eq '1') { $detected = $i + 1 }
  }
  return $detected
}

$detectedVersion = Get-DetectedVersion
$trackedMaxVersion = Invoke-PsqlQuery "SELECT COALESCE(MAX(version), 0) FROM nexus_ops.schema_migrations;"
if ($trackedMaxVersion -match '^\d+$' -and [int]$trackedMaxVersion -gt $detectedVersion) {
  $detectedVersion = [int]$trackedMaxVersion
}
for ($i = 1; $i -le $detectedVersion; $i++) {
  $check = switch ($i) {
    1 { "to_regclass('nexus_ops.incoming_emails') IS NOT NULL AND to_regclass('nexus_ops.processing_events') IS NOT NULL" }
    2 { "to_regclass('nexus_ops.classification_results') IS NOT NULL AND to_regclass('nexus_ops.classification_attempts') IS NOT NULL" }
    3 { "to_regclass('nexus_ops.business_routing_attempts') IS NOT NULL AND to_regclass('nexus_ops.sales_leads') IS NOT NULL" }
    4 { "to_regclass('nexus_ops.approval_requests') IS NOT NULL AND to_regclass('nexus_ops.notification_outbox') IS NOT NULL AND to_regclass('nexus_ops.telegram_polling_state') IS NOT NULL" }
    5 { "to_regprocedure('nexus_ops.resolve_approval_for_telegram(bigint,text,text,bigint,bigint,text,text)') IS NOT NULL" }
    6 { "to_regclass('nexus_ops.telegram_callback_token_policy') IS NOT NULL" }
    7 { "to_regclass('nexus_ops.telegram_callback_token_default_policy') IS NOT NULL" }
    8 { "to_regclass('nexus_ops.telegram_operational_events') IS NOT NULL AND to_regprocedure('nexus_ops.record_telegram_operational_event(text,bigint,text,bigint,text,text,jsonb)') IS NOT NULL" }
    default { "TRUE" }
  }
  if ((Invoke-PsqlQuery "SELECT CASE WHEN $check THEN 1 ELSE 0 END;") -ne '1') { throw "Database schema is not a contiguous NEXUS OPS upgrade (missing state for version $i)" }
}

foreach ($migration in $migrations) {
  $tracked = Invoke-PsqlQuery "SELECT migration_name || '|' || checksum || '|' || applied_mode FROM nexus_ops.schema_migrations WHERE version = $($migration.Version);"
  if ($tracked) {
    $parts = $tracked -split '\|', 3
    if ($parts.Count -ne 3 -or $parts[0] -ne $migration.Name -or $parts[1] -ne $migration.Checksum) {
      throw "Migration checksum/name mismatch for version $($migration.Version) ($($migration.Name)); migration files are immutable after application"
    }
    Write-Output "Skipped $($migration.Name) ($($parts[2]); checksum verified)."
    continue
  }

  if ($migration.Version -le $detectedVersion) {
    Invoke-PsqlQuery "INSERT INTO nexus_ops.schema_migrations (version, migration_name, checksum, applied_mode) VALUES ($($migration.Version), '$($migration.Name)', '$($migration.Checksum)', 'baseline');" | Out-Null
    Write-Output "Baselined $($migration.Name) (existing schema preserved; checksum recorded)."
    continue
  }

  if ($migration.Version -ne ($detectedVersion + 1)) {
    throw "Cannot apply $($migration.Name): expected next schema version $($detectedVersion + 1), detected $detectedVersion"
  }

  $sql = Get-Content -LiteralPath $migration.Path -Raw
  $ledger = "INSERT INTO nexus_ops.schema_migrations (version, migration_name, checksum, applied_mode) VALUES ($($migration.Version), '$($migration.Name)', '$($migration.Checksum)', 'applied');"
  $commit = [regex]::new('(?im)^COMMIT;[\t ]*\r?$')
  $commits = $commit.Matches($sql).Count
  if ($commits -eq 1) {
    $sql = $commit.Replace($sql, ($ledger + [Environment]::NewLine + 'COMMIT;'), 1)
  } elseif ($commits -eq 0 -and $sql -notmatch '(?im)^\s*(BEGIN|ROLLBACK);\s*$') {
    $sql = "BEGIN;`n$sql`n$ledger`nCOMMIT;"
  } else {
    throw "Cannot record $($migration.Name) in one migration transaction."
  }
  Invoke-PsqlFile $sql
  $detectedVersion = $migration.Version
  Write-Output "Applied $($migration.Name) (checksum recorded)."
}

Write-Output "NEXUS OPS migrations verified through version $($migrations[-1].Version) in database '$DatabaseName'."
