\set ON_ERROR_STOP on
BEGIN;

DO $$
DECLARE
  marker text := 'phase5c2-case-sql-' || txid_current();
  model_digest constant text := 'sha256:500a1f067a9f782620b40bee6f7b0c89e17ae61f686b92c24933e4ca4b2b8b41';
  facts constant jsonb := '{"issue_category":"availability","issue_summary":"Production checkout outage.","urgency_evidence":"Production checkout outage.","business_impact":"All users cannot process orders."}';
  mail bigint;
  classification bigint;
  attempt bigint;
  route bigint;
  ticket bigint;
  first_job bigint;
  later_job bigint;
  result jsonb;
BEGIN
  SELECT e.incoming_email_id INTO STRICT mail FROM nexus_ops.persist_valid_email('phase5c2_case_sql',marker,
    marker || '@support.example.test','Production checkout outage.','Production checkout outage. All users cannot process orders.',
    '2026-11-27 13:30:00+00',false) e;
  SELECT c.attempt_id INTO STRICT attempt FROM nexus_ops.claim_email_classification(mail,'qwen3:8b',model_digest,'case-sql',3) c;
  SELECT c.classification_result_id INTO STRICT classification FROM nexus_ops.persist_classification_result(
    attempt,mail,'support','normal','Synthetic support regression','Synthetic fixture',0.9,'model_reported',NULL,
    'qwen3:8b',model_digest,'case-sql',0) c;
  SELECT r.routing_attempt_id INTO STRICT route FROM nexus_ops.claim_business_routing(mail,classification,'support','normal',3) r;
  SELECT p.ticket_id INTO STRICT ticket FROM nexus_ops.persist_support_message(route,mail,marker,marker,'{}',facts,'valid',10) p;

  result := nexus_ops.claim_support_case_sync(ticket,marker || ':worker-a');
  first_job := (result->>'crm_sync_id')::bigint;
  IF result->>'result' IS DISTINCT FROM 'claimed' OR result->'desired'->>'priority' IS DISTINCT FROM 'Urgent'
     OR result->'desired'->>'cNexusFirstResponseDueAt' IS DISTINCT FROM '2026-11-27 13:45:00'
     OR result->'desired'->>'cNexusResolutionDueAt' IS DISTINCT FROM '2026-11-27 17:30:00'
     OR nexus_ops.claim_support_case_sync(ticket,marker || ':worker-b')->>'result' IS DISTINCT FROM 'no_claim' THEN
    RAISE EXCEPTION 'CASE_CLAIM_OR_SLA_SNAPSHOT_MISMATCH';
  END IF;
  result := nexus_ops.finish_support_case_sync(first_job,marker || ':worker-a','uncertain',NULL,NULL,
    'timeout_uncertain',10,'sql-case','create');
  IF result->>'result' IS DISTINCT FROM 'retryable_failure' THEN RAISE EXCEPTION 'CASE_UNCERTAINTY_NOT_PRESERVED'; END IF;
  UPDATE nexus_ops.sales_crm_sync_queue SET next_attempt_at=clock_timestamp()-interval '1 second' WHERE crm_sync_id=first_job;
  result := nexus_ops.claim_support_case_sync(ticket,marker || ':worker-b');
  IF result->>'create_uncertain' IS DISTINCT FROM 'true' OR (result->>'crm_sync_id')::bigint IS DISTINCT FROM first_job THEN
    RAISE EXCEPTION 'CASE_UNCERTAIN_REPLAY_NOT_SCOPED';
  END IF;
  result := nexus_ops.finish_support_case_sync(first_job,marker || ':worker-b','succeeded',200,marker,NULL,10,'sql-case','reconciled');
  IF result->>'result' IS DISTINCT FROM 'succeeded' OR result->>'mapping_id' IS NULL
     OR nexus_ops.claim_support_case_sync(ticket,marker || ':worker-c')->>'result' IS DISTINCT FROM 'no_claim' THEN
    RAISE EXCEPTION 'CASE_MAPPING_OR_REPLAY_MISMATCH';
  END IF;

  PERFORM nexus_ops.transition_support_ticket(ticket,'start','case-sql-start');
  result := nexus_ops.claim_support_case_sync(ticket,marker || ':worker-c');
  later_job := (result->>'crm_sync_id')::bigint;
  IF later_job IS NULL OR later_job=first_job OR result->>'remote_id' IS DISTINCT FROM marker
     OR result->'last_applied'->>'cNexusSupportState' IS DISTINCT FROM 'open'
     OR result->'desired'->>'cNexusSupportState' IS DISTINCT FROM 'in_progress' THEN
    RAISE EXCEPTION 'CASE_UPDATE_SNAPSHOT_MISMATCH';
  END IF;
  result := nexus_ops.finish_support_case_sync(later_job,marker || ':worker-c','conflict',409,marker,'conflict',10,'sql-case','update');
  IF result->>'result' IS DISTINCT FROM 'review'
     OR nexus_ops.claim_support_case_sync(ticket,marker || ':worker-d')->>'result' IS DISTINCT FROM 'review' THEN
    RAISE EXCEPTION 'CASE_CONFLICT_NOT_PRESERVED';
  END IF;
  IF (SELECT count(*) FROM nexus_ops.sales_crm_sync_attempts WHERE crm_sync_id=first_job) <> 2
     OR (SELECT count(*) FROM nexus_ops.sales_crm_entity_mappings m
          WHERE m.local_entity_type='support_ticket' AND m.local_entity_id=ticket
          AND m.field_ownership->'last_applied'->>'cNexusSupportState'='open') <> 1 THEN
    RAISE EXCEPTION 'CASE_DURABLE_EVIDENCE_MISMATCH';
  END IF;
  RAISE NOTICE 'Support Case claim and finish functions passed the rollback regression';
END;
$$;

ROLLBACK;
