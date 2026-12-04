\set ON_ERROR_STOP on
BEGIN;

CREATE VIEW nexus_reporting.approval_records AS
SELECT 'approval'::text AS resource,a.approval_id AS record_id,a.created_at AS occurred_at,f.origin,f.status,
       'Approval #'||a.approval_id AS title,
       jsonb_strip_nulls(jsonb_build_object('entity',nexus_reporting.code(a.entity_type),
          'requested_action',nexus_reporting.code(a.requested_action),'expires_at',a.expires_at,
          'responded_at',a.responded_at,'invoice',l.invoice_id,'email',b.incoming_email_id)) AS attributes
FROM nexus_ops.approval_requests a JOIN nexus_reporting.facts f ON f.metric='approvals' AND f.record_id=a.approval_id
LEFT JOIN LATERAL (SELECT invoice_id FROM nexus_ops.invoice_approval_links WHERE approval_id=a.approval_id ORDER BY invoice_id LIMIT 1) l ON true
LEFT JOIN LATERAL (SELECT incoming_email_id FROM nexus_ops.business_routing_attempts WHERE approval_id=a.approval_id ORDER BY routing_attempt_id DESC LIMIT 1) b ON true;

CREATE VIEW nexus_reporting.workspace_events WITH (security_barrier=true) AS
SELECT 1000000000000+p.event_id AS event_id,'email'::text AS resource,p.incoming_email_id AS record_id,
       p.created_at AS occurred_at,e.origin,'processing'::text AS section,p.event_type AS title,p.status,
       '{}'::jsonb AS attributes,true AS auditable
FROM nexus_ops.processing_events p JOIN nexus_reporting.email_origin e ON e.email_id=p.incoming_email_id
UNION ALL
SELECT 2000000000000+c.attempt_id,'email',c.incoming_email_id,c.started_at,e.origin,'classification','Classification attempt',c.processing_status,
       jsonb_strip_nulls(jsonb_build_object('attempt',c.attempt_number,'latency_ms',c.latency_ms,'failure_code',nexus_reporting.code(c.failure_code))),false
FROM nexus_ops.classification_attempts c JOIN nexus_reporting.email_origin e ON e.email_id=c.incoming_email_id
UNION ALL
SELECT 3000000000000+r.routing_attempt_id,'email',r.incoming_email_id,r.last_updated_at,e.origin,'routing','Business routing attempt',r.routing_status,
       jsonb_strip_nulls(jsonb_build_object('category',r.category,'priority',r.priority,'failure_code',nexus_reporting.code(r.failure_code),'approval',r.approval_id)),false
FROM nexus_ops.business_routing_attempts r JOIN nexus_reporting.email_origin e ON e.email_id=r.incoming_email_id
UNION ALL
SELECT 4000000000000+a.retrieval_event_id,'email',e.email_id,a.occurred_at,o.origin,'attachments',a.action,a.status,'{}',true
FROM nexus_ops.gmail_attachment_retrieval_events a JOIN nexus_ops.incoming_emails e ON e.source='gmail' AND e.message_id=a.gmail_message_id
JOIN nexus_reporting.email_origin o USING(email_id)
UNION ALL
SELECT 5000000000000+l.line_item_id,'invoice',l.invoice_id,i.occurred_at,i.origin,'line_items','Line '||l.line_number,'recorded',
       jsonb_strip_nulls(jsonb_build_object('line',l.line_number,'item',nexus_reporting.code(l.item_identifier),'quantity',l.quantity::text,
       'unit_price',l.unit_price::text,'line_total',l.line_total::text,'tax',l.tax_amount::text,'discount',l.discount_amount::text,'currency',nexus_reporting.code(l.currency))),false
FROM nexus_ops.invoice_line_items l JOIN nexus_reporting.finance i ON i.record_id=l.invoice_id
UNION ALL
SELECT 6000000000000+a.attempt_id,'invoice',i.record_id,a.created_at,i.origin,'document_processing','Extraction attempt',a.status,
       jsonb_strip_nulls(jsonb_build_object('method',nexus_reporting.code(a.extraction_method),'latency_ms',a.latency_ms,'failure_code',nexus_reporting.code(a.error_code))),false
FROM nexus_ops.invoice_processing_attempts a JOIN nexus_reporting.finance i ON i.attributes->>'document'=a.document_id::text
UNION ALL
SELECT 7000000000000+r.reconciliation_id,'invoice',r.invoice_id,r.evaluated_at,i.origin,'matching','Purchase order and goods receipts',r.status,
       jsonb_strip_nulls(jsonb_build_object('po_number',nexus_reporting.code(p.po_number),'po_status',p.status,
       'receipts',(SELECT count(*) FROM nexus_ops.goods_receipts g WHERE g.po_id=p.po_id),
       'receipt_lines',(SELECT count(*) FROM nexus_ops.goods_receipt_line_items gl JOIN nexus_ops.goods_receipts g USING(goods_receipt_id) WHERE g.po_id=p.po_id))),false
