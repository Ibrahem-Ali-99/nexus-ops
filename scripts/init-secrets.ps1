$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

function New-Secret {
    param([int]$ByteCount)

    $bytes = New-Object byte[] $ByteCount
    $generator = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    try {
        $generator.GetBytes($bytes)
    }
    finally {
        $generator.Dispose()
    }

    return [Convert]::ToBase64String($bytes).TrimEnd('=').Replace('+', '-').Replace('/', '_')
}

$repoRoot = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$templatePath = Join-Path $repoRoot '.env.example'
$envPath = Join-Path $repoRoot '.env'

if (Test-Path -LiteralPath $envPath) {
    throw '.env already exists. Refusing to overwrite local secrets.'
}

$content = Get-Content -LiteralPath $templatePath -Raw
$replacements = @{
    'POSTGRES_PASSWORD' = New-Secret -ByteCount 24
    'POSTGRES_NON_ROOT_PASSWORD' = New-Secret -ByteCount 24
    'NEXUS_OPS_DB_PASSWORD' = New-Secret -ByteCount 24
    'N8N_ENCRYPTION_KEY' = New-Secret -ByteCount 32
    'ESPOCRM_DB_ROOT_PASSWORD' = New-Secret -ByteCount 24
    'ESPOCRM_DB_PASSWORD' = New-Secret -ByteCount 24
    'ESPOCRM_ADMIN_PASSWORD' = New-Secret -ByteCount 24
}

foreach ($name in $replacements.Keys) {
    $value = $replacements[$name]
    $content = [regex]::Replace($content, "(?m)^$name=.*$", "$name=$value")
}

$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$newFile = [IO.File]::Open($envPath, [IO.FileMode]::CreateNew)
$newFile.Dispose()
& (Join-Path $PSScriptRoot 'protect-local-environment.ps1')
[System.IO.File]::WriteAllText($envPath, $content, $utf8NoBom)

Write-Host "Created $envPath with fresh local secrets."
Write-Host 'Keep .env private and back up N8N_ENCRYPTION_KEY separately.'
