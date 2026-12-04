\set ON_ERROR_STOP on
\getenv nexus_ops_app_role NEXUS_OPS_DB_ROLE
\if :{?nexus_ops_app_role}
\else
\quit 3
\endif
BEGIN;

CREATE FUNCTION nexus_action.prepare_recovery(p_request bigint,p_worker text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE
  job nexus_action.recovery%ROWTYPE;
  allowed jsonb;
  args jsonb;
BEGIN
  IF p_worker IS NULL OR p_worker !~ '^[A-Za-z0-9:_-]{1,80}$' THEN RETURN '{"status":"invalid"}'; END IF;
  SELECT * INTO job FROM nexus_action.recovery WHERE request_id=p_request FOR UPDATE;
  IF NOT FOUND THEN RETURN '{"status":"not_found"}'; END IF;
  IF job.status<>'queued' THEN RETURN jsonb_build_object('status',job.status); END IF;
  allowed := nexus_action.capabilities(job.resource,job.record_id);
  IF allowed->>'reason'<>'already_requested' OR allowed->>'version' IS DISTINCT FROM job.version
  THEN RETURN '{"status":"ineligible"}'; END IF;
  IF job.resource='crm' THEN
    SELECT jsonb_build_object('kind','support','subject_id',q.entity_id) INTO args
    FROM nexus_ops.sales_crm_sync_queue q WHERE q.crm_sync_id=job.record_id
      AND (q.next_attempt_at IS NULL OR q.next_attempt_at<=clock_timestamp())
      AND nexus_ops.phase5d_orchestration_input('support',q.entity_id)->>'result'='ready';
  ELSIF job.resource='routing' THEN
    SELECT jsonb_build_object('incoming_email_id',e.email_id,'classification_result_id',c.classification_result_id,
       'classification_status',c.processing_status,'category',c.category,'priority',c.priority,
       'summary',c.summary,'rationale',c.rationale,'model_reported_confidence',c.model_reported_confidence,
       'confidence_type',c.confidence_type,'sender',e.sender,'subject',e.subject,'message_id',e.message_id,
       'source',e.source,'received_at',e.received_at) INTO args
    FROM nexus_ops.business_routing_attempts r JOIN nexus_ops.incoming_emails e ON e.email_id=r.incoming_email_id
    JOIN nexus_ops.classification_results c ON c.classification_result_id=r.classification_result_id
    CROSS JOIN nexus_ops.phase5d_orchestration_policy p
    WHERE r.routing_attempt_id=job.record_id AND (p.live_enabled OR nexus_ops.phase5d_email_lane(e.email_id)='synthetic');
  END IF;
  IF args IS NULL THEN RETURN '{"status":"deferred"}'; END IF;
  UPDATE nexus_action.recovery SET status='running',worker=p_worker,started_at=clock_timestamp() WHERE request_id=p_request;
  RETURN jsonb_build_object('status','claimed','resource',job.resource,'input',args);
END;
$$;

CREATE FUNCTION nexus_action.finish_recovery(p_request bigint,p_worker text)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE
  job nexus_action.recovery%ROWTYPE;
  v_status text;
BEGIN
  SELECT * INTO job FROM nexus_action.recovery WHERE request_id=p_request FOR UPDATE;
  IF NOT FOUND OR job.worker IS DISTINCT FROM p_worker OR p_worker IS NULL THEN RETURN 'not_claimed'; END IF;
  IF job.status<>'running' THEN RETURN job.status; END IF;
  v_status := CASE WHEN (
    job.resource='crm' AND EXISTS(SELECT FROM nexus_ops.sales_crm_sync_queue
                                    WHERE crm_sync_id=job.record_id AND sync_status='succeeded'))
    OR (job.resource='routing' AND EXISTS(SELECT FROM nexus_ops.business_routing_attempts
                                    WHERE routing_attempt_id=job.record_id AND routing_status='succeeded'))
    THEN 'completed' ELSE 'failed' END;
  UPDATE nexus_action.recovery SET status=v_status,finished_at=clock_timestamp() WHERE request_id=p_request;
  RETURN v_status;
END;
$$;

REVOKE ALL ON FUNCTION nexus_action.prepare_recovery(bigint,text),nexus_action.finish_recovery(bigint,text) FROM PUBLIC;
GRANT USAGE ON SCHEMA nexus_action TO :"nexus_ops_app_role";
GRANT EXECUTE ON FUNCTION nexus_action.prepare_recovery(bigint,text),nexus_action.finish_recovery(bigint,text) TO :"nexus_ops_app_role";

CREATE VIEW nexus_reporting.operator_events WITH (security_barrier=true) AS
SELECT a.event_id,a.actor,a.resource,a.record_id,a.action,a.outcome,a.occurred_at,
       length(btrim(a.note))>0 AS note_present,r.status AS recovery_status,r.finished_at
FROM nexus_action.audit a LEFT JOIN nexus_action.recovery r ON r.request_id=a.event_id;
GRANT SELECT ON nexus_reporting.operator_events TO nexus_dashboard;

CREATE OR REPLACE VIEW nexus_reporting.workspace WITH (security_barrier=true) AS
SELECT * FROM nexus_reporting.inbox UNION ALL SELECT * FROM nexus_reporting.finance
UNION ALL SELECT * FROM nexus_reporting.sales UNION ALL SELECT * FROM nexus_reporting.tickets
UNION ALL SELECT * FROM nexus_reporting.system_records UNION ALL SELECT * FROM nexus_reporting.reviews
UNION ALL SELECT * FROM nexus_reporting.approval_records
UNION ALL
SELECT 'review',7000000000000+h.review_id,h.created_at,e.origin,h.review_status,'Processing review',
       jsonb_strip_nulls(jsonb_build_object('review_key',h.review_id,'reason',nexus_reporting.code(h.reason_code),
         'email',h.incoming_email_id,'category',h.original_category,'priority',h.priority))
FROM nexus_ops.human_review_queue h JOIN nexus_reporting.email_origin e ON e.email_id=h.incoming_email_id
UNION ALL
SELECT 'audit',event_id,occurred_at,origin,status,title,
       attributes || jsonb_build_object('section',section,'related_resource',resource,'related_id',record_id)
FROM nexus_reporting.workspace_events WHERE auditable
UNION ALL
SELECT 'audit',30000000000000+a.event_id,a.occurred_at,coalesce(w.origin,e.origin,'unattributed'),a.outcome,a.action,
       jsonb_strip_nulls(jsonb_build_object('section','operator_actions','actor',a.actor,
        'related_resource',CASE a.resource WHEN 'human_review' THEN 'review' WHEN 'routing' THEN 'email' ELSE a.resource END,
        'related_id',CASE a.resource WHEN 'human_review' THEN 7000000000000+a.record_id WHEN 'routing' THEN e.email_id ELSE a.record_id END,
        'note_present',a.note_present,'recovery_status',a.recovery_status))
FROM nexus_reporting.operator_events a
LEFT JOIN nexus_ops.business_routing_attempts b ON a.resource='routing' AND b.routing_attempt_id=a.record_id
LEFT JOIN nexus_reporting.email_origin e ON e.email_id=b.incoming_email_id
LEFT JOIN (
  SELECT resource,record_id,origin FROM nexus_reporting.tickets
  UNION ALL SELECT resource,record_id,origin FROM nexus_reporting.system_records
  UNION ALL SELECT resource,record_id,origin FROM nexus_reporting.approval_records
  UNION ALL SELECT 'human_review',h.review_id,e.origin FROM nexus_ops.human_review_queue h JOIN nexus_reporting.email_origin e ON e.email_id=h.incoming_email_id
) w ON w.resource=a.resource AND w.record_id=a.record_id;
COMMIT;
