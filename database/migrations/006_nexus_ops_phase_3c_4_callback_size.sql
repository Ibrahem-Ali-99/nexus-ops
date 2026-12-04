\set ON_ERROR_STOP on
BEGIN;

-- Phase 3C.4 follow-up: use a separate exact opaque callback token so the
-- Telegram 64-byte callback_data limit never requires truncating a verifier.
CREATE TABLE IF NOT EXISTS nexus_ops.telegram_callback_token_policy (
  policy_name TEXT PRIMARY KEY CHECK (policy_name = 'exact_128_bit_opaque_token'),
  enabled_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

INSERT INTO nexus_ops.telegram_callback_token_policy (policy_name)
VALUES ('exact_128_bit_opaque_token')
ON CONFLICT (policy_name) DO NOTHING;

ALTER TABLE nexus_ops.approval_requests
  ADD COLUMN IF NOT EXISTS callback_token TEXT;

UPDATE nexus_ops.approval_requests
   SET callback_token = md5('nexus-ops-callback:' || approval_id::TEXT || ':' || token_hash)
 WHERE callback_token IS NULL;

ALTER TABLE nexus_ops.approval_requests
  ALTER COLUMN callback_token SET NOT NULL;

ALTER TABLE nexus_ops.approval_requests
  ADD CONSTRAINT approval_requests_callback_token_check
  CHECK (callback_token ~ '^[0-9a-f]{32}$');

ALTER TABLE nexus_ops.approval_requests
  ADD CONSTRAINT approval_requests_callback_token_unique UNIQUE (callback_token);

CREATE OR REPLACE FUNCTION nexus_ops.resolve_approval_for_telegram(
  p_approval_id BIGINT,
  p_token_hash TEXT,
  p_decision TEXT,
  p_actor_user_id BIGINT,
  p_chat_id BIGINT,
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
     OR p_actor_user_id IS NULL OR p_chat_id IS NULL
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

  IF v_request.callback_token <> p_token_hash THEN
    INSERT INTO nexus_ops.approval_events AS ae
      (approval_id, event_type, actor_user_id, replay_key, response_source, metadata)
    VALUES
      (p_approval_id, 'invalid_token', p_actor_user_id, p_replay_key,
       'telegram', jsonb_build_object('decision', p_decision, 'chat_id', p_chat_id))
    RETURNING ae.approval_event_id INTO v_event_id;
    RETURN QUERY SELECT 'invalid_token'::TEXT, v_request.state, v_event_id;
    RETURN;
  END IF;

  IF NOT (p_actor_user_id = ANY(v_request.authorized_user_ids))
     OR p_chat_id <> v_request.expected_chat_id THEN
    INSERT INTO nexus_ops.approval_events AS ae
      (approval_id, event_type, actor_user_id, replay_key, response_source, metadata)
    VALUES
      (p_approval_id, 'unauthorized', p_actor_user_id, p_replay_key,
       'telegram', jsonb_build_object(
         'decision', p_decision,
         'chat_id', p_chat_id,
         'chat_matches', p_chat_id = v_request.expected_chat_id,
         'user_authorized', p_actor_user_id = ANY(v_request.authorized_user_ids)
       ))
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

COMMIT;

