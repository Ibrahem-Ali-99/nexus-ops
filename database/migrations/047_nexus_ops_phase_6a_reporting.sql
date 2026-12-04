\set ON_ERROR_STOP on

BEGIN;

DO $$
BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'nexus_dashboard') THEN
    CREATE ROLE nexus_dashboard NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOINHERIT NOREPLICATION NOBYPASSRLS;
  END IF;
END;
$$;
ALTER ROLE nexus_dashboard SET default_transaction_read_only = on;
ALTER ROLE nexus_dashboard SET statement_timeout = '5s';
ALTER ROLE nexus_dashboard SET search_path = pg_catalog;

CREATE SCHEMA nexus_reporting;
REVOKE ALL ON SCHEMA nexus_reporting FROM PUBLIC;

-- Keep classification logic internal. Unknown provenance stays explicit.
CREATE VIEW nexus_reporting.email_origin AS
SELECT e.email_id, e.received_at,
       CASE
         WHEN lower(e.sender) ~ '[.](test|invalid|example|localhost)$'
           OR lower(e.sender) ~ '@example[.](com|org|net)$'
           OR e.source IN ('phase3d-test','phase5a','phase5c1','phase5c1-intake','phase5c2-native','phase5d1-synthetic')
           THEN 'synthetic'
         WHEN e.source = 'gmail' AND e.email_id > p.email_floor THEN 'live'
         WHEN e.email_id <= p.email_floor THEN 'historical'
         ELSE 'unattributed'
       END AS origin
FROM nexus_ops.incoming_emails e CROSS JOIN nexus_ops.phase5d_orchestration_policy p;

CREATE VIEW nexus_reporting.invoice_origin AS
SELECT i.invoice_id, coalesce(link.origin, 'unattributed') AS origin
FROM nexus_ops.invoices i
LEFT JOIN LATERAL (
  SELECT e.origin
  FROM nexus_ops.gmail_attachment_intake a
  JOIN nexus_ops.incoming_emails m ON m.source = 'gmail' AND m.message_id = a.gmail_message_id
  JOIN nexus_reporting.email_origin e ON e.email_id = m.email_id
  WHERE a.document_id = i.document_id
  ORDER BY a.gmail_attachment_id LIMIT 1
) link ON true;

-- Each row is one approved fact. IDs are internal references and never provider IDs.
CREATE VIEW nexus_reporting.facts WITH (security_barrier = true) AS
SELECT 'email'::text AS metric, e.email_id AS record_id, e.received_at AS occurred_at,
       e.origin, 'received'::text AS status
FROM nexus_reporting.email_origin e
UNION ALL
SELECT 'classification', c.classification_result_id, c.classified_at, e.origin, c.category
FROM nexus_ops.classification_results c JOIN nexus_reporting.email_origin e ON e.email_id = c.incoming_email_id
UNION ALL
SELECT 'routing', r.routing_attempt_id, coalesce(r.completed_at, r.claimed_at, r.last_updated_at), e.origin, r.routing_status
FROM nexus_ops.business_routing_attempts r JOIN nexus_reporting.email_origin e ON e.email_id = r.incoming_email_id
UNION ALL
SELECT 'sales', i.inquiry_id, i.created_at, e.origin, coalesce(l.qualification_status, 'unqualified')
FROM nexus_ops.sales_lead_inquiries i JOIN nexus_reporting.email_origin e ON e.email_id = i.incoming_email_id
LEFT JOIN nexus_ops.sales_leads l USING (inquiry_id)
UNION ALL
SELECT 'invoices', i.invoice_id, i.created_at, p.origin, coalesce(r.status, 'not_reconciled')
FROM nexus_ops.invoices i JOIN nexus_reporting.invoice_origin p USING (invoice_id)
LEFT JOIN LATERAL (
  SELECT status FROM nexus_ops.invoice_reconciliation_results r WHERE r.invoice_id = i.invoice_id
  ORDER BY r.evaluated_at DESC, r.reconciliation_id DESC LIMIT 1
) r ON true
UNION ALL
SELECT 'approvals', a.approval_id, a.created_at, coalesce(e.origin, i.origin, 'unattributed'),
       CASE WHEN a.state = 'pending' AND a.expires_at <= CURRENT_TIMESTAMP THEN 'expired' ELSE a.state END
