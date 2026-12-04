\set ON_ERROR_STOP on

BEGIN;

-- Explicit invoice fixtures can predate normalized intake and still have
-- verifiable synthetic provenance. Leave other unlinked documents unattributed.
CREATE OR REPLACE VIEW nexus_reporting.invoice_origin AS
SELECT i.invoice_id, coalesce(link.origin, 'unattributed') AS origin
FROM nexus_ops.invoices i
JOIN nexus_ops.invoice_documents d USING (document_id)
LEFT JOIN LATERAL (
  SELECT CASE
           WHEN d.source ~ '^phase-4b-test(-v[0-9]+)?$' THEN 'synthetic'
           WHEN a.gmail_message_id ~ '^phase-?[45][a-z0-9]*-' THEN 'synthetic'
           ELSE e.origin
         END AS origin
  FROM (SELECT 1) AS document
  LEFT JOIN nexus_ops.gmail_attachment_intake a ON a.document_id = i.document_id
  LEFT JOIN nexus_ops.incoming_emails m ON m.source = 'gmail' AND m.message_id = a.gmail_message_id
  LEFT JOIN nexus_reporting.email_origin e ON e.email_id = m.email_id
  ORDER BY (e.origin IS NULL) ASC, a.gmail_attachment_id LIMIT 1
) link ON true;

COMMIT;
