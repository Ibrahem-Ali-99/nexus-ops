\set ON_ERROR_STOP on
BEGIN;

-- Provider identifiers are used only for exact joins and never exposed to the reporting role.
CREATE VIEW nexus_reporting.monitor_gmail AS
WITH receipts AS (
  SELECT gmail_message_id, min(retrieval_event_id) AS event_id, min(occurred_at) AS event_at
  FROM nexus_ops.gmail_attachment_retrieval_events GROUP BY gmail_message_id
), attachments AS (
  SELECT gmail_message_id, min(gmail_attachment_id) AS attachment_id, min(first_seen_at) AS first_seen
  FROM nexus_ops.gmail_attachment_intake GROUP BY gmail_message_id
)
SELECT gmail_message_id, e.email_id, coalesce('email:'||e.email_id, 'gmail:'||r.event_id,
         'attachment:'||a.attachment_id) AS trace,
       coalesce(o.origin, CASE WHEN gmail_message_id ~ '^phase-?[45][a-z0-9]*-' THEN 'synthetic' END, 'unattributed') AS origin,
       least(e.created_at,r.event_at,a.first_seen) AS occurred_at
FROM receipts r FULL JOIN attachments a USING(gmail_message_id)
LEFT JOIN nexus_ops.incoming_emails e ON e.source='gmail' AND e.message_id=gmail_message_id
LEFT JOIN nexus_reporting.email_origin o USING(email_id);

CREATE VIEW nexus_reporting.monitor_documents AS
SELECT d.document_id, d.created_at,
       CASE WHEN count(DISTINCT g.trace)=1 THEN min(g.trace) ELSE 'document:'||d.document_id END AS trace,
       CASE WHEN count(DISTINCT g.origin)=1 THEN min(g.origin)
            WHEN d.source ~ '^phase-4b-test(-v[0-9]+)?$' THEN 'synthetic' ELSE 'unattributed' END AS origin,
       CASE count(DISTINCT g.trace) WHEN 0 THEN 'unlinked' WHEN 1 THEN 'linked' ELSE 'ambiguous' END AS association
FROM nexus_ops.invoice_documents d LEFT JOIN nexus_ops.gmail_attachment_intake a USING(document_id)
LEFT JOIN nexus_reporting.monitor_gmail g USING(gmail_message_id)
GROUP BY d.document_id;

CREATE VIEW nexus_reporting.monitor_links AS
SELECT 'email:'||email_id AS trace,'email'::text AS resource,email_id AS record_id FROM nexus_ops.incoming_emails
UNION ALL SELECT trace,'document',document_id FROM nexus_reporting.monitor_documents
UNION ALL SELECT d.trace,'invoice',i.invoice_id FROM nexus_ops.invoices i JOIN nexus_reporting.monitor_documents d USING(document_id)
UNION ALL SELECT 'email:'||incoming_email_id,'sale',inquiry_id FROM nexus_ops.sales_lead_inquiries
UNION ALL
SELECT DISTINCT 'email:'||r.incoming_email_id,'ticket',r.support_ticket_id FROM (
  SELECT incoming_email_id,support_ticket_id FROM nexus_ops.support_tickets
  UNION ALL SELECT incoming_email_id,support_ticket_id FROM nexus_ops.support_conversation_messages
) r WHERE r.support_ticket_id IS NOT NULL
UNION ALL
SELECT DISTINCT coalesce('email:'||r.incoming_email_id,d.trace,'approval:'||a.approval_id),'approval',a.approval_id
FROM nexus_ops.approval_requests a LEFT JOIN nexus_ops.business_routing_attempts r USING(approval_id)
LEFT JOIN nexus_ops.invoice_approval_links l USING(approval_id)
LEFT JOIN nexus_ops.invoices i USING(invoice_id) LEFT JOIN nexus_reporting.monitor_documents d USING(document_id)
UNION ALL
SELECT DISTINCT coalesce('email:'||i.incoming_email_id,'email:'||t.incoming_email_id,'crm:'||q.crm_sync_id),'crm',q.crm_sync_id
FROM nexus_ops.sales_crm_sync_queue q
LEFT JOIN nexus_ops.phase5d_sales_members m ON m.queue_key=q.idempotency_key
LEFT JOIN nexus_ops.sales_lead_inquiries i USING(inquiry_id)
LEFT JOIN nexus_ops.support_tickets t ON q.entity_type='support_ticket' AND q.entity_id=t.support_ticket_id
UNION ALL
SELECT coalesce('email:'||coalesce(i.incoming_email_id,t.incoming_email_id,p.incoming_email_id),'notification:'||n.notification_id),
       'notification',n.notification_id FROM nexus_ops.notification_outbox n
