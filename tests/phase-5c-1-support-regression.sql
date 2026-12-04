\set ON_ERROR_STOP on
BEGIN;

DO $$
DECLARE
  received constant timestamptz := '2026-11-27 13:30:00+00';
  digest constant text := 'sha256:500a1f067a9f782620b40bee6f7b0c89e17ae61f686b92c24933e4ca4b2b8b41';
  reference_id text := 'support5c1-sql-' || txid_current();
  facts constant jsonb := '{"issue_category":"availability","issue_summary":"Production checkout outage.","affected_service":"checkout","urgency_evidence":"Production checkout outage.","business_impact":"All users cannot process orders.","missing_information":["reproduction_steps"]}';
  email_id bigint;
  classification_id bigint;
  attempt_id bigint;
  routing_id bigint;
  test_ticket bigint;
  test_event bigint;
  critical_policy bigint;
  ordinary_policy bigint;
  observed record;
  changed record;
BEGIN
  SELECT p.policy_id INTO STRICT critical_policy FROM nexus_ops.support_sla_policies p WHERE p.policy_version='demo-5c1' AND p.priority='critical';
  SELECT p.policy_id INTO STRICT ordinary_policy FROM nexus_ops.support_sla_policies p WHERE p.policy_version='demo-5c1' AND p.priority='normal';
  IF nexus_ops.support_add_sla_minutes(ordinary_policy,received,240) <> '2026-11-30 09:30:00+00'
     OR nexus_ops.support_add_sla_minutes(ordinary_policy,received,960) <> '2026-12-01 13:30:00+00'
     OR nexus_ops.support_add_sla_minutes(critical_policy,received,15) <> '2026-11-27 13:45:00+00'
     OR nexus_ops.support_add_sla_minutes(ordinary_policy,'2026-07-03 13:00:00+00',120) <> '2026-07-06 07:00:00+00' THEN
    RAISE EXCEPTION 'DEADLINE_CALCULATION_MISMATCH';
  END IF;
  IF nexus_ops.support_choose_priority('Production checkout outage.','All users cannot process orders.','availability') <> 'critical'
     OR nexus_ops.support_choose_priority(NULL,'My team is blocked.','access') <> 'high'
     OR nexus_ops.support_choose_priority('Urgent',NULL,'other') <> 'normal'
     OR nexus_ops.support_choose_priority(NULL,NULL,'how_to') <> 'low' THEN
    RAISE EXCEPTION 'SUPPORT_PRIORITY_MISMATCH';
  END IF;

  SELECT x.incoming_email_id INTO STRICT email_id FROM nexus_ops.persist_valid_email(
    'phase5c1_sql', reference_id, reference_id || '@example.test',
    'Production checkout outage.', 'Production checkout outage. All users cannot process orders.', received, false) x;
  SELECT x.attempt_id INTO STRICT attempt_id FROM nexus_ops.claim_email_classification(email_id,'qwen3:8b',digest,'phase5c1-sql',3) x;
  SELECT x.classification_result_id INTO STRICT classification_id FROM nexus_ops.persist_classification_result(
    attempt_id,email_id,'support','normal','Support regression','Synthetic fixture',0.9,
    'model_reported',NULL,'qwen3:8b',digest,'phase5c1-sql',0) x;
  SELECT x.routing_attempt_id INTO STRICT routing_id FROM nexus_ops.claim_business_routing(email_id,classification_id,'support','normal',3) x;

  SELECT x.* INTO STRICT observed FROM nexus_ops.read_support_routing_input(routing_id,email_id) x;
  IF observed.subject <> 'Production checkout outage.' OR observed.incoming_email_id <> email_id THEN
    RAISE EXCEPTION 'STORED_SUPPORT_INPUT_MISMATCH';
  END IF;
  SELECT x.* INTO STRICT observed FROM nexus_ops.persist_support_message(routing_id,email_id,reference_id,'sql-thread','{}',facts,'valid',18) x;
  IF observed.result <> 'new_issue' OR observed.support_priority <> 'critical' OR observed.draft_id IS NULL THEN
    RAISE EXCEPTION 'SUPPORT_PERSISTENCE_MISMATCH';
  END IF;
  test_ticket := observed.ticket_id;
  SELECT x.* INTO STRICT observed FROM nexus_ops.persist_support_message(routing_id,email_id,reference_id,'sql-thread','{}',facts,'valid',18) x;
  IF observed.result <> 'duplicate' OR observed.ticket_id <> test_ticket THEN RAISE EXCEPTION 'SUPPORT_REPLAY_MISMATCH'; END IF;

  SELECT x.* INTO STRICT observed FROM nexus_ops.evaluate_support_sla(test_ticket,'2026-11-27 13:40:00+00') x;
  IF observed.milestone <> 'first_response' OR observed.severity <> 'warning' THEN RAISE EXCEPTION 'SUPPORT_WARNING_MISMATCH'; END IF;
  IF EXISTS (SELECT FROM nexus_ops.evaluate_support_sla(test_ticket,'2026-11-27 13:40:00+00')) THEN
    RAISE EXCEPTION 'DUPLICATE_SUPPORT_WARNING';
  END IF;

  SELECT x.* INTO STRICT observed FROM nexus_ops.transition_support_ticket(test_ticket,'acknowledge','record-late') x;
  IF NOT EXISTS (SELECT FROM nexus_ops.support_events e WHERE e.support_ticket_id=test_ticket
    AND e.event_kind='sla_breach' AND e.details->>'milestone'='first_response') THEN
    RAISE EXCEPTION 'LATE_ACKNOWLEDGEMENT_LOST_BREACH';
  END IF;
  PERFORM nexus_ops.transition_support_ticket(test_ticket,'resolve','resolve');
  PERFORM nexus_ops.transition_support_ticket(test_ticket,'close','close');
  SELECT x.* INTO STRICT observed FROM nexus_ops.transition_support_ticket(test_ticket,'reopen','reopen') x;
  IF observed.ticket_status <> 'open' OR observed.sla_cycle <> 2 THEN RAISE EXCEPTION 'REOPEN_DID_NOT_RESET_SLA'; END IF;
  test_event := observed.event_id;
  SELECT x.* INTO STRICT changed FROM nexus_ops.transition_support_ticket(test_ticket,'reopen','reopen') x;
  IF changed.event_id <> test_event OR changed.sla_cycle <> 2 THEN RAISE EXCEPTION 'REOPEN_REPLAY_MISMATCH'; END IF;
  IF (SELECT count(*) FROM nexus_ops.support_events e WHERE e.support_ticket_id=test_ticket AND e.event_kind='sla_breach') <> 2
     OR EXISTS (SELECT FROM nexus_ops.support_handoffs h JOIN nexus_ops.support_events e USING (support_event_id)
               WHERE e.support_ticket_id=test_ticket AND h.state <> 'held') THEN
    RAISE EXCEPTION 'SLA_EVENTS_OR_HELD_HANDOFF_MISMATCH';
  END IF;
  BEGIN
    UPDATE nexus_ops.support_events SET details='{}' WHERE support_event_id=test_event;
    RAISE EXCEPTION 'SUPPORT_AUDIT_MUTATION_WAS_ALLOWED';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM <> 'SALES_AUDIT_IMMUTABLE' THEN RAISE; END IF;
  END;
  RAISE NOTICE 'Phase 5C.1 support regression passed, including all six business functions';
END;
$$;

ROLLBACK;
