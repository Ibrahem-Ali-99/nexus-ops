\set ON_ERROR_STOP on
\set QUIET 1
\getenv nexus_ops_app_role NEXUS_OPS_DB_ROLE
\if :{?nexus_ops_app_role}
\else
\quit 3
\endif

BEGIN;

-- Phase 5B.3: durable CRM synchronization state.  The EspoCRM provider is
-- accessed only by n8n HTTP Request nodes; these tables/functions contain no
-- provider credentials and do not write to the CRM database.

ALTER TABLE nexus_ops.sales_crm_sync_queue
  ADD COLUMN IF NOT EXISTS correlation_id TEXT NULL,
  ADD COLUMN IF NOT EXISTS lease_owner TEXT NULL,
  ADD COLUMN IF NOT EXISTS lease_expires_at TIMESTAMPTZ NULL,
  ADD COLUMN IF NOT EXISTS next_attempt_at TIMESTAMPTZ NULL,
  ADD COLUMN IF NOT EXISTS last_attempt_at TIMESTAMPTZ NULL,
  ADD COLUMN IF NOT EXISTS last_http_status INTEGER NULL,
  ADD COLUMN IF NOT EXISTS failure_class TEXT NULL,
  ADD COLUMN IF NOT EXISTS source_fingerprint TEXT NULL;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
     WHERE conrelid = 'nexus_ops.sales_crm_sync_queue'::regclass
       AND conname = 'sales_crm_sync_queue_failure_class_check'
  ) THEN
    ALTER TABLE nexus_ops.sales_crm_sync_queue
      ADD CONSTRAINT sales_crm_sync_queue_failure_class_check CHECK (
        failure_class IS NULL OR failure_class IN (
          'authentication', 'authorization', 'validation', 'timeout_uncertain',
          'service_unavailable', 'conflict', 'human_review', 'unknown'
        )
      );
  END IF;
END;
$$;

CREATE INDEX IF NOT EXISTS idx_sales_crm_sync_claimable
  ON nexus_ops.sales_crm_sync_queue (sync_status, next_attempt_at, created_at);
CREATE INDEX IF NOT EXISTS idx_sales_crm_sync_leases
  ON nexus_ops.sales_crm_sync_queue (lease_expires_at)
  WHERE sync_status = 'in_progress';

CREATE TABLE IF NOT EXISTS nexus_ops.sales_crm_entity_mappings (
  mapping_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  local_entity_type TEXT NOT NULL CHECK (local_entity_type IN ('organization', 'contact', 'inquiry', 'sales_lead', 'follow_up_task')),
  local_entity_id BIGINT NOT NULL,
  crm_entity_type TEXT NOT NULL CHECK (crm_entity_type IN ('Account', 'Contact', 'Lead', 'Task')),
  crm_entity_id TEXT NOT NULL CHECK (btrim(crm_entity_id) <> ''),
  external_correlation_id TEXT NOT NULL UNIQUE CHECK (btrim(external_correlation_id) <> ''),
  source_fingerprint TEXT NULL,
  field_ownership JSONB NOT NULL DEFAULT '{}'::jsonb CHECK (jsonb_typeof(field_ownership) = 'object'),
  sync_state TEXT NOT NULL DEFAULT 'active' CHECK (sync_state IN ('active', 'conflict', 'review')),
  last_synced_at TIMESTAMPTZ NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  UNIQUE (local_entity_type, local_entity_id),
  UNIQUE (crm_entity_type, crm_entity_id)
);

CREATE INDEX IF NOT EXISTS idx_sales_crm_mappings_correlation
  ON nexus_ops.sales_crm_entity_mappings (external_correlation_id);

