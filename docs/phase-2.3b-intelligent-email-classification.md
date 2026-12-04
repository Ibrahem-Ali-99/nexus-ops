# Phase 2.3B — Intelligent Email Classification

## Scope

Phase 2.3B adds a reusable, inactive n8n classification subworkflow and integrates it into the existing inactive `NEXUS OPS | Email Intake` workflow. The implementation uses only the private Ollama service and the existing least-privilege PostgreSQL credential. No external APIs, paid services, credentials, or real email systems are used.

## Architecture

```text
Email Intake (manual trigger + synthetic generator)
  -> Normalize & Validate Email
  -> IF valid / invalid
     invalid -> Record Rejected Input -> rejected output
     valid -> Persist Valid Email
           -> Claim Email Classification (row lock + bounded attempts)
           -> IF claimed
              yes -> Execute Workflow: NEXUS OPS | Email Classification
                  -> explicit accepted / duplicate / review / retryable_failure / database_failure output
              no  -> explicit duplicate / pending / review / database_failure output
```

The reusable classifier is deliberately a fixed workflow, not an agent. Its main nodes are:

- `Receive Email For Classification` — explicit workflow-input contract.
- `Prepare Classification Request` — builds the untrusted-data prompt, strips recognized prompt-injection directives, and creates the Ollama JSON Schema request.
- `Classify With Local Ollama` — native HTTP Request to `http://ollama:11434/api/chat`; no credential or tools.
- `Validate Classification Response` — independent JSON, enum, length, confidence, and ambiguity checks.
- `Route Valid vs Review Classification` — separates valid results from review/retry states.
- `Persist Classification Result` / `Record Classification Failure` — parameterized PostgreSQL function calls using `NEXUS OPS PostgreSQL`.
- `Format Classification Outcome` / `Format Classification Review Outcome` — structured terminal outputs that never report success after a database failure.

The model receives qwen3:8b, digest `sha256:500a1f067a9f782620b40bee6f7b0c89e17ae61f686b92c24933e4ca4b2b8b41`, Q4_K_M quantization, `think:false`, `stream:false`, temperature `0`, and `num_ctx:4096`. HTTP timeout is 120 seconds to accommodate the measured cold start. HTTP retries are bounded to three attempts.

Model-reported confidence is stored as `model_reported_confidence` with `confidence_type = model_reported`. It is not a calibrated probability; `calibrated_probability` remains null until a calibration phase exists.

## Persistence

Migration `002_nexus_ops_phase_2_3b_classification.sql` adds:

- `nexus_ops.classification_results` — one idempotent result per incoming email, category/priority checks, bounded text, confidence checks, model digest, prompt version, latency, and timestamps.
- `nexus_ops.classification_attempts` — concurrency-safe attempt claims, attempt number, status, failure code/description, model metadata, latency, and timestamps.
- Classification processing-event types for success, duplicate, retryable failure, and review.
- `claim_email_classification(...)` — locks the incoming-email row, returns `claimed`, `in_progress`, `already_completed`, or `review`, and creates bounded retry attempts.
- `persist_classification_result(...)` — unique-result persistence with idempotent duplicate handling and audit events.
- `record_classification_failure(...)` — records retryable/review outcomes without storing email bodies in audit details.

The application role has zero direct table grants in `nexus_ops` and only executes the five approved functions. The PostgreSQL database remains private to the Docker network.

## Evaluation dataset and benchmark

`benchmarks/generate-phase-2.3b-dataset.ps1` deterministically generates 120 held-out rows: 20 each for sales, finance, support, operations, spam, and other. It includes multilingual/transliterated examples, empty subjects, long messages, ambiguous phrasing, and six prompt-injection cases. Prompt-development examples are separate in `phase-2.3b-prompt-development.jsonl`.

The benchmark uses the same held-out dataset for a keyword baseline and qwen3:8b. Results are saved in `benchmarks/results/phase-2.3b-benchmark.json`.

| Metric | Keyword baseline | qwen3:8b |
|---|---:|---:|
| Accuracy | 79.17% | 86.67% |
| Macro precision | 86.81% | 90.32% |
| Macro recall | 79.17% | 86.67% |
| Macro F1 | 80.56% | 85.08% |
| Structured-output validity | n/a | 100% (120/120) |

