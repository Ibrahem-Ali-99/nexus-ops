\set ON_ERROR_STOP on
BEGIN;

DO $$
DECLARE
  v_request_id BIGINT;
  v_result RECORD;
  v_outbox_id BIGINT;
  v_claim RECORD;
  v_second_claim RECORD;
BEGIN
  INSERT INTO nexus_ops.approval_requests (
    token_hash, entity_type, entity_id, requested_action,
    authorized_user_ids, expected_chat_id, expires_at
  ) VALUES (
    'synthetic-token-hash-approve', 'synthetic', 'approve-1', 'approve',
    ARRAY[11001]::BIGINT[], 22001, CURRENT_TIMESTAMP + INTERVAL '10 minutes'
  ) RETURNING approval_id INTO v_request_id;

  SELECT * INTO v_result FROM nexus_ops.resolve_approval(
    v_request_id, 'synthetic-token-hash-approve', 'approve', 11001, 'callback-approve', NULL
  );
  IF v_result.resolution <> 'accepted' OR v_result.resulting_state <> 'approved' THEN
    RAISE EXCEPTION 'successful approval failed: %', row_to_json(v_result);
  END IF;

  SELECT * INTO v_result FROM nexus_ops.resolve_approval(
    v_request_id, 'synthetic-token-hash-approve', 'approve', 11001, 'callback-approve', NULL
  );
  IF v_result.resolution <> 'replayed' THEN
    RAISE EXCEPTION 'duplicate callback was not rejected as replayed: %', row_to_json(v_result);
  END IF;

  INSERT INTO nexus_ops.approval_requests (
    token_hash, entity_type, entity_id, requested_action,
    authorized_user_ids, expected_chat_id, expires_at
  ) VALUES (
    'synthetic-token-hash-reject', 'synthetic', 'reject-1', 'reject',
    ARRAY[11001]::BIGINT[], 22001, CURRENT_TIMESTAMP + INTERVAL '10 minutes'
  ) RETURNING approval_id INTO v_request_id;

  SELECT * INTO v_result FROM nexus_ops.resolve_approval(
    v_request_id, 'synthetic-token-hash-reject', 'reject', 99001, 'callback-unauthorized', NULL
  );
  IF v_result.resolution <> 'unauthorized' THEN
    RAISE EXCEPTION 'unauthorized callback was not rejected: %', row_to_json(v_result);
  END IF;

  SELECT * INTO v_result FROM nexus_ops.resolve_approval(
    v_request_id, 'wrong-token-hash', 'reject', 11001, 'callback-invalid-token', NULL
  );
  IF v_result.resolution <> 'invalid_token' THEN
    RAISE EXCEPTION 'invalid token was not rejected: %', row_to_json(v_result);
  END IF;

  SELECT * INTO v_result FROM nexus_ops.resolve_approval(
    v_request_id, 'synthetic-token-hash-reject', 'reject', 11001, 'callback-reject', NULL
  );
  IF v_result.resolution <> 'accepted' OR v_result.resulting_state <> 'rejected' THEN
    RAISE EXCEPTION 'successful rejection failed: %', row_to_json(v_result);
  END IF;

  INSERT INTO nexus_ops.approval_requests (
    token_hash, entity_type, entity_id, requested_action,
    authorized_user_ids, expected_chat_id, expires_at
  ) VALUES (
    'synthetic-token-hash-expired', 'synthetic', 'expired-1', 'review',
    ARRAY[11001]::BIGINT[], 22001, CURRENT_TIMESTAMP - INTERVAL '1 second'
  ) RETURNING approval_id INTO v_request_id;

  SELECT * INTO v_result FROM nexus_ops.resolve_approval(
    v_request_id, 'synthetic-token-hash-expired', 'review', 11001, 'callback-expired', NULL
  );
  IF v_result.resolution <> 'expired' OR v_result.resulting_state <> 'expired' THEN
    RAISE EXCEPTION 'expired approval was not closed: %', row_to_json(v_result);
  END IF;

  SELECT * INTO v_result FROM nexus_ops.enqueue_notification(
    'synthetic-event-1', NULL, 'approval_request', 11001, 22001,
    '{"summary":"synthetic redacted summary","severity":"normal"}'::JSONB,
    'synthetic-idempotency-1'
  );
  IF v_result.enqueue_status <> 'enqueued' THEN
    RAISE EXCEPTION 'outbox enqueue failed: %', row_to_json(v_result);
  END IF;
  v_outbox_id := v_result.notification_id;

  SELECT * INTO v_result FROM nexus_ops.enqueue_notification(
    'synthetic-event-1', NULL, 'approval_request', 11001, 22001,
    '{"summary":"synthetic redacted summary","severity":"normal"}'::JSONB,
    'synthetic-idempotency-1'
  );
  IF v_result.enqueue_status <> 'duplicate' OR v_result.notification_id <> v_outbox_id THEN
    RAISE EXCEPTION 'duplicate outbox enqueue was not idempotent: %', row_to_json(v_result);
  END IF;

  SELECT * INTO v_claim FROM nexus_ops.claim_notification_outbox(120);
  IF v_claim.notification_id IS DISTINCT FROM v_outbox_id OR v_claim.status IS DISTINCT FROM 'claimed' THEN
    RAISE EXCEPTION 'outbox claim did not select the regression fixture';
  END IF;

  SELECT * INTO v_result FROM nexus_ops.record_notification_failure(v_outbox_id, 'synthetic failure', 1, 5);
  IF v_result.failure_status <> 'retryable_failure' THEN
    RAISE EXCEPTION 'retryable notification failure was not recorded: %', row_to_json(v_result);
  END IF;

  SELECT * INTO v_claim FROM nexus_ops.claim_telegram_polling_consumer('synthetic-consumer', 45);
  IF v_claim.claim_status <> 'claimed' OR v_claim.next_update_offset <> 0 THEN
    RAISE EXCEPTION 'first polling lease claim failed: %', row_to_json(v_claim);
  END IF;

  SELECT * INTO v_second_claim FROM nexus_ops.claim_telegram_polling_consumer('synthetic-consumer', 45);
  IF v_second_claim.claim_status <> 'busy' THEN
    RAISE EXCEPTION 'single-consumer protection failed: %', row_to_json(v_second_claim);
  END IF;

  IF NOT nexus_ops.advance_telegram_polling_offset('synthetic-consumer', v_claim.lease_token, 7002) THEN
    RAISE EXCEPTION 'polling offset advancement failed';
  END IF;

  SELECT * INTO v_claim FROM nexus_ops.claim_telegram_polling_consumer('synthetic-consumer', 45);
  IF v_claim.claim_status <> 'claimed' OR v_claim.next_update_offset <> 7002 THEN
    RAISE EXCEPTION 'polling offset recovery failed: %', row_to_json(v_claim);
  END IF;

  IF NOT nexus_ops.release_telegram_polling_consumer('synthetic-consumer', v_claim.lease_token) THEN
    RAISE EXCEPTION 'polling lease release failed';
  END IF;

  RAISE NOTICE 'Phase 3B synthetic regression cases passed: approval, rejection, unauthorized, invalid token, expiry, replay, outbox idempotency/retry, single-consumer polling, offset recovery, and restart-safe persistence primitives.';
END;
$$;

ROLLBACK;
