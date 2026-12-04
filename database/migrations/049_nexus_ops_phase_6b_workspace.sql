\set ON_ERROR_STOP on
BEGIN;

CREATE FUNCTION nexus_reporting.label(value text) RETURNS text
LANGUAGE sql IMMUTABLE SET search_path=pg_catalog AS $$
  SELECT CASE WHEN btrim(value) ~ '^[[:alnum:] &.,()/''-]{1,100}$'
                  AND value ~ '[[:alpha:]]' THEN btrim(value) END
$$;
CREATE FUNCTION nexus_reporting.code(value text) RETURNS text
LANGUAGE sql IMMUTABLE SET search_path=pg_catalog AS $$
  SELECT CASE WHEN value ~ '^[A-Za-z0-9_.:-]{1,96}$' THEN value END
$$;
CREATE FUNCTION nexus_reporting.delivery_eligibility(key bigint) RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
  SELECT CASE
    WHEN n.status NOT IN ('pending','claimed') OR n.attempt_count>=20 THEN 'terminal'
    WHEN coalesce(nexus_ops.phase5d_email_lane(nexus_ops.phase5d_notification_email(n.event_id,n.payload)), '') <> 'live' THEN 'isolated'
    WHEN n.status='claimed' AND n.lease_until>=CURRENT_TIMESTAMP THEN 'leased'
    WHEN n.status='pending' AND n.available_at>CURRENT_TIMESTAMP THEN 'deferred'
    WHEN n.status='claimed' AND n.lease_until IS NULL THEN 'blocked'
    WHEN NOT nexus_ops.phase5d_notification_live(n.event_id,n.payload) THEN 'held_gate'
    ELSE 'eligible' END
  FROM nexus_ops.notification_outbox n WHERE n.notification_id=key
$$;
REVOKE ALL ON FUNCTION nexus_reporting.label(text), nexus_reporting.code(text), nexus_reporting.delivery_eligibility(bigint) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION nexus_reporting.label(text), nexus_reporting.code(text), nexus_reporting.delivery_eligibility(bigint) TO nexus_dashboard;

CREATE VIEW nexus_reporting.inbox AS
SELECT 'email'::text AS resource, e.email_id AS record_id, e.received_at AS occurred_at, o.origin,
       coalesce(r.routing_status, c.processing_status, 'received') AS status, 'Email #'||e.email_id AS title,
       jsonb_strip_nulls(jsonb_build_object(
        'classification', c.category, 'priority', coalesce(r.priority,c.priority),
        'attachments', coalesce(a.state, CASE WHEN e.has_attachments THEN 'awaiting_evidence' ELSE 'none' END),
        'routing', r.routing_status, 'failure_code', nexus_reporting.code(coalesce(r.failure_code,f.failure_code)),
        'inquiry', s.inquiry_id, 'ticket', t.support_ticket_id, 'invoice', a.invoice_id, 'approval', r.approval_id
       )) AS attributes
FROM nexus_ops.incoming_emails e JOIN nexus_reporting.email_origin o USING(email_id)
LEFT JOIN LATERAL (SELECT * FROM nexus_ops.classification_results WHERE incoming_email_id=e.email_id ORDER BY classification_result_id DESC LIMIT 1) c ON true
LEFT JOIN LATERAL (SELECT * FROM nexus_ops.classification_attempts WHERE incoming_email_id=e.email_id ORDER BY attempt_id DESC LIMIT 1) f ON true
LEFT JOIN LATERAL (SELECT * FROM nexus_ops.business_routing_attempts WHERE incoming_email_id=e.email_id ORDER BY routing_attempt_id DESC LIMIT 1) r ON true
LEFT JOIN nexus_ops.sales_lead_inquiries s ON s.incoming_email_id=e.email_id
LEFT JOIN nexus_ops.support_conversation_messages m ON m.incoming_email_id=e.email_id
LEFT JOIN LATERAL (SELECT support_ticket_id FROM nexus_ops.support_tickets WHERE incoming_email_id=e.email_id ORDER BY support_ticket_id LIMIT 1) t0 ON true
LEFT JOIN nexus_ops.support_tickets t ON t.support_ticket_id=coalesce(m.support_ticket_id,t0.support_ticket_id)
LEFT JOIN LATERAL (
  SELECT g.processing_status AS state, i.invoice_id FROM nexus_ops.gmail_attachment_intake g
  LEFT JOIN nexus_ops.invoices i USING(document_id) WHERE e.source='gmail' AND g.gmail_message_id=e.message_id
  ORDER BY (i.invoice_id IS NOT NULL) DESC,g.gmail_attachment_id LIMIT 1
) a ON true;

