\set ON_ERROR_STOP on
\set QUIET 1
\getenv nexus_ops_app_role NEXUS_OPS_DB_ROLE
\getenv nexus_ops_database POSTGRES_DB
\if :{?nexus_ops_app_role}
\else
\quit 3
\endif
\if :{?nexus_ops_database}
\else
\quit 3
\endif
BEGIN;

-- Phase 4E.1: make an attachment-first routing correction auditable. The
-- historical operations task and notification remain immutable records; a
-- correction marks the task as superseded and records why it must not be
-- treated as the business outcome for an invoice attachment.
ALTER TABLE nexus_ops.operations_tasks
  ADD COLUMN IF NOT EXISTS superseded_at TIMESTAMPTZ NULL,
  ADD COLUMN IF NOT EXISTS supersession_reason TEXT NULL
    CHECK (supersession_reason IS NULL OR char_length(supersession_reason) <= 2000);

CREATE INDEX IF NOT EXISTS ix_operations_tasks_superseded
  ON nexus_ops.operations_tasks (superseded_at, updated_at);

CREATE TABLE IF NOT EXISTS nexus_ops.gmail_attachment_routing_corrections (
  correction_id BIGSERIAL PRIMARY KEY,
  incoming_email_id BIGINT NOT NULL REFERENCES nexus_ops.incoming_emails(email_id) ON DELETE RESTRICT,
  gmail_message_id TEXT NOT NULL CHECK (btrim(gmail_message_id) <> ''),
  operations_task_id BIGINT NULL REFERENCES nexus_ops.operations_tasks(operations_task_id) ON DELETE RESTRICT,
  notification_id BIGINT NULL REFERENCES nexus_ops.notification_outbox(notification_id) ON DELETE RESTRICT,
  correction_type TEXT NOT NULL CHECK (correction_type = 'invoice_attachment_supersedes_generic_route'),
  correction_status TEXT NOT NULL CHECK (correction_status IN ('planned', 'applied')),
  reason TEXT NOT NULL CHECK (btrim(reason) <> '' AND char_length(reason) <= 2000),
  correlation_id TEXT NOT NULL CHECK (char_length(correlation_id) BETWEEN 1 AND 200),
  details JSONB NOT NULL DEFAULT '{}'::jsonb CHECK (jsonb_typeof(details) = 'object'),
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  UNIQUE (incoming_email_id, correction_type)
);

CREATE INDEX IF NOT EXISTS ix_gmail_routing_corrections_message
  ON nexus_ops.gmail_attachment_routing_corrections (gmail_message_id, created_at DESC);

