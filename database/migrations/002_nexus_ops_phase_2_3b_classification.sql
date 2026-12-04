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

ALTER TABLE nexus_ops.processing_events
  DROP CONSTRAINT IF EXISTS processing_events_event_type_check;
ALTER TABLE nexus_ops.processing_events
  ADD CONSTRAINT processing_events_event_type_check
  CHECK (event_type IN (
    'email_persisted',
    'email_duplicate',
    'email_rejected',
    'classification_succeeded',
    'classification_duplicate',
    'classification_retryable_failure',
    'classification_review'
  ));

ALTER TABLE nexus_ops.processing_events
  DROP CONSTRAINT IF EXISTS processing_events_status_check;
ALTER TABLE nexus_ops.processing_events
  ADD CONSTRAINT processing_events_status_check
  CHECK (status IN (
    'accepted',
    'duplicate',
    'rejected',
    'processing',
    'succeeded',
    'retryable_failure',
    'review'
  ));

CREATE TABLE IF NOT EXISTS nexus_ops.classification_results (
  classification_result_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  incoming_email_id BIGINT NOT NULL UNIQUE
    REFERENCES nexus_ops.incoming_emails (email_id) ON DELETE CASCADE,
  category TEXT NOT NULL CHECK (category IN ('sales', 'finance', 'support', 'operations', 'spam', 'other')),
  priority TEXT NOT NULL CHECK (priority IN ('low', 'normal', 'high', 'urgent')),
  summary TEXT NOT NULL CHECK (btrim(summary) <> '' AND char_length(summary) <= 1000),
  rationale TEXT NOT NULL CHECK (btrim(rationale) <> '' AND char_length(rationale) <= 2000),
  model_reported_confidence NUMERIC(4,3) NOT NULL
    CHECK (model_reported_confidence >= 0 AND model_reported_confidence <= 1),
  confidence_type TEXT NOT NULL DEFAULT 'model_reported'
    CHECK (confidence_type = 'model_reported'),
  calibrated_probability NUMERIC(4,3) NULL
    CHECK (calibrated_probability IS NULL OR (calibrated_probability >= 0 AND calibrated_probability <= 1)),
  model_name TEXT NOT NULL CHECK (btrim(model_name) <> ''),
  model_digest TEXT NOT NULL CHECK (btrim(model_digest) <> ''),
  prompt_version TEXT NOT NULL CHECK (btrim(prompt_version) <> ''),
  processing_status TEXT NOT NULL DEFAULT 'succeeded'
    CHECK (processing_status = 'succeeded'),
  latency_ms INTEGER NOT NULL CHECK (latency_ms >= 0),
  classified_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE IF NOT EXISTS nexus_ops.classification_attempts (
  attempt_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  incoming_email_id BIGINT NOT NULL
    REFERENCES nexus_ops.incoming_emails (email_id) ON DELETE CASCADE,
  attempt_number INTEGER NOT NULL CHECK (attempt_number BETWEEN 1 AND 10),
  processing_status TEXT NOT NULL CHECK (processing_status IN (
    'processing',
    'succeeded',
    'retryable_failure',
    'review',
    'duplicate'
  )),
  failure_code TEXT NULL,
  failure_description TEXT NULL,
  model_name TEXT NULL,
  model_digest TEXT NULL,
  prompt_version TEXT NULL,
  latency_ms INTEGER NULL CHECK (latency_ms IS NULL OR latency_ms >= 0),
  started_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  completed_at TIMESTAMPTZ NULL,
  last_updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT uq_classification_attempt_email_number UNIQUE (incoming_email_id, attempt_number)
);

CREATE INDEX IF NOT EXISTS idx_classification_results_category
  ON nexus_ops.classification_results (category);
CREATE INDEX IF NOT EXISTS idx_classification_results_classified_at
  ON nexus_ops.classification_results (classified_at);
CREATE INDEX IF NOT EXISTS idx_classification_attempts_email
  ON nexus_ops.classification_attempts (incoming_email_id, attempt_number DESC);
CREATE INDEX IF NOT EXISTS idx_classification_attempts_status
  ON nexus_ops.classification_attempts (processing_status, last_updated_at);
CREATE INDEX IF NOT EXISTS idx_processing_events_classification
  ON nexus_ops.processing_events (event_type, created_at);

CREATE OR REPLACE FUNCTION nexus_ops.claim_email_classification(
  p_incoming_email_id BIGINT,
  p_model_name TEXT,
  p_model_digest TEXT,
  p_prompt_version TEXT,
  p_max_attempts INTEGER DEFAULT 3
)
RETURNS TABLE (
  claim_status TEXT,
  attempt_id BIGINT,
  attempt_number INTEGER,
  processing_status TEXT,
  classification_result_id BIGINT
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = nexus_ops, pg_catalog
AS $function$
DECLARE
  v_result_id BIGINT;
  v_attempt_id BIGINT;
  v_attempt_number INTEGER;
  v_attempt_status TEXT;
  v_started_at TIMESTAMPTZ;
  v_claim_status TEXT;
BEGIN
  IF p_max_attempts < 1 OR p_max_attempts > 10 THEN
    p_max_attempts := 3;
  END IF;

  PERFORM 1
    FROM nexus_ops.incoming_emails
   WHERE email_id = p_incoming_email_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RETURN QUERY SELECT 'review'::TEXT, NULL::BIGINT, NULL::INTEGER,
      'review'::TEXT, NULL::BIGINT;
    RETURN;
  END IF;

  SELECT cr.classification_result_id
    INTO v_result_id
    FROM nexus_ops.classification_results cr
   WHERE cr.incoming_email_id = p_incoming_email_id;

  IF v_result_id IS NOT NULL THEN
    RETURN QUERY SELECT 'already_completed'::TEXT, NULL::BIGINT, NULL::INTEGER,
      'succeeded'::TEXT, v_result_id;
    RETURN;
  END IF;

  SELECT ca.attempt_id, ca.attempt_number, ca.processing_status, ca.started_at
    INTO v_attempt_id, v_attempt_number, v_attempt_status, v_started_at
    FROM nexus_ops.classification_attempts ca
   WHERE ca.incoming_email_id = p_incoming_email_id
   ORDER BY ca.attempt_number DESC
   LIMIT 1
   FOR UPDATE;

  IF v_attempt_id IS NULL THEN
    INSERT INTO nexus_ops.classification_attempts (
      incoming_email_id, attempt_number, processing_status,
      model_name, model_digest, prompt_version
    )
    VALUES (
      p_incoming_email_id, 1, 'processing',
      p_model_name, p_model_digest, p_prompt_version
    )
    RETURNING classification_attempts.attempt_id INTO v_attempt_id;

    RETURN QUERY SELECT 'claimed'::TEXT, v_attempt_id, 1,
      'processing'::TEXT, NULL::BIGINT;
    RETURN;
  END IF;

  IF v_attempt_status = 'processing'
     AND v_started_at > CURRENT_TIMESTAMP - INTERVAL '10 minutes' THEN
    RETURN QUERY SELECT 'in_progress'::TEXT, v_attempt_id, v_attempt_number,
      v_attempt_status, NULL::BIGINT;
    RETURN;
  END IF;

  IF v_attempt_status = 'processing' THEN
    UPDATE nexus_ops.classification_attempts
       SET processing_status = 'retryable_failure',
           failure_code = 'STALE_CLASSIFICATION_CLAIM',
           failure_description = 'The previous classification claim exceeded the recovery window.',
           completed_at = CURRENT_TIMESTAMP,
           last_updated_at = CURRENT_TIMESTAMP
     WHERE attempt_id = v_attempt_id;
    v_attempt_status := 'retryable_failure';
  END IF;

  IF v_attempt_status = 'retryable_failure' AND v_attempt_number < p_max_attempts THEN
    INSERT INTO nexus_ops.classification_attempts (
      incoming_email_id, attempt_number, processing_status,
      model_name, model_digest, prompt_version
    )
    VALUES (
      p_incoming_email_id, v_attempt_number + 1, 'processing',
      p_model_name, p_model_digest, p_prompt_version
    )
    RETURNING classification_attempts.attempt_id INTO v_attempt_id;

    RETURN QUERY SELECT 'claimed'::TEXT, v_attempt_id, v_attempt_number + 1,
      'processing'::TEXT, NULL::BIGINT;
    RETURN;
  END IF;

  IF v_attempt_status = 'review' OR v_attempt_number >= p_max_attempts THEN
    v_claim_status := 'review';
  ELSE
    v_claim_status := 'in_progress';
  END IF;

  RETURN QUERY SELECT v_claim_status, v_attempt_id, v_attempt_number,
    v_attempt_status, NULL::BIGINT;
END;
$function$;

CREATE OR REPLACE FUNCTION nexus_ops.persist_classification_result(
  p_attempt_id BIGINT,
  p_incoming_email_id BIGINT,
  p_category TEXT,
  p_priority TEXT,
  p_summary TEXT,
  p_rationale TEXT,
  p_model_reported_confidence NUMERIC,
  p_confidence_type TEXT,
  p_calibrated_probability NUMERIC,
  p_model_name TEXT,
  p_model_digest TEXT,
  p_prompt_version TEXT,
  p_latency_ms INTEGER
)
RETURNS TABLE (
  persistence_status TEXT,
  classification_result_id BIGINT,
  processing_event_id BIGINT
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = nexus_ops, pg_catalog
AS $function$
DECLARE
  v_result_id BIGINT;
  v_event_id BIGINT;
  v_attempt_number INTEGER;
  v_status TEXT;
  v_event_type TEXT;
  v_inserted BOOLEAN := FALSE;
BEGIN
  PERFORM 1
    FROM nexus_ops.classification_attempts
   WHERE attempt_id = p_attempt_id
     AND incoming_email_id = p_incoming_email_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RETURN QUERY SELECT 'review'::TEXT, NULL::BIGINT, NULL::BIGINT;
    RETURN;
  END IF;

  SELECT cr.classification_result_id
    INTO v_result_id
    FROM nexus_ops.classification_results cr
   WHERE cr.incoming_email_id = p_incoming_email_id;

  IF v_result_id IS NULL THEN
    INSERT INTO nexus_ops.classification_results (
      incoming_email_id, category, priority, summary, rationale,
      model_reported_confidence, confidence_type, calibrated_probability,
      model_name, model_digest, prompt_version, latency_ms
    )
    VALUES (
      p_incoming_email_id, p_category, p_priority, p_summary, p_rationale,
      p_model_reported_confidence, p_confidence_type, p_calibrated_probability,
      p_model_name, p_model_digest, p_prompt_version, p_latency_ms
    )
    ON CONFLICT (incoming_email_id) DO NOTHING
    RETURNING nexus_ops.classification_results.classification_result_id INTO v_result_id;
    v_inserted := v_result_id IS NOT NULL;
  ELSE
    v_inserted := FALSE;
  END IF;

  SELECT attempt_number INTO v_attempt_number
    FROM nexus_ops.classification_attempts
   WHERE attempt_id = p_attempt_id;

  IF v_result_id IS NULL THEN
    SELECT cr.classification_result_id INTO v_result_id
      FROM nexus_ops.classification_results cr
     WHERE cr.incoming_email_id = p_incoming_email_id;
  END IF;

  IF EXISTS (
    SELECT 1 FROM nexus_ops.classification_attempts
     WHERE attempt_id = p_attempt_id
       AND processing_status = 'processing'
  ) THEN
    v_status := CASE
      WHEN EXISTS (
        SELECT 1 FROM nexus_ops.classification_results cr
         WHERE cr.incoming_email_id = p_incoming_email_id
           AND cr.classification_result_id = v_result_id
      ) THEN 'accepted'
      ELSE 'review'
    END;
  ELSE
    v_status := 'already_completed';
  END IF;

  IF v_inserted THEN
    v_status := 'accepted';
    UPDATE nexus_ops.classification_attempts
       SET processing_status = 'succeeded',
           completed_at = CURRENT_TIMESTAMP,
           last_updated_at = CURRENT_TIMESTAMP,
           latency_ms = p_latency_ms
     WHERE attempt_id = p_attempt_id;
    v_event_type := 'classification_succeeded';
  ELSE
    v_status := 'duplicate';
    UPDATE nexus_ops.classification_attempts
       SET processing_status = 'duplicate',
           completed_at = CURRENT_TIMESTAMP,
           last_updated_at = CURRENT_TIMESTAMP,
           latency_ms = p_latency_ms
     WHERE attempt_id = p_attempt_id
       AND processing_status = 'processing';
    v_event_type := 'classification_duplicate';
  END IF;

  INSERT INTO nexus_ops.processing_events (
    event_type, status, source, message_id, incoming_email_id, details
  )
  SELECT v_event_type,
         CASE WHEN v_event_type = 'classification_succeeded' THEN 'succeeded' ELSE 'duplicate' END,
         ie.source,
         ie.message_id,
         p_incoming_email_id,
         jsonb_build_object(
           'attempt_number', v_attempt_number,
           'category', CASE WHEN v_event_type = 'classification_succeeded' THEN p_category ELSE NULL END,
           'priority', CASE WHEN v_event_type = 'classification_succeeded' THEN p_priority ELSE NULL END,
           'model_name', p_model_name,
           'model_digest', p_model_digest,
           'prompt_version', p_prompt_version,
           'latency_ms', p_latency_ms,
           'confidence_type', p_confidence_type
         )
    FROM nexus_ops.incoming_emails ie
   WHERE ie.email_id = p_incoming_email_id
  RETURNING event_id INTO v_event_id;

  RETURN QUERY SELECT v_status, v_result_id, v_event_id;
END;
$function$;

CREATE OR REPLACE FUNCTION nexus_ops.record_classification_failure(
  p_attempt_id BIGINT,
  p_incoming_email_id BIGINT,
  p_processing_status TEXT,
  p_failure_code TEXT,
  p_failure_description TEXT,
  p_model_name TEXT,
  p_model_digest TEXT,
  p_prompt_version TEXT,
  p_latency_ms INTEGER
)
RETURNS TABLE (
  failure_status TEXT,
  attempt_id BIGINT,
  processing_event_id BIGINT
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = nexus_ops, pg_catalog
AS $function$
DECLARE
  v_event_id BIGINT;
  v_status TEXT;
  v_event_type TEXT;
BEGIN
  v_status := CASE
    WHEN p_processing_status = 'retryable_failure' THEN 'retryable_failure'
    ELSE 'review'
  END;
  v_event_type := CASE
    WHEN v_status = 'retryable_failure' THEN 'classification_retryable_failure'
    ELSE 'classification_review'
  END;

  UPDATE nexus_ops.classification_attempts
     SET processing_status = v_status,
         failure_code = left(coalesce(p_failure_code, 'CLASSIFICATION_FAILED'), 128),
         failure_description = left(coalesce(p_failure_description, 'Classification did not produce an acceptable result.'), 2000),
         model_name = p_model_name,
         model_digest = p_model_digest,
         prompt_version = p_prompt_version,
         latency_ms = p_latency_ms,
         completed_at = CURRENT_TIMESTAMP,
         last_updated_at = CURRENT_TIMESTAMP
   WHERE classification_attempts.attempt_id = p_attempt_id
     AND classification_attempts.incoming_email_id = p_incoming_email_id
     AND classification_attempts.processing_status = 'processing';

  IF NOT FOUND THEN
    SELECT ca.processing_status INTO v_status
      FROM nexus_ops.classification_attempts ca
     WHERE ca.attempt_id = p_attempt_id
       AND ca.incoming_email_id = p_incoming_email_id;
    v_status := coalesce(v_status, 'review');
  END IF;

  INSERT INTO nexus_ops.processing_events (
    event_type, status, source, message_id, incoming_email_id, details
  )
  SELECT v_event_type,
         v_status,
         ie.source,
         ie.message_id,
         p_incoming_email_id,
         jsonb_build_object(
           'failure_code', p_failure_code,
           'failure_description', left(coalesce(p_failure_description, ''), 500),
           'model_name', p_model_name,
           'model_digest', p_model_digest,
           'prompt_version', p_prompt_version,
           'latency_ms', p_latency_ms
         )
    FROM nexus_ops.incoming_emails ie
   WHERE ie.email_id = p_incoming_email_id
  RETURNING event_id INTO v_event_id;

  RETURN QUERY SELECT v_status, p_attempt_id, v_event_id;
END;
$function$;

REVOKE ALL PRIVILEGES ON ALL TABLES IN SCHEMA nexus_ops FROM :"nexus_ops_app_role";
REVOKE ALL PRIVILEGES ON ALL SEQUENCES IN SCHEMA nexus_ops FROM :"nexus_ops_app_role";
REVOKE ALL PRIVILEGES ON FUNCTION nexus_ops.claim_email_classification(BIGINT, TEXT, TEXT, TEXT, INTEGER) FROM PUBLIC;
REVOKE ALL PRIVILEGES ON FUNCTION nexus_ops.persist_classification_result(BIGINT, BIGINT, TEXT, TEXT, TEXT, TEXT, NUMERIC, TEXT, NUMERIC, TEXT, TEXT, TEXT, INTEGER) FROM PUBLIC;
REVOKE ALL PRIVILEGES ON FUNCTION nexus_ops.record_classification_failure(BIGINT, BIGINT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, INTEGER) FROM PUBLIC;
REVOKE ALL PRIVILEGES ON FUNCTION nexus_ops.claim_email_classification(BIGINT, TEXT, TEXT, TEXT, INTEGER) FROM :"nexus_ops_app_role";
REVOKE ALL PRIVILEGES ON FUNCTION nexus_ops.persist_classification_result(BIGINT, BIGINT, TEXT, TEXT, TEXT, TEXT, NUMERIC, TEXT, NUMERIC, TEXT, TEXT, TEXT, INTEGER) FROM :"nexus_ops_app_role";
REVOKE ALL PRIVILEGES ON FUNCTION nexus_ops.record_classification_failure(BIGINT, BIGINT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, INTEGER) FROM :"nexus_ops_app_role";
GRANT EXECUTE ON FUNCTION nexus_ops.claim_email_classification(BIGINT, TEXT, TEXT, TEXT, INTEGER) TO :"nexus_ops_app_role";
GRANT EXECUTE ON FUNCTION nexus_ops.persist_classification_result(BIGINT, BIGINT, TEXT, TEXT, TEXT, TEXT, NUMERIC, TEXT, NUMERIC, TEXT, TEXT, TEXT, INTEGER) TO :"nexus_ops_app_role";
GRANT EXECUTE ON FUNCTION nexus_ops.record_classification_failure(BIGINT, BIGINT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, INTEGER) TO :"nexus_ops_app_role";

COMMIT;
\set QUIET 0