LEFT JOIN nexus_ops.sales_lead_inquiries i ON n.event_id='phase5d-sales:'||i.inquiry_id
LEFT JOIN nexus_ops.support_events s ON n.event_id='support-event:'||s.support_event_id
  AND n.payload->>'support_ticket_id'=s.support_ticket_id::text
LEFT JOIN nexus_ops.support_tickets t USING(support_ticket_id)
LEFT JOIN nexus_ops.processing_events p ON n.event_id=p.event_id::text;

-- Business migrations can run before n8n creates its own application tables.
CREATE FUNCTION nexus_reporting.read_monitor_native()
RETURNS TABLE(execution_id integer,workflow_id varchar,workflow varchar,mode varchar,occurred_at timestamptz,
              started_at timestamptz,stopped_at timestamptz,retry_of varchar,recovered_by varchar,state varchar)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
BEGIN
  IF to_regclass('public.execution_entity') IS NULL OR to_regclass('public.workflow_entity') IS NULL THEN RETURN; END IF;
  RETURN QUERY EXECUTE $native$
SELECT e.id AS execution_id, e."workflowId" AS workflow_id, w.name AS workflow, e.mode,
       coalesce(e."startedAt",e."createdAt") AS occurred_at, e."startedAt" AS started_at, e."stoppedAt" AS stopped_at,
       CASE WHEN e."retryOf" ~ '^[0-9]{1,10}$' THEN e."retryOf" END AS retry_of,
       CASE WHEN e."retrySuccessId" ~ '^[0-9]{1,10}$' THEN e."retrySuccessId" END AS recovered_by,
       CASE WHEN e.status='success' THEN 'completed'
            WHEN e.status IN ('crashed','canceled','cancelled') OR
                 (e.mode='cli' AND NOT e.finished AND e.status IN ('new','running') AND e."stoppedAt" IS NULL
                  AND e."createdAt" < CURRENT_TIMESTAMP-interval '1 day') THEN 'abandoned'
            WHEN e.status='error' THEN 'failed'
            WHEN e.status IN ('new','running','waiting') THEN e.status
            ELSE 'unclassified' END AS state
FROM public.execution_entity e JOIN public.workflow_entity w ON w.id=e."workflowId"
WHERE e."deletedAt" IS NULL AND w.name LIKE 'NEXUS OPS | %'
  $native$;
END;
$$;
REVOKE ALL ON FUNCTION nexus_reporting.read_monitor_native() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION nexus_reporting.read_monitor_native() TO nexus_dashboard;

CREATE VIEW nexus_reporting.monitor_native WITH (security_barrier=true) AS
SELECT execution_id,workflow_id::varchar(36),workflow::varchar(128),mode,
       occurred_at::timestamptz(3),started_at::timestamptz(3),stopped_at::timestamptz(3),retry_of,recovered_by,state
FROM nexus_reporting.read_monitor_native();

-- Read-only timeline rows. A successful retry keeps its completed state and a separate attempt number.
CREATE VIEW nexus_reporting.monitor_events WITH (security_barrier=true) AS
SELECT 'email:'||e.email_id AS trace,'intake:'||e.email_id AS event_key,e.created_at AS occurred_at,o.origin,
       CASE WHEN e.source='gmail' THEN 'gmail_intake' ELSE 'email_intake' END AS stage,
       'completed'::text AS state,'email'::text AS resource,e.email_id AS record_id,
       NULL::integer AS attempt,NULL::text AS error_category,NULL::integer AS execution_id,false AS audit
