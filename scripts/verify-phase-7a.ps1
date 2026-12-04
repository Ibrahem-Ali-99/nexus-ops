[CmdletBinding()]
param([switch]$SkipBrowser, [switch]$SkipMigrationReproduction, [string]$Python = 'python')

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
Set-Location (Split-Path -Parent $PSScriptRoot)
$shell = (Get-Process -Id $PID).Path

function Resolve-PythonInterpreter([string]$Preferred) {
    $candidates = @($Preferred, (Join-Path $env:LOCALAPPDATA 'Python\bin\python.exe'), 'py', 'python3', 'python')
    foreach ($item in $candidates) {
        if ([string]::IsNullOrWhiteSpace($item)) { continue }
        try {
            $executable = & $item -c "import sys; assert sys.version_info >= (3, 11); print(sys.executable)"
            if ($LASTEXITCODE -eq 0 -and $executable -and $executable -notmatch 'WindowsApps') {
                return $executable.Trim()
            }
        } catch { }
    }
    throw 'A usable Python 3.11+ interpreter was not found. Pass -Python with the real executable path.'
}

$Python = Resolve-PythonInterpreter $Python

function Invoke-Checked([scriptblock]$Check, [string]$Label) {
    & $Check
    if ($LASTEXITCODE -ne 0) { throw "$Label failed." }
}
function Invoke-RollbackSql([string]$Name) {
    $sql = Get-Content -LiteralPath (Join-Path 'tests' $Name) -Raw
    if ($sql -notmatch '(?im)^ROLLBACK;' -or $sql -match '(?im)^COMMIT;') {
        throw "Refusing to run a non-rollback suite on the existing service: $Name."
    }
    $stderrPath = [IO.Path]::GetTempFileName()
    $previousError = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $null = $sql | docker compose exec -T postgres sh -lc 'psql -Xq -v ON_ERROR_STOP=1 -v VERBOSITY=sqlstate -U "$POSTGRES_USER" -d "$POSTGRES_DB" -f -' 2>$stderrPath
        $exitCode = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $previousError
    }
    if ($exitCode -ne 0) {
        $details = Get-Content -LiteralPath $stderrPath -Raw -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $stderrPath -Force -ErrorAction SilentlyContinue
        $codes = [regex]::Matches(($details), '\b(?:ERROR|FATAL):\s+([0-9A-Z]{5})\b')
        $safeCodes = @($codes | ForEach-Object { $_.Groups[1].Value }) -join ', '
        throw "$Name failed. SQLSTATE $safeCodes"
    }
    Remove-Item -LiteralPath $stderrPath -Force -ErrorAction SilentlyContinue
    Write-Output "PASS $Name"
}
function Invoke-DashboardPython([string]$Name) {
    Get-Content -LiteralPath (Join-Path 'tests' $Name) -Raw | docker compose --profile dashboard exec -T dashboard python -
    if ($LASTEXITCODE -ne 0) { throw "$Name failed." }
}

Write-Output 'Integrity, installation and Git scope'
Invoke-RollbackSql 'phase-7a-invariants.sql'
Invoke-Checked { & $Python scripts/audit-git-secrets.py --runtime } 'Git history and runtime secret scan'
if (!$SkipMigrationReproduction) {
    Invoke-Checked { & $shell -NoProfile -File scripts/verify-migration-reproducibility.ps1 -RunReleaseFixtures } 'Migration reproducibility and disposable legacy fixtures'
    Invoke-Checked { & $shell -NoProfile -File tests/phase-7a-migration-atomic.ps1 } 'Atomic migration ledger'
}

Write-Output 'SQL and adapter regressions'
$sqlSuites = @('phase-3c-5-telegram-reliability.sql',
    'phase-5b-3-crm-sync-regression.sql','phase-5c-1-support-regression.sql','phase-5c-2-support-case-regression.sql',
    'phase-5c-2-support-escalation-regression.sql','phase-5d-1-orchestration-regression.sql','phase-5d-4-gmail-lane-regression.sql',
    'phase-6c-1-invariants.sql','phase-6c-2-monitoring-regression.sql')
foreach ($suite in $sqlSuites) { Invoke-RollbackSql $suite }
Invoke-Checked { node --test tests/phase-5d-4-gmail-routing.test.cjs tests/phase-7a-adapters.test.cjs } 'Gmail and adapter tests'
Invoke-Checked { node tests/phase-3c-5-telegram-unit.mjs } 'Telegram unit suite'

Write-Output 'Dashboard authorization and release build'
foreach ($suite in @('phase-6a-dashboard-privileges.py','phase-6c-1-privileges.py','phase-6c-2-probes.py','phase-7a-security.py')) {
    Invoke-DashboardPython $suite
}
Invoke-Checked { npm run build --prefix dashboard } 'Frontend build'
Invoke-Checked { & $Python scripts/verify-workflow-parity.py } 'Native workflow parity'
& ./scripts/snapshot-monitor-workflows.ps1
foreach ($suite in @('phase-6a-dashboard-smoke.ps1','phase-6b-workspace-smoke.ps1','phase-6c-2-monitoring-smoke.ps1')) {
    & (Join-Path $PSScriptRoot "../tests/$suite")
    Start-Sleep -Milliseconds 2200
}
if (!$SkipBrowser) {
    $previous = $env:NEXUS_SCREENSHOTS
    try {
        $env:NEXUS_SCREENSHOTS = 'tmp/phase-7a-browser-workspace'
        Invoke-Checked { node tests/phase-6b-browser.mjs } 'Desktop and mobile workspace tests'
        Start-Sleep -Milliseconds 2200
        $env:NEXUS_SCREENSHOTS = 'tmp/phase-7a-browser-monitoring'
        Invoke-Checked { node tests/phase-6c-2-browser.mjs } 'Desktop and mobile monitoring tests'
    } finally {
        $env:NEXUS_SCREENSHOTS = $previous
    }
}
Invoke-RollbackSql 'phase-7a-invariants.sql'
Write-Output 'Phase 7A regression entry point passed.'
