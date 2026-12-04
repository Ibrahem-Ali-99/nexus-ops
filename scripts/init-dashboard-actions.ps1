param([switch]$Rotate)

$ErrorActionPreference = 'Stop'
Set-Location (Split-Path -Parent $PSScriptRoot)
$runtime = (Resolve-Path -LiteralPath '.dashboard-local/runtime').Path
$verifierPath = Join-Path $runtime 'action-verifier'
$dbPath = Join-Path $runtime 'action-database-password'
$operatorPath = Join-Path (Split-Path -Parent $runtime) 'action-operator-password.txt'
if (-not $Rotate -and ((Test-Path -LiteralPath $verifierPath) -or (Test-Path -LiteralPath $dbPath) -or (Test-Path -LiteralPath $operatorPath))) {
  throw 'Dashboard action credentials already exist. Stop the dashboard and run with -Rotate.'
}

function New-Secret([int]$Size) {
  $bytes = New-Object byte[] $Size
  $generator = [Security.Cryptography.RandomNumberGenerator]::Create()
  try { $generator.GetBytes($bytes) } finally { $generator.Dispose() }
  return [BitConverter]::ToString($bytes).Replace('-', '').ToLowerInvariant()
}
function Convert-BytesToHex([byte[]]$Bytes) {
  return [BitConverter]::ToString($Bytes).Replace('-', '').ToLowerInvariant()
}
$operatorPassword = New-Secret 24
$databasePassword = New-Secret 32
$salt = New-Object byte[] 16
$rng = [Security.Cryptography.RandomNumberGenerator]::Create()
try { $rng.GetBytes($salt) } finally { $rng.Dispose() }
$derive = New-Object Security.Cryptography.Rfc2898DeriveBytes(
  $operatorPassword, $salt, 600000, [Security.Cryptography.HashAlgorithmName]::SHA256)
try { $hash = $derive.GetBytes(32) } finally { $derive.Dispose() }

@"
ALTER ROLE nexus_dashboard_action LOGIN PASSWORD '$databasePassword';
"@ | docker compose exec -T postgres sh -lc 'psql -q -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -f -'
if ($LASTEXITCODE -ne 0) { throw 'Dashboard action role setup failed.' }
[IO.File]::WriteAllText($operatorPath, $operatorPassword)
[IO.File]::WriteAllText($verifierPath, "$(Convert-BytesToHex $salt):$(Convert-BytesToHex $hash)")
[IO.File]::WriteAllText($dbPath, $databasePassword)
$protect = Join-Path $PSScriptRoot 'protect-secret-path.ps1'
& $protect -Path (Split-Path -Parent $runtime)
Get-ChildItem -LiteralPath (Split-Path -Parent $runtime) -Recurse -Force | ForEach-Object {
  & $protect -Path $_.FullName
}
Write-Output 'Distinct action credentials provisioned in .dashboard-local.'
