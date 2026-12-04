\set ON_ERROR_STOP on
BEGIN;

DO $$
DECLARE
  marker text := 'phase5d1-sql-' || txid_current();
  digest constant text := 'sha256:500a1f067a9f782620b40bee6f7b0c89e17ae61f686b92c24933e4ca4b2b8b41';
  facts constant jsonb := '{"issue_category":"availability","issue_summary":"Production portal outage.","urgency_evidence":"Production portal outage.","business_impact":"All users cannot log in."}';
  mail bigint;
  attempt bigint;
  classification bigint;
  route bigint;
  ticket bigint;
  revision bigint;
  queue_id bigint;
  synthetic_case text := 'sql-case-' || txid_current();
  result jsonb;
  recipient_enabled boolean;
BEGIN
  UPDATE nexus_ops.phase5d_orchestration_policy SET live_enabled=false;
  IF EXISTS (SELECT FROM nexus_ops.phase5d_due_crm(25))
     OR EXISTS (SELECT FROM nexus_ops.phase5d_monitor_live_sla(25))
     OR EXISTS (SELECT FROM nexus_ops.claim_phase5d_live_notification(120)) THEN
    RAISE EXCEPTION 'CLOSED_LIVE_GATE_RELEASED_WORK';
  END IF;

  SELECT e.incoming_email_id INTO STRICT mail FROM nexus_ops.persist_valid_email(
    'phase5d1-synthetic',marker,marker || '@support.example.test',
    'Production portal outage.','Production portal outage. All users cannot log in.','2026-11-27 13:30:00+00',false) e;
  SELECT c.attempt_id INTO STRICT attempt FROM nexus_ops.claim_email_classification(mail,'qwen3:8b',digest,'phase5d1-sql',3) c;
  SELECT c.classification_result_id INTO STRICT classification FROM nexus_ops.persist_classification_result(
    attempt,mail,'support','normal','Support orchestration regression','Synthetic fixture',0.9,
    'model_reported',NULL,'qwen3:8b',digest,'phase5d1-sql',0) c;
  SELECT r.routing_attempt_id INTO STRICT route FROM nexus_ops.claim_business_routing(mail,classification,'support','normal',3) r;
  SELECT p.ticket_id INTO STRICT ticket FROM nexus_ops.persist_support_message(route,mail,marker,marker,'{}',facts,'valid',15) p;

  result := nexus_ops.phase5d_orchestration_input('support',ticket);
  revision := (result->>'revision')::bigint;
  IF result->>'result' IS DISTINCT FROM 'ready' OR revision IS NULL
     OR result->>'lane' IS DISTINCT FROM 'synthetic'
     OR nexus_ops.phase5d_orchestration_input('sales',ticket)->>'result'='ready' THEN
    RAISE EXCEPTION 'SUPPORT_ENROLLMENT_NOT_SCOPED';
  END IF;

  result := nexus_ops.claim_support_case_sync(ticket,marker);
  queue_id := (result->>'crm_sync_id')::bigint;
  IF result->>'result' IS DISTINCT FROM 'claimed' THEN RAISE EXCEPTION 'CASE_CLAIM_MISSING'; END IF;
  PERFORM nexus_ops.finish_support_case_sync(queue_id,marker,'succeeded',200,synthetic_case,NULL,20,'phase5d1-sql','create');
  result := nexus_ops.phase5d_complete_orchestration('support',ticket,revision);
  IF result->>'result' IS DISTINCT FROM 'complete' OR result->>'crm_reference' IS DISTINCT FROM synthetic_case
     OR nexus_ops.phase5d_orchestration_input('support',ticket)->>'result' IS DISTINCT FROM 'complete'
     OR nexus_ops.phase5d_complete_orchestration('support',ticket,revision)->>'result' IS DISTINCT FROM 'unchanged' THEN
    RAISE EXCEPTION 'CRM_COMPLETION_NOT_DURABLE_OR_IDEMPOTENT';
  END IF;

  PERFORM nexus_ops.monitor_support_sla(1,ticket,'2026-11-27 13:40:00+00');
  SELECT EXISTS (SELECT FROM nexus_ops.business_notification_recipient_policy WHERE policy_name='default_private_chat' AND enabled)
    INTO recipient_enabled;
  IF recipient_enabled AND 2 <> (SELECT count(*) FROM nexus_ops.notification_outbox n
    WHERE n.payload->>'support_ticket_id'=ticket::text AND n.payload->>'crm_reference'=synthetic_case
      AND n.status='dead' AND n.sent_at IS NULL AND n.attempt_count=0) THEN
    RAISE EXCEPTION 'CRITICAL_OR_SLA_NOTIFICATION_REFERENCE_MISSING';
  END IF;

  UPDATE nexus_ops.phase5d_orchestration_policy SET live_enabled=true;
  IF EXISTS (SELECT FROM nexus_ops.phase5d_due_crm(100) d WHERE d.kind='support' AND d.subject_id=ticket)
     OR EXISTS (SELECT FROM nexus_ops.notification_outbox n WHERE n.payload->>'support_ticket_id'=ticket::text
                AND nexus_ops.phase5d_notification_live(n.event_id,n.payload))
     OR EXISTS (SELECT FROM nexus_ops.incoming_emails e CROSS JOIN nexus_ops.phase5d_orchestration_policy p
               WHERE e.email_id <= p.email_floor AND nexus_ops.phase5d_email_lane(e.email_id) IS NOT NULL) THEN
    RAISE EXCEPTION 'SYNTHETIC_OR_HISTORICAL_WORK_ESCAPED_THE_LIVE_GATE';
  END IF;
  RAISE NOTICE 'Phase 5D.1 eligibility, durable CRM completion, and notification isolation regression passed';
END;
$$;

ROLLBACK;
