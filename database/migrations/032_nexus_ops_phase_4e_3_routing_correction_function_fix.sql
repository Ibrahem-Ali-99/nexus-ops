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

-- Phase 4E.3: replace the Phase 4E.1 function without changing migration 031.
-- Every table column is qualified so PL/pgSQL output-column names cannot be
-- resolved as ambiguous variables. The function remains one atomic,
-- idempotent, least-privilege correction boundary.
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
  IF p_incoming_email_id IS NULL
     OR btrim(coalesce(p_gmail_message_id, '')) = ''
     OR btrim(coalesce(p_reason, '')) = ''
     OR btrim(coalesce(p_correlation_id, '')) = '' THEN
    RAISE EXCEPTION 'GMAIL_ATTACHMENT_ROUTING_CORRECTION_INVALID';
  END IF;

  SELECT gc.*
    INTO v_existing
    FROM nexus_ops.gmail_attachment_routing_corrections AS gc
   WHERE gc.incoming_email_id = p_incoming_email_id
     AND gc.correction_type = 'invoice_attachment_supersedes_generic_route';
  IF FOUND THEN
    RETURN QUERY
    SELECT v_existing.correction_id,
           v_existing.correction_status,
           v_existing.operations_task_id,
           v_existing.notification_id,
           'idempotent'::TEXT;
    RETURN;
  END IF;

  SELECT bra.routing_attempt_id,
         bra.action_record_id,
         bra.notification_id
    INTO v_routing_attempt_id, v_task_id, v_notification_id
    FROM nexus_ops.business_routing_attempts AS bra
   WHERE bra.incoming_email_id = p_incoming_email_id
     AND bra.action_type = 'operations_task'
   ORDER BY bra.routing_attempt_id DESC
   LIMIT 1
   FOR UPDATE;

  INSERT INTO nexus_ops.gmail_attachment_routing_corrections AS gc (
    incoming_email_id,
    gmail_message_id,
    operations_task_id,
    notification_id,
    correction_type,
    correction_status,
    reason,
    correlation_id,
    details
  ) VALUES (
    p_incoming_email_id,
    left(btrim(p_gmail_message_id), 512),
    v_task_id,
    v_notification_id,
    'invoice_attachment_supersedes_generic_route',
    'applied',
    left(btrim(p_reason), 2000),
    left(btrim(p_correlation_id), 200),
    jsonb_build_object(
      'historical_records_preserved', true,
      'notification_deleted', false,
      'duplicate_invoice_or_approval_allowed', false
    )
  )
  RETURNING gc.correction_id INTO v_correction_id;

  IF v_task_id IS NOT NULL THEN
    UPDATE nexus_ops.operations_tasks AS ot
       SET superseded_at = coalesce(ot.superseded_at, current_timestamp),
           supersession_reason = left(btrim(p_reason), 2000),
           updated_at = current_timestamp
     WHERE ot.operations_task_id = v_task_id;
  END IF;

  IF v_routing_attempt_id IS NOT NULL THEN
    UPDATE nexus_ops.business_routing_attempts AS bra
       SET routing_status = 'review',
           failure_code = 'ATTACHMENT_ROUTE_SUPERSEDED',
           failure_description = left(btrim(p_reason), 2000),
           completed_at = coalesce(bra.completed_at, current_timestamp),
           last_updated_at = current_timestamp
     WHERE bra.routing_attempt_id = v_routing_attempt_id;
  END IF;

  INSERT INTO nexus_ops.processing_events (
    event_type,
    status,
    source,
    message_id,
    incoming_email_id,
    details
  ) VALUES (
    'routing_superseded',
    'review',
    'gmail',
    left(btrim(p_gmail_message_id), 512),
    p_incoming_email_id,
    jsonb_build_object(
      'correction_id', v_correction_id,
      'operations_task_id', v_task_id,
      'notification_id', v_notification_id,
      'reason', left(btrim(p_reason), 500),
      'historical_records_preserved', true
    )
  );

  RETURN QUERY
  SELECT v_correction_id,
         'applied'::TEXT,
         v_task_id,
         v_notification_id,
         'created'::TEXT;
END;
$$;

REVOKE ALL PRIVILEGES ON FUNCTION nexus_ops.record_gmail_attachment_routing_correction(BIGINT, TEXT, TEXT, TEXT) FROM PUBLIC;
REVOKE ALL PRIVILEGES ON FUNCTION nexus_ops.record_gmail_attachment_routing_correction(BIGINT, TEXT, TEXT, TEXT) FROM :"nexus_ops_app_role";
GRANT EXECUTE ON FUNCTION nexus_ops.record_gmail_attachment_routing_correction(BIGINT, TEXT, TEXT, TEXT) TO :"nexus_ops_app_role";

COMMIT;
\set QUIET 0