FROM nexus_ops.invoice_reconciliation_results r JOIN nexus_reporting.finance i ON i.record_id=r.invoice_id LEFT JOIN nexus_ops.purchase_orders p USING(po_id)
UNION ALL
SELECT 8000000000000+r.reconciliation_id*10000+entry.ordinality,'invoice',r.invoice_id,r.evaluated_at,i.origin,'discrepancies',
       coalesce(nexus_reporting.code(entry.value->>'code'),'Reconciliation discrepancy'),'review',
       jsonb_strip_nulls(jsonb_build_object('line',nexus_reporting.code(entry.value->>'line_number'),
       'invoice_quantity',nexus_reporting.code(entry.value->>'invoice_quantity'),'ordered_quantity',nexus_reporting.code(entry.value->>'ordered_quantity'),
       'received_quantity',nexus_reporting.code(entry.value->>'received_quantity'),'expected_price',nexus_reporting.code(entry.value->>'expected_unit_price'),
       'invoice_price',nexus_reporting.code(entry.value->>'invoice_unit_price'))),false
FROM nexus_ops.invoice_reconciliation_results r JOIN nexus_reporting.finance i ON i.record_id=r.invoice_id
CROSS JOIN LATERAL jsonb_array_elements(CASE WHEN jsonb_typeof(r.discrepancy_details)='array' THEN r.discrepancy_details ELSE '[]' END) WITH ORDINALITY entry
UNION ALL
SELECT 9000000000000+a.audit_event_id,'invoice',i.record_id,a.occurred_at,i.origin,'invoice_audit',a.event_type,a.status,'{}',true
FROM nexus_ops.invoice_audit_events a JOIN nexus_reporting.finance i ON i.record_id=a.invoice_id
UNION ALL
SELECT 10000000000000+a.approval_event_id,'invoice',l.invoice_id,a.occurred_at,i.origin,'approval_history',a.event_type,'recorded',
       jsonb_build_object('approval',a.approval_id),false
FROM nexus_ops.approval_events a JOIN nexus_ops.invoice_approval_links l USING(approval_id) JOIN nexus_reporting.finance i ON i.record_id=l.invoice_id
UNION ALL
SELECT 11000000000000+a.approval_event_id,'approval',a.approval_id,a.occurred_at,p.origin,'approval_history',a.event_type,'recorded','{}',true
FROM nexus_ops.approval_events a JOIN nexus_reporting.approval_records p ON p.record_id=a.approval_id
UNION ALL
SELECT 12000000000000+a.interaction_id,'sale',s.record_id,a.occurred_at,s.origin,'interactions',a.interaction_type,'recorded',
       jsonb_strip_nulls(jsonb_build_object('email',a.incoming_email_id)),false
FROM nexus_reporting.sales s JOIN nexus_ops.sales_lead_inquiries i ON i.inquiry_id=s.record_id
JOIN nexus_ops.sales_interactions a ON a.inquiry_id=i.inquiry_id OR (a.contact_id=i.contact_id AND i.contact_id IS NOT NULL)
UNION ALL
SELECT 13000000000000+t.follow_up_task_id,'sale',s.record_id,t.created_at,s.origin,'follow_up','Follow-up task #'||t.follow_up_task_id,t.task_status,
       jsonb_strip_nulls(jsonb_build_object('due_at',t.due_at,'priority',t.priority,'draft_state','review_required',
        'draft_preview',CASE WHEN t.suggested_follow_up_draft IN (
         'Suggested follow-up: thank the contact, confirm the requested product or service, and propose the next qualification step. Do not send automatically.',
         'Suggested follow-up: request the missing product, requirement, budget, or timeline details before proposing next steps. Do not send automatically.')
         THEN t.suggested_follow_up_draft END)),false
FROM nexus_ops.sales_follow_up_tasks t JOIN nexus_reporting.sales s ON s.record_id=t.inquiry_id
UNION ALL
SELECT 14000000000000+a.sales_audit_event_id,'sale',s.record_id,a.occurred_at,s.origin,'sales_audit',a.event_type,'recorded','{}',true
FROM nexus_ops.sales_audit_events a JOIN nexus_reporting.sales s ON
 (a.entity_type='inquiry' AND s.record_id=a.entity_id) OR (a.entity_type='sales_lead' AND s.attributes->>'lead'=a.entity_id::text)