FROM nexus_ops.incoming_emails e JOIN nexus_reporting.email_origin o USING(email_id)
UNION ALL
SELECT g.trace,'gmail:'||a.retrieval_event_id,a.occurred_at,g.origin,'gmail_attachment',
       CASE WHEN a.status IN ('retryable','failed','rejected') THEN 'failed'
            WHEN a.status IN ('queued','received','processing') THEN 'running' ELSE a.status END,
       'email',g.email_id,NULL,CASE WHEN a.status IN ('retryable','failed','rejected') THEN 'attachment_retrieval' END,NULL,true
FROM nexus_ops.gmail_attachment_retrieval_events a JOIN nexus_reporting.monitor_gmail g USING(gmail_message_id)
UNION ALL
SELECT 'email:'||c.incoming_email_id,'classification:'||c.attempt_id,coalesce(c.completed_at,c.started_at),o.origin,'classification',
       CASE WHEN c.processing_status='succeeded' THEN 'completed'
            WHEN c.processing_status='processing' AND c.last_updated_at<CURRENT_TIMESTAMP-interval '10 minutes' THEN 'abandoned'
            WHEN c.processing_status='processing' THEN 'running'
            WHEN c.processing_status IN ('retryable_failure','failed') OR c.failure_code IS NOT NULL THEN 'failed' ELSE c.processing_status END,
       'email',c.incoming_email_id,c.attempt_number,nexus_reporting.code(c.failure_code),NULL,false
FROM nexus_ops.classification_attempts c JOIN nexus_reporting.email_origin o ON o.email_id=c.incoming_email_id
UNION ALL
SELECT 'email:'||r.incoming_email_id,'routing:'||r.routing_attempt_id,coalesce(r.completed_at,r.last_updated_at),o.origin,'routing',
       CASE WHEN r.routing_status='succeeded' THEN 'completed'
            WHEN r.routing_status='processing' AND r.claimed_at<CURRENT_TIMESTAMP-interval '10 minutes' THEN 'abandoned'
            WHEN r.routing_status='processing' THEN 'running'
            WHEN r.routing_status='retryable_failure' OR r.failure_code IS NOT NULL THEN 'failed' ELSE r.routing_status END,
       'error',r.routing_attempt_id,r.attempt_number,nexus_reporting.code(r.failure_code),NULL,false
FROM nexus_ops.business_routing_attempts r JOIN nexus_reporting.email_origin o ON o.email_id=r.incoming_email_id
UNION ALL
SELECT 'email:'||p.incoming_email_id,'audit:'||p.event_id,p.created_at,o.origin,
       CASE WHEN p.event_type LIKE 'routing_%' THEN 'routing' WHEN p.event_type LIKE 'classification_%' THEN 'classification'
            ELSE 'email_intake' END,
       CASE WHEN p.status='succeeded' THEN 'completed' WHEN p.status='retryable_failure' THEN 'failed' ELSE p.status END,
       'email',p.incoming_email_id,NULL,NULL,NULL,true
FROM nexus_ops.processing_events p JOIN nexus_reporting.email_origin o ON o.email_id=p.incoming_email_id
UNION ALL
SELECT d.trace,'document:'||a.attempt_id,coalesce(a.completed_at,a.started_at,a.created_at),d.origin,'document_processing',
       CASE WHEN a.status IN ('failed','invalid') THEN 'failed'
            WHEN a.completed_at IS NULL THEN 'running' WHEN a.status IN ('validated','extracted','text_extracted','ocr_extracted') THEN 'completed'
            ELSE a.status END, coalesce(CASE WHEN i.invoice_id IS NOT NULL THEN 'invoice' END,'document'),
       coalesce(i.invoice_id,a.document_id),a.attempt_number,nexus_reporting.code(a.error_code),NULL,false
FROM nexus_ops.invoice_processing_attempts a JOIN nexus_reporting.monitor_documents d USING(document_id)
LEFT JOIN nexus_ops.invoices i USING(document_id)
UNION ALL
SELECT l.trace,'invoice:'||r.reconciliation_id,r.evaluated_at,o.origin,'invoice_matching',
       CASE WHEN r.status='matched' THEN 'completed' ELSE 'review' END,'invoice',r.invoice_id,NULL,NULL,NULL,true
