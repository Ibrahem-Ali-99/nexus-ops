\set ON_ERROR_STOP on
\set QUIET 1
BEGIN;

-- Phase 4A corrective migration: PL/pgSQL RETURNING must qualify the target
-- column because the function exposes an output column named invoice_id.
DO $$
DECLARE
  v_definition TEXT;
  v_corrected TEXT;
BEGIN
  SELECT pg_get_functiondef('nexus_ops.persist_invoice_processing(text,text,text,text,bigint,text,text,text,jsonb,jsonb,text,integer,jsonb,text)'::regprocedure)
    INTO v_definition;
  v_corrected := replace(v_definition, 'RETURNING invoice_id INTO v_invoice_id', 'RETURNING invoices.invoice_id INTO v_invoice_id');
  IF v_corrected = v_definition THEN
    RAISE EXCEPTION 'Phase 4A persistence function correction did not find the ambiguous RETURNING clause';
  END IF;
  EXECUTE v_corrected;
END;
$$;

COMMIT;
\set QUIET 0