UNION ALL
SELECT 15000000000000+q.crm_sync_id,'sale',s.record_id,q.created_at,s.origin,'crm_mappings',q.entity_type,q.sync_status,
       jsonb_strip_nulls(jsonb_build_object('crm_queue',q.crm_sync_id,'crm_reference',nexus_reporting.code(m.crm_entity_id),'mapping_state',m.sync_state)),false
FROM nexus_reporting.sales s JOIN nexus_ops.phase5d_sales_members x ON x.inquiry_id=s.record_id
JOIN nexus_ops.sales_crm_sync_queue q ON q.idempotency_key=x.queue_key
LEFT JOIN nexus_ops.sales_crm_entity_mappings m ON m.local_entity_type=x.entity_type AND m.local_entity_id=x.entity_id
UNION ALL
SELECT 16000000000000+c.incoming_email_id,'ticket',t.record_id,c.created_at,t.origin,'conversation','Incoming customer message',c.disposition,
       jsonb_strip_nulls(jsonb_build_object('email',c.incoming_email_id,'latency_ms',c.extraction_latency_ms)),false
FROM nexus_ops.support_conversation_messages c JOIN nexus_reporting.tickets t ON t.record_id=c.support_ticket_id
UNION ALL
SELECT 17000000000000+d.draft_id,'ticket',t.record_id,d.created_at,t.origin,'drafts','Response draft #'||d.draft_id,d.draft_status,
       jsonb_strip_nulls(jsonb_build_object('email',d.incoming_email_id,
        'draft_preview',CASE WHEN d.draft_body IN (
          'Thank you for contacting support. Your reference is #'||d.support_ticket_id||'.',
          'Thank you for the update on support ticket #'||d.support_ticket_id||'.',
          'Thank you for contacting support. Your reference is #'||d.support_ticket_id||'. If available, please share the steps that led to the issue and any exact error text. Please omit passwords and other secrets.',
          'Thank you for the update on support ticket #'||d.support_ticket_id||'. If available, please share the steps that led to the issue and any exact error text. Please omit passwords and other secrets.')
          THEN d.draft_body END)),false
FROM nexus_ops.support_response_drafts d JOIN nexus_reporting.tickets t ON t.record_id=d.support_ticket_id
UNION ALL
SELECT 18000000000000+e.support_event_id,'ticket',t.record_id,e.occurred_at,t.origin,'support_events',e.event_kind,'recorded',
       jsonb_strip_nulls(jsonb_build_object('email',e.incoming_email_id,'milestone',nexus_reporting.code(e.details->>'milestone'),
       'severity',nexus_reporting.code(e.details->>'severity'),'cycle',nexus_reporting.code(e.details->>'cycle'))),true
FROM nexus_ops.support_events e JOIN nexus_reporting.tickets t ON t.record_id=e.support_ticket_id
UNION ALL
SELECT 19000000000000+a.attempt_id,'crm',q.record_id,a.occurred_at,q.origin,'crm_attempts','Synchronization attempt',a.outcome,
       jsonb_strip_nulls(jsonb_build_object('attempt',a.attempt_number,'http_status',a.http_status,'latency_ms',a.latency_ms,
       'failure_code',nexus_reporting.code(a.failure_class),'crm_reference',nexus_reporting.code(a.crm_entity_id))),true
FROM nexus_ops.sales_crm_sync_attempts a JOIN nexus_reporting.system_records q ON q.resource='crm' AND q.record_id=a.crm_sync_id
UNION ALL
SELECT 20000000000000+n.notification_id,'notification',n.notification_id,coalesce(n.sent_at,n.claimed_at,n.created_at),s.origin,
       'notification_delivery','Notification delivery',n.status,
       jsonb_strip_nulls(jsonb_build_object('attempts',n.attempt_count,'crm_reference',s.attributes->>'crm_reference','eligibility',s.attributes->>'eligibility')),true
FROM nexus_ops.notification_outbox n JOIN nexus_reporting.system_records s ON s.resource='notification' AND s.record_id=n.notification_id;

CREATE OR REPLACE VIEW nexus_reporting.workspace WITH (security_barrier=true) AS
SELECT * FROM nexus_reporting.inbox UNION ALL SELECT * FROM nexus_reporting.finance
UNION ALL SELECT * FROM nexus_reporting.sales UNION ALL SELECT * FROM nexus_reporting.tickets
UNION ALL SELECT * FROM nexus_reporting.system_records UNION ALL SELECT * FROM nexus_reporting.reviews
UNION ALL SELECT * FROM nexus_reporting.approval_records
UNION ALL
SELECT 'audit',event_id,occurred_at,origin,status,title,
       attributes || jsonb_build_object('section',section,'related_resource',resource,'related_id',record_id)
FROM nexus_reporting.workspace_events WHERE auditable;

GRANT SELECT ON nexus_reporting.workspace_events TO nexus_dashboard;
COMMIT;
