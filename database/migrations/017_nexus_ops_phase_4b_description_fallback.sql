\set ON_ERROR_STOP on
\set QUIET 1
\getenv nexus_ops_app_role NEXUS_OPS_DB_ROLE
\if :{?nexus_ops_app_role}
\else
\quit 3
\endif
BEGIN;

-- Phase 4B correction: Phase 4A descriptions are a supported fallback when
-- an upstream extractor did not persist an explicit item_identifier.
CREATE OR REPLACE FUNCTION nexus_ops.reconcile_invoice(
  p_invoice_id BIGINT,
  p_tolerance JSONB DEFAULT '{}'::jsonb
)
RETURNS TABLE (
  reconciliation_id BIGINT,
  invoice_id BIGINT,
  po_id BIGINT,
  status TEXT,
  duplicate BOOLEAN,
  discrepancy_details JSONB,
  latency_ms INTEGER
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = nexus_ops, pg_catalog
AS $$
DECLARE
  v_started_at TIMESTAMPTZ := clock_timestamp();
  v_invoice nexus_ops.invoices%ROWTYPE;
  v_po nexus_ops.purchase_orders%ROWTYPE;
  v_po_line nexus_ops.purchase_order_line_items%ROWTYPE;
  v_invoice_line nexus_ops.invoice_line_items%ROWTYPE;
  v_existing nexus_ops.invoice_reconciliation_results%ROWTYPE;
  v_supplier_id BIGINT;
  v_reconciliation_id BIGINT;
  v_attempt_id BIGINT;
  v_receipt_count INTEGER := 0;
  v_supplier_mismatch BOOLEAN := FALSE;
  v_currency_mismatch BOOLEAN := FALSE;
  v_missing_gr BOOLEAN := FALSE;
  v_quantity_mismatch BOOLEAN := FALSE;
  v_price_mismatch BOOLEAN := FALSE;
  v_partial BOOLEAN := FALSE;
  v_total_mismatch BOOLEAN := FALSE;
  v_discrepancies JSONB := '[]'::jsonb;
  v_tolerance JSONB := jsonb_build_object('quantity_abs', '0.000001', 'price_abs', '0.01', 'amount_abs', '0.01');
  v_quantity_abs NUMERIC := 0.000001;
  v_price_abs NUMERIC := 0.01;
  v_amount_abs NUMERIC := 0.01;
  v_prior_quantity NUMERIC := 0;
  v_received_quantity NUMERIC := 0;
  v_invoice_quantity NUMERIC := 0;
  v_latency INTEGER;
  v_status TEXT;
  v_po_reference TEXT;
  v_invoice_key TEXT;
  v_po_key TEXT;
  v_invoice_subtotal NUMERIC;
  v_calculated_subtotal NUMERIC := 0;
BEGIN
  IF p_invoice_id IS NULL OR p_invoice_id <= 0 THEN RAISE EXCEPTION 'INVOICE_ID_INVALID'; END IF;
  PERFORM pg_advisory_xact_lock(p_invoice_id);

  IF jsonb_typeof(p_tolerance) = 'object' THEN
    IF (p_tolerance->>'quantity_abs') ~ '^([0-9]+(\\.[0-9]+)?)$' THEN v_quantity_abs := (p_tolerance->>'quantity_abs')::NUMERIC; END IF;
    IF (p_tolerance->>'price_abs') ~ '^([0-9]+(\\.[0-9]+)?)$' THEN v_price_abs := (p_tolerance->>'price_abs')::NUMERIC; END IF;
    IF (p_tolerance->>'amount_abs') ~ '^([0-9]+(\\.[0-9]+)?)$' THEN v_amount_abs := (p_tolerance->>'amount_abs')::NUMERIC; END IF;
  END IF;
  v_tolerance := jsonb_build_object('quantity_abs', v_quantity_abs::TEXT, 'price_abs', v_price_abs::TEXT, 'amount_abs', v_amount_abs::TEXT);

  SELECT * INTO v_invoice FROM nexus_ops.invoices AS inv WHERE inv.invoice_id = p_invoice_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'INVOICE_NOT_FOUND:%', p_invoice_id; END IF;

  SELECT * INTO v_existing FROM nexus_ops.invoice_reconciliation_results AS rr WHERE rr.invoice_id = p_invoice_id;
  IF FOUND THEN
    v_latency := GREATEST(0, (EXTRACT(EPOCH FROM (clock_timestamp() - v_started_at)) * 1000)::INTEGER);
    INSERT INTO nexus_ops.invoice_reconciliation_attempts (invoice_id, reconciliation_id, status, duplicate, discrepancy_details, latency_ms)
    VALUES (p_invoice_id, v_existing.reconciliation_id, 'duplicate_invoice', TRUE,
            jsonb_build_array(jsonb_build_object('code','DUPLICATE_RECONCILIATION','message','The invoice already has a canonical reconciliation result.')), v_latency)
    RETURNING reconciliation_attempt_id INTO v_attempt_id;
    INSERT INTO nexus_ops.invoice_reconciliation_audit_events (invoice_id, reconciliation_id, event_type, status, metadata)
    VALUES (p_invoice_id, v_existing.reconciliation_id, 'duplicate_reconciliation_prevented', 'duplicate', jsonb_build_object('attempt_id', v_attempt_id));
    RETURN QUERY SELECT v_existing.reconciliation_id, p_invoice_id, v_existing.po_id, 'duplicate_invoice'::TEXT, TRUE,
                        jsonb_build_array(jsonb_build_object('code','DUPLICATE_RECONCILIATION','message','The invoice already has a canonical reconciliation result.')), v_latency;
    RETURN;
  END IF;

  v_po_reference := NULLIF(btrim(v_invoice.purchase_order_reference), '');
  IF v_po_reference IS NULL THEN
    v_discrepancies := v_discrepancies || jsonb_build_array(jsonb_build_object('code','MISSING_PURCHASE_ORDER','message','Invoice has no purchase-order reference.'));
  ELSE
    SELECT * INTO v_po FROM nexus_ops.purchase_orders WHERE po_number = v_po_reference;
    IF NOT FOUND THEN
      v_discrepancies := v_discrepancies || jsonb_build_array(jsonb_build_object('code','MISSING_PURCHASE_ORDER','purchase_order_reference',v_po_reference));
    END IF;
  END IF;

  IF v_po.po_id IS NOT NULL THEN
    SELECT s.supplier_id INTO v_supplier_id
      FROM nexus_ops.suppliers s
     WHERE lower(s.tax_identifier) = lower(coalesce(v_invoice.supplier_tax_identifier, ''));
    IF v_supplier_id IS NULL OR v_supplier_id <> v_po.supplier_id THEN
      v_supplier_mismatch := TRUE;
      v_discrepancies := v_discrepancies || jsonb_build_array(jsonb_build_object('code','SUPPLIER_MISMATCH','invoice_tax_identifier',v_invoice.supplier_tax_identifier,'expected_supplier_id',v_po.supplier_id));
    END IF;
    IF coalesce(v_invoice.currency, '') <> v_po.currency THEN
      v_currency_mismatch := TRUE;
      v_discrepancies := v_discrepancies || jsonb_build_array(jsonb_build_object('code','CURRENCY_MISMATCH','invoice_currency',v_invoice.currency,'po_currency',v_po.currency));
    END IF;
    SELECT count(*) INTO v_receipt_count FROM nexus_ops.goods_receipts gr WHERE gr.po_id = v_po.po_id AND gr.status <> 'reversed';
    IF v_receipt_count = 0 THEN
      v_missing_gr := TRUE;
      v_discrepancies := v_discrepancies || jsonb_build_array(jsonb_build_object('code','MISSING_GOODS_RECEIPT','purchase_order_reference',v_po.po_number));
    END IF;

    FOR v_invoice_line IN SELECT * FROM nexus_ops.invoice_line_items AS ili_current WHERE ili_current.invoice_id = p_invoice_id ORDER BY ili_current.line_number LOOP
      v_invoice_key := nexus_ops.reconciliation_item_key(coalesce(NULLIF(v_invoice_line.item_identifier,''), v_invoice_line.description));
      SELECT * INTO v_po_line
        FROM nexus_ops.purchase_order_line_items pol
       WHERE pol.po_id = v_po.po_id
         AND (nexus_ops.reconciliation_item_key(pol.item_identifier) = v_invoice_key OR nexus_ops.reconciliation_item_key(pol.description) = v_invoice_key)
       LIMIT 1;
      IF NOT FOUND THEN
        v_quantity_mismatch := TRUE;
        v_discrepancies := v_discrepancies || jsonb_build_array(jsonb_build_object('code','ITEM_NOT_FOUND','line_number',v_invoice_line.line_number,'item_identifier',coalesce(v_invoice_line.item_identifier,v_invoice_line.description)));
        CONTINUE;
      END IF;

      v_invoice_quantity := coalesce(v_invoice_line.quantity, 0);
      SELECT coalesce(sum(ili.quantity), 0) INTO v_prior_quantity
        FROM nexus_ops.invoice_line_items ili
        JOIN nexus_ops.invoices prior_i ON prior_i.invoice_id = ili.invoice_id
        JOIN nexus_ops.invoice_reconciliation_results prior_r ON prior_r.invoice_id = prior_i.invoice_id
       WHERE prior_i.invoice_id <> p_invoice_id
         AND prior_i.purchase_order_reference = v_po.po_number
         AND prior_r.status IN ('matched','partially_matched')
         AND (nexus_ops.reconciliation_item_key(coalesce(NULLIF(ili.item_identifier,''), ili.description)) = nexus_ops.reconciliation_item_key(v_po_line.item_identifier) OR nexus_ops.reconciliation_item_key(coalesce(NULLIF(ili.item_identifier,''), ili.description)) = nexus_ops.reconciliation_item_key(v_po_line.description));
      SELECT coalesce(sum(grli.received_quantity), 0) INTO v_received_quantity
        FROM nexus_ops.goods_receipt_line_items grli
        JOIN nexus_ops.goods_receipts gr ON gr.goods_receipt_id = grli.goods_receipt_id
       WHERE gr.po_id = v_po.po_id AND grli.po_line_id = v_po_line.po_line_id AND gr.status <> 'reversed';

      IF abs(coalesce(v_invoice_line.unit_price, 0) - v_po_line.unit_price) > v_price_abs THEN
        v_price_mismatch := TRUE;
        v_discrepancies := v_discrepancies || jsonb_build_array(jsonb_build_object('code','PRICE_MISMATCH','line_number',v_invoice_line.line_number,'expected_unit_price',v_po_line.unit_price,'invoice_unit_price',v_invoice_line.unit_price));
      END IF;
      IF v_invoice_quantity + v_prior_quantity - v_po_line.ordered_quantity > v_quantity_abs THEN
        v_quantity_mismatch := TRUE;
        v_discrepancies := v_discrepancies || jsonb_build_array(jsonb_build_object('code','ORDERED_QUANTITY_EXCEEDED','line_number',v_invoice_line.line_number,'ordered_quantity',v_po_line.ordered_quantity,'previously_invoiced_quantity',v_prior_quantity,'invoice_quantity',v_invoice_quantity));
      END IF;
      IF v_invoice_quantity + v_prior_quantity - v_received_quantity > v_quantity_abs THEN
        v_quantity_mismatch := TRUE;
        v_discrepancies := v_discrepancies || jsonb_build_array(jsonb_build_object('code','RECEIVED_QUANTITY_EXCEEDED','line_number',v_invoice_line.line_number,'received_quantity',v_received_quantity,'previously_invoiced_quantity',v_prior_quantity,'invoice_quantity',v_invoice_quantity));
      END IF;
      IF v_received_quantity < v_po_line.ordered_quantity - v_quantity_abs THEN v_partial := TRUE; END IF;
      IF v_invoice_quantity + v_prior_quantity < v_po_line.ordered_quantity - v_quantity_abs THEN v_partial := TRUE; END IF;
    END LOOP;
  END IF;

  v_invoice_subtotal := v_invoice.subtotal;
  SELECT coalesce(sum(coalesce(line_total, quantity * unit_price)),0) INTO v_calculated_subtotal
    FROM nexus_ops.invoice_line_items AS ili WHERE ili.invoice_id = p_invoice_id;
  IF v_invoice_subtotal IS NULL OR abs(v_calculated_subtotal - v_invoice_subtotal) > v_amount_abs
     OR v_invoice.total_amount IS NULL
     OR abs((coalesce(v_invoice.subtotal,0) + coalesce(v_invoice.tax,0) - coalesce(v_invoice.discounts,0)) - v_invoice.total_amount) > v_amount_abs
     OR v_invoice.validation_status <> 'valid' THEN
    v_total_mismatch := TRUE;
    v_discrepancies := v_discrepancies || jsonb_build_array(jsonb_build_object('code','FINANCIAL_TOTAL_REVIEW','message','Invoice arithmetic or independent invoice validation requires review.'));
  END IF;

  v_status := CASE
    WHEN v_po.po_id IS NULL THEN 'missing_purchase_order'
    WHEN v_supplier_mismatch THEN 'supplier_mismatch'
    WHEN v_currency_mismatch THEN 'currency_mismatch'
    WHEN v_missing_gr THEN 'missing_goods_receipt'
    WHEN v_price_mismatch THEN 'price_mismatch'
    WHEN v_quantity_mismatch THEN 'quantity_mismatch'
    WHEN v_total_mismatch OR jsonb_array_length(v_discrepancies) > 0 THEN 'human_review_required'
    WHEN v_partial THEN 'partially_matched'
    ELSE 'matched'
  END;
  v_latency := GREATEST(0, (EXTRACT(EPOCH FROM (clock_timestamp() - v_started_at)) * 1000)::INTEGER);

  INSERT INTO nexus_ops.invoice_reconciliation_results (invoice_id, po_id, status, tolerance_config, discrepancy_details, latency_ms)
  VALUES (p_invoice_id, NULLIF(v_po.po_id, 0), v_status, v_tolerance, v_discrepancies, v_latency)
  RETURNING invoice_reconciliation_results.reconciliation_id INTO v_reconciliation_id;
  INSERT INTO nexus_ops.invoice_reconciliation_attempts (invoice_id, reconciliation_id, status, duplicate, discrepancy_details, latency_ms)
  VALUES (p_invoice_id, v_reconciliation_id, v_status, FALSE, v_discrepancies, v_latency)
  RETURNING reconciliation_attempt_id INTO v_attempt_id;
  INSERT INTO nexus_ops.invoice_reconciliation_audit_events (invoice_id, reconciliation_id, event_type, status, metadata)
  VALUES (p_invoice_id, v_reconciliation_id, 'reconciliation_completed', v_status,
          jsonb_build_object('attempt_id',v_attempt_id,'purchase_order_reference',v_po_reference,'tolerance_config',v_tolerance,'no_external_action',true));

  RETURN QUERY SELECT v_reconciliation_id, p_invoice_id, NULLIF(v_po.po_id,0), v_status, FALSE, v_discrepancies, v_latency;
END;
$$;




REVOKE ALL PRIVILEGES ON FUNCTION nexus_ops.reconcile_invoice(BIGINT, JSONB) FROM PUBLIC;
REVOKE ALL PRIVILEGES ON FUNCTION nexus_ops.reconcile_invoice(BIGINT, JSONB) FROM :"nexus_ops_app_role";
GRANT EXECUTE ON FUNCTION nexus_ops.reconcile_invoice(BIGINT, JSONB) TO :"nexus_ops_app_role";

COMMIT;
\set QUIET 0

