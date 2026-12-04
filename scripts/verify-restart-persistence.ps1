[CmdletBinding()]
param([switch]$ProbeOutages)

$ErrorActionPreference = 'Stop'
Set-Location (Split-Path -Parent $PSScriptRoot)
$services = @('postgres','n8n','ollama','dashboard','espocrm-db','espocrm','espocrm-daemon')
$compose = @('compose','--profile','dashboard','--profile','crm')

function Invoke-ReleaseSql([string]$Sql) {
    $result = $Sql | docker @compose exec -T postgres sh -ec 'psql -XAtq -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -f -'
    if ($LASTEXITCODE -ne 0) { throw 'A read-only release database check failed.' }
    $result
}

function Wait-Health([string[]]$Expected) {
    $deadline = [DateTime]::UtcNow.AddSeconds(100)
    do {
        $json = docker @compose ps --format json
        if ($LASTEXITCODE -eq 0) {
            $rows = @($json | ForEach-Object { $_ | ConvertFrom-Json })
            if (@($rows | Where-Object { $_.Service -in $Expected -and $_.Health -eq 'healthy' }).Count -eq $Expected.Count) { return }
        }
        Start-Sleep -Seconds 2
    } while ([DateTime]::UtcNow -lt $deadline)
    throw 'A NEXUS OPS service did not become healthy within the check window.'
}

function Get-PersistenceSignature {
    $postgres = Invoke-ReleaseSql @'
SELECT jsonb_build_object(
  'emails',(SELECT count(*) FROM nexus_ops.incoming_emails),
  'ticket',(SELECT count(*) FROM nexus_ops.support_tickets WHERE support_ticket_id=42),
  'sales',(SELECT count(*) FROM nexus_ops.sales_lead_inquiries WHERE inquiry_id=50),
  'mappings',(SELECT count(*) FROM nexus_ops.sales_crm_entity_mappings),
  'notifications',(SELECT count(*) FROM nexus_ops.notification_outbox WHERE sent_at IS NOT NULL),
  'polling',(SELECT max(next_update_offset) FROM nexus_ops.telegram_polling_state),
  'workflow_history',(SELECT count(*) FROM public.workflow_history),
  'stale',(SELECT jsonb_agg(jsonb_build_array(id,status,"createdAt","stoppedAt") ORDER BY id)
           FROM public.execution_entity WHERE id IN(1776,1777)),
  'ledger',(SELECT count(*) FROM nexus_ops.schema_migrations)
);
'@
    $models = docker @compose exec -T ollama ollama list
    if ($LASTEXITCODE -ne 0) { throw 'Ollama did not provide its local model inventory.' }
    $modelIds = @($models | Select-Object -Skip 1 | ForEach-Object { ($_ -split '\s+')[0..1] -join ':' })
    $previousError = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    $crm = 'SELECT COUNT(*) FROM information_schema.tables WHERE table_schema = DATABASE();' |
        docker @compose exec -T espocrm-db sh -ec 'MYSQL_PWD="$MARIADB_ROOT_PASSWORD" mariadb -N -uroot "$MARIADB_DATABASE"'
    $crmExit = $LASTEXITCODE
    $ErrorActionPreference = $previousError
    if ($crmExit -ne 0 -or [int]($crm | Select-Object -Last 1) -lt 1) { throw 'CRM table evidence unavailable.' }
    return @{ postgres = ($postgres -join ''); models = ($modelIds -join ','); crm_tables = ($crm -join '') } | ConvertTo-Json -Compress
}

$guard = Get-Content -LiteralPath 'tests/phase-7a-invariants.sql' -Raw
Invoke-ReleaseSql $guard | Out-Null
$running = Invoke-ReleaseSql @'
SELECT count(*) FROM public.execution_entity
WHERE status IN ('new','running','waiting') AND "stoppedAt" IS NULL AND id NOT IN (1776,1777);
'@
if ($running -ne '0') { throw 'A current n8n execution is in flight.' }
$before = Get-PersistenceSignature
$timer = [Diagnostics.Stopwatch]::StartNew()
docker @compose restart --timeout 14 @services
if ($LASTEXITCODE -ne 0) { throw 'The Compose restart did not complete.' }
Wait-Health $services
$timer.Stop()
Invoke-ReleaseSql $guard | Out-Null
if ((Get-PersistenceSignature) -cne $before) { throw 'Persisted NEXUS OPS state changed after restarting.' }
Write-Output "Seven services healthy after restart in $([Math]::Round($timer.Elapsed.TotalSeconds,2)) seconds. Data signature unchanged."

if ($ProbeOutages) {
    foreach ($target in @(
        @{service='ollama'; url='http://ollama:11434/api/tags'; status='healthy'; codes='(200,)'},
        @{service='espocrm'; url='http://espocrm/api/v1/App/user'; status='reachable'; codes='(200,401,403)'}
    )) {
        $timer.Restart()
        try {
            docker @compose stop --timeout 10 $target.service
            if ($LASTEXITCODE -ne 0) { throw 'A controlled outage could not be established.' }
            $probe = "from server import http_probe; assert http_probe('$($target.url)', $($target.codes), '$($target.status)') == 'unavailable'"
            docker @compose exec -T dashboard python -c $probe
            if ($LASTEXITCODE -ne 0) { throw "Unavailable state was not observed for $($target.service)." }
        } finally {
            docker @compose start $target.service
            if ($LASTEXITCODE -ne 0) { throw "Could not start $($target.service) after the controlled outage." }
            Wait-Health @($target.service)
        }
        $timer.Stop()
        $probe = "from server import http_probe; assert http_probe('$($target.url)', $($target.codes), '$($target.status)') == '$($target.status)'"
        docker @compose exec -T dashboard python -c $probe
        if ($LASTEXITCODE -ne 0) { throw "The dashboard did not observe recovery for $($target.service)." }
        Write-Output "$($target.service) unavailable and recovered over the real local endpoint in $([Math]::Round($timer.Elapsed.TotalSeconds,2)) seconds."
    }
}
Wait-Health $services
Invoke-ReleaseSql $guard | Out-Null
if ((Get-PersistenceSignature) -cne $before) { throw 'Persisted NEXUS OPS state changed during outage verification.' }
