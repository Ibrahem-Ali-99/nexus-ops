# Reconcile dashboard PostgreSQL roles after backup restore (LOGIN + password from runtime files only).
$ErrorActionPreference = 'Stop'
Set-Location (Split-Path -Parent $PSScriptRoot)
$runtime = Join-Path (Get-Location) '.dashboard-local\runtime'
$admin = (docker compose --env-file .env exec -T postgres printenv POSTGRES_USER).Trim()
$db = (docker compose --env-file .env exec -T postgres printenv POSTGRES_DB).Trim()

function Set-Role([string]$Role, [string]$PasswordFile) {
  $pass = (Get-Content -LiteralPath $PasswordFile -Raw).Trim()
  $env:ROLE_NAME = $Role
  $env:ROLE_PASS = $pass
  $sql = @'
\getenv role_name ROLE_NAME
\getenv role_pass ROLE_PASS
ALTER ROLE :"role_name" WITH LOGIN PASSWORD :'role_pass';
'@
  $sql | docker compose --env-file .env exec -T -e ROLE_NAME -e ROLE_PASS postgres `
    psql -Xq -v ON_ERROR_STOP=1 -U $admin -d $db -f - | Out-Null
  if ($LASTEXITCODE -ne 0) { throw "Failed reconciling $Role" }
}

Set-Role 'nexus_dashboard' (Join-Path $runtime 'database-password')
Set-Role 'nexus_dashboard_action' (Join-Path $runtime 'action-database-password')
docker compose --env-file .env --profile dashboard restart dashboard
Write-Output 'Dashboard roles reconciled (LOGIN + password).'