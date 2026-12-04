$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

function New-Secret {
    param([int]$ByteCount)

    $bytes = New-Object byte[] $ByteCount
    $generator = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    try { $generator.GetBytes($bytes) }
    finally { $generator.Dispose() }
    return [Convert]::ToBase64String($bytes).TrimEnd('=').Replace('+', '-').Replace('/', '_')
}

$repoRoot = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$envPath = Join-Path $repoRoot '.env'
if (-not (Test-Path -LiteralPath $envPath)) {
    throw '.env is missing. Run scripts/init-secrets.ps1 first.'
}
& (Join-Path $PSScriptRoot 'protect-local-environment.ps1')

$content = Get-Content -LiteralPath $envPath -Raw
$values = @{
    'ESPOCRM_HOST_PORT' = '5680'
    'ESPOCRM_DB_NAME' = 'espocrm'
    'ESPOCRM_DB_USER' = 'espocrm'
    'ESPOCRM_DB_ROOT_PASSWORD' = New-Secret -ByteCount 24
    'ESPOCRM_DB_PASSWORD' = New-Secret -ByteCount 24
    'ESPOCRM_ADMIN_USERNAME' = 'admin'
    'ESPOCRM_ADMIN_PASSWORD' = New-Secret -ByteCount 24
}

$generated = [System.Collections.Generic.List[string]]::new()
foreach ($name in $values.Keys) {
    $pattern = "(?m)^$([regex]::Escape($name))=.*$"
    $existing = [regex]::Match($content, $pattern)
    $existingValue = if ($existing.Success) { $existing.Value.Substring($name.Length + 1) } else { $null }
    $isPlaceholder = [string]::IsNullOrWhiteSpace($existingValue) -or $existingValue -like 'CHANGE_ME_*'
    if (-not $existing.Success) {
        $content = $content.TrimEnd() + [Environment]::NewLine + "$name=$($values[$name])" + [Environment]::NewLine
        if ($name -like '*PASSWORD') { $generated.Add($name) }
    } elseif ($isPlaceholder) {
        $content = [regex]::Replace($content, $pattern, "$name=$($values[$name])")
        if ($name -like '*PASSWORD') { $generated.Add($name) }
    }
}

$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
[System.IO.File]::WriteAllText($envPath, $content, $utf8NoBom)
Write-Host ("EspoCRM local configuration ensured. Generated or replaced: " + ($generated -join ', '))
Write-Host 'Secret values were not printed. Keep .env private and outside version control.'
