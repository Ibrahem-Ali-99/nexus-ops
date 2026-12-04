\set ON_ERROR_STOP on
\set QUIET 1
\getenv nexus_ops_app_role NEXUS_OPS_DB_ROLE
\if :{?nexus_ops_app_role}
\else
\quit 3
\endif
BEGIN;

-- A provider attachment identity is immutable. A replay with different bytes
-- is an explicit conflict, never a silently ignored retry.
DO $$
DECLARE
  v_definition TEXT;
  v_corrected TEXT;
BEGIN
  SELECT pg_get_functiondef('nexus_ops.persist_gmail_attachment_intake(text,text,text,text,text,text,bigint,text,text,text,text,text,jsonb)'::regprocedure)
    INTO v_definition;
  v_corrected := replace(v_definition,
    E'v_attempt_number INTEGER;\nBEGIN',
    E'v_attempt_number INTEGER;\n  v_existing_sha CHAR(64);\nBEGIN');
  v_corrected := replace(v_corrected,
    E'SELECT a.gmail_attachment_id, a.document_id, a.processing_status, a.attempt_count\n    INTO v_attachment_id, v_document_id, v_status, v_attempt_count',
    E'SELECT a.gmail_attachment_id, a.document_id, a.processing_status, a.attempt_count, a.sha256\n    INTO v_attachment_id, v_document_id, v_status, v_attempt_count, v_existing_sha');
  v_corrected := replace(v_corrected,
    E'IF v_attachment_id IS NOT NULL THEN\n    IF v_status IN (''failed'', ''retryable'') AND v_attempt_count < 3 THEN',
    E'IF v_attachment_id IS NOT NULL THEN\n    IF v_existing_sha IS NOT NULL AND p_sha256 IS NOT NULL AND v_existing_sha <> p_sha256 THEN\n      INSERT INTO nexus_ops.gmail_attachment_audit_events (gmail_attachment_id, event_type, status, metadata)\n        VALUES (v_attachment_id, ''attachment_identity_hash_conflict'', ''failed'', jsonb_build_object(''existing_sha256'', v_existing_sha, ''received_sha256'', p_sha256));\n      RETURN QUERY SELECT v_attachment_id, v_document_id, v_status, ''attachment_identity_hash_conflict''::TEXT, FALSE, FALSE;\n      RETURN;\n    END IF;\n    IF v_status IN (''failed'', ''retryable'') AND v_attempt_count < 3 THEN');
  IF v_corrected = v_definition THEN
    RAISE EXCEPTION 'Phase 4C attachment hash conflict correction found no target clauses';
  END IF;
  EXECUTE v_corrected;
END;
$$;

REVOKE ALL PRIVILEGES ON FUNCTION nexus_ops.persist_gmail_attachment_intake(TEXT,TEXT,TEXT,TEXT,TEXT,TEXT,BIGINT,TEXT,TEXT,TEXT,TEXT,TEXT,JSONB) FROM PUBLIC;
REVOKE ALL PRIVILEGES ON FUNCTION nexus_ops.persist_gmail_attachment_intake(TEXT,TEXT,TEXT,TEXT,TEXT,TEXT,BIGINT,TEXT,TEXT,TEXT,TEXT,TEXT,JSONB) FROM :"nexus_ops_app_role";
GRANT EXECUTE ON FUNCTION nexus_ops.persist_gmail_attachment_intake(TEXT,TEXT,TEXT,TEXT,TEXT,TEXT,BIGINT,TEXT,TEXT,TEXT,TEXT,TEXT,JSONB) TO :"nexus_ops_app_role";

COMMIT;
\set QUIET 0
