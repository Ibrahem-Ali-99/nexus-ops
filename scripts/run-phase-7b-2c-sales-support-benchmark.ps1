# Phase 7B.2C: isolated sales and support intelligence evaluation.
# Does not open the live gate, call Gmail/Telegram, mutate EspoCRM, or change prompts.
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
Set-Location (Split-Path -Parent $PSScriptRoot)

$python = Join-Path $env:LOCALAPPDATA 'Python\bin\python.exe'
if (-not (Test-Path -LiteralPath $python)) { $python = 'python' }
$sales = Join-Path (Get-Location) 'eval\datasets\sales-extraction-v2.jsonl'
$support = Join-Path (Get-Location) 'eval\datasets\support-ticket-v2.jsonl'
$runner = Join-Path (Get-Location) 'eval\sales_support_benchmark.js'
$crmSql = Join-Path (Get-Location) 'eval\sales_support_crm_rollback.sql'
$expectedSales = '80b8259598b2023d775d2f0e19b6648beac999e71d5f09f0901f3039fd17f559'
$expectedSupport = '6b381b67a4eaf1cb7f12d9aedcecf8fbfb62260df68767afdafd02c940410066'
$expectedDigest = 'sha256:500a1f067a9f782620b40bee6f7b0c89e17ae61f686b92c24933e4ca4b2b8b41'
$outDir = Join-Path (Get-Location) 'eval\results'
$rawDir = Join-Path $outDir 'raw'
New-Item -ItemType Directory -Force -Path $rawDir | Out-Null

function Get-Sha256File([string]$Path) {
  return (& $python -c "import hashlib,pathlib,sys; print(hashlib.sha256(pathlib.Path(sys.argv[1]).read_bytes()).hexdigest())" $Path).Trim()
}

function Invoke-PostgresSql([string]$Sql) {
  $output = $Sql | docker compose exec -T postgres sh -c 'psql -XqAt -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -f -'
  if ($LASTEXITCODE -ne 0) { throw "PostgreSQL command failed: $Sql" }
  return $output
}

$salesHash = Get-Sha256File $sales
$supportHash = Get-Sha256File $support
if ($salesHash -ne $expectedSales) { throw "Sales dataset hash mismatch: $salesHash" }
if ($supportHash -ne $expectedSupport) { throw "Support dataset hash mismatch: $supportHash" }

$tags = docker compose exec -T n8n node -e "fetch('http://ollama:11434/api/tags').then(r=>r.json()).then(j=>{const m=(j.models||[]).find(x=>x.name==='qwen3:8b'||x.name==='qwen3:8b:latest'||(x.model||'').startsWith('qwen3:8b')); if(!m) throw new Error('qwen3:8b missing'); process.stdout.write(String(m.digest||''));})"
if ($LASTEXITCODE -ne 0) { throw 'Unable to read Ollama model tags from n8n.' }
$observedDigest = ([string]$tags).Trim()
if ($observedDigest -notlike 'sha256:*') { $observedDigest = "sha256:$observedDigest" }
if ($observedDigest -ne $expectedDigest) { throw "Ollama digest mismatch: $observedDigest" }

$invoicesBefore = [int]([string](Invoke-PostgresSql 'SELECT count(*) FROM nexus_ops.invoices;')).Trim()
$outboxBefore = [int]([string](Invoke-PostgresSql "SELECT count(*) FROM nexus_ops.notification_outbox WHERE status IN ('pending','claimed');")).Trim()
$pendingBefore = [int]([string](Invoke-PostgresSql "SELECT count(*) FROM nexus_ops.sales_crm_sync_queue WHERE crm_sync_id<=64 AND sync_status='pending';")).Trim()

$previous = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
docker compose exec -T ollama ollama stop qwen3:8b 2>$null | Out-Null
$ErrorActionPreference = $previous

$samplePath = Join-Path $rawDir 'phase-7b-2c-resource-sample.csv'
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
    $line = '{0},{1},{2},{3},{4}' -f ([datetime]::UtcNow.ToString('o')), $parts[0], $parts[1], $parts[2], $cpu
    Add-Content -LiteralPath $OutFile -Value $line -Encoding ascii
    Start-Sleep -Seconds 2
  }
} -ArgumentList $samplePath