CREATE TABLE IF NOT EXISTS nexus_ops.sales_crm_sync_attempts (
  attempt_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  crm_sync_id BIGINT NOT NULL REFERENCES nexus_ops.sales_crm_sync_queue (crm_sync_id) ON DELETE CASCADE,
  attempt_number INTEGER NOT NULL CHECK (attempt_number > 0),
  worker_id TEXT NOT NULL CHECK (btrim(worker_id) <> ''),
  outcome TEXT NOT NULL CHECK (outcome IN ('succeeded', 'retryable_failure', 'review', 'uncertain', 'conflict')),
  failure_class TEXT NULL CHECK (failure_class IS NULL OR failure_class IN (
    'authentication', 'authorization', 'validation', 'timeout_uncertain',
    'service_unavailable', 'conflict', 'human_review', 'unknown'
  )),
  http_status INTEGER NULL CHECK (http_status IS NULL OR http_status BETWEEN 100 AND 599),
  crm_entity_type TEXT NULL,
  crm_entity_id TEXT NULL,
  external_correlation_id TEXT NULL,
  latency_ms INTEGER NULL CHECK (latency_ms IS NULL OR latency_ms >= 0),
  error_summary TEXT NULL CHECK (error_summary IS NULL OR char_length(error_summary) <= 2000),
  evidence JSONB NOT NULL DEFAULT '{}'::jsonb CHECK (jsonb_typeof(evidence) = 'object'),
  occurred_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  UNIQUE (crm_sync_id, attempt_number)
);

CREATE INDEX IF NOT EXISTS idx_sales_crm_attempts_sync_time
  ON nexus_ops.sales_crm_sync_attempts (crm_sync_id, occurred_at);