CREATE OR REPLACE FUNCTION nexus_ops.record_gmail_attachment_routing_correction(
  p_incoming_email_id BIGINT,
  p_gmail_message_id TEXT,
  p_reason TEXT,
  p_correlation_id TEXT
)
RETURNS TABLE (
  correction_id BIGINT,
  correction_status TEXT,
  operations_task_id BIGINT,
  notification_id BIGINT,
  result TEXT
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = nexus_ops, pg_catalog
AS $$
DECLARE
  v_existing nexus_ops.gmail_attachment_routing_corrections%ROWTYPE;
  v_task_id BIGINT;
  v_notification_id BIGINT;
  v_routing_attempt_id BIGINT;
  v_correction_id BIGINT;
BEGIN
  IF p_incoming_email_id IS NULL OR btrim(coalesce(p_gmail_message_id, '')) = ''
     OR btrim(coalesce(p_reason, '')) = '' OR btrim(coalesce(p_correlation_id, '')) = '' THEN
    RAISE EXCEPTION 'GMAIL_ATTACHMENT_ROUTING_CORRECTION_INVALID';
  END IF;

  SELECT * INTO v_existing
    FROM nexus_ops.gmail_attachment_routing_corrections
   WHERE incoming_email_id = p_incoming_email_id
     AND correction_type = 'invoice_attachment_supersedes_generic_route';
  IF FOUND THEN
    RETURN QUERY SELECT v_existing.correction_id, v_existing.correction_status,
      v_existing.operations_task_id, v_existing.notification_id, 'idempotent'::TEXT;
    RETURN;
  END IF;

  SELECT bra.routing_attempt_id, bra.action_record_id, bra.notification_id
    INTO v_routing_attempt_id, v_task_id, v_notification_id
    FROM nexus_ops.business_routing_attempts bra
   WHERE bra.incoming_email_id = p_incoming_email_id
     AND bra.action_type = 'operations_task'
   ORDER BY bra.routing_attempt_id DESC
   LIMIT 1
   FOR UPDATE;

  INSERT INTO nexus_ops.gmail_attachment_routing_corrections (
    incoming_email_id, gmail_message_id, operations_task_id, notification_id,
    correction_type, correction_status, reason, correlation_id, details
  ) VALUES (
    p_incoming_email_id, left(btrim(p_gmail_message_id), 512), v_task_id,
    v_notification_id, 'invoice_attachment_supersedes_generic_route', 'applied',
    left(btrim(p_reason), 2000), left(btrim(p_correlation_id), 200),
    jsonb_build_object('historical_records_preserved', true,
                       'notification_deleted', false,
                       'duplicate_invoice_or_approval_allowed', false)
  ) RETURNING gmail_attachment_routing_corrections.correction_id INTO v_correction_id;

  IF v_task_id IS NOT NULL THEN
    UPDATE nexus_ops.operations_tasks
       SET superseded_at = COALESCE(superseded_at, CURRENT_TIMESTAMP),
           supersession_reason = left(btrim(p_reason), 2000),
           updated_at = CURRENT_TIMESTAMP
     WHERE operations_task_id = v_task_id;
  END IF;

  IF v_routing_attempt_id IS NOT NULL THEN
    UPDATE nexus_ops.business_routing_attempts
       SET routing_status = 'review',
           failure_code = 'ATTACHMENT_ROUTE_SUPERSEDED',
           failure_description = left(btrim(p_reason), 2000),
           completed_at = COALESCE(completed_at, CURRENT_TIMESTAMP),
           last_updated_at = CURRENT_TIMESTAMP
     WHERE routing_attempt_id = v_routing_attempt_id;
  END IF;

  INSERT INTO nexus_ops.processing_events (
    event_type, status, source, message_id, incoming_email_id, details
  ) VALUES (
    'routing_superseded', 'review', 'gmail', left(btrim(p_gmail_message_id), 512),
    p_incoming_email_id,
    jsonb_build_object('correction_id', v_correction_id,
                       'operations_task_id', v_task_id,
                       'notification_id', v_notification_id,
                       'reason', left(btrim(p_reason), 500),
                       'historical_records_preserved', true)
  );

  RETURN QUERY SELECT v_correction_id, 'applied'::TEXT, v_task_id,
    v_notification_id, 'created'::TEXT;
END;
$$;

ALTER TABLE nexus_ops.processing_events
  DROP CONSTRAINT IF EXISTS processing_events_event_type_check;
ALTER TABLE nexus_ops.processing_events
  ADD CONSTRAINT processing_events_event_type_check
  CHECK (event_type IN (
    'email_persisted', 'email_duplicate', 'email_rejected',
    'classification_succeeded', 'classification_duplicate',
    'classification_retryable_failure', 'classification_review',
    'routing_claimed', 'routing_succeeded', 'routing_duplicate',
    'routing_retryable_failure', 'routing_review', 'routing_superseded'
  ));

REVOKE ALL PRIVILEGES ON FUNCTION nexus_ops.record_gmail_attachment_routing_correction(BIGINT,TEXT,TEXT,TEXT) FROM PUBLIC;
REVOKE ALL PRIVILEGES ON FUNCTION nexus_ops.record_gmail_attachment_routing_correction(BIGINT,TEXT,TEXT,TEXT) FROM :"nexus_ops_app_role";
GRANT EXECUTE ON FUNCTION nexus_ops.record_gmail_attachment_routing_correction(BIGINT,TEXT,TEXT,TEXT) TO :"nexus_ops_app_role";

COMMIT;
\set QUIET 0
