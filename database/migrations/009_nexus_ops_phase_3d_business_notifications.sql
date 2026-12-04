\set ON_ERROR_STOP on
\set QUIET 1
\getenv nexus_ops_app_role NEXUS_OPS_DB_ROLE
\if :{?nexus_ops_app_role}
\else
\quit 3
\endif
BEGIN;

-- Phase 3D: connect internal business actions to durable Telegram notifications
-- and approval requests. No provider call is made by this migration.

CREATE TABLE IF NOT EXISTS nexus_ops.business_approval_policies (
  category TEXT PRIMARY KEY CHECK (category IN ('sales', 'finance', 'support', 'operations', 'spam', 'other')),
  approval_requirement TEXT NOT NULL CHECK (approval_requirement IN ('never', 'conditional', 'always')),
  notify_routine BOOLEAN NOT NULL DEFAULT TRUE,
  policy_version TEXT NOT NULL,
  policy_description TEXT NOT NULL CHECK (btrim(policy_description) <> ''),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

INSERT INTO nexus_ops.business_approval_policies (
  category, approval_requirement, notify_routine, policy_version, policy_description
) VALUES
  ('sales', 'conditional', TRUE, 'phase-3d-v1', 'Create a sales lead automatically; require approval for urgent, high-risk, ambiguous, or low-confidence requests.'),
  ('finance', 'always', TRUE, 'phase-3d-v1', 'Create an internal finance request and require human approval before internal follow-up.'),
  ('support', 'conditional', TRUE, 'phase-3d-v1', 'Create a support ticket automatically; require approval for urgent, high-risk, ambiguous, or low-confidence requests.'),
  ('operations', 'conditional', TRUE, 'phase-3d-v1', 'Create an operations task automatically; require approval for urgent, high-risk, ambiguous, or low-confidence requests.'),
  ('spam', 'never', TRUE, 'phase-3d-v1', 'Quarantine reversibly without human approval; emit an informational notification.'),
  ('other', 'always', TRUE, 'phase-3d-v1', 'Create a human-review record and require an explicit review decision.')
ON CONFLICT (category) DO UPDATE SET
  approval_requirement = EXCLUDED.approval_requirement,
  notify_routine = EXCLUDED.notify_routine,
  policy_version = EXCLUDED.policy_version,
  policy_description = EXCLUDED.policy_description,
  updated_at = CURRENT_TIMESTAMP;

CREATE TABLE IF NOT EXISTS nexus_ops.business_notification_recipient_policy (
  policy_name TEXT PRIMARY KEY CHECK (policy_name = 'default_private_chat'),
  recipient_user_id BIGINT NOT NULL,
  recipient_chat_id BIGINT NOT NULL,
  enabled BOOLEAN NOT NULL DEFAULT TRUE,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

-- Preserve the already-authorized private chat on this instance without
-- storing a bot credential. Fresh installations require an explicit operator
-- configuration before approval notifications can be created.
INSERT INTO nexus_ops.business_notification_recipient_policy (
  policy_name, recipient_user_id, recipient_chat_id
)
SELECT 'default_private_chat', authorized_user_ids[1], expected_chat_id
  FROM nexus_ops.approval_requests
 WHERE cardinality(authorized_user_ids) > 0
 ORDER BY approval_id DESC
 LIMIT 1
ON CONFLICT (policy_name) DO NOTHING;

ALTER TABLE nexus_ops.business_routing_attempts
  ADD COLUMN IF NOT EXISTS approval_id BIGINT NULL
    REFERENCES nexus_ops.approval_requests (approval_id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS notification_id BIGINT NULL
    REFERENCES nexus_ops.notification_outbox (notification_id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS approval_required BOOLEAN NOT NULL DEFAULT FALSE;

CREATE UNIQUE INDEX IF NOT EXISTS uq_business_approval_entity
  ON nexus_ops.approval_requests (entity_type, entity_id)
  WHERE entity_type IN ('sales_lead', 'finance_request', 'support_ticket', 'operations_task', 'spam_quarantine', 'human_review');

CREATE OR REPLACE FUNCTION nexus_ops.apply_business_approval_decision(
  p_approval_id BIGINT,
  p_state TEXT
)
RETURNS TEXT
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = nexus_ops, pg_catalog
AS $$
DECLARE
  v_request nexus_ops.approval_requests%ROWTYPE;
  v_entity_id BIGINT;
  v_rows INTEGER;
BEGIN
  SELECT * INTO v_request
    FROM nexus_ops.approval_requests
   WHERE approval_id = p_approval_id;
  IF NOT FOUND OR p_state NOT IN ('approved', 'rejected', 'review') THEN
    RAISE EXCEPTION 'BUSINESS_APPROVAL_CONTEXT_INVALID';
  END IF;

  IF v_request.entity_type NOT IN ('sales_lead', 'finance_request', 'support_ticket', 'operations_task', 'spam_quarantine', 'human_review')
     OR v_request.entity_id !~ '^[0-9]+$' THEN
    RAISE EXCEPTION 'BUSINESS_RECORD_LINK_INVALID';
  END IF;
  v_entity_id := v_request.entity_id::BIGINT;

  IF v_request.entity_type = 'sales_lead' THEN
    UPDATE nexus_ops.sales_leads SET follow_up_status = CASE p_state WHEN 'approved' THEN 'qualified' WHEN 'rejected' THEN 'closed' ELSE 'pending_review' END, updated_at = CURRENT_TIMESTAMP WHERE sales_lead_id = v_entity_id;
  ELSIF v_request.entity_type = 'finance_request' THEN
    UPDATE nexus_ops.finance_requests SET review_status = CASE p_state WHEN 'approved' THEN 'approved_for_internal_followup' WHEN 'rejected' THEN 'closed' ELSE 'in_review' END, updated_at = CURRENT_TIMESTAMP WHERE finance_request_id = v_entity_id;
  ELSIF v_request.entity_type = 'support_ticket' THEN
    UPDATE nexus_ops.support_tickets SET ticket_status = CASE p_state WHEN 'approved' THEN 'in_progress' WHEN 'rejected' THEN 'closed' ELSE 'open' END, updated_at = CURRENT_TIMESTAMP WHERE support_ticket_id = v_entity_id;
  ELSIF v_request.entity_type = 'operations_task' THEN
    UPDATE nexus_ops.operations_tasks SET completion_status = CASE p_state WHEN 'approved' THEN 'in_progress' WHEN 'rejected' THEN 'cancelled' ELSE 'pending' END, updated_at = CURRENT_TIMESTAMP WHERE operations_task_id = v_entity_id;
  ELSIF v_request.entity_type = 'spam_quarantine' THEN
    UPDATE nexus_ops.spam_quarantine SET quarantine_status = CASE p_state WHEN 'approved' THEN 'released' WHEN 'rejected' THEN 'quarantined' ELSE 'review' END, updated_at = CURRENT_TIMESTAMP WHERE quarantine_id = v_entity_id;
  ELSE
    UPDATE nexus_ops.human_review_queue SET review_status = CASE p_state WHEN 'approved' THEN 'resolved' WHEN 'rejected' THEN 'dismissed' ELSE 'in_progress' END, updated_at = CURRENT_TIMESTAMP WHERE review_id = v_entity_id;
  END IF;

  GET DIAGNOSTICS v_rows = ROW_COUNT;
  IF v_rows <> 1 THEN
    RAISE EXCEPTION 'BUSINESS_RECORD_NOT_FOUND:%:%', v_request.entity_type, v_request.entity_id;
  END IF;
  RETURN 'applied';
END;
$$;

CREATE OR REPLACE FUNCTION nexus_ops.persist_business_action_with_integration(
  p_routing_attempt_id BIGINT,
  p_incoming_email_id BIGINT,
  p_classification_result_id BIGINT,
  p_category TEXT,
  p_priority TEXT,
  p_summary TEXT,
  p_request_type TEXT,
  p_force_review BOOLEAN,
  p_review_reason_code TEXT,
  p_review_reason_description TEXT
)
RETURNS TABLE (
  action_status TEXT,
  action_type TEXT,
  action_record_id BIGINT,
  processing_event_id BIGINT
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = nexus_ops, pg_catalog
AS $$
DECLARE
  v_action RECORD;
  v_policy nexus_ops.business_approval_policies%ROWTYPE;
  v_recipient nexus_ops.business_notification_recipient_policy%ROWTYPE;
  v_attempt nexus_ops.business_routing_attempts%ROWTYPE;
  v_approval_id BIGINT;
  v_notification_id BIGINT;
  v_event_id BIGINT;
  v_token TEXT;
  v_category TEXT := lower(btrim(coalesce(p_category, 'other')));
  v_priority TEXT := lower(btrim(coalesce(p_priority, 'normal')));
  v_summary TEXT := left(coalesce(nullif(btrim(p_summary), ''), nullif(btrim(p_review_reason_description), ''), 'Business record requires attention.'), 1000);
  v_requires_approval BOOLEAN;
  v_notification_type TEXT;
  v_required_action TEXT;
  v_payload JSONB;
  v_enqueue RECORD;
BEGIN
  SELECT * INTO v_action
    FROM nexus_ops.persist_business_action(
      p_routing_attempt_id, p_incoming_email_id, p_classification_result_id,
      p_category, p_priority, p_summary, p_request_type, p_force_review,
      p_review_reason_code, p_review_reason_description
    );

  IF v_action.action_status = 'duplicate' THEN
    RETURN QUERY SELECT v_action.action_status, v_action.action_type, v_action.action_record_id, v_action.processing_event_id;
    RETURN;
  END IF;
  IF v_action.action_status <> 'accepted' OR v_action.action_record_id IS NULL THEN
    RETURN QUERY SELECT v_action.action_status, v_action.action_type, v_action.action_record_id, v_action.processing_event_id;
    RETURN;
  END IF;

  SELECT * INTO v_attempt
    FROM nexus_ops.business_routing_attempts
   WHERE routing_attempt_id = p_routing_attempt_id
   FOR UPDATE;
  SELECT * INTO v_policy
    FROM nexus_ops.business_approval_policies
   WHERE category = v_category;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'BUSINESS_APPROVAL_POLICY_NOT_FOUND:%', v_category;
  END IF;

  v_requires_approval := v_policy.approval_requirement = 'always'
    OR (v_policy.approval_requirement = 'conditional' AND (coalesce(p_force_review, FALSE) OR v_priority IN ('high', 'urgent')));
  v_notification_type := CASE WHEN v_requires_approval THEN 'business_approval_required' ELSE 'business_record_created' END;
  v_required_action := CASE WHEN v_requires_approval
    THEN 'Approve, reject, or send this internal business record to review.'
    ELSE 'No approval required; this internal business record was created automatically.'
  END;

  SELECT * INTO v_recipient
    FROM nexus_ops.business_notification_recipient_policy
   WHERE policy_name = 'default_private_chat' AND enabled = TRUE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'BUSINESS_NOTIFICATION_RECIPIENT_NOT_CONFIGURED';
  END IF;

  IF v_requires_approval THEN
    v_token := md5(clock_timestamp()::TEXT || random()::TEXT || pg_backend_pid()::TEXT || p_routing_attempt_id::TEXT);
    INSERT INTO nexus_ops.approval_requests (
      token_hash, callback_token, entity_type, entity_id, requested_action,
      authorized_user_ids, expected_chat_id, expires_at
    ) VALUES (
      v_token, v_token, v_action.action_type, v_action.action_record_id::TEXT,
      'approve', ARRAY[v_recipient.recipient_user_id], v_recipient.recipient_chat_id,
      CURRENT_TIMESTAMP + INTERVAL '60 minutes'
    )
    ON CONFLICT (entity_type, entity_id) WHERE entity_type IN ('sales_lead', 'finance_request', 'support_ticket', 'operations_task', 'spam_quarantine', 'human_review') DO NOTHING
    RETURNING approval_id INTO v_approval_id;

    IF v_approval_id IS NULL THEN
      SELECT approval_id INTO v_approval_id
        FROM nexus_ops.approval_requests
       WHERE entity_type = v_action.action_type
         AND entity_id = v_action.action_record_id::TEXT;
    ELSE
      INSERT INTO nexus_ops.approval_events (
        approval_id, event_type, replay_key, response_source, metadata
      ) VALUES (
        v_approval_id, 'created', 'business:create:' || v_action.action_type || ':' || v_action.action_record_id,
        'system', jsonb_build_object('policy_version', v_policy.policy_version, 'category', v_category, 'priority', v_priority)
      ) ON CONFLICT (approval_id, replay_key) DO NOTHING;
    END IF;
  END IF;

  v_payload := jsonb_strip_nulls(jsonb_build_object(
    'business_record', jsonb_build_object('entity_type', v_action.action_type, 'entity_id', v_action.action_record_id),
    'category', v_category,
    'priority', v_priority,
    'summary', v_summary,
    'required_action', v_required_action,
    'approval_required', v_requires_approval,
    'callback_token', CASE WHEN v_requires_approval THEN (SELECT callback_token FROM nexus_ops.approval_requests WHERE approval_id = v_approval_id) ELSE NULL END
  ));

  SELECT * INTO v_enqueue
    FROM nexus_ops.enqueue_notification(
      v_action.processing_event_id::TEXT,
      v_approval_id,
      v_notification_type,
      v_recipient.recipient_user_id,
      v_recipient.recipient_chat_id,
      v_payload,
      'business:' || v_action.action_type || ':' || v_action.action_record_id || ':' || v_notification_type
    );
  v_notification_id := v_enqueue.notification_id;

  UPDATE nexus_ops.business_routing_attempts
     SET approval_id = v_approval_id,
         notification_id = v_notification_id,
         approval_required = v_requires_approval,
         last_updated_at = CURRENT_TIMESTAMP
   WHERE routing_attempt_id = p_routing_attempt_id;

  RETURN QUERY SELECT v_action.action_status, v_action.action_type, v_action.action_record_id, v_action.processing_event_id;
END;
$$;

CREATE OR REPLACE FUNCTION nexus_ops.get_business_routing_integration(
  p_routing_attempt_id BIGINT
)
RETURNS TABLE (
  routing_attempt_id BIGINT,
  action_type TEXT,
  action_record_id BIGINT,
  approval_id BIGINT,
  approval_required BOOLEAN,
  notification_id BIGINT,
  notification_status TEXT,
  notification_type TEXT
)
LANGUAGE SQL
SECURITY DEFINER
SET search_path = nexus_ops, pg_catalog
AS $$
  SELECT bra.routing_attempt_id, bra.action_type, bra.action_record_id,
         bra.approval_id, bra.approval_required, bra.notification_id,
         no.status, no.notification_type
    FROM nexus_ops.business_routing_attempts bra
    LEFT JOIN nexus_ops.notification_outbox no ON no.notification_id = bra.notification_id
   WHERE bra.routing_attempt_id = p_routing_attempt_id;
$$;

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

  SELECT * INTO v_request FROM nexus_ops.approval_requests WHERE approval_id = p_approval_id FOR UPDATE;
  IF NOT FOUND THEN
    RETURN QUERY SELECT 'not_found'::TEXT, NULL::TEXT, NULL::BIGINT;
    RETURN;
  END IF;

  IF EXISTS (SELECT 1 FROM nexus_ops.approval_events WHERE approval_id = p_approval_id AND replay_key = p_replay_key) THEN
    RETURN QUERY SELECT 'replayed'::TEXT, v_request.state, NULL::BIGINT;
    RETURN;
  END IF;

  IF v_request.callback_token <> p_token_hash THEN
    INSERT INTO nexus_ops.approval_events (approval_id, event_type, actor_user_id, replay_key, response_source, metadata)
    VALUES (p_approval_id, 'invalid_token', p_actor_user_id, p_replay_key, 'telegram', jsonb_build_object('decision', p_decision, 'chat_id', p_chat_id))
    RETURNING approval_event_id INTO v_event_id;
    RETURN QUERY SELECT 'invalid_token'::TEXT, v_request.state, v_event_id;
    RETURN;
  END IF;

  IF NOT (p_actor_user_id = ANY(v_request.authorized_user_ids)) OR p_chat_id <> v_request.expected_chat_id THEN
    INSERT INTO nexus_ops.approval_events (approval_id, event_type, actor_user_id, replay_key, response_source, metadata)
    VALUES (p_approval_id, 'unauthorized', p_actor_user_id, p_replay_key, 'telegram', jsonb_build_object('decision', p_decision, 'chat_id', p_chat_id, 'chat_matches', p_chat_id = v_request.expected_chat_id, 'user_authorized', p_actor_user_id = ANY(v_request.authorized_user_ids)))
    RETURNING approval_event_id INTO v_event_id;
    RETURN QUERY SELECT 'unauthorized'::TEXT, v_request.state, v_event_id;
    RETURN;
  END IF;

  IF v_request.state <> 'pending' THEN
    INSERT INTO nexus_ops.approval_events (approval_id, event_type, actor_user_id, replay_key, response_source, metadata)
    VALUES (p_approval_id, 'replayed', p_actor_user_id, p_replay_key, 'telegram', jsonb_build_object('state', v_request.state))
    RETURNING approval_event_id INTO v_event_id;
    RETURN QUERY SELECT 'terminal'::TEXT, v_request.state, v_event_id;
    RETURN;
  END IF;

  IF v_request.expires_at <= CURRENT_TIMESTAMP THEN
    UPDATE nexus_ops.approval_requests SET state = 'expired', updated_at = CURRENT_TIMESTAMP WHERE approval_id = p_approval_id;
    INSERT INTO nexus_ops.approval_events (approval_id, event_type, actor_user_id, replay_key, response_source, metadata)
    VALUES (p_approval_id, 'expired', p_actor_user_id, p_replay_key, 'telegram', jsonb_build_object('decision', p_decision))
    RETURNING approval_event_id INTO v_event_id;
    UPDATE nexus_ops.notification_outbox SET payload = payload || jsonb_build_object('resolved_status', 'expired'), updated_at = CURRENT_TIMESTAMP WHERE approval_id = p_approval_id;
    RETURN QUERY SELECT 'expired'::TEXT, 'expired'::TEXT, v_event_id;
    RETURN;
  END IF;

  v_state := CASE p_decision WHEN 'approve' THEN 'approved' WHEN 'reject' THEN 'rejected' ELSE 'review' END;
  UPDATE nexus_ops.approval_requests
     SET state = v_state, responded_at = CURRENT_TIMESTAMP, responded_by_user_id = p_actor_user_id,
         response_source = 'telegram', decision_reason = p_reason, updated_at = CURRENT_TIMESTAMP
   WHERE approval_id = p_approval_id AND state = 'pending';

  PERFORM nexus_ops.apply_business_approval_decision(p_approval_id, v_state);

  INSERT INTO nexus_ops.approval_events (approval_id, event_type, actor_user_id, replay_key, response_source, metadata)
  VALUES (p_approval_id, v_state, p_actor_user_id, p_replay_key, 'telegram', jsonb_build_object('reason_present', p_reason IS NOT NULL, 'business_record_applied', TRUE))
  RETURNING approval_event_id INTO v_event_id;
  UPDATE nexus_ops.notification_outbox SET payload = payload || jsonb_build_object('resolved_status', v_state, 'resolved_at', CURRENT_TIMESTAMP), updated_at = CURRENT_TIMESTAMP WHERE approval_id = p_approval_id;

  RETURN QUERY SELECT 'accepted'::TEXT, v_state, v_event_id;
END;
$$;

REVOKE ALL PRIVILEGES ON ALL TABLES IN SCHEMA nexus_ops FROM :"nexus_ops_app_role";
REVOKE ALL PRIVILEGES ON ALL SEQUENCES IN SCHEMA nexus_ops FROM :"nexus_ops_app_role";
REVOKE ALL PRIVILEGES ON FUNCTION nexus_ops.apply_business_approval_decision(BIGINT, TEXT) FROM PUBLIC;
REVOKE ALL PRIVILEGES ON FUNCTION nexus_ops.persist_business_action_with_integration(BIGINT, BIGINT, BIGINT, TEXT, TEXT, TEXT, TEXT, BOOLEAN, TEXT, TEXT) FROM PUBLIC;
REVOKE ALL PRIVILEGES ON FUNCTION nexus_ops.get_business_routing_integration(BIGINT) FROM PUBLIC;
REVOKE ALL PRIVILEGES ON FUNCTION nexus_ops.resolve_approval_for_telegram(BIGINT, TEXT, TEXT, BIGINT, BIGINT, TEXT, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION nexus_ops.apply_business_approval_decision(BIGINT, TEXT) TO :"nexus_ops_app_role";
GRANT EXECUTE ON FUNCTION nexus_ops.persist_business_action_with_integration(BIGINT, BIGINT, BIGINT, TEXT, TEXT, TEXT, TEXT, BOOLEAN, TEXT, TEXT) TO :"nexus_ops_app_role";
GRANT EXECUTE ON FUNCTION nexus_ops.get_business_routing_integration(BIGINT) TO :"nexus_ops_app_role";
GRANT EXECUTE ON FUNCTION nexus_ops.resolve_approval_for_telegram(BIGINT, TEXT, TEXT, BIGINT, BIGINT, TEXT, TEXT) TO :"nexus_ops_app_role";

COMMIT;