CREATE VIEW nexus_reporting.finance AS
SELECT 'invoice'::text AS resource,i.invoice_id AS record_id,i.created_at AS occurred_at,p.origin,
       coalesce(r.status,'not_reconciled') AS status,'Invoice #'||i.invoice_id AS title,
       jsonb_strip_nulls(jsonb_build_object(
        'supplier',nexus_reporting.label(i.supplier_name),'invoice_number',nexus_reporting.code(i.invoice_number),
        'currency',nexus_reporting.code(i.currency),'amount',i.total_amount::text,'subtotal',i.subtotal::text,
        'tax',i.tax::text,'discount',i.discounts::text,'invoice_date',i.invoice_date,'due_date',i.due_date,
        'approval_state',coalesce(a.state,i.approval_status),'approval',a.approval_id,'validation',i.validation_status,
        'processing',i.processing_status,'document',d.document_id,'document_status',d.document_status,
        'integrity',d.integrity_status,'extraction_method',nexus_reporting.code(d.extraction_method),
        'po_number',nexus_reporting.code(po.po_number),'po_status',po.status,'email',g.email_id
       )) AS attributes
FROM nexus_ops.invoices i JOIN nexus_reporting.invoice_origin p USING(invoice_id)
JOIN nexus_ops.invoice_documents d USING(document_id)
LEFT JOIN LATERAL (SELECT * FROM nexus_ops.invoice_reconciliation_results WHERE invoice_id=i.invoice_id ORDER BY evaluated_at DESC,reconciliation_id DESC LIMIT 1) r ON true
LEFT JOIN nexus_ops.purchase_orders po ON po.po_id=r.po_id
LEFT JOIN nexus_ops.invoice_approval_links l ON l.invoice_id=i.invoice_id
LEFT JOIN nexus_ops.approval_requests a ON a.approval_id=l.approval_id
LEFT JOIN LATERAL (SELECT e.email_id FROM nexus_ops.gmail_attachment_intake x JOIN nexus_ops.incoming_emails e
 ON e.source='gmail' AND e.message_id=x.gmail_message_id WHERE x.document_id=i.document_id ORDER BY e.email_id LIMIT 1) g ON true;

CREATE VIEW nexus_reporting.sales AS
SELECT 'sale'::text AS resource,i.inquiry_id AS record_id,i.created_at AS occurred_at,o.origin,
       coalesce(l.qualification_status,'unqualified') AS status,'Inquiry #'||i.inquiry_id AS title,
       jsonb_strip_nulls(jsonb_build_object(
        'customer',nexus_reporting.label(coalesce(c.display_name,i.contact_name)),
        'organization',nexus_reporting.label(coalesce(org.organization_name,i.company_name)),
        'budget',i.budget_amount::text,'currency',nexus_reporting.code(i.budget_currency),
        'timeline',CASE WHEN i.purchase_timeline ~* '^(within )?[0-9]{1,4}[ -]+(business )?(day|week|month|year)s?$' THEN i.purchase_timeline END,
        'product',nexus_reporting.label(i.product_interest),'qualification_reason',nexus_reporting.code(l.qualification_reason),
        'lead',l.sales_lead_id,'lifecycle',l.lifecycle_state,'priority',l.priority,'extraction',i.extraction_status,
        'email',i.incoming_email_id,'crm_state',q.state,'crm_lead',nexus_reporting.code(m.crm_entity_id)
       )) AS attributes
FROM nexus_ops.sales_lead_inquiries i JOIN nexus_reporting.email_origin o ON o.email_id=i.incoming_email_id
LEFT JOIN nexus_ops.sales_leads l USING(inquiry_id)
LEFT JOIN nexus_ops.customer_contacts c ON c.contact_id=i.contact_id
LEFT JOIN nexus_ops.customer_organizations org ON org.organization_id=c.organization_id
LEFT JOIN nexus_ops.sales_crm_entity_mappings m ON m.local_entity_type='sales_lead' AND m.local_entity_id=l.sales_lead_id
LEFT JOIN LATERAL (SELECT CASE WHEN bool_and(q.sync_status='succeeded') THEN 'succeeded' WHEN bool_or(q.sync_status='review') THEN 'review' ELSE 'pending' END AS state
 FROM nexus_ops.phase5d_sales_members s JOIN nexus_ops.sales_crm_sync_queue q ON q.idempotency_key=s.queue_key
 WHERE s.inquiry_id=i.inquiry_id HAVING count(*)>0) q ON true;

