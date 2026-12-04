\set ON_ERROR_STOP on
\set QUIET 1
\getenv nexus_ops_app_role NEXUS_OPS_DB_ROLE
\if :{?nexus_ops_app_role}
\else
\quit 3
\endif
BEGIN;

-- Phase 4C: selective Gmail attachment handoff and durable attachment idempotency.
-- This migration stores metadata and hashes only; document bytes remain in n8n's
-- bounded binary-data lifecycle and are never copied into PostgreSQL.
CREATE TABLE IF NOT EXISTS nexus_ops.gmail_attachment_intake (
  gmail_attachment_id BIGSERIAL PRIMARY KEY,
  gmail_message_id TEXT NOT NULL,
  gmail_thread_id TEXT,
  label_name TEXT NOT NULL CHECK (label_name = 'NEXUS_OPS_TEST'),
  provider_attachment_id TEXT NOT NULL,
  file_name TEXT NOT NULL DEFAULT '' CHECK (char_length(file_name) <= 512),
  claimed_mime_type TEXT NOT NULL DEFAULT '' CHECK (char_length(claimed_mime_type) <= 128),
  size_bytes BIGINT NOT NULL CHECK (size_bytes >= 0),
  sha256 CHAR(64) CHECK (sha256 IS NULL OR sha256 ~ '^[0-9a-f]{64}$'),
  signature_status TEXT NOT NULL CHECK (signature_status IN ('unchecked', 'valid', 'invalid')),
  processing_status TEXT NOT NULL CHECK (processing_status IN ('received', 'queued', 'processing', 'completed', 'review', 'duplicate', 'rejected', 'retryable', 'failed')),
  document_id BIGINT REFERENCES nexus_ops.invoice_documents(document_id) ON DELETE RESTRICT,
  correlation_id TEXT NOT NULL CHECK (char_length(correlation_id) BETWEEN 1 AND 200),
  attempt_count INTEGER NOT NULL DEFAULT 1 CHECK (attempt_count BETWEEN 1 AND 3),
  last_error_code TEXT CHECK (last_error_code IS NULL OR char_length(last_error_code) <= 120),
  metadata JSONB NOT NULL DEFAULT '{}'::JSONB CHECK (jsonb_typeof(metadata) = 'object'),
  first_seen_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  UNIQUE (gmail_message_id, provider_attachment_id)
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_gmail_attachment_sha256
  ON nexus_ops.gmail_attachment_intake (sha256) WHERE sha256 IS NOT NULL;
CREATE INDEX IF NOT EXISTS ix_gmail_attachment_status
  ON nexus_ops.gmail_attachment_intake (processing_status, updated_at);
CREATE INDEX IF NOT EXISTS ix_gmail_attachment_correlation
  ON nexus_ops.gmail_attachment_intake (correlation_id);

CREATE TABLE IF NOT EXISTS nexus_ops.gmail_attachment_attempts (
  attempt_id BIGSERIAL PRIMARY KEY,
  gmail_attachment_id BIGINT NOT NULL REFERENCES nexus_ops.gmail_attachment_intake(gmail_attachment_id) ON DELETE RESTRICT,
  attempt_number INTEGER NOT NULL CHECK (attempt_number BETWEEN 1 AND 3),
  status TEXT NOT NULL CHECK (status IN ('received', 'queued', 'processing', 'completed', 'review', 'duplicate', 'rejected', 'retryable', 'failed')),
  error_code TEXT,
  latency_ms INTEGER CHECK (latency_ms IS NULL OR latency_ms >= 0),
  metadata JSONB NOT NULL DEFAULT '{}'::JSONB CHECK (jsonb_typeof(metadata) = 'object'),
  occurred_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  UNIQUE (gmail_attachment_id, attempt_number)
);

CREATE TABLE IF NOT EXISTS nexus_ops.gmail_attachment_audit_events (
  audit_event_id BIGSERIAL PRIMARY KEY,
  gmail_attachment_id BIGINT NOT NULL REFERENCES nexus_ops.gmail_attachment_intake(gmail_attachment_id) ON DELETE RESTRICT,
  event_type TEXT NOT NULL,
  status TEXT NOT NULL,
  metadata JSONB NOT NULL DEFAULT '{}'::JSONB CHECK (jsonb_typeof(metadata) = 'object'),
  occurred_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE OR REPLACE FUNCTION nexus_ops.prevent_gmail_attachment_audit_mutation()
RETURNS TRIGGER LANGUAGE plpgsql SET search_path = nexus_ops, pg_catalog AS $$
BEGIN
  RAISE EXCEPTION 'GMAIL_ATTACHMENT_AUDIT_IMMUTABLE';
END;
$$;
DROP TRIGGER IF EXISTS trg_gmail_attachment_audit_immutable ON nexus_ops.gmail_attachment_audit_events;
CREATE TRIGGER trg_gmail_attachment_audit_immutable
  BEFORE UPDATE OR DELETE ON nexus_ops.gmail_attachment_audit_events
  FOR EACH ROW EXECUTE FUNCTION nexus_ops.prevent_gmail_attachment_audit_mutation();

CREATE OR REPLACE FUNCTION nexus_ops.persist_gmail_attachment_intake(
  p_gmail_message_id TEXT,
  p_gmail_thread_id TEXT,
  p_label_name TEXT,
  p_provider_attachment_id TEXT,
  p_file_name TEXT,
  p_claimed_mime_type TEXT,
  p_size_bytes BIGINT,
  p_sha256 TEXT,
  p_signature_status TEXT,
  p_processing_status TEXT,
  p_correlation_id TEXT,
  p_error_code TEXT DEFAULT NULL,
  p_metadata JSONB DEFAULT '{}'::JSONB
)
RETURNS TABLE (
  gmail_attachment_id BIGINT,
  document_id BIGINT,
  processing_status TEXT,
  result TEXT,
  duplicate BOOLEAN,
  retryable BOOLEAN
)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = nexus_ops, pg_catalog AS $$
DECLARE
  v_attachment_id BIGINT;
  v_document_id BIGINT;
  v_status TEXT;
  v_attempt_count INTEGER;
  v_duplicate BOOLEAN := FALSE;
  v_retryable BOOLEAN := FALSE;
  v_result TEXT;
  v_attempt_number INTEGER;
BEGIN
  IF NULLIF(btrim(p_gmail_message_id), '') IS NULL
     OR NULLIF(btrim(p_provider_attachment_id), '') IS NULL
     OR p_label_name <> 'NEXUS_OPS_TEST'
     OR NULLIF(btrim(p_correlation_id), '') IS NULL THEN
    RAISE EXCEPTION 'GMAIL_ATTACHMENT_IDENTITY_OR_LABEL_INVALID';
  END IF;
  IF p_size_bytes IS NULL OR p_size_bytes < 0 THEN
    RAISE EXCEPTION 'GMAIL_ATTACHMENT_SIZE_INVALID';
  END IF;
  IF p_sha256 IS NOT NULL AND p_sha256 !~ '^[0-9a-f]{64}$' THEN
    RAISE EXCEPTION 'GMAIL_ATTACHMENT_HASH_INVALID';
  END IF;

  SELECT a.gmail_attachment_id, a.document_id, a.processing_status, a.attempt_count
    INTO v_attachment_id, v_document_id, v_status, v_attempt_count
    FROM nexus_ops.gmail_attachment_intake a
   WHERE a.gmail_message_id = p_gmail_message_id
     AND a.provider_attachment_id = p_provider_attachment_id
   FOR UPDATE;

  IF v_attachment_id IS NOT NULL THEN
    IF v_status IN ('failed', 'retryable') AND v_attempt_count < 3 THEN
      v_attempt_number := v_attempt_count + 1;
      UPDATE nexus_ops.gmail_attachment_intake
         SET processing_status = 'retryable', attempt_count = v_attempt_number,
             last_error_code = NULLIF(left(btrim(p_error_code), 120), ''),
             updated_at = CURRENT_TIMESTAMP
       WHERE gmail_attachment_id = v_attachment_id;
      INSERT INTO nexus_ops.gmail_attachment_attempts (gmail_attachment_id, attempt_number, status, error_code, metadata)
        VALUES (v_attachment_id, v_attempt_number, 'retryable', NULLIF(left(btrim(p_error_code), 120), ''), COALESCE(p_metadata, '{}'::JSONB));
      INSERT INTO nexus_ops.gmail_attachment_audit_events (gmail_attachment_id, event_type, status, metadata)
        VALUES (v_attachment_id, 'retry_scheduled', 'retryable', jsonb_build_object('attempt_number', v_attempt_number));
      RETURN QUERY SELECT v_attachment_id, v_document_id, 'retryable'::TEXT, 'retry_scheduled'::TEXT, FALSE, TRUE;
      RETURN;
    END IF;
    RETURN QUERY SELECT v_attachment_id, v_document_id, v_status, 'replay_ignored'::TEXT,
      (v_status IN ('duplicate', 'completed'))::BOOLEAN, FALSE;
    RETURN;
  END IF;

  IF p_sha256 IS NOT NULL THEN
    SELECT d.document_id INTO v_document_id
      FROM nexus_ops.invoice_documents d
     WHERE d.sha256 = p_sha256
     ORDER BY d.document_id LIMIT 1;
    IF v_document_id IS NOT NULL THEN v_duplicate := TRUE; END IF;
  END IF;

  v_status := CASE
    WHEN COALESCE(p_signature_status, 'unchecked') <> 'valid' THEN 'rejected'
    WHEN v_duplicate THEN 'duplicate'
    WHEN COALESCE(p_processing_status, 'queued') NOT IN ('queued', 'processing') THEN 'review'
    ELSE 'queued'
  END;
  v_result := CASE WHEN v_duplicate THEN 'duplicate_document'
                  WHEN v_status = 'rejected' THEN 'rejected_attachment'
                  ELSE 'queued_for_invoice_processing' END;

  INSERT INTO nexus_ops.gmail_attachment_intake (
    gmail_message_id, gmail_thread_id, label_name, provider_attachment_id,
    file_name, claimed_mime_type, size_bytes, sha256, signature_status,
    processing_status, document_id, correlation_id, last_error_code, metadata
  ) VALUES (
    btrim(p_gmail_message_id), NULLIF(btrim(p_gmail_thread_id), ''), p_label_name,
    btrim(p_provider_attachment_id), left(COALESCE(p_file_name, ''), 512),
    left(COALESCE(p_claimed_mime_type, ''), 128), p_size_bytes, NULLIF(p_sha256, ''),
    COALESCE(p_signature_status, 'unchecked'), v_status, v_document_id,
    left(btrim(p_correlation_id), 200), NULLIF(left(COALESCE(p_error_code, ''), 120), ''),
    CASE WHEN p_metadata IS NULL OR jsonb_typeof(p_metadata) <> 'object' THEN '{}'::JSONB ELSE p_metadata END
  ) RETURNING gmail_attachment_intake.gmail_attachment_id INTO v_attachment_id;

  INSERT INTO nexus_ops.gmail_attachment_attempts (gmail_attachment_id, attempt_number, status, error_code, metadata)
    VALUES (v_attachment_id, 1, v_status, NULLIF(left(btrim(p_error_code), 120), ''), COALESCE(p_metadata, '{}'::JSONB));
  INSERT INTO nexus_ops.gmail_attachment_audit_events (gmail_attachment_id, event_type, status, metadata)
    VALUES (v_attachment_id, CASE WHEN v_duplicate THEN 'duplicate_document_prevented' ELSE 'attachment_intake_recorded' END,
            v_status, jsonb_build_object('sha256', p_sha256, 'file_name', left(COALESCE(p_file_name, ''), 128), 'result', v_result));
  RETURN QUERY SELECT v_attachment_id, v_document_id, v_status, v_result, v_duplicate, FALSE;
END;
$$;

CREATE OR REPLACE FUNCTION nexus_ops.complete_gmail_attachment_processing(
  p_gmail_attachment_id BIGINT,
  p_document_id BIGINT,
  p_status TEXT,
  p_error_code TEXT DEFAULT NULL,
  p_metadata JSONB DEFAULT '{}'::JSONB
)
RETURNS TABLE (gmail_attachment_id BIGINT, document_id BIGINT, processing_status TEXT, result TEXT)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = nexus_ops, pg_catalog AS $$
BEGIN
  IF p_status NOT IN ('completed', 'review', 'duplicate', 'rejected', 'retryable', 'failed') THEN
    RAISE EXCEPTION 'GMAIL_ATTACHMENT_COMPLETION_STATUS_INVALID';
  END IF;
  UPDATE nexus_ops.gmail_attachment_intake
     SET document_id = COALESCE(p_document_id, document_id), processing_status = p_status,
         last_error_code = NULLIF(left(btrim(p_error_code), 120), ''), updated_at = CURRENT_TIMESTAMP
   WHERE gmail_attachment_intake.gmail_attachment_id = p_gmail_attachment_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'GMAIL_ATTACHMENT_NOT_FOUND'; END IF;
  INSERT INTO nexus_ops.gmail_attachment_audit_events (gmail_attachment_id, event_type, status, metadata)
    VALUES (p_gmail_attachment_id, 'attachment_processing_completed', p_status, COALESCE(p_metadata, '{}'::JSONB));
  RETURN QUERY SELECT a.gmail_attachment_id, a.document_id, a.processing_status, 'completion_recorded'::TEXT
    FROM nexus_ops.gmail_attachment_intake a WHERE a.gmail_attachment_id = p_gmail_attachment_id;
END;
$$;

REVOKE ALL PRIVILEGES ON ALL TABLES IN SCHEMA nexus_ops FROM :"nexus_ops_app_role";
REVOKE ALL PRIVILEGES ON ALL SEQUENCES IN SCHEMA nexus_ops FROM :"nexus_ops_app_role";
REVOKE ALL PRIVILEGES ON FUNCTION nexus_ops.persist_gmail_attachment_intake(TEXT,TEXT,TEXT,TEXT,TEXT,TEXT,BIGINT,TEXT,TEXT,TEXT,TEXT,TEXT,JSONB) FROM PUBLIC;
REVOKE ALL PRIVILEGES ON FUNCTION nexus_ops.persist_gmail_attachment_intake(TEXT,TEXT,TEXT,TEXT,TEXT,TEXT,BIGINT,TEXT,TEXT,TEXT,TEXT,TEXT,JSONB) FROM :"nexus_ops_app_role";
GRANT EXECUTE ON FUNCTION nexus_ops.persist_gmail_attachment_intake(TEXT,TEXT,TEXT,TEXT,TEXT,TEXT,BIGINT,TEXT,TEXT,TEXT,TEXT,TEXT,JSONB) TO :"nexus_ops_app_role";
REVOKE ALL PRIVILEGES ON FUNCTION nexus_ops.complete_gmail_attachment_processing(BIGINT,BIGINT,TEXT,TEXT,JSONB) FROM PUBLIC;
REVOKE ALL PRIVILEGES ON FUNCTION nexus_ops.complete_gmail_attachment_processing(BIGINT,BIGINT,TEXT,TEXT,JSONB) FROM :"nexus_ops_app_role";
GRANT EXECUTE ON FUNCTION nexus_ops.complete_gmail_attachment_processing(BIGINT,BIGINT,TEXT,TEXT,JSONB) TO :"nexus_ops_app_role";

COMMIT;
\set QUIET 0
