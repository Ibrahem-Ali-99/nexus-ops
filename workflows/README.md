# Workflow exports

Versioned n8n workflow exports for NEXUS OPS.

## Clean public releases

Public release packages replace exports that previously contained personal mailbox metadata with sanitized equivalents (`operator@example.com` placeholders). Import these sanitized JSON files into n8n; do not mix unsanitized private-archive exports into a public mirror.

## Operational private repository

The private engineering repository may retain historical exports used by the recovered installation. Do not silently overwrite operational n8n state with sanitized packaging copies unless a reviewed migration is planned.

## Verification

```powershell
py -3 scripts/verify-workflow-parity.py
```

Target: **23/23** parity for the tracked active/inactive set after import on a configured instance.
