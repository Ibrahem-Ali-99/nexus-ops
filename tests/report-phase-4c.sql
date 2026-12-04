\pset tuples_only on
\pset format unaligned
\pset fieldsep '|'
SELECT 'migration_version', MAX(version) FROM nexus_ops.schema_migrations;
SELECT 'attachment_status', processing_status, COUNT(*)
  FROM nexus_ops.gmail_attachment_intake
 WHERE gmail_message_id LIKE 'phase-4c%'
 GROUP BY processing_status ORDER BY processing_status;
SELECT 'attachment_audit', event_type, COUNT(*)
  FROM nexus_ops.gmail_attachment_audit_events a
  JOIN nexus_ops.gmail_attachment_intake i USING (gmail_attachment_id)
 WHERE i.gmail_message_id LIKE 'phase-4c%'
 GROUP BY event_type ORDER BY event_type;
SELECT 'correlation', gmail_message_id, provider_attachment_id, processing_status,
       COALESCE(document_id::text, 'null'), LEFT(sha256, 12), correlation_id,
       COALESCE(last_error_code, 'null'), attempt_count
  FROM nexus_ops.gmail_attachment_intake
 WHERE gmail_message_id IN ('phase-4c-valid-r5', 'phase-4c-replay-r5')
 ORDER BY gmail_attachment_id;
SELECT 'invoice', i.invoice_id, i.invoice_number, i.supplier_name,
       i.validation_status, i.processing_status, d.document_id, LEFT(d.sha256, 12)
  FROM nexus_ops.invoices i
  JOIN nexus_ops.invoice_documents d USING (document_id)
 WHERE i.invoice_number = 'INV-4C-0001';
SELECT 'reconciliation', r.reconciliation_id, r.invoice_id, r.status,
       COALESCE(a.duplicate, FALSE), r.latency_ms
  FROM nexus_ops.invoice_reconciliation_results r
  JOIN nexus_ops.invoices i USING (invoice_id)
  LEFT JOIN LATERAL (
    SELECT duplicate FROM nexus_ops.invoice_reconciliation_attempts
     WHERE reconciliation_id = r.reconciliation_id
     ORDER BY reconciliation_attempt_id DESC LIMIT 1
  ) a ON TRUE
 WHERE i.invoice_number = 'INV-4C-0001'
 ORDER BY r.reconciliation_id DESC LIMIT 1;
SELECT 'invoice_attempt', a.attempt_id, a.status, a.latency_ms, COALESCE(a.error_code, 'null')
  FROM nexus_ops.invoice_processing_attempts a
  JOIN nexus_ops.invoice_documents d USING (document_id)
 WHERE d.sha256 = 'abaa1cd117c3066425da1e871a08e572ef5589e0f0f53d176df715ac6e303544'
 ORDER BY a.attempt_id DESC LIMIT 3;
