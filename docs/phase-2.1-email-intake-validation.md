# Phase 2.1 — Email Intake and Validation

## Scope

The existing `NEXUS OPS | Email Intake` workflow (`I724WXSqjLtgj8KI`) was updated in place. The workflow remains inactive and unpublished. No credentials, paid APIs, external services, or LLM integrations are used.

## Architecture

```text
Manual Trigger
  -> Generate Sample Email
  -> Normalize & Validate Email (Code, per item)
  -> Route Valid vs Invalid Email (IF)
       true  -> Format Valid Email Output
       false -> Format Invalid Email Output
```

Node groups and notes make the input/normalization stage and both output contracts visible on the canvas. The original Manual Trigger and synthetic generator were preserved.

## Node responsibilities

- `When clicking ‘Execute workflow’`: preserved Manual Trigger.
- `Generate Sample Email`: preserved synthetic raw email fixture.
- `Normalize & Validate Email`: trims text; normalizes sender addresses to lowercase and extracts an address from display-name form; canonicalizes valid timestamps to UTC ISO-8601; preserves optional empty subject/body values; validates required fields, sender format, timestamp format, attachment flag type, and text field types; emits explicit errors.
- `Route Valid vs Invalid Email`: native IF on `status === "valid"`; both outputs are wired.
- `Format Valid Email Output`: native Set node producing the accepted output contract.
- `Format Invalid Email Output`: native Set node producing the rejected output contract.
- `Phase 2.1 Notes` and `Output Contract`: sticky notes describing behavior and schema.

## Input schema

```json
{
  "message_id": "string",
  "sender": "string",
  "subject": "string, optional and may be empty",
  "body": "string, optional and may be empty",
  "received_at": "ISO-8601 timestamp string",
  "has_attachments": "boolean",
  "source": "string, optional"
}
```

`subject` and `body` may each be empty. The workflow rejects only when both are empty, because an email needs content in at least one of those fields.

## Output schema

Both branches return the same top-level shape:

```json
{
  "schema_version": "2.1",
  "result": "accepted | rejected",
  "route": "valid | invalid",
  "email": {
    "message_id": "string",
    "sender": "normalized lowercase email string",
    "subject": "trimmed string",
    "body": "trimmed string",
    "received_at": "UTC ISO-8601 string when valid, original trimmed string when invalid",
    "has_attachments": "boolean or null",
    "source": "string"
  },
  "validation": {
    "is_valid": "boolean",
    "error_count": "number",
    "errors": [
      {"code": "string", "field": "string", "description": "string"}
    ],
    "error_codes": ["string"]
  },
  "error_codes": ["string"]
}
```

Implemented validation codes include `MISSING_MESSAGE_ID`, `MISSING_SENDER`, `INVALID_SENDER_EMAIL`, `SUBJECT_TYPE`, `BODY_TYPE`, `EMPTY_EMAIL_CONTENT`, `MISSING_RECEIVED_AT`, `INVALID_TIMESTAMP`, `INVALID_ATTACHMENT_FLAG_TYPE`, and `SOURCE_TYPE`.

## Native MCP test results

Each case was run with the native `test_workflow` tool and verified by reading the native execution data from the terminal output node.

| Case | Expected | Observed | Result |
|---|---|---|---|
| Valid sales inquiry | accepted / valid / no errors | accepted / valid / no errors; sender lowercased and fields trimmed | PASS |
| Missing message ID | rejected / invalid / `MISSING_MESSAGE_ID` | rejected / invalid / `MISSING_MESSAGE_ID` with description | PASS |
| Invalid sender address | rejected / invalid / `INVALID_SENDER_EMAIL` | rejected / invalid / `INVALID_SENDER_EMAIL` with description | PASS |
| Invalid timestamp | rejected / invalid / `INVALID_TIMESTAMP` | rejected / invalid / `INVALID_TIMESTAMP` with description | PASS |
| Whitespace-only required field | rejected / invalid / `MISSING_MESSAGE_ID` | rejected / invalid / `MISSING_MESSAGE_ID` after trimming | PASS |
| Incorrect attachment flag type | rejected / invalid / `INVALID_ATTACHMENT_FLAG_TYPE` | rejected / invalid / `INVALID_ATTACHMENT_FLAG_TYPE` with description | PASS |
| Legitimate empty subject | accepted / valid / no errors | accepted / valid / empty subject preserved | PASS |

Native execution IDs were 3 through 9. All seven executions completed successfully and matched the expected business result; execution success alone was not used as the assertion.

## Files

- `workflows/nexus-ops-email-intake-phase-2.1.json`: sanitized, credential-free workflow definition captured from the native workflow read after the update.
- `docs/phase-2.1-email-intake-validation.md`: architecture, schemas, validation policy, and verified test results.

## Limitations and manual actions

- The sender check is intentionally pragmatic (`local@domain.tld` shape), not a full RFC mailbox parser.
- The workflow currently uses a deterministic synthetic fixture and Manual Trigger only; connecting a real email provider is outside Phase 2.1.
- The workflow is intentionally left inactive and unpublished. A later phase must explicitly review and publish/activate it before production use.
- No manual n8n action is required for Phase 2.1. The repository export is suitable for review/import, but credentials must be configured separately if future phases add integrations.