CREATE VIEW nexus_reporting.tickets AS
SELECT 'ticket'::text AS resource,t.support_ticket_id AS record_id,t.created_at AS occurred_at,o.origin,
       t.ticket_status AS status,'Ticket #'||t.support_ticket_id AS title,
       jsonb_strip_nulls(jsonb_build_object(
        'customer',nexus_reporting.label(c.display_name),'organization',nexus_reporting.label(org.organization_name),
        'category',t.issue_category,'priority',coalesce(t.support_priority,t.priority),
        'service',nexus_reporting.label(t.affected_service),'email',t.incoming_email_id,
        'first_response_due',t.first_response_due_at,'resolution_due',t.resolution_due_at,
        'first_responded',t.first_responded_at,'resolved',t.resolved_at,'closed',t.closed_at,'sla_cycle',t.sla_cycle,
        'sla_state',CASE WHEN EXISTS (SELECT FROM nexus_reporting.support_deadlines d WHERE d.record_id=t.support_ticket_id AND d.overdue)
                         THEN 'overdue' WHEN EXISTS (SELECT FROM nexus_reporting.support_deadlines d WHERE d.record_id=t.support_ticket_id)
                         THEN 'outstanding' ELSE 'no_outstanding_deadline' END,
        'crm_case',nexus_reporting.code(m.crm_entity_id),'crm_state',m.sync_state
       )) AS attributes
FROM nexus_ops.support_tickets t JOIN nexus_reporting.email_origin o ON o.email_id=t.incoming_email_id
LEFT JOIN nexus_ops.customer_contacts c USING(contact_id)
LEFT JOIN nexus_ops.customer_organizations org ON org.organization_id=t.organization_id
LEFT JOIN nexus_ops.sales_crm_entity_mappings m ON m.local_entity_type='support_ticket' AND m.local_entity_id=t.support_ticket_id;

CREATE VIEW nexus_reporting.system_records AS
SELECT 'crm'::text AS resource,q.crm_sync_id AS record_id,q.created_at AS occurred_at,f.origin,q.sync_status AS status,
       'CRM queue #'||q.crm_sync_id AS title,
       jsonb_strip_nulls(jsonb_build_object('entity',q.entity_type,'attempts',q.attempt_count,
         'failure_code',nexus_reporting.code(q.failure_class),'http_status',q.last_http_status,'retry_at',q.next_attempt_at,
         'ticket',CASE WHEN q.entity_type='support_ticket' THEN q.entity_id END,'inquiry',s.inquiry_id)) AS attributes
FROM nexus_ops.sales_crm_sync_queue q JOIN nexus_reporting.facts f ON f.metric='crm' AND f.record_id=q.crm_sync_id
LEFT JOIN LATERAL (SELECT inquiry_id FROM nexus_ops.phase5d_sales_members m WHERE m.queue_key=q.idempotency_key ORDER BY inquiry_id LIMIT 1) s ON true
UNION ALL
SELECT 'notification',n.notification_id,n.created_at,f.origin,n.status,'Notification #'||n.notification_id,
       jsonb_strip_nulls(jsonb_build_object('event',nexus_reporting.code(n.notification_type),'attempts',n.attempt_count,
         'eligibility',nexus_reporting.delivery_eligibility(n.notification_id),'available_at',n.available_at,
         'sent_at',n.sent_at,'crm_reference',nexus_reporting.code(n.payload->>'crm_reference')))
FROM nexus_ops.notification_outbox n JOIN nexus_reporting.facts f ON f.metric='notifications' AND f.record_id=n.notification_id
UNION ALL
SELECT 'error',r.routing_attempt_id,r.last_updated_at,coalesce(e.origin,'unattributed'),r.routing_status,
       'Routing attempt #'||r.routing_attempt_id,jsonb_build_object('email',r.incoming_email_id,'failure_code',nexus_reporting.code(r.failure_code))
FROM nexus_ops.business_routing_attempts r LEFT JOIN nexus_reporting.email_origin e ON e.email_id=r.incoming_email_id
WHERE r.failure_code IS NOT NULL
UNION ALL
SELECT 'error',1000000000000+c.attempt_id,c.last_updated_at,coalesce(e.origin,'unattributed'),c.processing_status,
       'Classification attempt #'||c.attempt_id,jsonb_build_object('email',c.incoming_email_id,'failure_code',nexus_reporting.code(c.failure_code))
