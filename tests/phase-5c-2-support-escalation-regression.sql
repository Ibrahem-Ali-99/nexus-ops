\set ON_ERROR_STOP on
BEGIN;

DO $$
DECLARE
  fixture text := 'phase5c2-escalation-' || txid_current();
  digest constant text := 'sha256:500a1f067a9f782620b40bee6f7b0c89e17ae61f686b92c24933e4ca4b2b8b41';
  facts constant jsonb := '{"issue_category":"availability","issue_summary":"Production checkout outage.","affected_service":"checkout","urgency_evidence":"Production checkout outage.","business_impact":"All users cannot process orders."}';
  email_id bigint;
  classification_id bigint;
  attempt_id bigint;
  routing_id bigint;
  support_id bigint;
  critical_event_id bigint;
  initial_outbox_id bigint;
  deadline timestamptz;
  computed record;
  routed record;
  recipient_enabled boolean;
BEGIN
  SELECT EXISTS (SELECT FROM nexus_ops.business_notification_recipient_policy
                  WHERE policy_name='default_private_chat' AND enabled) INTO recipient_enabled;
  SELECT x.incoming_email_id INTO STRICT email_id FROM nexus_ops.persist_valid_email(
    'phase5c2_sql',fixture,fixture || '@support.example.test','Production checkout outage.',
    'Production checkout outage. All users cannot process orders.','2026-11-27 13:30:00+00',false) x;
  SELECT x.attempt_id INTO STRICT attempt_id FROM nexus_ops.claim_email_classification(email_id,'qwen3:8b',digest,'phase5c2-sql',3) x;
  SELECT x.classification_result_id INTO STRICT classification_id FROM nexus_ops.persist_classification_result(
    attempt_id,email_id,'support','normal','Escalation regression','Synthetic fixture',0.9,
    'model_reported',NULL,'qwen3:8b',digest,'phase5c2-sql',0) x;
  SELECT x.routing_attempt_id INTO STRICT routing_id FROM nexus_ops.claim_business_routing(email_id,classification_id,'support','normal',3) x;
  SELECT x.ticket_id INTO STRICT support_id FROM nexus_ops.persist_support_message(
    routing_id,email_id,fixture,fixture,'{}',facts,'valid',15) x;
  SELECT e.support_event_id INTO STRICT critical_event_id FROM nexus_ops.support_events e
   WHERE e.support_ticket_id=support_id AND e.event_kind='new_issue';

  SELECT x.* INTO STRICT routed FROM nexus_ops.enqueue_support_event_notification(critical_event_id) x;
  IF recipient_enabled THEN
    initial_outbox_id := routed.outbox_id;
    IF routed.outcome <> 'duplicate' OR NOT EXISTS (
      SELECT FROM nexus_ops.notification_outbox n WHERE n.notification_id=initial_outbox_id
       AND n.notification_type='support_critical' AND n.status='dead'
       AND n.last_error='SUPPORT_SYNTHETIC_DELIVERY_SUPPRESSED' AND n.sent_at IS NULL
    ) THEN RAISE EXCEPTION 'CRITICAL_OUTBOX_REPLAY_FAILED'; END IF;
  ELSIF routed.outcome <> 'recipient_policy_unavailable' OR routed.outbox_id IS NOT NULL THEN
    RAISE EXCEPTION 'DISABLED_RECIPIENT_CREATED_NOTIFICATION';
  END IF;

  SELECT x.* INTO STRICT computed FROM nexus_ops.monitor_support_sla(1,support_id,'2026-11-27 13:40:00+00') x;
  IF computed.new_event_count <> 1 THEN RAISE EXCEPTION 'SLA_WARNING_MISSING'; END IF;
  IF EXISTS (SELECT FROM nexus_ops.monitor_support_sla(1,support_id,'2026-11-27 13:40:00+00')) THEN
    RAISE EXCEPTION 'SLA_WARNING_REPLAY';
  END IF;
  SELECT x.* INTO STRICT computed FROM nexus_ops.monitor_support_sla(1,support_id,'2026-11-27 13:45:00+00') x;
  IF computed.new_event_count <> 1 THEN RAISE EXCEPTION 'SLA_BREACH_MISSING'; END IF;

  IF recipient_enabled THEN
    -- Re-arm only this uncommitted synthetic row to assert closure cancels an
    -- outstanding notice. The external dispatcher cannot see this transaction.
    UPDATE nexus_ops.notification_outbox SET status='pending' WHERE notification_id=initial_outbox_id;
  END IF;
  PERFORM nexus_ops.transition_support_ticket(support_id,'resolve','phase5c2-resolve');
  PERFORM nexus_ops.transition_support_ticket(support_id,'close','phase5c2-close');
  IF EXISTS (SELECT FROM nexus_ops.monitor_support_sla(1,support_id,'2026-12-01 00:00:00+00')) THEN
    RAISE EXCEPTION 'CLOSED_TICKET_SCANNED';
  END IF;
  IF recipient_enabled AND (NOT EXISTS (
    SELECT FROM nexus_ops.notification_outbox n WHERE n.notification_id=initial_outbox_id
      AND n.status='dead' AND n.last_error='SUPPORT_TICKET_RESOLVED_OR_CLOSED'
  ) OR (SELECT count(*) FROM nexus_ops.notification_outbox n WHERE n.payload->>'support_ticket_id'=support_id::text) <> 3) THEN
    RAISE EXCEPTION 'TERMINAL_TICKET_NOTIFICATION_MISMATCH';
  END IF;

  PERFORM nexus_ops.transition_support_ticket(support_id,'reopen','phase5c2-reopen');
  SELECT first_response_due_at INTO STRICT deadline FROM nexus_ops.support_tickets t WHERE t.support_ticket_id=support_id;
  SELECT x.* INTO STRICT computed FROM nexus_ops.monitor_support_sla(1,support_id,deadline) x;
  IF computed.new_event_count <> 1 OR NOT EXISTS (
    SELECT FROM nexus_ops.support_events e WHERE e.support_ticket_id=support_id AND e.event_kind='sla_breach'
      AND e.details->>'cycle'='2' AND e.details->>'milestone'='first_response'
  ) THEN RAISE EXCEPTION 'REOPEN_SLA_CYCLE_MISMATCH'; END IF;
  IF recipient_enabled AND NOT EXISTS (
    SELECT FROM nexus_ops.notification_outbox n WHERE n.payload->>'support_ticket_id'=support_id::text
      AND n.payload->>'sla_cycle'='2' AND n.notification_type='support_sla_breach'
      AND n.status='dead' AND n.sent_at IS NULL
  ) THEN RAISE EXCEPTION 'REOPEN_OUTBOX_MISMATCH'; END IF;

  RAISE NOTICE 'Phase 5C.2 escalation regression passed, including both business functions and the transactional trigger';
END;
$$;

ROLLBACK;
