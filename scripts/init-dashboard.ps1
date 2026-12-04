param([switch]$Rotate)

$ErrorActionPreference = 'Stop'
Set-Location (Split-Path -Parent $PSScriptRoot)

$local = Join-Path (Get-Location) '.dashboard-local'
if ((Test-Path -LiteralPath $local) -and -not $Rotate) {
  throw 'Dashboard secrets already exist. Use the existing credentials or stop the dashboard and run with -Rotate.'
}

function New-Secret([int]$Size) {
  $bytes = New-Object byte[] $Size
  $generator = [Security.Cryptography.RandomNumberGenerator]::Create()
  try { $generator.GetBytes($bytes) } finally { $generator.Dispose() }
  return [BitConverter]::ToString($bytes).Replace('-', '').ToLowerInvariant()
}

New-Item -ItemType Directory -Path $local -Force | Out-Null
& (Join-Path $PSScriptRoot 'protect-secret-path.ps1') -Path $local

$runtime = Join-Path $local 'runtime'
New-Item -ItemType Directory -Path $runtime -Force | Out-Null
$operatorPassword = New-Secret 24
$databasePassword = New-Secret 32
$salt = New-Object byte[] 16
$rng = [Security.Cryptography.RandomNumberGenerator]::Create()
try { $rng.GetBytes($salt) } finally { $rng.Dispose() }
$derive = New-Object Security.Cryptography.Rfc2898DeriveBytes(
  $operatorPassword, $salt, 600000, [Security.Cryptography.HashAlgorithmName]::SHA256)
try { $hash = $derive.GetBytes(32) } finally { $derive.Dispose() }
function Convert-BytesToHex([byte[]]$Bytes) {
  return [BitConverter]::ToString($Bytes).Replace('-', '').ToLowerInvariant()
}
[IO.File]::WriteAllText((Join-Path $local 'operator-password.txt'), $operatorPassword)
[IO.File]::WriteAllText((Join-Path $runtime 'operator-verifier'),
  "$(Convert-BytesToHex $salt):$(Convert-BytesToHex $hash)")
[IO.File]::WriteAllText((Join-Path $runtime 'database-password'), $databasePassword)

# Send the generated hex credential over stdin instead of a command argument.
@"
ALTER ROLE nexus_dashboard LOGIN PASSWORD '$databasePassword';
"@ | docker compose exec -T postgres sh -lc 'psql -q -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -f -'
if ($LASTEXITCODE -ne 0) { throw 'Dashboard role setup failed. Keep the dashboard stopped.' }
& (Join-Path $PSScriptRoot 'protect-secret-path.ps1') -Path $local
Get-ChildItem -LiteralPath $local -Recurse -Force | ForEach-Object {
  & (Join-Path $PSScriptRoot 'protect-secret-path.ps1') -Path $_.FullName
}
Write-Output 'Dashboard credentials provisioned in .dashboard-local.'