FROM nexus_ops.classification_attempts c LEFT JOIN nexus_reporting.email_origin e ON e.email_id=c.incoming_email_id
WHERE c.failure_code IS NOT NULL;

CREATE VIEW nexus_reporting.reviews AS
SELECT 'review'::text AS resource,a.approval_id AS record_id,a.created_at AS occurred_at,f.origin,f.status,
       'Human approval'::text AS title,jsonb_strip_nulls(jsonb_build_object(
         'reason','approval_required','approval',a.approval_id,'invoice',l.invoice_id,'expires_at',a.expires_at)) AS attributes
FROM nexus_ops.approval_requests a JOIN nexus_reporting.facts f ON f.metric='approvals' AND f.record_id=a.approval_id
LEFT JOIN LATERAL (SELECT invoice_id FROM nexus_ops.invoice_approval_links WHERE approval_id=a.approval_id LIMIT 1) l ON true
WHERE f.status IN ('pending','review')
UNION ALL
SELECT 'review',1000000000000+record_id,occurred_at,origin,'review','Invoice discrepancy',
       jsonb_build_object('reason',status,'invoice',record_id)
FROM nexus_reporting.finance WHERE status NOT IN ('matched','not_reconciled')
AND coalesce(attributes->>'approval_state','') NOT IN ('approved','rejected')
UNION ALL
SELECT 'review',2000000000000+record_id,occurred_at,origin,status,'Sales qualification',
       jsonb_build_object('reason',coalesce(attributes->>'qualification_reason','qualification_review'),'inquiry',record_id)
FROM nexus_reporting.sales WHERE status='review'
UNION ALL
SELECT 'review',3000000000000+m.incoming_email_id,m.created_at,e.origin,'review','Support association',
       jsonb_build_object('reason',nexus_reporting.code(m.review_reason),'email',m.incoming_email_id)
FROM nexus_ops.support_conversation_messages m JOIN nexus_reporting.email_origin e ON e.email_id=m.incoming_email_id WHERE m.disposition='review'
UNION ALL
SELECT 'review',4000000000000+record_id,occurred_at,origin,status,'CRM review',
       attributes || jsonb_build_object('reason',coalesce(attributes->>'failure_code','crm_review'),'crm_queue',record_id)
FROM nexus_reporting.system_records WHERE resource='crm' AND status='review'
UNION ALL
SELECT 'review',5000000000000+d.draft_id,d.created_at,t.origin,d.draft_status,'Support response draft',
       jsonb_build_object('reason','human_review_required','ticket',d.support_ticket_id,'draft',d.draft_id)
FROM nexus_ops.support_response_drafts d JOIN nexus_reporting.tickets t ON t.record_id=d.support_ticket_id
UNION ALL
SELECT 'review',6000000000000+f.follow_up_task_id,f.created_at,s.origin,'review_required','Sales follow-up draft',
       jsonb_build_object('reason','human_review_required','inquiry',f.inquiry_id,'task',f.follow_up_task_id)
FROM nexus_ops.sales_follow_up_tasks f JOIN nexus_reporting.sales s ON s.record_id=f.inquiry_id WHERE f.task_status='open';

CREATE VIEW nexus_reporting.workspace WITH (security_barrier=true) AS
SELECT * FROM nexus_reporting.inbox UNION ALL SELECT * FROM nexus_reporting.finance
UNION ALL SELECT * FROM nexus_reporting.sales UNION ALL SELECT * FROM nexus_reporting.tickets
UNION ALL SELECT * FROM nexus_reporting.system_records UNION ALL SELECT * FROM nexus_reporting.reviews;

CREATE VIEW nexus_reporting.opportunity_summary WITH (security_barrier=true) AS
SELECT s.origin,s.occurred_at,i.budget_currency AS currency,i.budget_amount AS budget
FROM nexus_reporting.sales s JOIN nexus_ops.sales_lead_inquiries i ON i.inquiry_id=s.record_id
WHERE s.status='qualified' AND i.budget_explicit AND i.budget_amount IS NOT NULL AND i.budget_currency ~ '^[A-Z]{3}$';

GRANT SELECT ON nexus_reporting.workspace,nexus_reporting.opportunity_summary TO nexus_dashboard;
COMMIT;
