\set ON_ERROR_STOP on
\set QUIET 1
\getenv nexus_ops_app_role NEXUS_OPS_DB_ROLE
\if :{?nexus_ops_app_role}
\else
\quit 3
\endif
BEGIN;

-- A queued row is recoverable work, not a replay. Re-enter the bounded native
-- processing path so a prior downstream failure can complete without a new
-- attachment record.
DO $$
DECLARE
  v_definition TEXT;
  v_corrected TEXT;
BEGIN
  SELECT pg_get_functiondef('nexus_ops.persist_gmail_attachment_intake(text,text,text,text,text,text,bigint,text,text,text,text,text,jsonb)'::regprocedure)
    INTO v_definition;
  v_corrected := replace(v_definition,
    E'    RETURN QUERY SELECT v_attachment_id, v_document_id, v_status, ''replay_ignored''::TEXT,\n      (v_status IN (''duplicate'', ''completed''))::BOOLEAN, FALSE;\n    RETURN;',
    E'    IF v_status = ''queued'' THEN\n      RETURN QUERY SELECT v_attachment_id, v_document_id, v_status, ''resume_queued''::TEXT, FALSE, FALSE;\n      RETURN;\n    END IF;\n    RETURN QUERY SELECT v_attachment_id, v_document_id, v_status, ''replay_ignored''::TEXT,\n      (v_status IN (''duplicate'', ''completed''))::BOOLEAN, FALSE;\n    RETURN;');
  IF v_corrected = v_definition THEN
    RAISE EXCEPTION 'Phase 4C queued recovery correction found no target clause';
  END IF;
  EXECUTE v_corrected;
END;
$$;

REVOKE ALL PRIVILEGES ON FUNCTION nexus_ops.persist_gmail_attachment_intake(TEXT,TEXT,TEXT,TEXT,TEXT,TEXT,BIGINT,TEXT,TEXT,TEXT,TEXT,TEXT,JSONB) FROM PUBLIC;
REVOKE ALL PRIVILEGES ON FUNCTION nexus_ops.persist_gmail_attachment_intake(TEXT,TEXT,TEXT,TEXT,TEXT,TEXT,BIGINT,TEXT,TEXT,TEXT,TEXT,TEXT,JSONB) FROM :"nexus_ops_app_role";
GRANT EXECUTE ON FUNCTION nexus_ops.persist_gmail_attachment_intake(TEXT,TEXT,TEXT,TEXT,TEXT,TEXT,BIGINT,TEXT,TEXT,TEXT,TEXT,TEXT,JSONB) TO :"nexus_ops_app_role";

COMMIT;
\set QUIET 0
