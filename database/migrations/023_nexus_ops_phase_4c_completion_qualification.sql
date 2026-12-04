\set ON_ERROR_STOP on
\set QUIET 1
\getenv nexus_ops_app_role NEXUS_OPS_DB_ROLE
\if :{?nexus_ops_app_role}
\else
\quit 3
\endif
BEGIN;

DO $$
DECLARE
  v_definition TEXT;
  v_corrected TEXT;
BEGIN
  SELECT pg_get_functiondef('nexus_ops.complete_gmail_attachment_processing(bigint,bigint,text,text,jsonb)'::regprocedure)
    INTO v_definition;
  v_corrected := replace(v_definition,
    'SET document_id = COALESCE(p_document_id, document_id),',
    'SET document_id = COALESCE(p_document_id, gmail_attachment_intake.document_id),');
  IF v_corrected = v_definition THEN
    RAISE EXCEPTION 'Phase 4C completion qualification found no target clause';
  END IF;
  EXECUTE v_corrected;
END;
$$;

REVOKE ALL PRIVILEGES ON FUNCTION nexus_ops.complete_gmail_attachment_processing(BIGINT,BIGINT,TEXT,TEXT,JSONB) FROM PUBLIC;
REVOKE ALL PRIVILEGES ON FUNCTION nexus_ops.complete_gmail_attachment_processing(BIGINT,BIGINT,TEXT,TEXT,JSONB) FROM :"nexus_ops_app_role";
GRANT EXECUTE ON FUNCTION nexus_ops.complete_gmail_attachment_processing(BIGINT,BIGINT,TEXT,TEXT,JSONB) TO :"nexus_ops_app_role";

COMMIT;
\set QUIET 0