FROM nexus_ops.invoice_reconciliation_results r JOIN nexus_reporting.invoice_origin o USING(invoice_id)
JOIN nexus_reporting.monitor_links l ON l.resource='invoice' AND l.record_id=r.invoice_id
UNION ALL
SELECT l.trace,'document-audit:'||a.audit_event_id,a.occurred_at,d.origin,'document_processing',
       CASE WHEN a.status IN ('failed','invalid') THEN 'failed' ELSE a.status END,
       'document',a.document_id,NULL,NULL,NULL,true
FROM nexus_ops.invoice_audit_events a JOIN nexus_reporting.monitor_documents d USING(document_id)
JOIN nexus_reporting.monitor_links l ON l.resource='document' AND l.record_id=a.document_id
UNION ALL
SELECT l.trace,'approval:'||a.approval_event_id,a.occurred_at,f.origin,'approval',a.event_type,'approval',a.approval_id,NULL,NULL,NULL,true
FROM nexus_ops.approval_events a JOIN nexus_reporting.monitor_links l ON l.resource='approval' AND l.record_id=a.approval_id
JOIN nexus_reporting.facts f ON f.metric='approvals' AND f.record_id=a.approval_id
UNION ALL
SELECT l.trace,'approval-request:'||a.approval_id,a.created_at,f.origin,'approval',f.status,'approval',a.approval_id,NULL,NULL,NULL,false
FROM nexus_ops.approval_requests a JOIN nexus_reporting.monitor_links l ON l.resource='approval' AND l.record_id=a.approval_id
JOIN nexus_reporting.facts f ON f.metric='approvals' AND f.record_id=a.approval_id
UNION ALL
SELECT l.trace,'crm-queue:'||q.crm_sync_id,q.created_at,f.origin,'crm',
       CASE WHEN q.sync_status='succeeded' THEN 'completed' WHEN q.sync_status='in_progress' THEN 'running'
            WHEN q.sync_status='retryable_failure' THEN 'failed'
            WHEN q.sync_status='pending' AND f.origin IN ('historical','unattributed') THEN 'isolated' ELSE q.sync_status END,
       'crm',q.crm_sync_id,q.attempt_count,nexus_reporting.code(q.failure_class),NULL,false
FROM nexus_ops.sales_crm_sync_queue q JOIN nexus_reporting.monitor_links l ON l.resource='crm' AND l.record_id=q.crm_sync_id
JOIN nexus_reporting.facts f ON f.metric='crm' AND f.record_id=q.crm_sync_id
UNION ALL
SELECT l.trace,'crm-attempt:'||a.attempt_id,a.occurred_at,f.origin,'crm',
       CASE WHEN a.outcome='succeeded' THEN 'completed' WHEN a.outcome='retryable_failure' THEN 'failed' ELSE a.outcome END,
       'crm',a.crm_sync_id,a.attempt_number,nexus_reporting.code(a.failure_class),x.execution_id,true
FROM nexus_ops.sales_crm_sync_attempts a JOIN nexus_reporting.monitor_links l ON l.resource='crm' AND l.record_id=a.crm_sync_id
JOIN nexus_reporting.facts f ON f.metric='crm' AND f.record_id=a.crm_sync_id
LEFT JOIN nexus_reporting.monitor_native x ON x.workflow_id='NxOpsPh52CaseSync' AND x.execution_id::text=a.evidence->>'execution_id'
UNION ALL
SELECT l.trace,'notification:'||n.notification_id,coalesce(n.sent_at,n.claimed_at,n.updated_at),f.origin,'notification',
       CASE WHEN n.status='sent' THEN 'completed'
            WHEN f.origin<>'live' THEN 'isolated'
            WHEN n.status='claimed' THEN 'running'
            WHEN n.status IN ('dead','failed') OR n.last_error IS NOT NULL THEN 'failed' ELSE n.status END,
       'notification',n.notification_id,n.attempt_count,CASE WHEN n.last_error IS NOT NULL THEN 'delivery_error' END,NULL,true
FROM nexus_ops.notification_outbox n JOIN nexus_reporting.monitor_links l ON l.resource='notification' AND l.record_id=n.notification_id
JOIN nexus_reporting.facts f ON f.metric='notifications' AND f.record_id=n.notification_id
UNION ALL
SELECT l.trace,'operator:'||a.event_id,a.occurred_at,f.origin,'recovery',coalesce(a.recovery_status,a.outcome),
       a.resource,a.record_id,NULL,NULL,x.execution_id,true
