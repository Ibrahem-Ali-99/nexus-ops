# Phase 9B — CPU Inference Feasibility

**Reference configuration:** NVIDIA GPU Ollama with `qwen3:8b` (digest `sha256:500a1f067a9f782620b40bee6f7b0c89e17ae61f686b92c24933e4ca4b2b8b41`)  
**Question:** Can the same model run CPU-only without application-level workflow changes?

## Method

- Same model weights (`qwen3:8b`); **no** smaller-model substitution; **no** paid APIs.
- Disposable one-off container `nexus-ops-9b-greenfield-ollama-cpu-probe` using greenfield model volume only (no GPU flags).
- Machine-readable: `eval/results/phase-9b-cpu-inference.json`.

## Measurements (2026-12-04)

| Metric | Result |
| --- | --- |
| First generate (`Reply with exactly OK.`) | **18.82 s** (exit 0; includes thinking preamble) |
| Warm generate (one-word classification) | **150.6 s** (exit 0) |
| Container memory during probe | **~5.8 GiB / 13.65 GiB** (~42%) |
| Practical for interactive business UX (`warm < 120 s`) | **No** (`practical: false`) |

## Conclusion

CPU-only Ollama can load and run `qwen3:8b` without Compose application changes, but warm latency (~2.5 minutes for a trivial classification with thinking enabled) is **not practical** for the documented interactive business workflows.

**Retain NVIDIA GPU as the supported reference inference configuration.**

Optional overlay file `compose.greenfield-9b.cpu.yaml` remains available for engineering experiments only; it is not a supported production/demo posture.

## Non-claims

- Does not claim CPU parity with GPU latency.
- Does not authorize silent model downsizing.
- Does not introduce cloud LLM APIs.
