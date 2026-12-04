$ErrorActionPreference = 'Stop'
Set-Location (Split-Path -Parent $PSScriptRoot)
$name = 'nexus_ops_mig_p7_' + [Guid]::NewGuid().ToString('N').Substring(0,12)
$fixtures = New-Item -ItemType Directory -Path (Join-Path 'tmp' $name)

function Run-Sql([string]$Database, [string]$Statement) {
    $response = $Statement | docker compose exec -T -e "POSTGRES_DB=$Database" postgres sh -ec 'psql -XAtq -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -f -'
    if ($LASTEXITCODE -ne 0) { throw 'Disposable migration test SQL failed.' }
    $response
}

Run-Sql 'postgres' "CREATE DATABASE $name;" | Out-Null
try {
    Run-Sql $name @'
CREATE SCHEMA nexus_ops;
CREATE TABLE nexus_ops.schema_migrations (
  version integer PRIMARY KEY, migration_name text, checksum text, applied_mode text,
  CONSTRAINT phase7a_test_ledger_reject CHECK (version < 1)
);
'@ | Out-Null
    $sqlPath = Join-Path $fixtures.FullName '001_phase7a_test.sql'
    $utf8 = New-Object System.Text.UTF8Encoding $false
    [IO.File]::WriteAllText($sqlPath, "BEGIN;`nCREATE TABLE nexus_ops.phase7a_schema_sentinel(id integer);`nCOMMIT;`n", $utf8)
    $shell = (Get-Process -Id $PID).Path
    $previousError = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    $failure = & $shell -NoProfile -File scripts/apply-nexus-ops-migrations.ps1 -DatabaseName $name -MigrationDirectory $fixtures.FullName 2>&1 | Out-String
    $exitCode = $LASTEXITCODE
    $ErrorActionPreference = $previousError
    if ($exitCode -eq 0 -or $failure -notmatch 'phase7a_test_ledger_reject') {
        throw 'The fixture did not reach the intended migration-ledger failure.'
    }
    if ((Run-Sql $name "SELECT to_regclass('nexus_ops.phase7a_schema_sentinel') IS NULL;") -ne 't') {
        throw 'Schema change survived the failed migration ledger insert.'
    }
    Write-Output 'PASS migration schema change and ledger row share a rollback boundary.'
} finally {
    if ($name -notmatch '^nexus_ops_mig_p7_[a-f0-9]{12}$') { throw 'Unexpected disposable database name.' }
    Run-Sql 'postgres' "DROP DATABASE $name;" | Out-Null
}