FROM nexus_reporting.operator_events a JOIN nexus_action.recovery r ON r.request_id=a.event_id
JOIN nexus_reporting.monitor_links l ON l.resource=a.resource AND l.record_id=a.record_id
JOIN nexus_reporting.facts f ON f.metric='crm' AND f.record_id=a.record_id
LEFT JOIN nexus_reporting.monitor_native x ON x.workflow_id='NxOpsPh6C1Rec' AND 'dashboard-recovery:'||x.execution_id=r.worker
WHERE a.resource='crm'
UNION ALL
SELECT 'email:'||r.incoming_email_id,'operator:'||a.event_id,a.occurred_at,e.origin,'recovery',coalesce(a.recovery_status,a.outcome),
       'error',a.record_id,NULL,NULL,x.execution_id,true
FROM nexus_reporting.operator_events a JOIN nexus_action.recovery job ON job.request_id=a.event_id
JOIN nexus_ops.business_routing_attempts r ON r.routing_attempt_id=a.record_id
JOIN nexus_reporting.email_origin e ON e.email_id=r.incoming_email_id
LEFT JOIN nexus_reporting.monitor_native x ON x.workflow_id='NxOpsPh6C1Rec' AND 'dashboard-recovery:'||x.execution_id=job.worker
WHERE a.resource='routing';

CREATE VIEW nexus_reporting.monitor_traces WITH (security_barrier=true) AS
SELECT 'email:'||e.email_id AS trace,o.origin,e.received_at AS occurred_at,'linked'::text AS association
FROM nexus_ops.incoming_emails e JOIN nexus_reporting.email_origin o USING(email_id)
UNION ALL SELECT trace,origin,occurred_at,'unlinked' FROM nexus_reporting.monitor_gmail WHERE email_id IS NULL
UNION ALL SELECT trace,origin,created_at,association FROM nexus_reporting.monitor_documents WHERE trace='document:'||document_id
UNION ALL
SELECT l.trace,f.origin,f.occurred_at,'unlinked' FROM nexus_reporting.monitor_links l
JOIN nexus_reporting.facts f ON f.metric=CASE l.resource WHEN 'approval' THEN 'approvals' WHEN 'notification' THEN 'notifications' ELSE 'crm' END
AND f.record_id=l.record_id WHERE l.resource IN ('approval','notification','crm') AND l.trace=l.resource||':'||l.record_id;

CREATE VIEW nexus_reporting.monitor_latency WITH (security_barrier=true) AS
SELECT 'intake_to_first_pass_routing'::text AS metric,o.origin,r.completed_at AS occurred_at,
       extract(epoch FROM r.completed_at-e.created_at)*1000 AS ms
FROM nexus_ops.business_routing_attempts r JOIN nexus_ops.incoming_emails e ON e.email_id=r.incoming_email_id
JOIN nexus_reporting.email_origin o ON o.email_id=e.email_id
JOIN nexus_ops.classification_attempts a ON a.incoming_email_id=e.email_id AND a.processing_status='succeeded'
WHERE r.routing_status='succeeded' AND r.attempt_number=1 AND a.attempt_number=1
  AND r.completed_at>=e.created_at
