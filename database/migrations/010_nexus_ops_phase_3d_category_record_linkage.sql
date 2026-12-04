\set ON_ERROR_STOP on
\set QUIET 1
\getenv nexus_ops_app_role NEXUS_OPS_DB_ROLE
\if :{?nexus_ops_app_role}
\else
\quit 3
\endif
BEGIN;

-- Phase 3D correction: retain the category-specific internal record for a
-- high-risk or ambiguous category and place the approval on that record.
-- Only the explicit `other` category creates a generic review-queue record.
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
  v_token TEXT;
  v_category TEXT := lower(btrim(coalesce(p_category, 'other')));
  v_priority TEXT := lower(btrim(coalesce(p_priority, 'normal')));
  v_summary TEXT := left(coalesce(nullif(btrim(p_summary), ''), nullif(btrim(p_review_reason_description), ''), 'Business record requires attention.'), 1000);
  v_requires_approval BOOLEAN;
  v_notification_type TEXT;
  v_required_action TEXT;
  v_payload JSONB;
  v_enqueue RECORD;
  v_action_force_review BOOLEAN := (lower(btrim(coalesce(p_category, 'other'))) = 'other');
BEGIN
  SELECT * INTO v_action
    FROM nexus_ops.persist_business_action(
      p_routing_attempt_id, p_incoming_email_id, p_classification_result_id,
      p_category, p_priority, p_summary, p_request_type, v_action_force_review,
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

  SELECT * INTO v_attempt FROM nexus_ops.business_routing_attempts WHERE routing_attempt_id = p_routing_attempt_id FOR UPDATE;
  SELECT * INTO v_policy FROM nexus_ops.business_approval_policies WHERE category = v_category;
  IF NOT FOUND THEN RAISE EXCEPTION 'BUSINESS_APPROVAL_POLICY_NOT_FOUND:%', v_category; END IF;

  v_requires_approval := v_policy.approval_requirement = 'always'
    OR (v_policy.approval_requirement = 'conditional' AND (coalesce(p_force_review, FALSE) OR v_priority IN ('high', 'urgent')));
  v_notification_type := CASE WHEN v_requires_approval THEN 'business_approval_required' ELSE 'business_record_created' END;
  v_required_action := CASE WHEN v_requires_approval
    THEN 'Approve, reject, or send this internal business record to review.'
    ELSE 'No approval required; this internal business record was created automatically.'
  END;

  SELECT * INTO v_recipient FROM nexus_ops.business_notification_recipient_policy WHERE policy_name = 'default_private_chat' AND enabled = TRUE;
  IF NOT FOUND THEN RAISE EXCEPTION 'BUSINESS_NOTIFICATION_RECIPIENT_NOT_CONFIGURED'; END IF;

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
      SELECT approval_id INTO v_approval_id FROM nexus_ops.approval_requests WHERE entity_type = v_action.action_type AND entity_id = v_action.action_record_id::TEXT;
    ELSE
      INSERT INTO nexus_ops.approval_events (approval_id, event_type, replay_key, response_source, metadata)
      VALUES (v_approval_id, 'created', 'business:create:' || v_action.action_type || ':' || v_action.action_record_id, 'system', jsonb_build_object('policy_version', v_policy.policy_version, 'category', v_category, 'priority', v_priority))
      ON CONFLICT (approval_id, replay_key) DO NOTHING;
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
  SELECT * INTO v_enqueue FROM nexus_ops.enqueue_notification(
    v_action.processing_event_id::TEXT, v_approval_id, v_notification_type,
    v_recipient.recipient_user_id, v_recipient.recipient_chat_id, v_payload,
    'business:' || v_action.action_type || ':' || v_action.action_record_id || ':' || v_notification_type
  );
  v_notification_id := v_enqueue.notification_id;

  UPDATE nexus_ops.business_routing_attempts
     SET approval_id = v_approval_id, notification_id = v_notification_id,
         approval_required = v_requires_approval, last_updated_at = CURRENT_TIMESTAMP
   WHERE routing_attempt_id = p_routing_attempt_id;

  RETURN QUERY SELECT v_action.action_status, v_action.action_type, v_action.action_record_id, v_action.processing_event_id;
END;
$$;

REVOKE ALL PRIVILEGES ON FUNCTION nexus_ops.persist_business_action_with_integration(BIGINT, BIGINT, BIGINT, TEXT, TEXT, TEXT, TEXT, BOOLEAN, TEXT, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION nexus_ops.persist_business_action_with_integration(BIGINT, BIGINT, BIGINT, TEXT, TEXT, TEXT, TEXT, BOOLEAN, TEXT, TEXT) TO :"nexus_ops_app_role";

COMMIT;