Per-category qwen3:8b performance (precision / recall / F1):

| Category | Precision | Recall | F1 |
|---|---:|---:|---:|
| sales | 95.24% | 100.00% | 97.56% |
| finance | 100.00% | 90.00% | 94.74% |
| support | 66.67% | 100.00% | 80.00% |
| operations | 80.00% | 100.00% | 88.89% |
| spam | 100.00% | 95.00% | 97.44% |
| other | 100.00% | 35.00% | 51.85% |

Confusion matrix (rows are actual, columns are predicted):

```text
               sales finance support operations spam other
sales             20      0       0         0    0     0
finance            0     18       2         0    0     0
support            0      0      20         0    0     0
operations         0      0       0        20    0     0
spam               1      0       0         0   19     0
other              0      0       8         5    0     7
```

Measured latency and throughput:

- Cold first request: 3,565 ms.
- Warm p50: 1,001.35 ms.
- Warm p95: 1,326.97 ms.
- Throughput: 0.947 emails/second in the sequential benchmark.
- Prompt-injection cases: 6/6 correct, 0 leaked instructions after deterministic sanitization.
- Held-out invalid structured responses: 0/120; review/retry behavior was separately verified with malformed and unavailable-service tests.

The held-out set was not used as a prompt-development set. The sanitizer is a general security control for embedded instruction-like text, and its audit flag is kept out of the model payload.

## Native integration tests

- Native parent execution 40: Phase 2.1 normalization remained valid; synthetic sales inquiry returned `accepted` and `classification_status: succeeded` with a persisted result.
- Native parent execution 32: replay of the same source/message ID returned `duplicate`, `already_completed`, and did not invoke classification again.
- Native subworkflow tests 33, 34, and 35: valid sales inquiry, legitimate empty subject, and prompt-injection email returned accepted persisted classifications.
- Concurrent database claim test: two simultaneous claims returned one `claimed` and one `in_progress`; no second attempt was created.
- Native subworkflow test 36: unavailable Ollama endpoint exhausted the bounded HTTP retry and returned `retryable_failure` with an audit event.
- Native subworkflow test 38: valid JSON without a chat message returned `review` with `MALFORMED_CLASSIFICATION_RESPONSE`.
- Native subworkflow test 39: simulated PostgreSQL write failure returned `database_failure`; no classification success was reported.
- Native parent regression tests 42 and 43: missing message ID returned `rejected` with `MISSING_MESSAGE_ID`; empty subject with a non-empty body remained valid and classified.
- Persistence test: a synthetic business row remained after an isolated PostgreSQL container restart; n8n, PostgreSQL, and Ollama were healthy afterward.

All synthetic business rows and their audit events were deleted after verification. Final counts for the test sources were zero.

## Files

- `database/migrations/002_nexus_ops_phase_2_3b_classification.sql`
- `scripts/apply-nexus-ops-migrations.ps1`
- `scripts/apply-nexus-ops-migrations.sh`
- `workflows/nexus-ops-email-classification-phase-2.3b.ts`
- `workflows/nexus-ops-email-classification-phase-2.3b.json`
- `workflows/nexus-ops-email-intake-phase-2.3b.json`
- `benchmarks/generate-phase-2.3b-dataset.ps1`
- `benchmarks/data/phase-2.3b-evaluation.jsonl`
- `benchmarks/data/phase-2.3b-prompt-development.jsonl`
- `benchmarks/phase-2.3b-benchmark.js`
- `benchmarks/results/phase-2.3b-benchmark.json`
- `scripts/run-phase-2.3b-benchmark.ps1`

## Limitations

- The held-out set is synthetic and does not establish production accuracy.
- The `other` category has materially lower recall than the other categories; it needs a broader, reviewed dataset before production use.
- Confidence is self-reported by the model and is not calibrated.
- The sanitizer covers recognized instruction-like directives; it is defense-in-depth, not a proof that all adversarial language is harmless.
- Review queues and human adjudication are not implemented yet.
- The classification workflow remains inactive and unpublished by design.