try {
  docker compose cp $sales 'n8n:/tmp/sales-extraction-v2.jsonl'
  docker compose cp $support 'n8n:/tmp/support-ticket-v2.jsonl'
  docker compose cp $runner 'n8n:/tmp/sales_support_benchmark.js'
  docker compose exec -T -e OLLAMA_DIGEST=$expectedDigest n8n node /tmp/sales_support_benchmark.js /tmp/sales-extraction-v2.jsonl /tmp/support-ticket-v2.jsonl /tmp/phase-7b-2c-cold.json cold
  if ($LASTEXITCODE -ne 0) { throw 'Cold-start sales extraction failed.' }
  docker compose exec -T -e OLLAMA_DIGEST=$expectedDigest n8n node /tmp/sales_support_benchmark.js /tmp/sales-extraction-v2.jsonl /tmp/support-ticket-v2.jsonl /tmp/phase-7b-2c-cases.json full
  if ($LASTEXITCODE -ne 0) { throw 'Full sales/support benchmark failed.' }
} finally {
  Stop-Job -Job $sampler -ErrorAction SilentlyContinue
  Receive-Job -Job $sampler -ErrorAction SilentlyContinue | Out-Null
  Remove-Job -Job $sampler -Force -ErrorAction SilentlyContinue
}

docker compose cp 'n8n:/tmp/phase-7b-2c-cold.json' (Join-Path $outDir 'phase-7b-2c-cold.json')
docker compose cp 'n8n:/tmp/phase-7b-2c-cases.json' (Join-Path $outDir 'phase-7b-2c-cases.json')

$crmOut = Join-Path $outDir 'phase-7b-2c-crm.json'
$crmRawPath = Join-Path $rawDir 'phase-7b-2c-crm.psql.txt'
$crmText = Get-Content -LiteralPath $crmSql -Raw
$crmJson = $crmText | docker compose exec -T postgres sh -c 'psql -Xq -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -f -'
if ($LASTEXITCODE -ne 0) { throw 'Isolated CRM/SLA rollback benchmark failed.' }
Set-Content -LiteralPath $crmRawPath -Value ($crmJson -join "`n") -Encoding ascii
& $python (Join-Path (Get-Location) 'eval\parse_psql_json.py') $crmRawPath last $crmOut
if ($LASTEXITCODE -ne 0) { throw 'Unable to parse CRM JSON.' }

$invoicesAfter = [int]([string](Invoke-PostgresSql 'SELECT count(*) FROM nexus_ops.invoices;')).Trim()
$outboxAfter = [int]([string](Invoke-PostgresSql "SELECT count(*) FROM nexus_ops.notification_outbox WHERE status IN ('pending','claimed');")).Trim()
$pendingAfter = [int]([string](Invoke-PostgresSql "SELECT count(*) FROM nexus_ops.sales_crm_sync_queue WHERE crm_sync_id<=64 AND sync_status='pending';")).Trim()
if ($invoicesAfter -ne $invoicesBefore) { throw "Invoice table changed: $invoicesBefore -> $invoicesAfter" }
if ($outboxAfter -ne $outboxBefore) { throw "Notification outbox pending/claimed changed: $outboxBefore -> $outboxAfter" }
if ($pendingAfter -ne $pendingBefore) { throw "Historical pending CRM queue changed: $pendingBefore -> $pendingAfter" }

& $python (Join-Path (Get-Location) 'eval\summarize_sales_support_benchmark.py') `
  (Join-Path $outDir 'phase-7b-2c-cases.json') `
  $crmOut `
  (Join-Path $outDir 'phase-7b-2c-summary.json') `
  (Join-Path $outDir 'phase-7b-2c-cold.json') `
  $samplePath `
  $observedDigest
if ($LASTEXITCODE -ne 0) { throw 'Summarize failed.' }

$invariants = Get-Content -LiteralPath (Join-Path (Get-Location) 'tests\phase-7a-invariants.sql') -Raw
$null = $invariants | docker compose exec -T postgres sh -c 'psql -Xq -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -f -'
if ($LASTEXITCODE -ne 0) { throw 'Phase 7A security invariants failed after the benchmark.' }

Write-Output 'Phase 7B.2C sales/support benchmark finished. Direct processing only; n8n workflows, Gmail, Telegram, and EspoCRM were not executed.'