FROM nexus_ops.approval_requests a
LEFT JOIN LATERAL (
  SELECT r.incoming_email_id FROM nexus_ops.business_routing_attempts r WHERE r.approval_id = a.approval_id
  ORDER BY r.routing_attempt_id DESC LIMIT 1
) r ON true
LEFT JOIN nexus_reporting.email_origin e ON e.email_id = r.incoming_email_id
LEFT JOIN LATERAL (
  SELECT p.origin FROM nexus_ops.invoice_approval_links l JOIN nexus_reporting.invoice_origin p USING (invoice_id)
  WHERE l.approval_id = a.approval_id ORDER BY l.invoice_id LIMIT 1
) i ON true
UNION ALL
SELECT 'support', t.support_ticket_id, t.created_at, e.origin, t.ticket_status
FROM nexus_ops.support_tickets t JOIN nexus_reporting.email_origin e ON e.email_id = t.incoming_email_id
UNION ALL
SELECT 'support_priority', t.support_ticket_id, t.created_at, e.origin, coalesce(t.support_priority, t.priority)
FROM nexus_ops.support_tickets t JOIN nexus_reporting.email_origin e ON e.email_id = t.incoming_email_id
UNION ALL
SELECT 'crm', q.crm_sync_id, q.created_at,
       CASE WHEN q.crm_sync_id <= p.crm_floor THEN 'historical' ELSE coalesce(e.origin, 'unattributed') END,
       q.sync_status
FROM nexus_ops.sales_crm_sync_queue q CROSS JOIN nexus_ops.phase5d_orchestration_policy p
LEFT JOIN LATERAL (
  SELECT i.incoming_email_id
  FROM nexus_ops.phase5d_sales_members m JOIN nexus_ops.sales_lead_inquiries i USING (inquiry_id)
  WHERE m.queue_key = q.idempotency_key ORDER BY i.inquiry_id LIMIT 1
) i ON true
LEFT JOIN nexus_ops.support_tickets t ON q.entity_type = 'support_ticket' AND t.support_ticket_id = q.entity_id
LEFT JOIN nexus_reporting.email_origin e ON e.email_id = coalesce(t.incoming_email_id, i.incoming_email_id)
UNION ALL
SELECT 'notifications', n.notification_id, n.created_at, coalesce(e.origin, 'unattributed'), n.status
FROM nexus_ops.notification_outbox n
LEFT JOIN nexus_ops.sales_lead_inquiries i ON n.event_id = 'phase5d-sales:' || i.inquiry_id
LEFT JOIN nexus_ops.support_events s ON n.event_id = 'support-event:' || s.support_event_id
    AND n.payload->>'support_ticket_id' = s.support_ticket_id::text
LEFT JOIN nexus_ops.support_tickets t ON t.support_ticket_id = s.support_ticket_id
LEFT JOIN nexus_ops.processing_events p ON n.event_id = p.event_id::text
LEFT JOIN nexus_reporting.email_origin e ON e.email_id = coalesce(i.incoming_email_id, t.incoming_email_id, p.incoming_email_id);

CREATE VIEW nexus_reporting.support_deadlines WITH (security_barrier = true) AS
SELECT t.support_ticket_id AS record_id, e.origin, t.created_at AS occurred_at,
       coalesce(t.support_priority, t.priority) AS priority,
       t.ticket_status AS status, d.milestone, d.due_at,
       d.due_at < CURRENT_TIMESTAMP AS overdue
FROM nexus_ops.support_tickets t JOIN nexus_reporting.email_origin e ON e.email_id = t.incoming_email_id
CROSS JOIN LATERAL (
  VALUES ('first_response', t.first_response_due_at, t.first_responded_at),
         ('resolution', t.resolution_due_at, t.resolved_at)
) d(milestone, due_at, completed_at)
WHERE t.ticket_status IN ('open', 'in_progress') AND d.completed_at IS NULL AND d.due_at IS NOT NULL;

GRANT USAGE ON SCHEMA nexus_reporting TO nexus_dashboard;
GRANT SELECT ON nexus_reporting.facts, nexus_reporting.support_deadlines TO nexus_dashboard;

COMMIT;