UNION ALL
SELECT 'gmail_evidence_to_first_pass_document',d.origin,a.completed_at,extract(epoch FROM a.completed_at-g.occurred_at)*1000
FROM nexus_reporting.monitor_documents d JOIN nexus_reporting.monitor_gmail g USING(trace)
JOIN nexus_ops.invoice_processing_attempts a USING(document_id)
WHERE d.association='linked' AND a.attempt_number=1 AND a.status='validated' AND a.completed_at>=g.occurred_at
UNION ALL
SELECT 'routing_active',o.origin,r.completed_at,extract(epoch FROM r.completed_at-r.claimed_at)*1000
FROM nexus_ops.business_routing_attempts r JOIN nexus_reporting.email_origin o ON o.email_id=r.incoming_email_id WHERE r.completed_at>=r.claimed_at
UNION ALL
SELECT 'classification_queue',o.origin,a.started_at,extract(epoch FROM a.started_at-e.created_at)*1000
FROM nexus_ops.classification_attempts a JOIN nexus_ops.incoming_emails e ON e.email_id=a.incoming_email_id
JOIN nexus_reporting.email_origin o ON o.email_id=e.email_id WHERE a.attempt_number=1 AND a.started_at>=e.created_at
UNION ALL
SELECT 'classification_inference',o.origin,coalesce(a.completed_at,a.started_at),a.latency_ms
FROM nexus_ops.classification_attempts a JOIN nexus_reporting.email_origin o ON o.email_id=a.incoming_email_id
WHERE a.latency_ms IS NOT NULL AND a.completed_at IS NOT NULL
UNION ALL
SELECT 'sales_inference',o.origin,s.created_at,s.extraction_latency_ms
FROM nexus_ops.sales_lead_inquiries s JOIN nexus_reporting.email_origin o ON o.email_id=s.incoming_email_id WHERE s.extraction_latency_ms IS NOT NULL
UNION ALL
SELECT 'support_inference',o.origin,s.created_at,s.extraction_latency_ms
FROM nexus_ops.support_conversation_messages s JOIN nexus_reporting.email_origin o ON o.email_id=s.incoming_email_id WHERE s.extraction_latency_ms IS NOT NULL
UNION ALL
SELECT 'invoice_extraction',d.origin,a.completed_at,a.latency_ms
FROM nexus_ops.invoice_processing_attempts a JOIN nexus_reporting.monitor_documents d USING(document_id)
WHERE a.latency_ms IS NOT NULL AND a.completed_at IS NOT NULL
UNION ALL
SELECT 'crm_attempt',f.origin,a.occurred_at,a.latency_ms
FROM nexus_ops.sales_crm_sync_attempts a JOIN nexus_reporting.facts f ON f.metric='crm' AND f.record_id=a.crm_sync_id WHERE a.latency_ms IS NOT NULL
UNION ALL
SELECT 'crm_queue',f.origin,q.last_attempt_at,extract(epoch FROM q.last_attempt_at-q.created_at)*1000
FROM nexus_ops.sales_crm_sync_queue q JOIN nexus_reporting.facts f ON f.metric='crm' AND f.record_id=q.crm_sync_id
WHERE q.attempt_count=1 AND q.last_attempt_at>=q.created_at
UNION ALL
SELECT 'notification_queue',f.origin,n.claimed_at,extract(epoch FROM n.claimed_at-n.created_at)*1000
FROM nexus_ops.notification_outbox n JOIN nexus_reporting.facts f ON f.metric='notifications' AND f.record_id=n.notification_id
WHERE n.attempt_count=1 AND n.claimed_at>=n.created_at
UNION ALL
SELECT 'notification_delivery',f.origin,n.sent_at,extract(epoch FROM n.sent_at-n.claimed_at)*1000
FROM nexus_ops.notification_outbox n JOIN nexus_reporting.facts f ON f.metric='notifications' AND f.record_id=n.notification_id
WHERE n.sent_at>=n.claimed_at
UNION ALL
SELECT 'scoped_recovery',f.origin,r.finished_at,extract(epoch FROM r.finished_at-r.started_at)*1000
FROM nexus_action.recovery r JOIN nexus_reporting.facts f ON f.metric='crm' AND f.record_id=r.record_id
WHERE r.resource='crm' AND r.status='completed' AND r.finished_at>=r.started_at
UNION ALL
SELECT 'scoped_recovery',o.origin,r.finished_at,extract(epoch FROM r.finished_at-r.started_at)*1000
FROM nexus_action.recovery r JOIN nexus_ops.business_routing_attempts b ON b.routing_attempt_id=r.record_id
JOIN nexus_reporting.email_origin o ON o.email_id=b.incoming_email_id
WHERE r.resource='routing' AND r.status='completed' AND r.finished_at>=r.started_at;

GRANT SELECT ON nexus_reporting.monitor_traces,nexus_reporting.monitor_events,nexus_reporting.monitor_native,
  nexus_reporting.monitor_latency,nexus_reporting.monitor_links TO nexus_dashboard;
COMMIT;
