# Phase 2.5C live Gmail integration test

Status: verified and completed on 2026-11-28. Gmail Ingestion was deactivated
after the controlled test. Downstream workflows remain published for later
controlled use.

## Scope and privacy

This record documents one controlled test message and its processing path. It
intentionally omits the sender address, recipient address, Gmail message ID,
raw headers, subject, body, attachments, and all message contents. The numeric
execution and database record identifiers below are operational evidence only.

## Execution evidence

| Stage | Workflow | Execution ID | Result | Start (UTC) | Stop (UTC) | Stage latency |
| --- | --- | ---: | --- | --- | --- | ---: |
| Gmail ingestion | NEXUS OPS \| Gmail Ingestion | 95 | success | 18:50:47.103 | 18:51:11.613 | 24.510 s |
| Intake and validation | NEXUS OPS \| Email Intake | 96 | success | 18:50:47.144 | 18:51:11.598 | 24.454 s |
| Classification | NEXUS OPS \| Email Classification | 97 | success | 18:50:47.238 | 18:51:11.426 | 24.188 s |
| Business routing | NEXUS OPS \| Business Router | 98 | success | 18:51:11.479 | 18:51:11.582 | 0.103 s |

The parent Gmail execution latency was 24.510 seconds. The measured delay from
the synthetic test message's receipt timestamp to Gmail execution start was
approximately 145.103 seconds (2 minutes 25.103 seconds).

## Validation and persistence evidence

- Intake validation: `status=valid`, `is_valid=true`, `error_count=0`.
- Incoming email record: `incoming_email_id=50`.
- Intake persistence event: `processing_event_id=122`.
- Classification result: `classification_result_id=24`.
- Classification persistence event: `processing_event_id=123`.
- Routing attempt: `routing_attempt_id=18`.
- Business action: `action_type=sales_lead`, `action_record_id=6`.
- Business-action persistence event: `processing_event_id=125`.
- All persistence statuses were accepted and the final business status was
  accepted. No review reason was recorded.

## Classification evidence

The local model classified the message as `sales` with `normal` priority and a
model-reported confidence of `0.95`. The model was `qwen3:8b`, prompt version
`phase-2.3b-v1`, and the model-reported latency was 24,089 ms. The confidence
is explicitly model-reported; it is not a calibrated probability.

## Operational conclusion

The complete controlled path succeeded: Gmail label-gated ingestion, intake
validation, durable persistence, local classification, business routing, and
sales-lead creation. Gmail Ingestion was then unpublished/deactivated; no Gmail
message was modified, sent, deleted, archived, or downloaded as part of this
test.
