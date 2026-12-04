\set ON_ERROR_STOP on
BEGIN;

ALTER VIEW nexus_reporting.monitor_latency RENAME TO monitor_stage_latency;
REVOKE SELECT ON nexus_reporting.monitor_stage_latency FROM nexus_dashboard;

CREATE VIEW nexus_reporting.monitor_latency WITH (security_barrier=true) AS
WITH delivery AS (
  SELECT n.notification_id,l.trace,e.email_id,e.created_at,e.received_at,n.sent_at,n.attempt_count,o.origin
  FROM nexus_ops.notification_outbox n
  JOIN nexus_reporting.monitor_links l ON l.resource='notification' AND l.record_id=n.notification_id
  JOIN nexus_ops.incoming_emails e ON l.trace='email:'||e.email_id
  JOIN nexus_reporting.email_origin o USING(email_id)
  WHERE n.status='sent' AND n.sent_at>=e.created_at AND e.source='gmail'
    AND (n.event_id LIKE 'phase5d-sales:%' OR n.event_id LIKE 'support-event:%')
    AND n.payload->>'crm_reference' IS NOT NULL
)
SELECT metric,origin,occurred_at,ms FROM nexus_reporting.monitor_stage_latency
WHERE ms>0 OR metric NOT IN ('classification_inference','sales_inference','support_inference','invoice_extraction','crm_attempt')
UNION ALL
SELECT 'receipt_to_delivery_elapsed',d.origin,d.sent_at,extract(epoch FROM d.sent_at-d.received_at)*1000
FROM delivery d WHERE d.sent_at>=d.received_at
UNION ALL
SELECT 'intake_to_first_pass_delivery',d.origin,d.sent_at,extract(epoch FROM d.sent_at-d.created_at)*1000
FROM delivery d
JOIN nexus_ops.business_routing_attempts r ON r.incoming_email_id=d.email_id
JOIN nexus_ops.classification_attempts c ON c.incoming_email_id=d.email_id AND c.processing_status='succeeded'
WHERE d.attempt_count=1 AND r.routing_status='succeeded' AND r.attempt_number=1 AND c.attempt_number=1
  AND EXISTS (SELECT FROM nexus_reporting.monitor_links l JOIN nexus_ops.sales_crm_sync_queue q
      ON l.resource='crm' AND q.crm_sync_id=l.record_id WHERE l.trace=d.trace AND q.sync_status='succeeded' AND q.updated_at<=d.sent_at)
  AND NOT EXISTS (SELECT FROM nexus_reporting.monitor_links l JOIN nexus_ops.sales_crm_sync_attempts a
      ON l.resource='crm' AND a.crm_sync_id=l.record_id
      WHERE l.trace=d.trace AND a.occurred_at>=d.created_at AND a.occurred_at<=d.sent_at
        AND (a.attempt_number>1 OR a.outcome<>'succeeded'));

GRANT SELECT ON nexus_reporting.monitor_latency TO nexus_dashboard;
COMMIT;
