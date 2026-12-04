-- Phase 4D follow-up: qualify invoice_id inside the approval function.
-- PL/pgSQL output parameters are variables; an unqualified invoice_id in the
-- link lookup was ambiguous at runtime and prevented invoice approvals.

CREATE OR REPLACE FUNCTION nexus_ops.create_invoice_approval_and_notification(
  p_invoice_id BIGINT,
  p_reconciliation_status TEXT,
  p_correlation_id TEXT
)
RETURNS TABLE(invoice_id BIGINT, approval_id BIGINT, notification_id BIGINT, result TEXT, approval_state TEXT)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = nexus_ops, pg_catalog
AS $function$
DECLARE
  v_invoice nexus_ops.invoices%ROWTYPE;
  v_link nexus_ops.invoice_approval_links%ROWTYPE;
  v_recipient nexus_ops.business_notification_recipient_policy%ROWTYPE;
  v_approval_id BIGINT;
  v_notification_id BIGINT;
  v_enqueue RECORD;
  v_reconciliation TEXT := lower(btrim(coalesce(p_reconciliation_status, 'human_review_required')));
  v_requested_action TEXT;
  v_notification_type TEXT;
  v_summary TEXT;
  v_payload JSONB;
  v_token TEXT;
BEGIN
  IF p_invoice_id IS NULL OR p_invoice_id <= 0 OR p_correlation_id IS NULL OR btrim(p_correlation_id) = '' THEN
    RAISE EXCEPTION 'INVOICE_APPROVAL_INPUT_INVALID';
  END IF;

  PERFORM pg_advisory_xact_lock(p_invoice_id);
  SELECT i.* INTO v_invoice
    FROM nexus_ops.invoices AS i
   WHERE i.invoice_id = p_invoice_id
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'INVOICE_NOT_FOUND:%', p_invoice_id; END IF;

  SELECT l.* INTO v_link
    FROM nexus_ops.invoice_approval_links AS l
   WHERE l.invoice_id = p_invoice_id
   FOR UPDATE;
  IF FOUND THEN
    SELECT n.notification_id INTO v_notification_id
      FROM nexus_ops.notification_outbox AS n
     WHERE n.approval_id = v_link.approval_id
     ORDER BY n.notification_id
     LIMIT 1;
    RETURN QUERY SELECT p_invoice_id, v_link.approval_id, v_notification_id,
      'duplicate'::TEXT, v_link.decision_state;
    RETURN;
  END IF;

  SELECT p.* INTO v_recipient
    FROM nexus_ops.business_notification_recipient_policy AS p
   WHERE p.policy_name = 'default_private_chat' AND p.enabled = TRUE;
  IF NOT FOUND THEN RAISE EXCEPTION 'BUSINESS_NOTIFICATION_RECIPIENT_NOT_CONFIGURED'; END IF;

  v_requested_action := CASE WHEN v_reconciliation = 'matched' THEN 'approve' ELSE 'review' END;
  v_notification_type := CASE WHEN v_reconciliation = 'matched' THEN 'invoice_approval_required' ELSE 'invoice_review_required' END;
  v_summary := left(format('Invoice %s from %s: %s %s; reconciliation=%s.',
    coalesce(v_invoice.invoice_number, 'unidentified'),
    coalesce(v_invoice.supplier_name, 'unknown supplier'),
    coalesce(v_invoice.total_amount::TEXT, 'unknown amount'),
    coalesce(btrim(v_invoice.currency), 'unknown currency'), v_reconciliation), 1000);
  v_token := md5(clock_timestamp()::TEXT || random()::TEXT || pg_backend_pid()::TEXT || p_invoice_id::TEXT);

  INSERT INTO nexus_ops.approval_requests (
    token_hash, callback_token, entity_type, entity_id, requested_action,
    authorized_user_ids, expected_chat_id, expires_at
  ) VALUES (
    v_token, v_token, 'invoice', p_invoice_id::TEXT, v_requested_action,
    ARRAY[v_recipient.recipient_user_id], v_recipient.recipient_chat_id,
    CURRENT_TIMESTAMP + INTERVAL '60 minutes'
  ) RETURNING approval_id INTO v_approval_id;

  INSERT INTO nexus_ops.approval_events (
    approval_id, event_type, replay_key, response_source, metadata
  ) VALUES (
    v_approval_id, 'created', 'invoice:create:' || p_invoice_id::TEXT,
    'system', jsonb_build_object('phase', '4D', 'reconciliation_status', v_reconciliation)
  );

  INSERT INTO nexus_ops.invoice_approval_links (
    invoice_id, approval_id, reconciliation_status, decision_state, correlation_id
  ) VALUES (p_invoice_id, v_approval_id, v_reconciliation, 'pending', left(p_correlation_id, 200));

  UPDATE nexus_ops.invoices AS i
     SET approval_status = 'pending', internal_followup_status = 'blocked', updated_at = CURRENT_TIMESTAMP
   WHERE i.invoice_id = p_invoice_id;

  v_payload := jsonb_strip_nulls(jsonb_build_object(
    'business_record', jsonb_build_object('entity_type', 'invoice', 'entity_id', p_invoice_id),
    'category', 'finance',
    'priority', CASE WHEN v_reconciliation = 'matched' THEN 'normal' ELSE 'high' END,
    'summary', v_summary,
    'required_action', CASE WHEN v_reconciliation = 'matched' THEN 'Approve or reject internal invoice follow-up.' ELSE 'Review the discrepancy and approve, reject, or keep in review.' END,
    'approval_required', TRUE,
    'invoice', jsonb_build_object(
      'invoice_id', p_invoice_id,
      'invoice_reference', v_invoice.invoice_number,
      'supplier', v_invoice.supplier_name,
      'amount', v_invoice.total_amount,
      'currency', btrim(v_invoice.currency),
      'reconciliation_status', v_reconciliation
    ),
    'callback_token', v_token
  ));

  SELECT e.* INTO v_enqueue
    FROM nexus_ops.enqueue_notification(
      'invoice:' || p_invoice_id::TEXT || ':reconciliation:' || v_reconciliation,
      v_approval_id, v_notification_type, v_recipient.recipient_user_id,
      v_recipient.recipient_chat_id, v_payload,
      'invoice:' || p_invoice_id::TEXT || ':approval_required'
    ) AS e;
  v_notification_id := v_enqueue.notification_id;

  RETURN QUERY SELECT p_invoice_id, v_approval_id, v_notification_id,
    CASE WHEN v_enqueue.enqueue_status = 'duplicate' THEN 'duplicate' ELSE 'created' END,
    'pending'::TEXT;
END;
$function$;

REVOKE ALL ON FUNCTION nexus_ops.create_invoice_approval_and_notification(BIGINT, TEXT, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION nexus_ops.create_invoice_approval_and_notification(BIGINT, TEXT, TEXT) TO nexus_ops_app;
