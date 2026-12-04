$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$repoRoot = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
Set-Location -LiteralPath $repoRoot

$nodeScript = @'
const { performance } = require('node:perf_hooks');

const schema = {
  type: 'object',
  properties: {
    category: { type: 'string', enum: ['sales', 'support', 'billing', 'other'] },
    confidence: { type: 'number', minimum: 0, maximum: 1 }
  },
  required: ['category', 'confidence'],
  additionalProperties: false
};

const cases = [
  ['sales', 'We need a quote for 200 licenses and would like a product demonstration.'],
  ['support', 'Our account cannot sign in after the password reset. Please help.'],
  ['billing', 'Our invoice contains a duplicate charge for last month.']
];

async function callOllama(prompt) {
  const started = performance.now();
  const response = await fetch('http://ollama:11434/api/chat', {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({
      model: 'qwen3:8b',
      stream: false,
      think: false,
      format: schema,
      messages: [
        { role: 'system', content: 'Classify the email into exactly one category: sales, support, billing, or other. Return only the JSON object.' },
        { role: 'user', content: prompt }
      ],
      options: { num_ctx: 4096, temperature: 0 }
    })
  });
  const body = await response.json();
  if (!response.ok) throw new Error(JSON.stringify(body));
  const parsed = JSON.parse(body.message.content);
  if (!['sales', 'support', 'billing', 'other'].includes(parsed.category)) throw new Error('invalid category');
  if (typeof parsed.confidence !== 'number' || parsed.confidence < 0 || parsed.confidence > 1) throw new Error('invalid confidence');
  return { elapsedMs: Math.round(performance.now() - started), parsed };
}

(async () => {
  const tagsResponse = await fetch('http://ollama:11434/api/tags');
  const tags = await tagsResponse.json();
  if (!tagsResponse.ok) throw new Error('API connectivity failed');
  const cold = await callOllama('Return the classification for this email: ' + cases[0][1]);
  const warm = [];
  for (const [, text] of cases) warm.push(await callOllama(text));
  console.log(JSON.stringify({
    api: 'ok',
    models: (tags.models || []).map(model => ({ name: model.name, digest: model.digest, size: model.size })),
    structuredOutput: 'ok',
    cold,
    warm
  }));
})().catch(error => { console.error(error.stack || error); process.exit(1); });
'@

Write-Host 'GPU memory before inference:'
nvidia-smi --query-gpu=name,memory.used,memory.free --format=csv,noheader,nounits

Write-Host 'Running API connectivity and structured-output smoke tests from n8n...'
docker compose exec -T n8n node -e $nodeScript
if ($LASTEXITCODE -ne 0) { throw 'Ollama verification from the n8n container failed.' }

Write-Host 'GPU memory after inference:'
nvidia-smi --query-gpu=name,memory.used,memory.free --format=csv,noheader,nounits

Write-Host 'Container health:'
docker compose ps
