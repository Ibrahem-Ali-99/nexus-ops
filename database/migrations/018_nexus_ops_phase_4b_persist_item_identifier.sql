\set ON_ERROR_STOP on
\set QUIET 1
\getenv nexus_ops_app_role NEXUS_OPS_DB_ROLE
\if :{?nexus_ops_app_role}
\else
\quit 3
\endif
BEGIN;

-- Preserve an explicitly extracted item identifier at the Phase 4A/4B
-- boundary. The description fallback remains available for older rows.
DO $$
DECLARE
  v_definition TEXT;
  v_corrected TEXT;
BEGIN
  SELECT pg_get_functiondef('nexus_ops.persist_invoice_processing(text,text,text,text,bigint,text,text,text,jsonb,jsonb,text,integer,jsonb,text)'::regprocedure)
    INTO v_definition;
  v_corrected := replace(
    v_definition,
    'INSERT INTO nexus_ops.invoice_line_items (invoice_id, line_number, description, quantity, unit_price, line_total, tax_amount, discount_amount, currency, evidence)',
    'INSERT INTO nexus_ops.invoice_line_items (invoice_id, line_number, description, item_identifier, quantity, unit_price, line_total, tax_amount, discount_amount, currency, evidence)'
  );
  v_corrected := replace(
    v_corrected,
    'VALUES (v_invoice_id, v_line_number, NULLIF(btrim(v_line->>''description''), ''''), v_quantity, v_unit_price, v_line_total,',
    'VALUES (v_invoice_id, v_line_number, NULLIF(btrim(v_line->>''description''), ''''), NULLIF(btrim(v_line->>''item_identifier''), ''''), v_quantity, v_unit_price, v_line_total,'
  );
  IF v_corrected = v_definition THEN
    RAISE EXCEPTION 'Phase 4B item identifier persistence correction found no target clauses';
  END IF;
  EXECUTE v_corrected;
END;
$$;

REVOKE ALL PRIVILEGES ON FUNCTION nexus_ops.persist_invoice_processing(TEXT, TEXT, TEXT, TEXT, BIGINT, TEXT, TEXT, TEXT, JSONB, JSONB, TEXT, INTEGER, JSONB, TEXT) FROM PUBLIC;
REVOKE ALL PRIVILEGES ON FUNCTION nexus_ops.persist_invoice_processing(TEXT, TEXT, TEXT, TEXT, BIGINT, TEXT, TEXT, TEXT, JSONB, JSONB, TEXT, INTEGER, JSONB, TEXT) FROM :"nexus_ops_app_role";
GRANT EXECUTE ON FUNCTION nexus_ops.persist_invoice_processing(TEXT, TEXT, TEXT, TEXT, BIGINT, TEXT, TEXT, TEXT, JSONB, JSONB, TEXT, INTEGER, JSONB, TEXT) TO :"nexus_ops_app_role";

COMMIT;
\set QUIET 0
