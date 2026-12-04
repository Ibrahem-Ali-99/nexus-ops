\set ON_ERROR_STOP on
\set QUIET 1
\getenv nexus_ops_app_role NEXUS_OPS_DB_ROLE
\if :{?nexus_ops_app_role}
\else
\quit 3
\endif
BEGIN;

-- Invalid binaries are rejected on their own evidence. An existing hash must
-- not turn a malformed or non-PDF attachment into a duplicate business result.
DO $$
DECLARE
  v_definition TEXT;
  v_corrected TEXT;
BEGIN
  SELECT pg_get_functiondef('nexus_ops.persist_gmail_attachment_intake(text,text,text,text,text,text,bigint,text,text,text,text,text,jsonb)'::regprocedure)
    INTO v_definition;
  v_corrected := replace(v_definition,
    'IF p_sha256 IS NOT NULL THEN',
    'IF p_signature_status = ''valid'' AND p_sha256 IS NOT NULL THEN');
  v_corrected := replace(v_corrected,
    'v_result := CASE WHEN v_duplicate THEN ''duplicate_document''\n                  WHEN v_status = ''rejected'' THEN ''rejected_attachment''',
    'v_result := CASE WHEN v_status = ''rejected'' THEN ''rejected_attachment''\n                  WHEN v_duplicate THEN ''duplicate_document''');
  IF v_corrected = v_definition THEN
    RAISE EXCEPTION 'Phase 4C invalid attachment result correction found no target clauses';
  END IF;
  EXECUTE v_corrected;
END;
$$;

REVOKE ALL PRIVILEGES ON FUNCTION nexus_ops.persist_gmail_attachment_intake(TEXT,TEXT,TEXT,TEXT,TEXT,TEXT,BIGINT,TEXT,TEXT,TEXT,TEXT,TEXT,JSONB) FROM PUBLIC;
REVOKE ALL PRIVILEGES ON FUNCTION nexus_ops.persist_gmail_attachment_intake(TEXT,TEXT,TEXT,TEXT,TEXT,TEXT,BIGINT,TEXT,TEXT,TEXT,TEXT,TEXT,JSONB) FROM :"nexus_ops_app_role";
GRANT EXECUTE ON FUNCTION nexus_ops.persist_gmail_attachment_intake(TEXT,TEXT,TEXT,TEXT,TEXT,TEXT,BIGINT,TEXT,TEXT,TEXT,TEXT,TEXT,JSONB) TO :"nexus_ops_app_role";

COMMIT;
\set QUIET 0
