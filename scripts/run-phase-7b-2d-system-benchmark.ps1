# Phase 7B.2D: isolated system performance, concurrency, and reliability.
# Does not open the live gate, retrieve Gmail, deliver Telegram, mutate EspoCRM, or change prompts.
[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
Set-Location (Split-Path -Parent $PSScriptRoot)

$python = Join-Path $env:LOCALAPPDATA 'Python\bin\python.exe'
if (-not (Test-Path -LiteralPath $python)) { $python = 'python' }
$expectedDigest = 'sha256:500a1f067a9f782620b40bee6f7b0c89e17ae61f686b92c24933e4ca4b2b8b41'
$expectedEmail = 'a37b2571f3bfe2d8bc4e978b0807d650f381e08ee352b8000c9438eadb4875bd'
$outDir = Join-Path (Get-Location) 'eval\results'
$rawDir = Join-Path $outDir 'raw'
New-Item -ItemType Directory -Force -Path $rawDir | Out-Null
$dataset = Join-Path (Get-Location) 'benchmarks\data\phase-2.3b-evaluation.jsonl'
$inferJs = Join-Path (Get-Location) 'eval\system_inference_benchmark.js'
$pdfJs = Join-Path (Get-Location) 'eval\system_pdfjs_probe.js'
$sqlFile = Join-Path (Get-Location) 'eval\system_sql_benchmark.sql'
$workloads = Join-Path (Get-Location) 'eval\configs\system-workloads-v1.json'
$dbAdmin = ((Get-Content -LiteralPath '.env') | Where-Object { $_ -match '^POSTGRES_USER=' } | Select-Object -First 1).Substring('POSTGRES_USER='.Length)
$disposable = "nexus_ops_7b2d_$(Get-Date -Format 'yyyyMMddHHmmss')_$PID"
if ($disposable -notmatch '^[a-z][a-z0-9_]{0,50}$') { throw "Unsafe disposable database name: $disposable" }

function Get-Sha256File([string]$Path) {
  return (& $python -c "import hashlib,pathlib,sys; print(hashlib.sha256(pathlib.Path(sys.argv[1]).read_bytes()).hexdigest())" $Path).Trim()
}
function Invoke-OpsSql([string]$Sql) {
  $output = $Sql | docker compose exec -T postgres sh -c 'psql -XqAt -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -f -'
  if ($LASTEXITCODE -ne 0) { throw "Operational PostgreSQL command failed." }
  return $output
}
function Invoke-AdminSql([string]$Database, [string]$Sql) {
  $output = docker compose exec -T postgres psql -XqAt -v ON_ERROR_STOP=1 -U $dbAdmin -d $Database -c $Sql
  if ($LASTEXITCODE -ne 0) { throw "Admin SQL failed on $Database" }
  return $output
}
function Get-VramUsed {
  $gpu = nvidia-smi --query-gpu=memory.used --format=csv,noheader,nounits 2>$null | Select-Object -First 1
  if (-not $gpu) { return 0 }
  return [int]$gpu.Trim()
}

if ((Get-Sha256File $dataset) -ne $expectedEmail) { throw 'Email evaluation dataset hash mismatch.' }
Write-Output "WORKLOADS_SHA256=$(Get-Sha256File $workloads)"

$invariants = Get-Content -LiteralPath 'tests\phase-7a-invariants.sql' -Raw
$null = $invariants | docker compose exec -T postgres sh -c 'psql -Xq -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -f -'
if ($LASTEXITCODE -ne 0) { throw 'Phase 7A invariants failed before the benchmark.' }

$pendingBefore = [int]([string](Invoke-OpsSql "SELECT count(*) FROM nexus_ops.sales_crm_sync_queue WHERE crm_sync_id<=64 AND sync_status='pending';")).Trim()
$invoicesBefore = [int]([string](Invoke-OpsSql 'SELECT count(*) FROM nexus_ops.invoices;')).Trim()
$outboxBefore = [int]([string](Invoke-OpsSql "SELECT count(*) FROM nexus_ops.notification_outbox WHERE status IN ('pending','claimed');")).Trim()

$tags = docker compose exec -T n8n node -e "fetch('http://ollama:11434/api/tags').then(r=>r.json()).then(j=>{const m=(j.models||[]).find(x=>x.name==='qwen3:8b'||(x.model||'').startsWith('qwen3:8b')); if(!m) throw new Error('missing'); process.stdout.write(String(m.digest||''));})"
$observedDigest = ([string]$tags).Trim()
if ($observedDigest -notlike 'sha256:*') { $observedDigest = "sha256:$observedDigest" }
if ($observedDigest -ne $expectedDigest) { throw "Ollama digest mismatch: $observedDigest" }

$healthLines = @(docker compose ps --format json)
$healthJson = '{"services":[' + ($healthLines -join ',') + ']}'
Set-Content -LiteralPath (Join-Path $outDir 'phase-7b-2d-health.json') -Value $healthJson -Encoding utf8

$samplePath = Join-Path $rawDir 'phase-7b-2d-resource-sample.csv'
$sampler = Start-Job -ScriptBlock {
  param($OutFile)
  'utc,gpu_util,vram_used_mib,vram_total_mib,cpu_pct' | Set-Content -LiteralPath $OutFile -Encoding ascii
  while ($true) {
    $gpu = (nvidia-smi --query-gpu=utilization.gpu,memory.used,memory.total --format=csv,noheader,nounits 2>$null | Select-Object -First 1)
    $cpu = 'NA'
    try {
      $load = Get-CimInstance Win32_Processor | Measure-Object -Property LoadPercentage -Average
      if ($null -ne $load.Average) { $cpu = [string]([int]$load.Average) }
    } catch {}
    $parts = @('NA', 'NA', 'NA')
    if ($gpu) { $parts = @($gpu.Split(',').ForEach({ $_.Trim() })) }
    Add-Content -LiteralPath $OutFile -Value ('{0},{1},{2},{3},{4}' -f ([datetime]::UtcNow.ToString('o')), $parts[0], $parts[1], $parts[2], $cpu) -Encoding ascii
    Start-Sleep -Seconds 2
  }
} -ArgumentList $samplePath

try {
  Write-Output "Creating disposable database $disposable"
  Invoke-AdminSql 'postgres' "CREATE DATABASE $disposable;" | Out-Null
  powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\apply-nexus-ops-migrations.ps1 -DatabaseName $disposable
  if ($LASTEXITCODE -ne 0) { throw 'Disposable migration failed.' }

  $sqlRaw = Join-Path $rawDir 'phase-7b-2d-sql.psql.txt'
  $sqlText = Get-Content -LiteralPath $sqlFile -Raw
  $sqlOut = $sqlText | docker compose exec -T -e "POSTGRES_DB=$disposable" postgres sh -c 'psql -Xq -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -f -'
  if ($LASTEXITCODE -ne 0) { throw 'Disposable SQL pipeline failed.' }
  Set-Content -LiteralPath $sqlRaw -Value ($sqlOut -join "`n") -Encoding utf8
  & $python eval\parse_psql_json.py $sqlRaw last (Join-Path $outDir 'phase-7b-2d-sql.json')
  if ($LASTEXITCODE -ne 0) { throw 'Unable to parse SQL JSON.' }

  $dupKey = "7b2d-conc-$PID"
  $dupSql = "SELECT processing_status FROM nexus_ops.persist_valid_email('phase7b2d_sql','$dupKey','conc@example.test','Concurrent','Same message',CURRENT_TIMESTAMP,false);"
  $dupBlock = {
    param($Dir, $Admin, $Db, $Sql)
    Set-Location $Dir
    docker compose exec -T postgres psql -XqAt -v ON_ERROR_STOP=1 -U $Admin -d $Db -c $Sql
  }
  $here = (Get-Location).Path
  $jobA = Start-Job -ScriptBlock $dupBlock -ArgumentList $here, $dbAdmin, $disposable, $dupSql
  $jobB = Start-Job -ScriptBlock $dupBlock -ArgumentList $here, $dbAdmin, $disposable, $dupSql
  $null = Wait-Job $jobA, $jobB
  $dupA = Receive-Job $jobA -ErrorAction SilentlyContinue
  $dupB = Receive-Job $jobB -ErrorAction SilentlyContinue
  Remove-Job $jobA, $jobB -Force
  $dupCount = ([string](Invoke-AdminSql $disposable "SELECT count(*) FROM nexus_ops.incoming_emails WHERE source='phase7b2d_sql' AND message_id='$dupKey';")).Trim()
  $dupJson = @{ ok = ($dupCount -eq '1'); count = $dupCount; a = ([string]$dupA).Trim(); b = ([string]$dupB).Trim(); note = 'Two concurrent persist_valid_email calls on the disposable database.' } | ConvertTo-Json -Compress
  Set-Content -LiteralPath (Join-Path $outDir 'phase-7b-2d-concurrent-dup.json') -Value $dupJson -Encoding utf8

  docker compose cp $dataset 'n8n:/tmp/phase-2.3b-evaluation.jsonl'
  docker compose cp $inferJs 'n8n:/tmp/system_inference_benchmark.js'
  docker compose cp $pdfJs 'n8n:/tmp/system_pdfjs_probe.js'

  function Invoke-Infer([string]$Name, [string]$Mode, [int]$C, [int]$N) {
    if ((Get-VramUsed) -ge 11000) { throw "Abort: VRAM $(Get-VramUsed) MiB exceeded 11000 before $Name." }
    $remote = "/tmp/$Name.json"
    docker compose exec -T n8n node /tmp/system_inference_benchmark.js /tmp/phase-2.3b-evaluation.jsonl $remote $Mode $C $N
    if ($LASTEXITCODE -ne 0) { throw "Inference $Name failed." }
    docker compose cp "n8n:$remote" (Join-Path $outDir "$Name.json")
  }

  Invoke-Infer 'phase-7b-2d-inf-email-c1' 'email_pool' 1 24
  Invoke-Infer 'phase-7b-2d-inf-email-c2' 'email_pool' 2 24
  Invoke-Infer 'phase-7b-2d-inf-email-c4' 'email_pool' 4 24
  Invoke-Infer 'phase-7b-2d-inf-email-c8' 'email_pool' 8 24
  Invoke-Infer 'phase-7b-2d-inf-email-burst-c8' 'email_burst' 8 8
  Invoke-Infer 'phase-7b-2d-inf-invoice-c1' 'invoice_pool' 1 4
  Invoke-Infer 'phase-7b-2d-inf-invoice-c2' 'invoice_pool' 2 4
  Invoke-Infer 'phase-7b-2d-inf-mixed-c2' 'mixed_pool' 2 8
  Invoke-Infer 'phase-7b-2d-inf-mixed-c4' 'mixed_pool' 4 8
  Invoke-Infer 'phase-7b-2d-inf-fault-ollama' 'fault_ollama_refused' 1 1
  Invoke-Infer 'phase-7b-2d-inf-fault-crm' 'fault_crm_timeout' 1 1

  docker compose exec -T n8n node /tmp/system_pdfjs_probe.js /opt/nexus-ops/test-fixtures/phase-4a/digital-invoice.pdf /tmp/phase-7b-2d-pdfjs.json
  docker compose cp 'n8n:/tmp/phase-7b-2d-pdfjs.json' (Join-Path $outDir 'phase-7b-2d-pdfjs.json')

  & $python eval\dashboard_benchmark.py (Join-Path $outDir 'phase-7b-2d-dashboard.json')
  if ($LASTEXITCODE -ne 0) { throw 'Dashboard benchmark failed.' }
}
finally {
  Stop-Job -Job $sampler -ErrorAction SilentlyContinue
  Receive-Job -Job $sampler -ErrorAction SilentlyContinue | Out-Null
  Remove-Job -Job $sampler -Force -ErrorAction SilentlyContinue
  try { Invoke-AdminSql 'postgres' "DROP DATABASE IF EXISTS $disposable WITH (FORCE);" | Out-Null } catch { Write-Warning $_.Exception.Message }
}

$pendingAfter = [int]([string](Invoke-OpsSql "SELECT count(*) FROM nexus_ops.sales_crm_sync_queue WHERE crm_sync_id<=64 AND sync_status='pending';")).Trim()
$invoicesAfter = [int]([string](Invoke-OpsSql 'SELECT count(*) FROM nexus_ops.invoices;')).Trim()
$outboxAfter = [int]([string](Invoke-OpsSql "SELECT count(*) FROM nexus_ops.notification_outbox WHERE status IN ('pending','claimed');")).Trim()
if ($pendingAfter -ne $pendingBefore) { throw 'Historical pending CRM queue changed.' }
if ($invoicesAfter -ne $invoicesBefore) { throw 'Operational invoice table changed.' }
if ($outboxAfter -ne $outboxBefore) { throw 'Operational notification outbox changed.' }

$null = $invariants | docker compose exec -T postgres sh -c 'psql -Xq -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -f -'
if ($LASTEXITCODE -ne 0) { throw 'Phase 7A invariants failed after the benchmark.' }

& $python eval\summarize_system_benchmark.py $outDir (Join-Path $outDir 'phase-7b-2d-summary.json') $samplePath $observedDigest
if ($LASTEXITCODE -ne 0) { throw 'Summarize failed.' }
Write-Output 'Phase 7B.2D system benchmark finished. Native n8n workflows were not executed. Disposable SQL database was dropped.'