CREATE OR REPLACE FUNCTION nexus_ops.prepare_sales_crm_sync(p_inquiry_id BIGINT)
RETURNS TABLE (
  inquiry_id BIGINT,
  sales_lead_id BIGINT,
  qualification_status TEXT,
  queued_count INTEGER,
  review_count INTEGER
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = nexus_ops, pg_catalog
AS $$
DECLARE
  v_inquiry nexus_ops.sales_lead_inquiries%ROWTYPE;
  v_lead nexus_ops.sales_leads%ROWTYPE;
  v_contact nexus_ops.customer_contacts%ROWTYPE;
  v_org nexus_ops.customer_organizations%ROWTYPE;
  v_task nexus_ops.sales_follow_up_tasks%ROWTYPE;
  v_queued INTEGER := 0;
  v_review INTEGER := 0;
  v_qualified BOOLEAN;
BEGIN
  SELECT sli.* INTO v_inquiry
    FROM nexus_ops.sales_lead_inquiries AS sli
   WHERE sli.inquiry_id = p_inquiry_id
   FOR UPDATE;
  IF NOT FOUND THEN
    RETURN QUERY SELECT p_inquiry_id, NULL::BIGINT, 'review'::TEXT, 0, 1;
    RETURN;
  END IF;

  SELECT sl.* INTO v_lead
    FROM nexus_ops.sales_leads AS sl
   WHERE sl.inquiry_id = v_inquiry.inquiry_id
   FOR UPDATE;
  IF NOT FOUND THEN
    RETURN QUERY SELECT v_inquiry.inquiry_id, NULL::BIGINT, 'review'::TEXT, 0, 1;
    RETURN;
  END IF;

  v_qualified := v_lead.qualification_status = 'qualified';
  SELECT cc.* INTO v_contact FROM nexus_ops.customer_contacts AS cc WHERE cc.contact_id = v_inquiry.contact_id;
  IF v_contact.contact_id IS NOT NULL THEN
    SELECT co.* INTO v_org FROM nexus_ops.customer_organizations AS co WHERE co.organization_id = v_contact.organization_id;
  END IF;
  SELECT sft.* INTO v_task FROM nexus_ops.sales_follow_up_tasks AS sft WHERE sft.sales_lead_id = v_lead.sales_lead_id;

  IF v_org.organization_id IS NOT NULL THEN
    INSERT INTO nexus_ops.sales_crm_sync_queue (
      entity_type, entity_id, operation, payload, idempotency_key, correlation_id
    ) VALUES (
      'organization', v_org.organization_id, 'upsert_organization',
      jsonb_build_object(
        'organization_id', v_org.organization_id,
        'name', v_org.organization_name,
        'domain', v_org.domain,
        'external_correlation_id', 'nexus-ops:organization:' || v_org.organization_id,
        'owned_fields', jsonb_build_array('name', 'description')
      ),
      'sales:crm:organization:' || v_org.organization_id,
      'nexus-ops:organization:' || v_org.organization_id
    ) ON CONFLICT (idempotency_key) DO UPDATE SET
      payload = EXCLUDED.payload,
      correlation_id = EXCLUDED.correlation_id,
      updated_at = CURRENT_TIMESTAMP
      WHERE nexus_ops.sales_crm_sync_queue.sync_status <> 'succeeded';
    v_queued := v_queued + 1;
  END IF;

  IF v_contact.contact_id IS NOT NULL THEN
    INSERT INTO nexus_ops.sales_crm_sync_queue (
      entity_type, entity_id, operation, payload, idempotency_key, correlation_id
    ) VALUES (
      'contact', v_contact.contact_id, 'upsert_contact',
      jsonb_build_object(
        'contact_id', v_contact.contact_id,
        'organization_id', v_contact.organization_id,
        'name', v_contact.display_name,
        'email', v_contact.email,
        'external_correlation_id', 'nexus-ops:contact:' || v_contact.contact_id,
        'owned_fields', jsonb_build_array('firstName', 'lastName', 'emailAddress', 'accountId')
      ),
      'sales:crm:contact:' || v_contact.contact_id,
      'nexus-ops:contact:' || v_contact.contact_id
    ) ON CONFLICT (idempotency_key) DO UPDATE SET
      payload = EXCLUDED.payload,
      correlation_id = EXCLUDED.correlation_id,
      updated_at = CURRENT_TIMESTAMP
      WHERE nexus_ops.sales_crm_sync_queue.sync_status <> 'succeeded';
    v_queued := v_queued + 1;
  END IF;

  INSERT INTO nexus_ops.sales_crm_sync_queue (
    entity_type, entity_id, operation, payload, idempotency_key, correlation_id
  ) VALUES (
    'inquiry', v_inquiry.inquiry_id, 'upsert_inquiry',
    jsonb_build_object(
      'inquiry_id', v_inquiry.inquiry_id,
      'sales_lead_id', v_lead.sales_lead_id,
      'contact_id', v_inquiry.contact_id,
      'qualification_status', v_lead.qualification_status,
      'summary', v_inquiry.inquiry_summary,
      'external_correlation_id', 'nexus-ops:inquiry:' || v_inquiry.inquiry_id,
      'owned_fields', jsonb_build_array('description')
    ),
    'sales:crm:inquiry:' || v_inquiry.inquiry_id,
    'nexus-ops:inquiry:' || v_inquiry.inquiry_id
  ) ON CONFLICT (idempotency_key) DO UPDATE SET
    payload = EXCLUDED.payload,
    correlation_id = EXCLUDED.correlation_id,
    updated_at = CURRENT_TIMESTAMP
    WHERE nexus_ops.sales_crm_sync_queue.sync_status <> 'succeeded';
  v_queued := v_queued + 1;

  INSERT INTO nexus_ops.sales_crm_sync_queue (
    entity_type, entity_id, operation, payload, idempotency_key, correlation_id
  ) VALUES (
    'sales_lead', v_lead.sales_lead_id, 'upsert_lead',
    jsonb_build_object(
      'sales_lead_id', v_lead.sales_lead_id,
      'inquiry_id', v_inquiry.inquiry_id,
      'contact_id', v_inquiry.contact_id,
      'organization_id', v_contact.organization_id,
      'qualification_status', v_lead.qualification_status,
      'lifecycle_state', v_lead.lifecycle_state,
      'priority', v_lead.priority,
      'interest', v_inquiry.product_interest,
      'requirements', v_inquiry.customer_requirements,
      'summary', v_inquiry.inquiry_summary,
      'external_correlation_id', 'nexus-ops:sales-lead:' || v_lead.sales_lead_id,
      'owned_fields', jsonb_build_array('name', 'description', 'emailAddress', 'accountId', 'status')
    ),
    'sales:crm:lead:' || v_lead.sales_lead_id,
    'nexus-ops:sales-lead:' || v_lead.sales_lead_id
  ) ON CONFLICT (idempotency_key) DO UPDATE SET
    payload = EXCLUDED.payload,
    correlation_id = EXCLUDED.correlation_id,
    updated_at = CURRENT_TIMESTAMP
    WHERE nexus_ops.sales_crm_sync_queue.sync_status <> 'succeeded';
  v_queued := v_queued + 1;

  IF v_task.follow_up_task_id IS NOT NULL THEN
    INSERT INTO nexus_ops.sales_crm_sync_queue (
      entity_type, entity_id, operation, payload, idempotency_key, correlation_id
    ) VALUES (
      'follow_up_task', v_task.follow_up_task_id, 'upsert_follow_up_task',
      jsonb_build_object(
        'follow_up_task_id', v_task.follow_up_task_id,
        'sales_lead_id', v_lead.sales_lead_id,
        'contact_id', v_task.contact_id,
        'subject', 'Follow up: ' || coalesce(v_inquiry.product_interest, 'sales inquiry'),
        'description', v_task.suggested_follow_up_draft,
        'status', v_task.task_status,
        'priority', v_task.priority,
        'due_at', v_task.due_at,
        'external_correlation_id', 'nexus-ops:follow-up-task:' || v_task.follow_up_task_id,
        'owned_fields', jsonb_build_array('name', 'description', 'status', 'priority', 'dateEnd')
      ),
      'sales:crm:follow-up-task:' || v_task.follow_up_task_id,
      'nexus-ops:follow-up-task:' || v_task.follow_up_task_id
    ) ON CONFLICT (idempotency_key) DO UPDATE SET
      payload = EXCLUDED.payload,
      correlation_id = EXCLUDED.correlation_id,
      updated_at = CURRENT_TIMESTAMP
      WHERE nexus_ops.sales_crm_sync_queue.sync_status <> 'succeeded';
    v_queued := v_queued + 1;
  END IF;

  -- An inquiry is composed into the EspoCRM Lead payload; it is not a second
  -- CRM Lead.  Close that local queue item with an immutable composition
  -- event so retries cannot create a duplicate remote lead.
  IF v_qualified THEN
    UPDATE nexus_ops.sales_crm_sync_queue AS q
       SET sync_status = 'succeeded',
           last_error = 'COMPOSED_INTO_SALES_LEAD',
           failure_class = NULL,
           lease_owner = NULL,
           lease_expires_at = NULL,
           next_attempt_at = NULL,
           updated_at = CURRENT_TIMESTAMP
     WHERE q.idempotency_key = 'sales:crm:inquiry:' || v_inquiry.inquiry_id
       AND q.sync_status IN ('pending', 'retryable_failure', 'in_progress');
    INSERT INTO nexus_ops.sales_audit_events (entity_type, entity_id, event_type, replay_key, actor_type, event_data)
    VALUES ('crm_sync', v_inquiry.inquiry_id, 'crm_sync_composed_into_lead',
      'sales:crm-sync:inquiry:' || v_inquiry.inquiry_id || ':composed', 'system',
      jsonb_build_object('sales_lead_id', v_lead.sales_lead_id, 'correlation_id', 'nexus-ops:inquiry:' || v_inquiry.inquiry_id))
    ON CONFLICT (replay_key) DO NOTHING;
  END IF;

  IF NOT v_qualified THEN
    UPDATE nexus_ops.sales_crm_sync_queue AS q
       SET sync_status = 'review',
           failure_class = 'human_review',
           last_error = 'QUALIFICATION_REQUIRES_HUMAN_REVIEW',
           lease_owner = NULL,
           lease_expires_at = NULL,
           updated_at = CURRENT_TIMESTAMP
     WHERE q.idempotency_key IN (
       'sales:crm:organization:' || coalesce(v_org.organization_id, 0),
       'sales:crm:contact:' || coalesce(v_contact.contact_id, 0),
       'sales:crm:inquiry:' || v_inquiry.inquiry_id,
       'sales:crm:lead:' || v_lead.sales_lead_id,
       'sales:crm:follow-up-task:' || coalesce(v_task.follow_up_task_id, 0)
     ) AND q.sync_status IN ('pending', 'retryable_failure');
    GET DIAGNOSTICS v_review = ROW_COUNT;
  END IF;

  RETURN QUERY SELECT v_inquiry.inquiry_id, v_lead.sales_lead_id,
    v_lead.qualification_status, v_queued, v_review;
END;
$$;

CREATE OR REPLACE FUNCTION nexus_ops.claim_sales_crm_sync_batch(
  p_worker_id TEXT,
  p_limit INTEGER DEFAULT 20,
  p_lease_seconds INTEGER DEFAULT 120
)
RETURNS TABLE (
  crm_sync_id BIGINT,
  entity_type TEXT,
  entity_id BIGINT,
  operation TEXT,
  payload JSONB,
  idempotency_key TEXT,
  correlation_id TEXT,
  attempt_count INTEGER,
  lease_expires_at TIMESTAMPTZ
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = nexus_ops, pg_catalog
AS $$
BEGIN
  IF nullif(btrim(p_worker_id), '') IS NULL OR p_limit < 1 OR p_limit > 100 OR p_lease_seconds < 10 OR p_lease_seconds > 900 THEN
    RAISE EXCEPTION 'INVALID_CRM_SYNC_CLAIM_ARGUMENTS';
  END IF;

  UPDATE nexus_ops.sales_crm_sync_queue AS q
     SET sync_status = CASE WHEN q.attempt_count >= 10 THEN 'review' ELSE 'retryable_failure' END,
         failure_class = CASE WHEN q.attempt_count >= 10 THEN 'human_review' ELSE 'timeout_uncertain' END,
         last_error = coalesce(q.last_error, 'CRM_SYNC_LEASE_EXPIRED'),
         lease_owner = NULL,
         lease_expires_at = NULL,
         next_attempt_at = CASE WHEN q.attempt_count >= 10 THEN NULL ELSE CURRENT_TIMESTAMP END,
         updated_at = CURRENT_TIMESTAMP
   WHERE q.sync_status = 'in_progress'
     AND q.lease_expires_at IS NOT NULL
     AND q.lease_expires_at < CURRENT_TIMESTAMP;

  RETURN QUERY
  WITH candidates AS (
    SELECT q.crm_sync_id
      FROM nexus_ops.sales_crm_sync_queue AS q
     WHERE q.sync_status IN ('pending', 'retryable_failure')
       AND (q.next_attempt_at IS NULL OR q.next_attempt_at <= CURRENT_TIMESTAMP)
     ORDER BY q.created_at, q.crm_sync_id
     FOR UPDATE SKIP LOCKED
     LIMIT p_limit
  ), claimed AS (
    UPDATE nexus_ops.sales_crm_sync_queue AS q
       SET sync_status = 'in_progress',
           attempt_count = q.attempt_count + 1,
           lease_owner = p_worker_id,
           lease_expires_at = CURRENT_TIMESTAMP + make_interval(secs => p_lease_seconds),
           last_attempt_at = CURRENT_TIMESTAMP,
           updated_at = CURRENT_TIMESTAMP
      FROM candidates AS c
     WHERE q.crm_sync_id = c.crm_sync_id
     RETURNING q.*
  )
  SELECT c.crm_sync_id, c.entity_type, c.entity_id, c.operation, c.payload,
         c.idempotency_key, c.correlation_id, c.attempt_count, c.lease_expires_at
    FROM claimed AS c;
END;
$$;

CREATE OR REPLACE FUNCTION nexus_ops.get_sales_crm_sync_context(p_crm_sync_id BIGINT)
RETURNS TABLE (
  crm_sync_id BIGINT,
  entity_type TEXT,
  entity_id BIGINT,
  operation TEXT,
  payload JSONB,
  idempotency_key TEXT,
  correlation_id TEXT,
  attempt_count INTEGER,
  current_crm_entity_type TEXT,
  current_crm_entity_id TEXT,
  account_crm_id TEXT,
  contact_crm_id TEXT
)
LANGUAGE sql
SECURITY DEFINER
SET search_path = nexus_ops, pg_catalog
AS $$
  SELECT q.crm_sync_id, q.entity_type, q.entity_id, q.operation, q.payload,
         q.idempotency_key, q.correlation_id, q.attempt_count,
         current_map.crm_entity_type, current_map.crm_entity_id,
         account_map.crm_entity_id, contact_map.crm_entity_id
    FROM nexus_ops.sales_crm_sync_queue AS q
    LEFT JOIN nexus_ops.sales_crm_entity_mappings AS current_map
      ON current_map.local_entity_type = q.entity_type
     AND current_map.local_entity_id = q.entity_id
    LEFT JOIN nexus_ops.sales_crm_entity_mappings AS account_map
      ON account_map.local_entity_type = 'organization'
     AND account_map.local_entity_id = NULLIF(q.payload ->> 'organization_id', '')::BIGINT
    LEFT JOIN nexus_ops.sales_crm_entity_mappings AS contact_map
      ON contact_map.local_entity_type = 'contact'
     AND contact_map.local_entity_id = NULLIF(q.payload ->> 'contact_id', '')::BIGINT
   WHERE q.crm_sync_id = p_crm_sync_id;
$$;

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
  ) ON CONFLICT (crm_sync_id, attempt_number) DO NOTHING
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

REVOKE ALL PRIVILEGES ON TABLE
  nexus_ops.sales_crm_entity_mappings,
  nexus_ops.sales_crm_sync_attempts
  FROM PUBLIC, :"nexus_ops_app_role";
REVOKE ALL PRIVILEGES ON SEQUENCE
  nexus_ops.sales_crm_entity_mappings_mapping_id_seq,
  nexus_ops.sales_crm_sync_attempts_attempt_id_seq
  FROM PUBLIC, :"nexus_ops_app_role";
REVOKE ALL PRIVILEGES ON FUNCTION nexus_ops.prepare_sales_crm_sync(BIGINT) FROM PUBLIC, :"nexus_ops_app_role";
REVOKE ALL PRIVILEGES ON FUNCTION nexus_ops.claim_sales_crm_sync_batch(TEXT, INTEGER, INTEGER) FROM PUBLIC, :"nexus_ops_app_role";
REVOKE ALL PRIVILEGES ON FUNCTION nexus_ops.get_sales_crm_sync_context(BIGINT) FROM PUBLIC, :"nexus_ops_app_role";
REVOKE ALL PRIVILEGES ON FUNCTION nexus_ops.record_sales_crm_sync_outcome(BIGINT, TEXT, TEXT, INTEGER, TEXT, TEXT, TEXT, TEXT, TEXT, INTEGER, TEXT, JSONB) FROM PUBLIC, :"nexus_ops_app_role";
GRANT EXECUTE ON FUNCTION nexus_ops.prepare_sales_crm_sync(BIGINT) TO :"nexus_ops_app_role";
GRANT EXECUTE ON FUNCTION nexus_ops.claim_sales_crm_sync_batch(TEXT, INTEGER, INTEGER) TO :"nexus_ops_app_role";
GRANT EXECUTE ON FUNCTION nexus_ops.get_sales_crm_sync_context(BIGINT) TO :"nexus_ops_app_role";
GRANT EXECUTE ON FUNCTION nexus_ops.record_sales_crm_sync_outcome(BIGINT, TEXT, TEXT, INTEGER, TEXT, TEXT, TEXT, TEXT, TEXT, INTEGER, TEXT, JSONB) TO :"nexus_ops_app_role";

COMMIT;
\set QUIET 0
