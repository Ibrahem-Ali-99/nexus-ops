\set ON_ERROR_STOP on
BEGIN;

DO $$
DECLARE
  v_suffix TEXT := replace(clock_timestamp()::TEXT, ' ', 'T');
  v_email_id BIGINT;
  v_classification_id BIGINT;
  v_attempt RECORD;
  v_action RECORD;
  v_duplicate RECORD;
  v_outbox_count INTEGER;
  v_finance_email_id BIGINT;
  v_finance_classification_id BIGINT;
  v_finance_attempt RECORD;
  v_finance_action RECORD;
  v_approval_id BIGINT;
  v_token TEXT;
  v_user_id BIGINT;
  v_chat_id BIGINT;
  v_resolution RECORD;
  v_notification_id BIGINT;
  v_sales_notification_id BIGINT;
  v_claimed RECORD;
  v_failure RECORD;
BEGIN
  IF (SELECT count(*) FROM nexus_ops.business_approval_policies) <> 6 THEN
    RAISE EXCEPTION 'Phase 3D policy table is incomplete';
  END IF;
  INSERT INTO nexus_ops.business_notification_recipient_policy (
    policy_name, recipient_user_id, recipient_chat_id, enabled
  ) VALUES ('default_private_chat', 900001, 900001, TRUE)
  ON CONFLICT (policy_name) DO NOTHING;
  IF NOT EXISTS (SELECT 1 FROM nexus_ops.business_notification_recipient_policy WHERE policy_name = 'default_private_chat' AND enabled) THEN
    RAISE EXCEPTION 'Phase 3D notification recipient policy is not configured';
  END IF;

  INSERT INTO nexus_ops.incoming_emails (source, message_id, sender, subject, body, received_at, has_attachments)
  VALUES ('phase3d-sql-test', 'sales-' || v_suffix, 'sales.sql@example.test', 'Routine sales', 'Synthetic routine sales fixture.', CURRENT_TIMESTAMP, FALSE)
  RETURNING email_id INTO v_email_id;
  INSERT INTO nexus_ops.classification_results (
    incoming_email_id, category, priority, summary, rationale,
    model_reported_confidence, confidence_type, model_name, model_digest,
    prompt_version, latency_ms
  ) VALUES (
    v_email_id, 'sales', 'normal', 'Routine sales fixture', 'Synthetic SQL regression fixture.',
    0.99, 'model_reported', 'phase3d-test', 'phase3d-digest', 'phase-3d-test', 1
  ) RETURNING classification_result_id INTO v_classification_id;
  SELECT * INTO v_attempt FROM nexus_ops.claim_business_routing(v_email_id, v_classification_id, 'sales', 'normal', 3);
  SELECT * INTO v_action FROM nexus_ops.persist_business_action_with_integration(
    v_attempt.routing_attempt_id, v_email_id, v_classification_id,
    'sales', 'normal', 'Routine sales fixture', 'other', FALSE, NULL, NULL
  );
  IF v_action.action_status <> 'accepted' OR v_action.action_type <> 'sales_lead' THEN
    RAISE EXCEPTION 'Routine sales action failed: %', row_to_json(v_action);
  END IF;
  SELECT notification_id INTO v_sales_notification_id
    FROM nexus_ops.notification_outbox
   WHERE idempotency_key = 'business:sales_lead:' || v_action.action_record_id || ':business_record_created';
  IF v_sales_notification_id IS NULL THEN RAISE EXCEPTION 'Routine notification idempotency failed'; END IF;

  SELECT * INTO v_duplicate FROM nexus_ops.persist_business_action_with_integration(
    v_attempt.routing_attempt_id, v_email_id, v_classification_id,
    'sales', 'normal', 'Routine sales fixture', 'other', FALSE, NULL, NULL
  );
  IF v_duplicate.action_status <> 'duplicate' THEN RAISE EXCEPTION 'Duplicate routing was not reported'; END IF;
  SELECT count(*) INTO v_outbox_count FROM nexus_ops.notification_outbox WHERE idempotency_key = 'business:sales_lead:' || v_action.action_record_id || ':business_record_created';
  IF v_outbox_count <> 1 THEN RAISE EXCEPTION 'Duplicate routing created another notification'; END IF;

  INSERT INTO nexus_ops.incoming_emails (source, message_id, sender, subject, body, received_at, has_attachments)
  VALUES ('phase3d-sql-test', 'finance-' || v_suffix, 'finance.sql@example.test', 'Urgent invoice', 'Synthetic urgent invoice fixture.', CURRENT_TIMESTAMP, FALSE)
  RETURNING email_id INTO v_finance_email_id;
  INSERT INTO nexus_ops.classification_results (
    incoming_email_id, category, priority, summary, rationale,
    model_reported_confidence, confidence_type, model_name, model_digest,
    prompt_version, latency_ms
  ) VALUES (
    v_finance_email_id, 'finance', 'urgent', 'Urgent invoice fixture', 'Synthetic SQL regression fixture.',
    0.99, 'model_reported', 'phase3d-test', 'phase3d-digest', 'phase-3d-test', 1
  ) RETURNING classification_result_id INTO v_finance_classification_id;
  SELECT * INTO v_finance_attempt FROM nexus_ops.claim_business_routing(v_finance_email_id, v_finance_classification_id, 'finance', 'urgent', 3);
  SELECT * INTO v_finance_action FROM nexus_ops.persist_business_action_with_integration(
    v_finance_attempt.routing_attempt_id, v_finance_email_id, v_finance_classification_id,
    'finance', 'urgent', 'Urgent invoice fixture', 'invoice', TRUE, 'HIGH_RISK_BUSINESS_REQUEST', 'Synthetic high-risk finance fixture.'
  );
  IF v_finance_action.action_status <> 'accepted' OR v_finance_action.action_type <> 'finance_request' THEN
    RAISE EXCEPTION 'Finance action was not category-specific: %', row_to_json(v_finance_action);
  END IF;
  SELECT bra.approval_id, ar.callback_token, ar.authorized_user_ids[1], ar.expected_chat_id
    INTO v_approval_id, v_token, v_user_id, v_chat_id
    FROM nexus_ops.business_routing_attempts bra
    JOIN nexus_ops.approval_requests ar ON ar.approval_id = bra.approval_id
   WHERE bra.routing_attempt_id = v_finance_attempt.routing_attempt_id;
  IF v_approval_id IS NULL OR v_token IS NULL THEN RAISE EXCEPTION 'Finance approval was not linked'; END IF;
  SELECT * INTO v_resolution FROM nexus_ops.resolve_approval_for_telegram(
    v_approval_id, v_token, 'approve', v_user_id, v_chat_id,
    'phase3d-sql-approve-' || v_suffix, 'synthetic regression'
  );
  IF v_resolution.resolution <> 'accepted' OR v_resolution.resulting_state <> 'approved' THEN
    RAISE EXCEPTION 'Approval resolution failed: %', row_to_json(v_resolution);
  END IF;
  IF NOT EXISTS (SELECT 1 FROM nexus_ops.finance_requests WHERE finance_request_id = v_finance_action.action_record_id AND review_status = 'approved_for_internal_followup') THEN
    RAISE EXCEPTION 'Approved finance record was not updated';
  END IF;

  SELECT no.notification_id INTO v_notification_id
    FROM nexus_ops.business_routing_attempts bra
    JOIN nexus_ops.notification_outbox no ON no.notification_id = bra.notification_id
   WHERE bra.routing_attempt_id = v_finance_attempt.routing_attempt_id;
  IF v_notification_id IS NULL THEN RAISE EXCEPTION 'Synthetic notification is missing'; END IF;
  LOOP
    SELECT * INTO v_claimed FROM nexus_ops.claim_notification_outbox(120) LIMIT 1;
    IF v_claimed.notification_id IS NULL THEN
      RAISE EXCEPTION 'Target notification was not claimable for retry test';
    END IF;
    EXIT WHEN v_claimed.notification_id IS NOT DISTINCT FROM v_notification_id;
    IF v_claimed.notification_id IS DISTINCT FROM v_sales_notification_id THEN
      RAISE EXCEPTION 'Outbox claim selected a row outside the regression fixture';
    END IF;
    PERFORM nexus_ops.record_notification_failure(v_claimed.notification_id, 'synthetic unrelated retry cleanup', 1, 5);
  END LOOP;
  SELECT * INTO v_failure FROM nexus_ops.record_notification_failure(v_notification_id, 'synthetic retry', 1, 5);
  IF v_failure.failure_status <> 'retryable_failure' THEN RAISE EXCEPTION 'Notification retry path failed: %', row_to_json(v_failure); END IF;

  RAISE NOTICE 'Phase 3D SQL regression passed: policy matrix, transactional category record/outbox creation, duplicate idempotency, approval linkage/application, and notification retry.';
END;
$$;

ROLLBACK;
