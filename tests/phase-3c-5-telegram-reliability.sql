\set ON_ERROR_STOP on
BEGIN;

DO $$
DECLARE
  v_claim RECORD;
  v_event_id BIGINT;
  v_offset BIGINT;
  v_count INTEGER;
BEGIN
  SELECT * INTO v_claim
    FROM nexus_ops.claim_telegram_polling_consumer('phase-3c-5-test', 45);
  IF v_claim.claim_status <> 'claimed' OR v_claim.next_update_offset <> 0 THEN
    RAISE EXCEPTION 'synthetic lease claim failed: %', row_to_json(v_claim);
  END IF;

  IF NOT nexus_ops.advance_telegram_polling_offset('phase-3c-5-test', v_claim.lease_token, 9001) THEN
    RAISE EXCEPTION 'synthetic high offset advancement failed';
  END IF;

  SELECT * INTO v_claim
    FROM nexus_ops.claim_telegram_polling_consumer('phase-3c-5-test', 45);
  IF v_claim.next_update_offset <> 9001 THEN
    RAISE EXCEPTION 'offset was not persisted: %', row_to_json(v_claim);
  END IF;

  IF NOT nexus_ops.advance_telegram_polling_offset('phase-3c-5-test', v_claim.lease_token, 8999) THEN
    RAISE EXCEPTION 'out-of-order lower offset was not safely handled';
  END IF;

  SELECT next_update_offset INTO v_offset
    FROM nexus_ops.telegram_polling_state
   WHERE consumer_name = 'phase-3c-5-test';
  IF v_offset <> 9001 THEN
    RAISE EXCEPTION 'offset regressed after out-of-order update: %', v_offset;
  END IF;

  v_event_id := nexus_ops.record_telegram_operational_event(
    'callback_acknowledged', 9001, 'synthetic-callback-id', NULL, NULL, NULL,
    '{"synthetic":true,"ack":"success"}'::JSONB
  );
  IF v_event_id IS NULL THEN
    RAISE EXCEPTION 'successful operational event was not recorded';
  END IF;

  PERFORM nexus_ops.record_telegram_operational_event(
    'callback_acknowledgement_failed', 9001, 'synthetic-callback-id', NULL,
    'TELEGRAM_CALLBACK_QUERY_EXPIRED_OR_INVALID',
    'synthetic redacted acknowledgement failure',
    '{"synthetic":true,"ack":"failure"}'::JSONB
  );

  SELECT count(*) INTO v_count
    FROM nexus_ops.telegram_operational_events
   WHERE update_id = 9001 AND callback_query_id = 'synthetic-callback-id';
  IF v_count <> 2 THEN
    RAISE EXCEPTION 'operational event count mismatch: %', v_count;
  END IF;

  RAISE NOTICE 'Phase 3C.5 reliability regression passed: offset persistence, monotonic out-of-order handling, and structured ack telemetry.';
END;
$$;

ROLLBACK;
