# Phase 2.3A — Local AI Infrastructure

## Scope

This phase deploys a private, GPU-backed Ollama service for later email
classification. Existing n8n workflows are unchanged, inactive, and unpublished.
ATLAS services are outside the NEXUS OPS Compose project and are not modified.

## Deployment

- Service: `ollama`
- Image: `ollama/ollama@sha256:a61a8fd395dbb931cc8cb1b5da7a2510746575c87113fdc45b647ee59ef7f808`
- Image tag resolved during verification: `0.12.6`, Linux/amd64
- GPU: Docker Compose `gpus: all`, NVIDIA CUDA runtime
- Network: private `nexus-ops_default` network only
- Host port: none; `11434/tcp` is intentionally not published
- Persistent volume: `nexus-ops-ollama-models` mounted at `/root/.ollama`
- Restart policy: `unless-stopped`
- Health check: `ollama list`

Runtime limits are intentionally conservative while classification is being
validated:

- `OLLAMA_NO_CLOUD=1`
- `OLLAMA_CONTEXT_LENGTH=4096`
- `OLLAMA_NUM_PARALLEL=1`
- `OLLAMA_MAX_LOADED_MODELS=1`
- `OLLAMA_MAX_QUEUE=4`

## Model initialization

Run the reproducible initializer from the repository root:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\init-ollama.ps1
```

The script starts only the NEXUS OPS Ollama service, waits for its health check,
pulls `qwen3:8b` into the named volume, and prints model metadata without
printing credentials. The POSIX equivalent is `scripts/init-ollama.sh`.

Classification requests must set `think: false` and `num_ctx: 4096`; this is a
request-level setting and is not a workflow change in this phase.

## Verification procedure

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\verify-ollama.ps1
```

The verifier calls Ollama from the n8n container, exercises JSON Schema output,
runs sales/support/billing smoke inputs, records cold and warm timings, samples
GPU memory before and after inference, and prints Compose health status.

## n8n integration decision

For the future workflow, use the native `Ollama Chat Model` node with an n8n
`ollamaApi` credential pointing to the private service name `ollama` and port
`11434`. A native credential is preferred for LangChain subnodes. For strict
JSON contracts, either use the native `Structured Output Parser` or an HTTP
Request node calling `http://ollama:11434/api/chat` with `format` set to a JSON
Schema. The HTTP Request path is the more explicit fallback for verifying the
raw structured response, but it is not being added to a workflow in Phase 2.3A.

No Ollama credential was created through an unsupported mechanism. Credential
creation remains a manual n8n action before workflow integration.

## Verification results

Verified on 2026-11-28 against the running NEXUS OPS Compose project:

- Model: `qwen3:8b`, 8.2B parameters, GGUF, Q4_K_M quantization, 5,225,388,164 bytes.
- Ollama model manifest digest: `sha256:500a1f067a9f782620b40bee6f7b0c89e17ae61f686b92c24933e4ca4b2b8b41`.
- Model layer digest: `sha256:a3de86cd1c132c822487ededd47a324c50491393e6565cd14bafa40d0b8e686f`.
- API connectivity from n8n: HTTP 200 from `http://ollama:11434/api/tags`.
- Structured output: JSON Schema-constrained response parsed successfully with `think: false` and `num_ctx: 4096`.
- Smoke tests: sales, support, and billing inputs returned the expected categories; each returned confidence `0.95`.
- Cold-start latency: 38,302 ms, including model load.
- Warm latency: 457 ms, 473 ms, and 556 ms; mean 495 ms.
- GPU memory: 2,790 MiB used before inference and 8,049 MiB after inference, a 5,259 MiB increase.
- Ollama process placement: `100% GPU`, context `4096`; Ollama logs reported all 37/37 layers offloaded to CUDA0.
- GPU detection: NVIDIA GeForce RTX 5070, CUDA compute `12.0`, 11.9 GiB total VRAM.
- Service health: n8n, PostgreSQL, and Ollama all healthy after verification.
- Restart persistence: after restarting only Ollama, `qwen3:8b` remained listed with the same digest and n8n connectivity returned HTTP 200.
- Post-restart inference: n8n received HTTP 200 and the constrained response `{"ok": true}`.

## Credential and integration decision

No Ollama credential was created through an unsupported mechanism. The native
n8n `Ollama Chat Model` node requires a manually created `ollamaApi` credential
with the private endpoint `http://ollama:11434`. That manual action remains
required before Phase 2.3B workflow integration.

An n8n HTTP Request node can call `http://ollama:11434/api/chat` without a
credential because the service is private to the Compose network. It is the more
explicit option when the workflow must pass an exact JSON Schema in the Ollama
`format` field and inspect the raw response. The native LangChain path remains
appropriate when using `Text Classifier` and `Structured Output Parser`.

## Limitations

- No classification workflow behavior is implemented here.
- The initial concurrency limit of one request is conservative and should be
  revisited only after representative throughput testing.
- Ollama model-level metadata and measured latency depend on the installed model
  manifest and current GPU load; the verification script records observed values
  without hard-coding performance claims.
- Thinking is disabled at request time for classification; the base model retains
  its normal thinking capability for other future callers.
