\set ON_ERROR_STOP on
\set QUIET 1
\getenv nexus_ops_app_role NEXUS_OPS_DB_ROLE
\if :{?nexus_ops_app_role}
\else
\quit 3
\endif
BEGIN;

-- Phase 4D: least-privilege Gmail part retrieval telemetry and invoice approval
-- integration. The database remains the authority for idempotency, approval
-- state and immutable evidence; no provider call is made by this migration.

CREATE TABLE IF NOT EXISTS nexus_ops.gmail_attachment_retrieval_events (
  retrieval_event_id BIGSERIAL PRIMARY KEY,
  gmail_message_id TEXT NOT NULL,
  gmail_thread_id TEXT,
  label_name TEXT NOT NULL,
  provider_attachment_id TEXT,
  file_name TEXT NOT NULL DEFAULT '',
  claimed_mime_type TEXT NOT NULL DEFAULT '',
  declared_size_bytes BIGINT CHECK (declared_size_bytes IS NULL OR declared_size_bytes >= 0),
  action TEXT NOT NULL CHECK (action IN (
    'metadata_inspected', 'candidate_accepted', 'inline_used', 'retrieved',
    'skipped_unrelated', 'rejected_label', 'rejected_declared_size',
    'rejected_signature', 'retrieval_failed'
  )),
  status TEXT NOT NULL CHECK (status IN ('accepted', 'skipped', 'rejected', 'failed')),
  correlation_id TEXT NOT NULL CHECK (char_length(correlation_id) BETWEEN 1 AND 200),
  metadata JSONB NOT NULL DEFAULT '{}'::jsonb CHECK (jsonb_typeof(metadata) = 'object'),
  occurred_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE INDEX IF NOT EXISTS ix_gmail_retrieval_message
  ON nexus_ops.gmail_attachment_retrieval_events (gmail_message_id, occurred_at DESC);
CREATE INDEX IF NOT EXISTS ix_gmail_retrieval_action
  ON nexus_ops.gmail_attachment_retrieval_events (action, occurred_at DESC);

CREATE OR REPLACE FUNCTION nexus_ops.prevent_gmail_retrieval_event_mutation()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = nexus_ops, pg_catalog
AS $$
BEGIN
  RAISE EXCEPTION 'GMAIL_RETRIEVAL_EVENT_IMMUTABLE';
END;
$$;

DROP TRIGGER IF EXISTS trg_gmail_retrieval_event_immutable ON nexus_ops.gmail_attachment_retrieval_events;
CREATE TRIGGER trg_gmail_retrieval_event_immutable
  BEFORE UPDATE OR DELETE ON nexus_ops.gmail_attachment_retrieval_events
  FOR EACH ROW EXECUTE FUNCTION nexus_ops.prevent_gmail_retrieval_event_mutation();

CREATE OR REPLACE FUNCTION nexus_ops.record_gmail_attachment_retrieval_event(
  p_gmail_message_id TEXT,
  p_gmail_thread_id TEXT,
  p_label_name TEXT,
  p_provider_attachment_id TEXT,
  p_file_name TEXT,
  p_claimed_mime_type TEXT,
  p_declared_size_bytes BIGINT,
  p_action TEXT,
  p_status TEXT,
  p_correlation_id TEXT,
  p_metadata JSONB DEFAULT '{}'::jsonb
)
RETURNS BIGINT
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = nexus_ops, pg_catalog
AS $$
DECLARE
  v_id BIGINT;
BEGIN
  IF p_gmail_message_id IS NULL OR btrim(p_gmail_message_id) = ''
     OR p_label_name IS NULL OR p_label_name <> 'NEXUS_OPS_TEST'
     OR p_action NOT IN ('metadata_inspected','candidate_accepted','inline_used','retrieved','skipped_unrelated','rejected_label','rejected_declared_size','rejected_signature','retrieval_failed')
     OR p_status NOT IN ('accepted','skipped','rejected','failed')
     OR p_correlation_id IS NULL OR btrim(p_correlation_id) = '' THEN
    RAISE EXCEPTION 'GMAIL_RETRIEVAL_EVENT_INVALID';
  END IF;
  INSERT INTO nexus_ops.gmail_attachment_retrieval_events (
    gmail_message_id, gmail_thread_id, label_name, provider_attachment_id,
    file_name, claimed_mime_type, declared_size_bytes, action, status,
    correlation_id, metadata
  ) VALUES (
    p_gmail_message_id, NULLIF(btrim(p_gmail_thread_id), ''), p_label_name,
    NULLIF(btrim(p_provider_attachment_id), ''), left(coalesce(p_file_name, ''), 512),
    left(coalesce(p_claimed_mime_type, ''), 128), p_declared_size_bytes,
    p_action, p_status, left(p_correlation_id, 200),
    CASE WHEN jsonb_typeof(coalesce(p_metadata, '{}'::jsonb)) = 'object' THEN p_metadata ELSE '{}'::jsonb END
  ) RETURNING retrieval_event_id INTO v_id;
  RETURN v_id;
END;
$$;

ALTER TABLE nexus_ops.invoices
  ADD COLUMN IF NOT EXISTS approval_status TEXT NOT NULL DEFAULT 'not_required'
    CHECK (approval_status IN ('not_required','pending','approved','rejected','review','expired')),
  ADD COLUMN IF NOT EXISTS internal_followup_status TEXT NOT NULL DEFAULT 'not_started'
    CHECK (internal_followup_status IN ('not_started','blocked','approved_for_internal_followup','rejected','review'));

CREATE TABLE IF NOT EXISTS nexus_ops.invoice_approval_links (
  invoice_id BIGINT PRIMARY KEY REFERENCES nexus_ops.invoices(invoice_id) ON DELETE RESTRICT,
  approval_id BIGINT NOT NULL UNIQUE REFERENCES nexus_ops.approval_requests(approval_id) ON DELETE RESTRICT,
  reconciliation_status TEXT NOT NULL,
  decision_state TEXT NOT NULL CHECK (decision_state IN ('pending','approved','rejected','review','expired')),
  correlation_id TEXT NOT NULL CHECK (char_length(correlation_id) BETWEEN 1 AND 200),
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE INDEX IF NOT EXISTS ix_invoice_approval_links_state
  ON nexus_ops.invoice_approval_links (decision_state, updated_at DESC);

CREATE OR REPLACE FUNCTION nexus_ops.create_invoice_approval_and_notification(
  p_invoice_id BIGINT,
  p_reconciliation_status TEXT,
  p_correlation_id TEXT
)
RETURNS TABLE (
  invoice_id BIGINT,
  approval_id BIGINT,
  notification_id BIGINT,
  result TEXT,
  approval_state TEXT
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = nexus_ops, pg_catalog
AS $$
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
  SELECT * INTO v_invoice FROM nexus_ops.invoices WHERE invoice_id = p_invoice_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'INVOICE_NOT_FOUND:%', p_invoice_id; END IF;

  SELECT * INTO v_link FROM nexus_ops.invoice_approval_links WHERE invoice_id = p_invoice_id FOR UPDATE;
  IF FOUND THEN
    SELECT notification_id INTO v_notification_id
      FROM nexus_ops.notification_outbox WHERE approval_id = v_link.approval_id
      ORDER BY notification_id LIMIT 1;
    RETURN QUERY SELECT p_invoice_id, v_link.approval_id, v_notification_id,
      'duplicate'::TEXT, v_link.decision_state;
    RETURN;
  END IF;

  SELECT * INTO v_recipient
    FROM nexus_ops.business_notification_recipient_policy
   WHERE policy_name = 'default_private_chat' AND enabled = TRUE;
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

  UPDATE nexus_ops.invoices
     SET approval_status = 'pending', internal_followup_status = 'blocked', updated_at = CURRENT_TIMESTAMP
   WHERE invoice_id = p_invoice_id;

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

  SELECT * INTO v_enqueue
    FROM nexus_ops.enqueue_notification(
      'invoice:' || p_invoice_id::TEXT || ':reconciliation:' || v_reconciliation,
      v_approval_id, v_notification_type, v_recipient.recipient_user_id,
      v_recipient.recipient_chat_id, v_payload,
      'invoice:' || p_invoice_id::TEXT || ':approval_required'
    );
  v_notification_id := v_enqueue.notification_id;
  RETURN QUERY SELECT p_invoice_id, v_approval_id, v_notification_id,
    CASE WHEN v_enqueue.enqueue_status = 'duplicate' THEN 'duplicate' ELSE 'created' END,
    'pending'::TEXT;
END;
$$;

CREATE OR REPLACE FUNCTION nexus_ops.apply_invoice_approval_decision(
  p_approval_id BIGINT,
  p_state TEXT
)
RETURNS TEXT
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = nexus_ops, pg_catalog
AS $$
DECLARE
  v_link nexus_ops.invoice_approval_links%ROWTYPE;
  v_invoice nexus_ops.invoices%ROWTYPE;
  v_status TEXT;
BEGIN
  IF p_approval_id IS NULL OR p_state NOT IN ('approved','rejected','review','expired') THEN
    RAISE EXCEPTION 'INVOICE_APPROVAL_DECISION_INVALID';
  END IF;
  SELECT * INTO v_link FROM nexus_ops.invoice_approval_links WHERE approval_id = p_approval_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'INVOICE_APPROVAL_LINK_NOT_FOUND:%', p_approval_id; END IF;
  SELECT * INTO v_invoice FROM nexus_ops.invoices WHERE invoice_id = v_link.invoice_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'INVOICE_NOT_FOUND:%', v_link.invoice_id; END IF;
  IF v_link.decision_state <> 'pending' THEN
    IF v_link.decision_state = p_state THEN RETURN 'idempotent'; END IF;
    RAISE EXCEPTION 'INVOICE_APPROVAL_STATE_CONFLICT:%:%', v_link.decision_state, p_state;
  END IF;

  v_status := CASE p_state WHEN 'approved' THEN 'approved_for_internal_followup'
    WHEN 'rejected' THEN 'rejected' WHEN 'review' THEN 'review' ELSE 'review' END;
  UPDATE nexus_ops.invoice_approval_links
     SET decision_state = p_state, updated_at = CURRENT_TIMESTAMP
   WHERE invoice_id = v_link.invoice_id;
  UPDATE nexus_ops.invoices
     SET approval_status = p_state, internal_followup_status = v_status, updated_at = CURRENT_TIMESTAMP
   WHERE invoice_id = v_link.invoice_id;
  INSERT INTO nexus_ops.invoice_audit_events (
    invoice_id, event_type, status, metadata
  ) VALUES (
    v_link.invoice_id, 'invoice_approval_applied', p_state,
    jsonb_build_object('approval_id', p_approval_id, 'reconciliation_status', v_link.reconciliation_status, 'no_external_action', true)
  );
  RETURN 'applied';
END;
$$;

-- Extend the existing generic approval applicator without changing its public
-- resolver contract. Telegram callbacks therefore retain the existing token,
-- authorization, expiry and replay checks and atomically update invoice rows.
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
  SELECT * INTO v_request FROM nexus_ops.approval_requests WHERE approval_id = p_approval_id;
  IF NOT FOUND OR p_state NOT IN ('approved','rejected','review') THEN RAISE EXCEPTION 'BUSINESS_APPROVAL_CONTEXT_INVALID'; END IF;
  IF v_request.entity_type = 'invoice' AND v_request.entity_id ~ '^[0-9]+$' THEN
    RETURN nexus_ops.apply_invoice_approval_decision(p_approval_id, p_state);
  END IF;
  IF v_request.entity_type NOT IN ('sales_lead','finance_request','support_ticket','operations_task','spam_quarantine','human_review')
     OR v_request.entity_id !~ '^[0-9]+$' THEN RAISE EXCEPTION 'BUSINESS_RECORD_LINK_INVALID'; END IF;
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
  IF v_rows <> 1 THEN RAISE EXCEPTION 'BUSINESS_RECORD_NOT_FOUND:%:%', v_request.entity_type, v_request.entity_id; END IF;
  RETURN 'applied';
END;
$$;

REVOKE ALL PRIVILEGES ON FUNCTION nexus_ops.record_gmail_attachment_retrieval_event(TEXT,TEXT,TEXT,TEXT,TEXT,TEXT,BIGINT,TEXT,TEXT,TEXT,JSONB) FROM PUBLIC;
REVOKE ALL PRIVILEGES ON FUNCTION nexus_ops.create_invoice_approval_and_notification(BIGINT,TEXT,TEXT) FROM PUBLIC;
REVOKE ALL PRIVILEGES ON FUNCTION nexus_ops.apply_invoice_approval_decision(BIGINT,TEXT) FROM PUBLIC;
REVOKE ALL PRIVILEGES ON FUNCTION nexus_ops.apply_business_approval_decision(BIGINT,TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION nexus_ops.record_gmail_attachment_retrieval_event(TEXT,TEXT,TEXT,TEXT,TEXT,TEXT,BIGINT,TEXT,TEXT,TEXT,JSONB) TO :"nexus_ops_app_role";
GRANT EXECUTE ON FUNCTION nexus_ops.create_invoice_approval_and_notification(BIGINT,TEXT,TEXT) TO :"nexus_ops_app_role";
GRANT EXECUTE ON FUNCTION nexus_ops.apply_invoice_approval_decision(BIGINT,TEXT) TO :"nexus_ops_app_role";
GRANT EXECUTE ON FUNCTION nexus_ops.apply_business_approval_decision(BIGINT,TEXT) TO :"nexus_ops_app_role";

COMMIT;
\set QUIET 0
