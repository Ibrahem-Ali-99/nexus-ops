\set ON_ERROR_STOP on
\set QUIET 1
\getenv nexus_ops_app_role NEXUS_OPS_DB_ROLE
\if :{?nexus_ops_app_role}
\else
\quit 3
\endif
BEGIN;

-- Additional isolated POs keep independent layout runs from consuming one another's
-- received quantities. Synthetic only; no payment authorization is created.
INSERT INTO nexus_ops.purchase_orders (
  po_number, supplier_id, currency, ordered_at, status, subtotal, tax, discounts, total_amount, metadata
)
SELECT v.po_number, s.supplier_id, 'USD', DATE '2026-11-15', 'fully_received',
       225.0000, 40.5000, 0.0000, 265.5000, '{"fixture":"phase-4d-1"}'::jsonb
FROM (VALUES ('PO-4D1-1002'), ('PO-4D1-1003')) AS v(po_number)
JOIN nexus_ops.suppliers s ON s.tax_identifier = 'TAX-ACME-001'
ON CONFLICT (po_number) DO UPDATE SET
  supplier_id = EXCLUDED.supplier_id, currency = EXCLUDED.currency, status = EXCLUDED.status,
  subtotal = EXCLUDED.subtotal, tax = EXCLUDED.tax, discounts = EXCLUDED.discounts,
  total_amount = EXCLUDED.total_amount, metadata = EXCLUDED.metadata, updated_at = CURRENT_TIMESTAMP;

INSERT INTO nexus_ops.purchase_order_line_items (po_id, line_number, item_identifier, description, ordered_quantity, unit_price)
SELECT po.po_id, v.line_number, v.item_identifier, v.description, v.ordered_quantity, v.unit_price
FROM nexus_ops.purchase_orders po
CROSS JOIN (VALUES
  (1, 'SKU-HOST-01', 'Hosting appliance', 10.000000::NUMERIC, 12.500000::NUMERIC),
  (2, 'SKU-SSD-01', 'SSD storage',        5.000000::NUMERIC, 20.000000::NUMERIC)
) AS v(line_number, item_identifier, description, ordered_quantity, unit_price)
WHERE po.po_number IN ('PO-4D1-1002', 'PO-4D1-1003')
ON CONFLICT (po_id, line_number) DO UPDATE SET
  item_identifier = EXCLUDED.item_identifier, description = EXCLUDED.description,
  ordered_quantity = EXCLUDED.ordered_quantity, unit_price = EXCLUDED.unit_price;

INSERT INTO nexus_ops.goods_receipts (receipt_number, po_id, supplier_id, received_at, status, metadata)
SELECT v.receipt_number, po.po_id, po.supplier_id, DATE '2026-11-16', 'posted', '{"fixture":"phase-4d-1"}'::jsonb
FROM (VALUES ('GR-4D1-1002', 'PO-4D1-1002'), ('GR-4D1-1003', 'PO-4D1-1003')) AS v(receipt_number, po_number)
JOIN nexus_ops.purchase_orders po ON po.po_number = v.po_number
ON CONFLICT (receipt_number) DO UPDATE SET
  po_id = EXCLUDED.po_id, supplier_id = EXCLUDED.supplier_id, received_at = EXCLUDED.received_at,
  status = EXCLUDED.status, metadata = EXCLUDED.metadata;

INSERT INTO nexus_ops.goods_receipt_line_items (goods_receipt_id, po_line_id, item_identifier, received_quantity)
SELECT gr.goods_receipt_id, pol.po_line_id, pol.item_identifier,
       CASE pol.item_identifier WHEN 'SKU-HOST-01' THEN 10.000000::NUMERIC ELSE 5.000000::NUMERIC END
FROM nexus_ops.goods_receipts gr
JOIN nexus_ops.purchase_orders po ON po.po_id = gr.po_id
JOIN nexus_ops.purchase_order_line_items pol ON pol.po_id = po.po_id
WHERE gr.receipt_number IN ('GR-4D1-1002', 'GR-4D1-1003')
ON CONFLICT (goods_receipt_id, po_line_id) DO UPDATE SET
  item_identifier = EXCLUDED.item_identifier, received_quantity = EXCLUDED.received_quantity;

COMMIT;
\set QUIET 0
