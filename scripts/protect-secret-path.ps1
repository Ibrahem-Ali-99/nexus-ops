param(
  [Parameter(Mandatory = $true)]
  [string]$Path
)

$ErrorActionPreference = 'Stop'
$item = Get-Item -LiteralPath $Path -Force
if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
  throw "Refusing to protect a reparse point: $Path"
}

$sid = ((whoami /user /fo csv /nh).Trim() -split ',')[-1].Trim('"')
if ($sid -notmatch '^S-1-[0-9-]+$') {
  $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
}
if ($sid -notmatch '^S-1-[0-9-]+$') { throw 'Cannot determine the current Windows identity.' }

if ($item.PSIsContainer) {
  $grantUser = "*${sid}:(OI)(CI)F"
  $grantSystem = '*S-1-5-18:(OI)(CI)F'
} else {
  $grantUser = "*${sid}:F"
  $grantSystem = '*S-1-5-18:F'
}

$icacls = @(
  $item.FullName, '/inheritance:r',
  '/grant:r', $grantUser, $grantSystem,
  '/remove:g', '*S-1-3-4', '*S-1-5-32-544'
)
& icacls.exe @icacls | Out-Null
if ($LASTEXITCODE -ne 0) { throw "icacls failed for $Path" }

$identity = [Security.Principal.SecurityIdentifier]::new($sid)
$system = [Security.Principal.SecurityIdentifier]::new('S-1-5-18')
$installed = Get-Acl -LiteralPath $item.FullName
$entries = @($installed.GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier]))
if (-not $installed.AreAccessRulesProtected -or $entries.Count -ne 2 -or
    @($entries | Where-Object { $_.IdentityReference -notin @($identity, $system) }).Count) {
  throw "Effective ACL did not match owner and SYSTEM for $Path"
}
