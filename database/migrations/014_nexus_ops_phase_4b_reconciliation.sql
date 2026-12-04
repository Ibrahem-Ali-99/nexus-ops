\set ON_ERROR_STOP on
\set QUIET 1
\getenv nexus_ops_app_role NEXUS_OPS_DB_ROLE
\if :{?nexus_ops_app_role}
\else
\quit 3
\endif
BEGIN;

-- Phase 4B: deterministic invoice / purchase-order / goods-receipt matching.
-- PostgreSQL NUMERIC is the financial authority. No LLM or external action is
-- involved in reconciliation.

ALTER TABLE nexus_ops.invoice_line_items
  ADD COLUMN IF NOT EXISTS item_identifier TEXT;

CREATE TABLE IF NOT EXISTS nexus_ops.suppliers (
  supplier_id BIGSERIAL PRIMARY KEY,
  supplier_code TEXT NOT NULL UNIQUE,
  legal_name TEXT NOT NULL CHECK (btrim(legal_name) <> ''),
  tax_identifier TEXT NOT NULL UNIQUE,
  default_currency CHAR(3) NOT NULL CHECK (default_currency ~ '^[A-Z]{3}$'),
  active BOOLEAN NOT NULL DEFAULT TRUE,
  metadata JSONB NOT NULL DEFAULT '{}'::jsonb,
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE IF NOT EXISTS nexus_ops.purchase_orders (
  po_id BIGSERIAL PRIMARY KEY,
  po_number TEXT NOT NULL UNIQUE,
  supplier_id BIGINT NOT NULL REFERENCES nexus_ops.suppliers(supplier_id) ON DELETE RESTRICT,
  currency CHAR(3) NOT NULL CHECK (currency ~ '^[A-Z]{3}$'),
  ordered_at DATE NOT NULL,
  status TEXT NOT NULL CHECK (status IN ('open', 'partially_received', 'fully_received', 'closed', 'cancelled')),
  subtotal NUMERIC(20, 4) NOT NULL CHECK (subtotal >= 0),
  tax NUMERIC(20, 4) NOT NULL DEFAULT 0 CHECK (tax >= 0),
  discounts NUMERIC(20, 4) NOT NULL DEFAULT 0 CHECK (discounts >= 0),
  total_amount NUMERIC(20, 4) NOT NULL CHECK (total_amount >= 0),
  metadata JSONB NOT NULL DEFAULT '{}'::jsonb,
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CHECK (round(subtotal + tax - discounts, 2) = round(total_amount, 2))
);

CREATE TABLE IF NOT EXISTS nexus_ops.purchase_order_line_items (
  po_line_id BIGSERIAL PRIMARY KEY,
  po_id BIGINT NOT NULL REFERENCES nexus_ops.purchase_orders(po_id) ON DELETE RESTRICT,
  line_number INTEGER NOT NULL CHECK (line_number > 0),
  item_identifier TEXT NOT NULL CHECK (btrim(item_identifier) <> ''),
  description TEXT NOT NULL DEFAULT '',
  ordered_quantity NUMERIC(20, 6) NOT NULL CHECK (ordered_quantity > 0),
  unit_price NUMERIC(20, 6) NOT NULL CHECK (unit_price >= 0),
  tax_amount NUMERIC(20, 4) NOT NULL DEFAULT 0 CHECK (tax_amount >= 0),
  discount_amount NUMERIC(20, 4) NOT NULL DEFAULT 0 CHECK (discount_amount >= 0),
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  UNIQUE (po_id, line_number),
  UNIQUE (po_id, item_identifier)
);

CREATE TABLE IF NOT EXISTS nexus_ops.goods_receipts (
  goods_receipt_id BIGSERIAL PRIMARY KEY,
  receipt_number TEXT NOT NULL UNIQUE,
  po_id BIGINT NOT NULL REFERENCES nexus_ops.purchase_orders(po_id) ON DELETE RESTRICT,
  supplier_id BIGINT NOT NULL REFERENCES nexus_ops.suppliers(supplier_id) ON DELETE RESTRICT,
  received_at DATE NOT NULL,
  status TEXT NOT NULL CHECK (status IN ('posted', 'partial', 'reversed')),
  metadata JSONB NOT NULL DEFAULT '{}'::jsonb,
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE IF NOT EXISTS nexus_ops.goods_receipt_line_items (
  receipt_line_id BIGSERIAL PRIMARY KEY,
  goods_receipt_id BIGINT NOT NULL REFERENCES nexus_ops.goods_receipts(goods_receipt_id) ON DELETE RESTRICT,
  po_line_id BIGINT NOT NULL REFERENCES nexus_ops.purchase_order_line_items(po_line_id) ON DELETE RESTRICT,
  item_identifier TEXT NOT NULL CHECK (btrim(item_identifier) <> ''),
  received_quantity NUMERIC(20, 6) NOT NULL CHECK (received_quantity >= 0),
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  UNIQUE (goods_receipt_id, po_line_id)
);

CREATE TABLE IF NOT EXISTS nexus_ops.invoice_reconciliation_results (
  reconciliation_id BIGSERIAL PRIMARY KEY,
  invoice_id BIGINT NOT NULL UNIQUE REFERENCES nexus_ops.invoices(invoice_id) ON DELETE RESTRICT,
  po_id BIGINT REFERENCES nexus_ops.purchase_orders(po_id) ON DELETE RESTRICT,
  status TEXT NOT NULL CHECK (status IN (
    'matched', 'partially_matched', 'missing_purchase_order', 'missing_goods_receipt',
    'quantity_mismatch', 'price_mismatch', 'currency_mismatch', 'supplier_mismatch',
    'duplicate_invoice', 'human_review_required'
  )),
  tolerance_config JSONB NOT NULL,
  discrepancy_details JSONB NOT NULL DEFAULT '[]'::jsonb,
  evaluated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  latency_ms INTEGER NOT NULL CHECK (latency_ms >= 0),
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE IF NOT EXISTS nexus_ops.invoice_reconciliation_attempts (
  reconciliation_attempt_id BIGSERIAL PRIMARY KEY,
  invoice_id BIGINT NOT NULL REFERENCES nexus_ops.invoices(invoice_id) ON DELETE RESTRICT,
  reconciliation_id BIGINT REFERENCES nexus_ops.invoice_reconciliation_results(reconciliation_id) ON DELETE RESTRICT,
  status TEXT NOT NULL CHECK (status IN (
    'matched', 'partially_matched', 'missing_purchase_order', 'missing_goods_receipt',
    'quantity_mismatch', 'price_mismatch', 'currency_mismatch', 'supplier_mismatch',
    'duplicate_invoice', 'human_review_required', 'failed'
  )),
  duplicate BOOLEAN NOT NULL DEFAULT FALSE,
  discrepancy_details JSONB NOT NULL DEFAULT '[]'::jsonb,
  latency_ms INTEGER NOT NULL CHECK (latency_ms >= 0),
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE IF NOT EXISTS nexus_ops.invoice_reconciliation_audit_events (
  reconciliation_audit_event_id BIGSERIAL PRIMARY KEY,
  invoice_id BIGINT NOT NULL REFERENCES nexus_ops.invoices(invoice_id) ON DELETE RESTRICT,
  reconciliation_id BIGINT REFERENCES nexus_ops.invoice_reconciliation_results(reconciliation_id) ON DELETE RESTRICT,
  event_type TEXT NOT NULL,
  status TEXT NOT NULL,
  metadata JSONB NOT NULL DEFAULT '{}'::jsonb,
  occurred_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE INDEX IF NOT EXISTS ix_purchase_orders_supplier ON nexus_ops.purchase_orders (supplier_id, ordered_at DESC);
CREATE INDEX IF NOT EXISTS ix_po_lines_identifier ON nexus_ops.purchase_order_line_items (po_id, item_identifier);
CREATE INDEX IF NOT EXISTS ix_receipt_lines_po_line ON nexus_ops.goods_receipt_line_items (po_line_id);
CREATE INDEX IF NOT EXISTS ix_reconciliation_status ON nexus_ops.invoice_reconciliation_results (status, evaluated_at DESC);
CREATE INDEX IF NOT EXISTS ix_reconciliation_audit_invoice ON nexus_ops.invoice_reconciliation_audit_events (invoice_id, occurred_at DESC);

CREATE OR REPLACE FUNCTION nexus_ops.reconciliation_item_key(p_value TEXT)
RETURNS TEXT
LANGUAGE SQL
IMMUTABLE
STRICT
SET search_path = nexus_ops, pg_catalog
AS $$
  SELECT regexp_replace(lower(btrim(p_value)), '[^a-z0-9]+', '', 'g');
$$;

CREATE OR REPLACE FUNCTION nexus_ops.prevent_reconciliation_audit_mutation()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = nexus_ops, pg_catalog
AS $$
BEGIN
  RAISE EXCEPTION 'RECONCILIATION_AUDIT_IMMUTABLE';
END;
$$;

DROP TRIGGER IF EXISTS trg_reconciliation_audit_immutable ON nexus_ops.invoice_reconciliation_audit_events;
CREATE TRIGGER trg_reconciliation_audit_immutable
  BEFORE UPDATE OR DELETE ON nexus_ops.invoice_reconciliation_audit_events
  FOR EACH ROW EXECUTE FUNCTION nexus_ops.prevent_reconciliation_audit_mutation();

-- Synthetic purchasing records are deliberately isolated and are used by the
-- reproducible Phase 4B native execution tests. They do not authorize payment.
INSERT INTO nexus_ops.suppliers (supplier_code, legal_name, tax_identifier, default_currency, metadata)
VALUES
  ('SUP-ACME-4B', 'ACME Industrial Supplies Ltd', 'TAX-ACME-001', 'USD', '{"fixture":"phase-4b"}'::jsonb),
  ('SUP-EURO-4B', 'Euro Office Components GmbH', 'TAX-EURO-004', 'EUR', '{"fixture":"phase-4b"}'::jsonb)
ON CONFLICT (supplier_code) DO UPDATE SET
  legal_name = EXCLUDED.legal_name,
  tax_identifier = EXCLUDED.tax_identifier,
  default_currency = EXCLUDED.default_currency,
  updated_at = CURRENT_TIMESTAMP;

INSERT INTO nexus_ops.purchase_orders (
  po_number, supplier_id, currency, ordered_at, status, subtotal, tax, discounts, total_amount, metadata
)
SELECT v.po_number, s.supplier_id, v.currency::CHAR(3), v.ordered_at::DATE, v.status,
       v.subtotal::NUMERIC, v.tax::NUMERIC, v.discounts::NUMERIC, v.total_amount::NUMERIC,
       '{"fixture":"phase-4b"}'::jsonb
FROM (VALUES
  ('PO-4B-1001', 'SUP-ACME-4B', 'USD', '2026-11-01', 'fully_received', 225.0000, 40.5000, 0.0000, 265.5000),
  ('PO-4B-1002', 'SUP-ACME-4B', 'USD', '2026-11-02', 'open',            100.0000, 18.0000, 0.0000, 118.0000),
  ('PO-4B-1003', 'SUP-ACME-4B', 'USD', '2026-11-03', 'partially_received', 200.0000, 36.0000, 0.0000, 236.0000),
  ('PO-4B-1004', 'SUP-EURO-4B', 'EUR', '2026-11-04', 'fully_received', 100.0000, 19.0000, 0.0000, 119.0000)
) AS v(po_number, supplier_code, currency, ordered_at, status, subtotal, tax, discounts, total_amount)
JOIN nexus_ops.suppliers s ON s.supplier_code = v.supplier_code
ON CONFLICT (po_number) DO UPDATE SET
  supplier_id = EXCLUDED.supplier_id, currency = EXCLUDED.currency, ordered_at = EXCLUDED.ordered_at,
  status = EXCLUDED.status, subtotal = EXCLUDED.subtotal, tax = EXCLUDED.tax,
  discounts = EXCLUDED.discounts, total_amount = EXCLUDED.total_amount, updated_at = CURRENT_TIMESTAMP;

INSERT INTO nexus_ops.purchase_order_line_items (po_id, line_number, item_identifier, description, ordered_quantity, unit_price)
SELECT po.po_id, v.line_number, v.item_identifier, v.description, v.ordered_quantity::NUMERIC, v.unit_price::NUMERIC
FROM (VALUES
  ('PO-4B-1001', 1, 'SKU-HOST-01', 'Hosting appliance', 10.000000, 12.500000),
  ('PO-4B-1001', 2, 'SKU-SSD-01',  'SSD storage',       5.000000, 20.000000),
  ('PO-4B-1002', 1, 'SKU-LIC-01',  'Software license',   4.000000, 25.000000),
  ('PO-4B-1003', 1, 'SKU-CABLE-01','Network cable',     10.000000, 20.000000),
  ('PO-4B-1004', 1, 'SKU-EU-01',   'EU adapter',         5.000000, 20.000000)
) AS v(po_number, line_number, item_identifier, description, ordered_quantity, unit_price)
JOIN nexus_ops.purchase_orders po ON po.po_number = v.po_number
ON CONFLICT (po_id, line_number) DO UPDATE SET
  item_identifier = EXCLUDED.item_identifier, description = EXCLUDED.description,
  ordered_quantity = EXCLUDED.ordered_quantity, unit_price = EXCLUDED.unit_price;

INSERT INTO nexus_ops.goods_receipts (receipt_number, po_id, supplier_id, received_at, status, metadata)
SELECT v.receipt_number, po.po_id, po.supplier_id, v.received_at::DATE, v.status, '{"fixture":"phase-4b"}'::jsonb
FROM (VALUES
  ('GR-4B-1001', 'PO-4B-1001', '2026-11-05', 'posted'),
  ('GR-4B-1003', 'PO-4B-1003', '2026-11-06', 'partial'),
  ('GR-4B-1004', 'PO-4B-1004', '2026-11-07', 'posted')
) AS v(receipt_number, po_number, received_at, status)
JOIN nexus_ops.purchase_orders po ON po.po_number = v.po_number
ON CONFLICT (receipt_number) DO UPDATE SET status = EXCLUDED.status, received_at = EXCLUDED.received_at;

INSERT INTO nexus_ops.goods_receipt_line_items (goods_receipt_id, po_line_id, item_identifier, received_quantity)
SELECT gr.goods_receipt_id, pol.po_line_id, pol.item_identifier, v.received_quantity::NUMERIC
FROM (VALUES
  ('GR-4B-1001', 'PO-4B-1001', 'SKU-HOST-01', 10.000000),
  ('GR-4B-1001', 'PO-4B-1001', 'SKU-SSD-01',   5.000000),
  ('GR-4B-1003', 'PO-4B-1003', 'SKU-CABLE-01',  6.000000),
  ('GR-4B-1004', 'PO-4B-1004', 'SKU-EU-01',     5.000000)
) AS v(receipt_number, po_number, item_identifier, received_quantity)
JOIN nexus_ops.goods_receipts gr ON gr.receipt_number = v.receipt_number
JOIN nexus_ops.purchase_orders po ON po.po_number = v.po_number
JOIN nexus_ops.purchase_order_line_items pol ON pol.po_id = po.po_id AND pol.item_identifier = v.item_identifier
ON CONFLICT (goods_receipt_id, po_line_id) DO UPDATE SET received_quantity = EXCLUDED.received_quantity;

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

  SELECT * INTO v_invoice FROM nexus_ops.invoices WHERE invoice_id = p_invoice_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'INVOICE_NOT_FOUND:%', p_invoice_id; END IF;

  SELECT * INTO v_existing FROM nexus_ops.invoice_reconciliation_results WHERE invoice_id = p_invoice_id;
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

    FOR v_invoice_line IN SELECT * FROM nexus_ops.invoice_line_items WHERE invoice_id = p_invoice_id ORDER BY line_number LOOP
      v_invoice_key := nexus_ops.reconciliation_item_key(coalesce(NULLIF(v_invoice_line.item_identifier,''), v_invoice_line.description));
      SELECT * INTO v_po_line
        FROM nexus_ops.purchase_order_line_items pol
       WHERE pol.po_id = v_po.po_id
         AND nexus_ops.reconciliation_item_key(pol.item_identifier) = v_invoice_key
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
         AND nexus_ops.reconciliation_item_key(coalesce(NULLIF(ili.item_identifier,''), ili.description)) = nexus_ops.reconciliation_item_key(v_po_line.item_identifier);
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
    FROM nexus_ops.invoice_line_items WHERE invoice_id = p_invoice_id;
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

REVOKE ALL PRIVILEGES ON ALL TABLES IN SCHEMA nexus_ops FROM :"nexus_ops_app_role";
REVOKE ALL PRIVILEGES ON ALL SEQUENCES IN SCHEMA nexus_ops FROM :"nexus_ops_app_role";
REVOKE ALL PRIVILEGES ON FUNCTION nexus_ops.reconcile_invoice(BIGINT, JSONB) FROM PUBLIC;
REVOKE ALL PRIVILEGES ON FUNCTION nexus_ops.reconcile_invoice(BIGINT, JSONB) FROM :"nexus_ops_app_role";
GRANT EXECUTE ON FUNCTION nexus_ops.reconcile_invoice(BIGINT, JSONB) TO :"nexus_ops_app_role";

COMMIT;
\set QUIET 0
