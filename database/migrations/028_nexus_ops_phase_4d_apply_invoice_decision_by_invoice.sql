-- Phase 4D: resolve an invoice's approval link inside a least-privilege boundary.
-- The n8n application role must not read invoice_approval_links directly.
\getenv nexus_ops_app_role NEXUS_OPS_DB_ROLE

CREATE OR REPLACE FUNCTION nexus_ops.apply_invoice_approval_decision_by_invoice(
  p_invoice_id BIGINT,
  p_state TEXT
)
RETURNS TEXT
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = nexus_ops, pg_catalog
AS $$
DECLARE
  v_approval_id BIGINT;
BEGIN
  IF p_invoice_id IS NULL THEN
    RAISE EXCEPTION 'INVOICE_ID_REQUIRED';
  END IF;

  SELECT approval_id
    INTO v_approval_id
    FROM nexus_ops.invoice_approval_links
   WHERE invoice_id = p_invoice_id
   FOR UPDATE;

  IF v_approval_id IS NULL THEN
    RAISE EXCEPTION 'INVOICE_APPROVAL_LINK_NOT_FOUND:%', p_invoice_id;
  END IF;

  RETURN nexus_ops.apply_invoice_approval_decision(v_approval_id, p_state);
END;
$$;

REVOKE ALL ON FUNCTION nexus_ops.apply_invoice_approval_decision_by_invoice(BIGINT, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION nexus_ops.apply_invoice_approval_decision_by_invoice(BIGINT, TEXT) TO :nexus_ops_app_role;
