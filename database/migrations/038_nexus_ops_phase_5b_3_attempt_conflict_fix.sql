\set ON_ERROR_STOP on
\set QUIET 1
\getenv nexus_ops_app_role NEXUS_OPS_DB_ROLE
\if :{?nexus_ops_app_role}
\else
\quit 3
\endif

BEGIN;

-- Corrective follow-on to migrations 036/037.  Use the named unique
-- constraint so PL/pgSQL output-column names cannot collide with the
-- sales_crm_sync_attempts conflict target.
CREATE OR REPLACE FUNCTION nexus_ops.record_sales_crm_sync_outcome(
  p_crm_sync_id BIGINT,
  p_worker_id TEXT,
  p_outcome TEXT,
  p_http_status INTEGER DEFAULT NULL,
  p_crm_entity_type TEXT DEFAULT NULL,
  p_crm_entity_id TEXT DEFAULT NULL,
  p_external_correlation_id TEXT DEFAULT NULL,
  p_failure_class TEXT DEFAULT NULL,
  p_error_summary TEXT DEFAULT NULL,
  p_latency_ms INTEGER DEFAULT NULL,
  p_source_fingerprint TEXT DEFAULT NULL,
  p_evidence JSONB DEFAULT '{}'::jsonb
)
RETURNS TABLE (
  crm_sync_id BIGINT,
  sync_status TEXT,
  mapping_id BIGINT,
  attempt_id BIGINT,
  audit_event_id BIGINT,
  failure_class TEXT,
  next_attempt_at TIMESTAMPTZ
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = nexus_ops, pg_catalog
AS $$
DECLARE
  v_queue nexus_ops.sales_crm_sync_queue%ROWTYPE;
  v_mapping_id BIGINT;
  v_attempt_id BIGINT;
  v_audit_id BIGINT;
  v_status TEXT;
  v_failure TEXT := nullif(p_failure_class, '');
  v_next TIMESTAMPTZ;
  v_conflict BOOLEAN := FALSE;
  v_correlation TEXT;
BEGIN
  IF p_outcome NOT IN ('succeeded', 'retryable_failure', 'review', 'uncertain', 'conflict') THEN
    RAISE EXCEPTION 'INVALID_CRM_SYNC_OUTCOME';
  END IF;
  IF nullif(btrim(p_worker_id), '') IS NULL THEN RAISE EXCEPTION 'INVALID_CRM_SYNC_WORKER'; END IF;

  SELECT q.* INTO v_queue FROM nexus_ops.sales_crm_sync_queue AS q WHERE q.crm_sync_id = p_crm_sync_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'CRM_SYNC_NOT_FOUND'; END IF;
  v_correlation := coalesce(nullif(p_external_correlation_id, ''), v_queue.correlation_id);
  IF v_queue.sync_status = 'succeeded' THEN
    RETURN QUERY SELECT v_queue.crm_sync_id, v_queue.sync_status, NULL::BIGINT, NULL::BIGINT, NULL::BIGINT, v_queue.failure_class, v_queue.next_attempt_at;
    RETURN;
  END IF;
  IF v_queue.sync_status <> 'in_progress' OR v_queue.lease_owner <> p_worker_id THEN
    RAISE EXCEPTION 'CRM_SYNC_LEASE_CONFLICT';
  END IF;

  IF p_outcome = 'succeeded' THEN
    IF p_crm_entity_type IS NULL OR p_crm_entity_id IS NULL OR v_correlation IS NULL THEN
      p_outcome := 'review';
      v_failure := 'validation';
    ELSE
      SELECT EXISTS (
        SELECT 1 FROM nexus_ops.sales_crm_entity_mappings AS m
         WHERE m.external_correlation_id = v_correlation
           AND (m.local_entity_type, m.local_entity_id) <> (v_queue.entity_type, v_queue.entity_id)
      ) OR EXISTS (
        SELECT 1 FROM nexus_ops.sales_crm_entity_mappings AS m
         WHERE m.crm_entity_type = p_crm_entity_type
           AND m.crm_entity_id = p_crm_entity_id
           AND (m.local_entity_type, m.local_entity_id) <> (v_queue.entity_type, v_queue.entity_id)
      ) INTO v_conflict;
      IF v_conflict THEN p_outcome := 'conflict'; v_failure := 'conflict'; END IF;
    END IF;
  END IF;

  IF p_outcome = 'succeeded' THEN
    INSERT INTO nexus_ops.sales_crm_entity_mappings (
      local_entity_type, local_entity_id, crm_entity_type, crm_entity_id,
      external_correlation_id, source_fingerprint, field_ownership,
      sync_state, last_synced_at, updated_at
    ) VALUES (
      v_queue.entity_type, v_queue.entity_id, p_crm_entity_type, p_crm_entity_id,
      v_correlation, p_source_fingerprint,
      coalesce(v_queue.payload -> 'owned_fields', '[]'::jsonb), 'active', CURRENT_TIMESTAMP, CURRENT_TIMESTAMP
    )
    ON CONFLICT (local_entity_type, local_entity_id) DO UPDATE SET
      crm_entity_type = EXCLUDED.crm_entity_type,
      crm_entity_id = EXCLUDED.crm_entity_id,
      external_correlation_id = EXCLUDED.external_correlation_id,
      source_fingerprint = EXCLUDED.source_fingerprint,
      field_ownership = EXCLUDED.field_ownership,
      sync_state = 'active',
      last_synced_at = CURRENT_TIMESTAMP,
      updated_at = CURRENT_TIMESTAMP
    RETURNING nexus_ops.sales_crm_entity_mappings.mapping_id INTO v_mapping_id;
    v_status := 'succeeded';
    v_failure := NULL;
  ELSIF p_outcome IN ('retryable_failure', 'uncertain') AND v_queue.attempt_count < 10 THEN
    v_status := 'retryable_failure';
    v_failure := coalesce(v_failure, CASE WHEN p_outcome = 'uncertain' THEN 'timeout_uncertain' ELSE 'unknown' END);
    v_next := CURRENT_TIMESTAMP + make_interval(secs => LEAST(300, GREATEST(2, (2 ^ LEAST(v_queue.attempt_count, 8))::INTEGER)));
  ELSE
    v_status := 'review';
    v_failure := coalesce(v_failure, CASE WHEN p_outcome = 'conflict' THEN 'conflict' ELSE 'human_review' END);
  END IF;

  INSERT INTO nexus_ops.sales_crm_sync_attempts (
    crm_sync_id, attempt_number, worker_id, outcome, failure_class,
    http_status, crm_entity_type, crm_entity_id, external_correlation_id,
    latency_ms, error_summary, evidence
  ) VALUES (
    v_queue.crm_sync_id, v_queue.attempt_count, p_worker_id,
    p_outcome, v_failure, p_http_status, p_crm_entity_type, p_crm_entity_id,
    v_correlation, p_latency_ms, left(p_error_summary, 2000), coalesce(p_evidence, '{}'::jsonb)
  ) ON CONFLICT ON CONSTRAINT sales_crm_sync_attempts_crm_sync_id_attempt_number_key DO NOTHING
  RETURNING nexus_ops.sales_crm_sync_attempts.attempt_id INTO v_attempt_id;
  IF v_attempt_id IS NULL THEN
    SELECT a.attempt_id INTO v_attempt_id FROM nexus_ops.sales_crm_sync_attempts AS a
     WHERE a.crm_sync_id = v_queue.crm_sync_id AND a.attempt_number = v_queue.attempt_count;
  END IF;

  UPDATE nexus_ops.sales_crm_sync_queue AS q
     SET sync_status = v_status,
         last_error = NULLIF(left(coalesce(p_error_summary, ''), 2000), ''),
         last_http_status = p_http_status,
         failure_class = v_failure,
         source_fingerprint = coalesce(p_source_fingerprint, q.source_fingerprint),
         next_attempt_at = v_next,
         lease_owner = NULL,
         lease_expires_at = NULL,
         updated_at = CURRENT_TIMESTAMP
   WHERE q.crm_sync_id = v_queue.crm_sync_id;

  INSERT INTO nexus_ops.sales_audit_events (entity_type, entity_id, event_type, replay_key, actor_type, event_data)
  VALUES (
    'crm_sync', v_queue.crm_sync_id, 'crm_sync_attempt',
    'sales:crm-sync:' || v_queue.crm_sync_id || ':attempt:' || v_queue.attempt_count,
    'system', jsonb_build_object(
      'outcome', p_outcome, 'sync_status', v_status, 'attempt_id', v_attempt_id,
      'http_status', p_http_status, 'failure_class', v_failure,
      'crm_entity_type', p_crm_entity_type, 'crm_entity_id', p_crm_entity_id,
      'external_correlation_id', v_correlation, 'latency_ms', p_latency_ms
    )
  ) ON CONFLICT (replay_key) DO NOTHING
  RETURNING sales_audit_events.sales_audit_event_id INTO v_audit_id;
  IF v_audit_id IS NULL THEN
    SELECT sae.sales_audit_event_id INTO v_audit_id FROM nexus_ops.sales_audit_events AS sae
     WHERE sae.replay_key = 'sales:crm-sync:' || v_queue.crm_sync_id || ':attempt:' || v_queue.attempt_count;
  END IF;

  RETURN QUERY SELECT v_queue.crm_sync_id, v_status, v_mapping_id, v_attempt_id, v_audit_id, v_failure, v_next;
END;
$$;

REVOKE ALL PRIVILEGES ON FUNCTION nexus_ops.record_sales_crm_sync_outcome(BIGINT, TEXT, TEXT, INTEGER, TEXT, TEXT, TEXT, TEXT, TEXT, INTEGER, TEXT, JSONB) FROM PUBLIC, :"nexus_ops_app_role";
GRANT EXECUTE ON FUNCTION nexus_ops.record_sales_crm_sync_outcome(BIGINT, TEXT, TEXT, INTEGER, TEXT, TEXT, TEXT, TEXT, TEXT, INTEGER, TEXT, JSONB) TO :"nexus_ops_app_role";

COMMIT;
\set QUIET 0
