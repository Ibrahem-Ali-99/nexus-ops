\set ON_ERROR_STOP on
BEGIN;

-- Phase 3B migration. Apply only after reviewing the inactive workflows and
-- role grants. No Telegram bot token is stored by this migration.
CREATE SCHEMA IF NOT EXISTS nexus_ops;

CREATE TABLE IF NOT EXISTS nexus_ops.approval_requests (
  approval_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  token_hash TEXT NOT NULL UNIQUE CHECK (btrim(token_hash) <> ''),
  entity_type TEXT NOT NULL CHECK (btrim(entity_type) <> ''),
  entity_id TEXT NOT NULL CHECK (btrim(entity_id) <> ''),
  requested_action TEXT NOT NULL CHECK (requested_action IN ('approve', 'reject', 'review')),
  authorized_user_ids BIGINT[] NOT NULL CHECK (cardinality(authorized_user_ids) > 0),
  expected_chat_id BIGINT NOT NULL,
  state TEXT NOT NULL DEFAULT 'pending'
    CHECK (state IN ('pending', 'approved', 'rejected', 'review', 'expired')),
  expires_at TIMESTAMPTZ NOT NULL,
  responded_at TIMESTAMPTZ NULL,
  responded_by_user_id BIGINT NULL,
  response_source TEXT NULL CHECK (response_source IS NULL OR btrim(response_source) <> ''),
  decision_reason TEXT NULL CHECK (decision_reason IS NULL OR char_length(decision_reason) <= 1000),
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE INDEX IF NOT EXISTS idx_approval_requests_pending_expiry
  ON nexus_ops.approval_requests (state, expires_at);

CREATE TABLE IF NOT EXISTS nexus_ops.approval_events (
  approval_event_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  approval_id BIGINT NOT NULL
    REFERENCES nexus_ops.approval_requests (approval_id) ON DELETE CASCADE,
  event_type TEXT NOT NULL CHECK (event_type IN (
    'created', 'approved', 'rejected', 'review', 'expired', 'unauthorized', 'invalid_token', 'replayed'
  )),
  actor_user_id BIGINT NULL,
  replay_key TEXT NOT NULL CHECK (btrim(replay_key) <> ''),
  response_source TEXT NULL,
  metadata JSONB NOT NULL DEFAULT '{}'::jsonb
    CHECK (jsonb_typeof(metadata) = 'object'),
  occurred_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT uq_approval_events_replay UNIQUE (approval_id, replay_key)
);

ALTER TABLE nexus_ops.approval_events
  DROP CONSTRAINT IF EXISTS approval_events_event_type_check;
ALTER TABLE nexus_ops.approval_events
  ADD CONSTRAINT approval_events_event_type_check
  CHECK (event_type IN (
    'created', 'approved', 'rejected', 'review', 'expired', 'unauthorized', 'invalid_token', 'replayed'
  ));

CREATE INDEX IF NOT EXISTS idx_approval_events_approval_time
  ON nexus_ops.approval_events (approval_id, occurred_at);

CREATE TABLE IF NOT EXISTS nexus_ops.notification_outbox (
  notification_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  event_id TEXT NOT NULL CHECK (btrim(event_id) <> ''),
  approval_id BIGINT NULL
    REFERENCES nexus_ops.approval_requests (approval_id) ON DELETE SET NULL,
  notification_type TEXT NOT NULL CHECK (btrim(notification_type) <> ''),
  recipient_user_id BIGINT NOT NULL,
  recipient_chat_id BIGINT NOT NULL,
  payload JSONB NOT NULL CHECK (jsonb_typeof(payload) = 'object'),
  idempotency_key TEXT NOT NULL UNIQUE CHECK (btrim(idempotency_key) <> ''),
  status TEXT NOT NULL DEFAULT 'pending'
    CHECK (status IN ('pending', 'claimed', 'sent', 'failed', 'dead')),
  attempt_count INTEGER NOT NULL DEFAULT 0 CHECK (attempt_count BETWEEN 0 AND 20),
  available_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  claimed_at TIMESTAMPTZ NULL,
  lease_until TIMESTAMPTZ NULL,
  sent_at TIMESTAMPTZ NULL,
  provider_message_id TEXT NULL,
  last_error TEXT NULL CHECK (last_error IS NULL OR char_length(last_error) <= 2000),
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE INDEX IF NOT EXISTS idx_notification_outbox_dispatch
  ON nexus_ops.notification_outbox (status, available_at, notification_id);
CREATE INDEX IF NOT EXISTS idx_notification_outbox_approval
  ON nexus_ops.notification_outbox (approval_id, created_at);

CREATE TABLE IF NOT EXISTS nexus_ops.telegram_polling_state (
  consumer_name TEXT PRIMARY KEY CHECK (btrim(consumer_name) <> ''),
  next_update_offset BIGINT NOT NULL DEFAULT 0 CHECK (next_update_offset >= 0),
  lease_token TEXT NULL,
  lease_until TIMESTAMPTZ NULL,
  last_polled_at TIMESTAMPTZ NULL,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE OR REPLACE FUNCTION nexus_ops.enqueue_notification(
  p_event_id TEXT,
  p_approval_id BIGINT,
  p_notification_type TEXT,
  p_recipient_user_id BIGINT,
  p_recipient_chat_id BIGINT,
  p_payload JSONB,
  p_idempotency_key TEXT
)
RETURNS TABLE (enqueue_status TEXT, notification_id BIGINT)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = nexus_ops, pg_catalog
AS $$
BEGIN
  INSERT INTO nexus_ops.notification_outbox AS no (
    event_id, approval_id, notification_type, recipient_user_id,
    recipient_chat_id, payload, idempotency_key
  ) VALUES (
    p_event_id, p_approval_id, p_notification_type, p_recipient_user_id,
    p_recipient_chat_id, p_payload, p_idempotency_key
  )
  ON CONFLICT (idempotency_key) DO NOTHING
  RETURNING no.notification_id INTO notification_id;

  IF notification_id IS NULL THEN
    SELECT o.notification_id INTO notification_id
      FROM nexus_ops.notification_outbox AS o
     WHERE o.idempotency_key = p_idempotency_key;
    RETURN QUERY SELECT 'duplicate'::TEXT, notification_id;
  ELSE
    RETURN QUERY SELECT 'enqueued'::TEXT, notification_id;
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION nexus_ops.record_notification_failure(
  p_notification_id BIGINT,
  p_error TEXT,
  p_retry_delay_seconds INTEGER DEFAULT 60,
  p_max_attempts INTEGER DEFAULT 5
)
RETURNS TABLE (failure_status TEXT, attempt_count INTEGER)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = nexus_ops, pg_catalog
AS $$
DECLARE
  v_attempt_count INTEGER;
BEGIN
  UPDATE nexus_ops.notification_outbox AS no
     SET status = CASE WHEN no.attempt_count >= p_max_attempts THEN 'dead' ELSE 'pending' END,
         available_at = CASE
           WHEN no.attempt_count >= p_max_attempts THEN CURRENT_TIMESTAMP
           ELSE CURRENT_TIMESTAMP + make_interval(secs => GREATEST(p_retry_delay_seconds, 1))
         END,
         lease_until = NULL,
         last_error = left(COALESCE(p_error, 'notification delivery failed'), 2000),
         updated_at = CURRENT_TIMESTAMP
   WHERE no.notification_id = p_notification_id
     AND no.status = 'claimed'
  RETURNING no.attempt_count INTO v_attempt_count;

  IF v_attempt_count IS NULL THEN
    RETURN QUERY SELECT 'not_claimed'::TEXT, NULL::INTEGER;
  ELSIF v_attempt_count >= p_max_attempts THEN
    RETURN QUERY SELECT 'dead'::TEXT, v_attempt_count;
  ELSE
    RETURN QUERY SELECT 'retryable_failure'::TEXT, v_attempt_count;
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION nexus_ops.claim_telegram_polling_consumer(
  p_consumer_name TEXT,
  p_lease_seconds INTEGER DEFAULT 45
)
RETURNS TABLE (claim_status TEXT, consumer_name TEXT, lease_token TEXT, next_update_offset BIGINT)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = nexus_ops, pg_catalog
AS $$
DECLARE
  v_state nexus_ops.telegram_polling_state%ROWTYPE;
  v_token TEXT;
BEGIN
  INSERT INTO nexus_ops.telegram_polling_state (consumer_name)
  VALUES (p_consumer_name)
  ON CONFLICT ON CONSTRAINT telegram_polling_state_pkey DO NOTHING;

  SELECT * INTO v_state
    FROM nexus_ops.telegram_polling_state
   WHERE telegram_polling_state.consumer_name = p_consumer_name
   FOR UPDATE;

  IF v_state.lease_until IS NOT NULL AND v_state.lease_until > CURRENT_TIMESTAMP THEN
    RETURN QUERY SELECT 'busy'::TEXT, v_state.consumer_name, NULL::TEXT, v_state.next_update_offset;
    RETURN;
  END IF;

  v_token := md5(clock_timestamp()::TEXT || random()::TEXT || pg_backend_pid()::TEXT);
  UPDATE nexus_ops.telegram_polling_state
     SET lease_token = v_token,
         lease_until = CURRENT_TIMESTAMP + make_interval(secs => GREATEST(p_lease_seconds, 5)),
         last_polled_at = CURRENT_TIMESTAMP,
         updated_at = CURRENT_TIMESTAMP
   WHERE telegram_polling_state.consumer_name = p_consumer_name;

  RETURN QUERY SELECT 'claimed'::TEXT, p_consumer_name, v_token, v_state.next_update_offset;
END;
$$;

CREATE OR REPLACE FUNCTION nexus_ops.advance_telegram_polling_offset(
  p_consumer_name TEXT,
  p_lease_token TEXT,
  p_next_update_offset BIGINT
)
RETURNS BOOLEAN
LANGUAGE sql
SECURITY DEFINER
SET search_path = nexus_ops, pg_catalog
AS $$
  UPDATE nexus_ops.telegram_polling_state
     SET next_update_offset = GREATEST(next_update_offset, p_next_update_offset),
         lease_until = NULL,
         lease_token = NULL,
         updated_at = CURRENT_TIMESTAMP
   WHERE consumer_name = p_consumer_name
     AND lease_token = p_lease_token
     AND lease_until >= CURRENT_TIMESTAMP
     AND p_next_update_offset >= 0
  RETURNING TRUE;
$$;

CREATE OR REPLACE FUNCTION nexus_ops.release_telegram_polling_consumer(
  p_consumer_name TEXT,
  p_lease_token TEXT
)
RETURNS BOOLEAN
LANGUAGE sql
SECURITY DEFINER
SET search_path = nexus_ops, pg_catalog
AS $$
  UPDATE nexus_ops.telegram_polling_state
     SET lease_until = NULL,
         lease_token = NULL,
         updated_at = CURRENT_TIMESTAMP
   WHERE consumer_name = p_consumer_name
     AND lease_token = p_lease_token
  RETURNING TRUE;
$$;

DROP FUNCTION IF EXISTS nexus_ops.resolve_approval(BIGINT, TEXT, BIGINT, TEXT, TEXT);

CREATE OR REPLACE FUNCTION nexus_ops.resolve_approval(
  p_approval_id BIGINT,
  p_token_hash TEXT,
  p_decision TEXT,
  p_actor_user_id BIGINT,
  p_replay_key TEXT,
  p_reason TEXT DEFAULT NULL
)
RETURNS TABLE (resolution TEXT, resulting_state TEXT, approval_event_id BIGINT)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = nexus_ops, pg_catalog
AS $$
DECLARE
  v_request nexus_ops.approval_requests%ROWTYPE;
  v_event_id BIGINT;
  v_state TEXT;
BEGIN
  IF p_token_hash IS NULL OR btrim(p_token_hash) = ''
     OR p_decision NOT IN ('approve', 'reject', 'review')
     OR p_replay_key IS NULL OR btrim(p_replay_key) = '' THEN
    RETURN QUERY SELECT 'invalid'::TEXT, NULL::TEXT, NULL::BIGINT;
    RETURN;
  END IF;

  SELECT * INTO v_request
    FROM nexus_ops.approval_requests
   WHERE approval_id = p_approval_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RETURN QUERY SELECT 'not_found'::TEXT, NULL::TEXT, NULL::BIGINT;
    RETURN;
  END IF;

  IF EXISTS (
    SELECT 1 FROM nexus_ops.approval_events
     WHERE approval_id = p_approval_id AND replay_key = p_replay_key
  ) THEN
    RETURN QUERY SELECT 'replayed'::TEXT, v_request.state, NULL::BIGINT;
    RETURN;
  END IF;

  IF v_request.token_hash <> p_token_hash THEN
    INSERT INTO nexus_ops.approval_events AS ae
      (approval_id, event_type, actor_user_id, replay_key, response_source, metadata)
    VALUES
      (p_approval_id, 'invalid_token', p_actor_user_id, p_replay_key,
       'telegram', jsonb_build_object('decision', p_decision))
    RETURNING ae.approval_event_id INTO v_event_id;
    RETURN QUERY SELECT 'invalid_token'::TEXT, v_request.state, v_event_id;
    RETURN;
  END IF;

  IF NOT (p_actor_user_id = ANY(v_request.authorized_user_ids)) THEN
    INSERT INTO nexus_ops.approval_events AS ae
      (approval_id, event_type, actor_user_id, replay_key, response_source, metadata)
    VALUES
      (p_approval_id, 'unauthorized', p_actor_user_id, p_replay_key,
       'telegram', jsonb_build_object('decision', p_decision))
    RETURNING ae.approval_event_id INTO v_event_id;
    RETURN QUERY SELECT 'unauthorized'::TEXT, v_request.state, v_event_id;
    RETURN;
  END IF;

  IF v_request.state <> 'pending' THEN
    INSERT INTO nexus_ops.approval_events AS ae
      (approval_id, event_type, actor_user_id, replay_key, response_source, metadata)
    VALUES
      (p_approval_id, 'replayed', p_actor_user_id, p_replay_key,
       'telegram', jsonb_build_object('state', v_request.state))
    RETURNING ae.approval_event_id INTO v_event_id;
    RETURN QUERY SELECT 'terminal'::TEXT, v_request.state, v_event_id;
    RETURN;
  END IF;

  IF v_request.expires_at <= CURRENT_TIMESTAMP THEN
    UPDATE nexus_ops.approval_requests
       SET state = 'expired', updated_at = CURRENT_TIMESTAMP
     WHERE approval_id = p_approval_id;
    INSERT INTO nexus_ops.approval_events AS ae
      (approval_id, event_type, actor_user_id, replay_key, response_source, metadata)
    VALUES
      (p_approval_id, 'expired', p_actor_user_id, p_replay_key,
       'telegram', jsonb_build_object('decision', p_decision))
    RETURNING ae.approval_event_id INTO v_event_id;
    RETURN QUERY SELECT 'expired'::TEXT, 'expired'::TEXT, v_event_id;
    RETURN;
  END IF;

  v_state := CASE p_decision
    WHEN 'approve' THEN 'approved'
    WHEN 'reject' THEN 'rejected'
    ELSE 'review'
  END;

  UPDATE nexus_ops.approval_requests
     SET state = v_state,
         responded_at = CURRENT_TIMESTAMP,
         responded_by_user_id = p_actor_user_id,
         response_source = 'telegram',
         decision_reason = p_reason,
         updated_at = CURRENT_TIMESTAMP
   WHERE approval_id = p_approval_id AND state = 'pending';

  INSERT INTO nexus_ops.approval_events AS ae
    (approval_id, event_type, actor_user_id, replay_key, response_source, metadata)
  VALUES
    (p_approval_id, v_state, p_actor_user_id, p_replay_key,
     'telegram', jsonb_build_object('reason_present', p_reason IS NOT NULL))
  RETURNING ae.approval_event_id INTO v_event_id;

  RETURN QUERY SELECT 'accepted'::TEXT, v_state, v_event_id;
END;
$$;

CREATE OR REPLACE FUNCTION nexus_ops.claim_notification_outbox(
  p_lease_seconds INTEGER DEFAULT 120
)
RETURNS SETOF nexus_ops.notification_outbox
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = nexus_ops, pg_catalog
AS $$
BEGIN
  UPDATE nexus_ops.notification_outbox AS expired
     SET status = 'dead',
         lease_until = NULL,
         last_error = COALESCE(last_error, 'notification retry limit reached'),
         updated_at = CURRENT_TIMESTAMP
   WHERE expired.status = 'claimed'
     AND expired.lease_until < CURRENT_TIMESTAMP
     AND expired.attempt_count >= 20;

  RETURN QUERY
  WITH candidate AS (
    SELECT notification_id
      FROM nexus_ops.notification_outbox
     WHERE attempt_count < 20
       AND ((status = 'pending' AND available_at <= CURRENT_TIMESTAMP)
        OR (status = 'claimed' AND lease_until < CURRENT_TIMESTAMP))
     ORDER BY notification_id
     FOR UPDATE SKIP LOCKED
     LIMIT 1
  )
  UPDATE nexus_ops.notification_outbox AS o
     SET status = 'claimed',
         attempt_count = o.attempt_count + 1,
         claimed_at = CURRENT_TIMESTAMP,
         lease_until = CURRENT_TIMESTAMP + make_interval(secs => p_lease_seconds),
         updated_at = CURRENT_TIMESTAMP
    FROM candidate
   WHERE o.notification_id = candidate.notification_id
  RETURNING o.*;
END;
$$;

CREATE OR REPLACE FUNCTION nexus_ops.record_notification_delivery(
  p_notification_id BIGINT,
  p_provider_message_id TEXT
)
RETURNS BOOLEAN
LANGUAGE sql
SECURITY DEFINER
SET search_path = nexus_ops, pg_catalog
AS $$
  UPDATE nexus_ops.notification_outbox
     SET status = 'sent',
         sent_at = COALESCE(sent_at, CURRENT_TIMESTAMP),
         provider_message_id = COALESCE(provider_message_id, p_provider_message_id),
         lease_until = NULL,
         updated_at = CURRENT_TIMESTAMP
   WHERE notification_id = p_notification_id
     AND status IN ('claimed', 'pending')
  RETURNING TRUE;
$$;

COMMIT;
