\set ON_ERROR_STOP on
\set QUIET 1

-- Synthetic-only seed data for native Phase 4B reconciliation executions.
-- The invoice records are created through the Phase 4A persistence function;
-- the reconciliation itself is always executed by the native n8n workflow.
BEGIN;

CREATE TEMP TABLE phase_4b_fixture_ids (case_name TEXT PRIMARY KEY, invoice_id BIGINT NOT NULL) ON COMMIT DROP;

CREATE OR REPLACE FUNCTION pg_temp.seed_phase_4b_invoice(
  p_case_name TEXT,
  p_document_id TEXT,
  p_hash TEXT,
  p_invoice_number TEXT,
  p_supplier_name TEXT,
  p_supplier_tax_identifier TEXT,
  p_currency TEXT,
  p_po_reference TEXT,
  p_subtotal TEXT,
  p_tax TEXT,
  p_discounts TEXT,
  p_total TEXT,
  p_lines JSONB,
  p_validation_status TEXT DEFAULT 'valid'
)
RETURNS BIGINT
LANGUAGE plpgsql
AS $$
DECLARE
  v_invoice_id BIGINT;
  v_result RECORD;
BEGIN
  SELECT i.invoice_id INTO v_invoice_id
    FROM nexus_ops.invoices i
    JOIN nexus_ops.invoice_documents d ON d.document_id = i.document_id
   WHERE d.source = 'phase-4b-test-v8' AND d.source_document_id = p_document_id;
  IF v_invoice_id IS NULL THEN
    SELECT * INTO v_result FROM nexus_ops.persist_invoice_processing(
      'phase-4b-test-v8', p_document_id, 'synthetic-' || p_case_name || '.pdf', 'application/pdf', 2048,
      p_hash, 'valid', 'pdf_text',
      jsonb_build_object(
        'invoice_number', p_invoice_number, 'supplier_name', p_supplier_name,
        'supplier_tax_identifier', p_supplier_tax_identifier, 'invoice_date', '2026-11-10',
        'due_date', '2026-12-10', 'currency', p_currency,
        'purchase_order_reference', p_po_reference,
        'line_items', p_lines, 'subtotal', p_subtotal, 'tax', p_tax,
        'discounts', p_discounts, 'total_amount', p_total,
        'extraction_confidence', 1, 'missing_fields', '[]'::jsonb,
        'uncertain_fields', '[]'::jsonb
      ),
      jsonb_build_object('validation_status', p_validation_status, 'validation_errors', '[]'::jsonb),
      CASE WHEN p_validation_status = 'valid' THEN 'validated' ELSE 'review' END,
      5, jsonb_build_object('source', 'synthetic-phase-4b')
    );
    v_invoice_id := v_result.invoice_id;
  END IF;
  INSERT INTO phase_4b_fixture_ids(case_name, invoice_id) VALUES (p_case_name, v_invoice_id)
  ON CONFLICT (case_name) DO UPDATE SET invoice_id = EXCLUDED.invoice_id;
  RETURN v_invoice_id;
END;
$$;

SELECT pg_temp.seed_phase_4b_invoice(
  'exact', 'exact-001', (md5('phase4b-v8-exact') || md5('phase4b-v8-exact-tail')), 'INV-4B-V8-EXACT', 'ACME Industrial Supplies Ltd', 'TAX-ACME-001', 'USD', 'PO-4B-1020', '225.00', '40.50', '0.00', '265.50',
  jsonb_build_array(
    jsonb_build_object('item_identifier','SKU-HOST-01','description','Hosting appliance','quantity','10','unit_price','12.50','line_total','125.00','tax_amount','0','discount_amount','0','currency','USD'),
    jsonb_build_object('item_identifier','SKU-SSD-01','description','SSD storage','quantity','5','unit_price','20.00','line_total','100.00','tax_amount','0','discount_amount','0','currency','USD')
  ));
SELECT pg_temp.seed_phase_4b_invoice('missing_po','missing-po-001',(md5('phase4b-v8-missing-po') || md5('phase4b-v8-missing-po-tail')),'INV-4B-V8-MISSING-PO','ACME Industrial Supplies Ltd','TAX-ACME-001','USD','PO-NOT-FOUND','12.50','2.25','0.00','14.75',jsonb_build_array(jsonb_build_object('item_identifier','SKU-HOST-01','description','Hosting appliance','quantity','1','unit_price','12.50','line_total','12.50','tax_amount','0','discount_amount','0','currency','USD')));
SELECT pg_temp.seed_phase_4b_invoice('supplier_mismatch','supplier-mismatch-001',(md5('phase4b-v8-supplier-mismatch') || md5('phase4b-v8-supplier-mismatch-tail')),'INV-4B-V8-SUPPLIER','Wrong Supplier','TAX-WRONG-999','USD','PO-4B-1011','12.50','2.25','0.00','14.75',jsonb_build_array(jsonb_build_object('item_identifier','SKU-HOST-01','description','Hosting appliance','quantity','1','unit_price','12.50','line_total','12.50','tax_amount','0','discount_amount','0','currency','USD')));
SELECT pg_temp.seed_phase_4b_invoice('price_mismatch','price-mismatch-001',(md5('phase4b-v8-price-mismatch') || md5('phase4b-v8-price-mismatch-tail')),'INV-4B-V8-PRICE','ACME Industrial Supplies Ltd','TAX-ACME-001','USD','PO-4B-1012','130.00','23.40','0.00','153.40',jsonb_build_array(jsonb_build_object('item_identifier','SKU-HOST-01','description','Hosting appliance','quantity','10','unit_price','13.00','line_total','130.00','tax_amount','0','discount_amount','0','currency','USD')));
SELECT pg_temp.seed_phase_4b_invoice('quantity_mismatch','quantity-mismatch-001',(md5('phase4b-v8-quantity-mismatch') || md5('phase4b-v8-quantity-mismatch-tail')),'INV-4B-V8-QTY','ACME Industrial Supplies Ltd','TAX-ACME-001','USD','PO-4B-1013','137.50','24.75','0.00','162.25',jsonb_build_array(jsonb_build_object('item_identifier','SKU-HOST-01','description','Hosting appliance','quantity','11','unit_price','12.50','line_total','137.50','tax_amount','0','discount_amount','0','currency','USD')));
SELECT pg_temp.seed_phase_4b_invoice('partial_delivery','partial-delivery-001',(md5('phase4b-v8-partial-delivery') || md5('phase4b-v8-partial-delivery-tail')),'INV-4B-V8-PARTIAL-DELIVERY','ACME Industrial Supplies Ltd','TAX-ACME-001','USD','PO-4B-1019','75.00','13.50','0.00','88.50',jsonb_build_array(jsonb_build_object('item_identifier','SKU-HOST-01','description','Hosting appliance','quantity','6','unit_price','12.50','line_total','75.00','tax_amount','0','discount_amount','0','currency','USD')));
SELECT pg_temp.seed_phase_4b_invoice('multiple_partial_a','multiple-partial-a-001',(md5('phase4b-v8-multiple-partial-a') || md5('phase4b-v8-multiple-partial-a-tail')),'INV-4B-V8-PART-A','ACME Industrial Supplies Ltd','TAX-ACME-001','USD','PO-4B-1018','50.00','9.00','0.00','59.00',jsonb_build_array(jsonb_build_object('item_identifier','SKU-HOST-01','description','Hosting appliance','quantity','4','unit_price','12.50','line_total','50.00','tax_amount','0','discount_amount','0','currency','USD')));
SELECT pg_temp.seed_phase_4b_invoice('multiple_partial_b','multiple-partial-b-001',(md5('phase4b-v8-multiple-partial-b') || md5('phase4b-v8-multiple-partial-b-tail')),'INV-4B-V8-PART-B','ACME Industrial Supplies Ltd','TAX-ACME-001','USD','PO-4B-1018','75.00','13.50','0.00','88.50',jsonb_build_array(jsonb_build_object('item_identifier','SKU-HOST-01','description','Hosting appliance','quantity','6','unit_price','12.50','line_total','75.00','tax_amount','0','discount_amount','0','currency','USD')));
SELECT pg_temp.seed_phase_4b_invoice('currency_mismatch','currency-mismatch-001',(md5('phase4b-v8-currency-mismatch') || md5('phase4b-v8-currency-mismatch-tail')),'INV-4B-V8-CURRENCY','Euro Office Components GmbH','TAX-EURO-004','USD','PO-4B-1004','100.00','18.00','0.00','118.00',jsonb_build_array(jsonb_build_object('item_identifier','SKU-EU-01','description','EU adapter','quantity','5','unit_price','20.00','line_total','100.00','tax_amount','0','discount_amount','0','currency','USD')));
SELECT pg_temp.seed_phase_4b_invoice('missing_goods_receipt','missing-gr-001',(md5('phase4b-v8-missing-gr') || md5('phase4b-v8-missing-gr-tail')),'INV-4B-V8-MISSING-GR','ACME Industrial Supplies Ltd','TAX-ACME-001','USD','PO-4B-1002','100.00','18.00','0.00','118.00',jsonb_build_array(jsonb_build_object('item_identifier','SKU-LIC-01','description','Software license','quantity','4','unit_price','25.00','line_total','100.00','tax_amount','0','discount_amount','0','currency','USD')));
SELECT pg_temp.seed_phase_4b_invoice('human_review','human-review-001',(md5('phase4b-v8-human-review') || md5('phase4b-v8-human-review-tail')),'INV-4B-V8-REVIEW','ACME Industrial Supplies Ltd','TAX-ACME-001','USD','PO-4B-1015','225.00','40.50','0.00','265.50',jsonb_build_array(jsonb_build_object('item_identifier','SKU-HOST-01','description','Hosting appliance','quantity','10','unit_price','12.50','line_total','125.00','tax_amount','0','discount_amount','0','currency','USD')), 'review');
SELECT pg_temp.seed_phase_4b_invoice('rounding','rounding-001',(md5('phase4b-v8-rounding') || md5('phase4b-v8-rounding-tail')),'INV-4B-V8-ROUNDING','ACME Industrial Supplies Ltd','TAX-ACME-001','USD','PO-4B-1016','125.004','22.500','0.000','147.504',jsonb_build_array(jsonb_build_object('item_identifier','SKU-HOST-01','description','Hosting appliance','quantity','10','unit_price','12.50','line_total','125.004','tax_amount','0','discount_amount','0','currency','USD')));

SELECT case_name, invoice_id FROM phase_4b_fixture_ids ORDER BY case_name;
DROP FUNCTION pg_temp.seed_phase_4b_invoice(TEXT,TEXT,TEXT,TEXT,TEXT,TEXT,TEXT,TEXT,TEXT,TEXT,TEXT,TEXT,JSONB,TEXT);
COMMIT;












