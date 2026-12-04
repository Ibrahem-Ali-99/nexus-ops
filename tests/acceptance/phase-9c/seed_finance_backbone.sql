\set ON_ERROR_STOP on
-- Phase 9C finance backbone for greenfield acceptance (synthetic only).

BEGIN;

INSERT INTO nexus_ops.suppliers (supplier_code, legal_name, tax_identifier, default_currency, metadata)
VALUES
  ('SUP-ACME-4B', 'ACME Industrial Supplies Ltd', 'TAX-ACME-001', 'USD', '{"fixture":"phase-9c"}'::jsonb),
  ('SUP-EURO-4B', 'Euro Office Components GmbH', 'TAX-EURO-004', 'EUR', '{"fixture":"phase-9c"}'::jsonb)
ON CONFLICT (supplier_code) DO NOTHING;

INSERT INTO nexus_ops.purchase_orders (po_number, supplier_id, currency, ordered_at, status, subtotal, tax, discounts, total_amount, metadata)
SELECT v.po_number, s.supplier_id, 'USD', '2026-11-11',
       CASE WHEN v.po_number = 'PO-4B-1002' THEN 'open' ELSE 'fully_received' END,
       v.subtotal::NUMERIC, v.tax::NUMERIC, 0, v.total_amount::NUMERIC, '{"fixture":"phase-9c"}'::jsonb
FROM (VALUES
  ('PO-4B-1002','SUP-ACME-4B','100.00','18.00','118.00'),
  ('PO-4B-1010','SUP-ACME-4B','225.00','40.50','265.50'),
  ('PO-4B-1011','SUP-ACME-4B','125.00','22.50','147.50'),
  ('PO-4B-1012','SUP-ACME-4B','125.00','22.50','147.50'),
  ('PO-4B-1013','SUP-ACME-4B','125.00','22.50','147.50'),
  ('PO-4B-1015','SUP-ACME-4B','125.00','22.50','147.50'),
  ('PO-4B-1016','SUP-ACME-4B','125.00','22.50','147.50'),
  ('PO-4B-1020','SUP-ACME-4B','225.00','40.50','265.50')
) AS v(po_number,supplier_code,subtotal,tax,total_amount)
JOIN nexus_ops.suppliers s ON s.supplier_code = v.supplier_code
ON CONFLICT (po_number) DO NOTHING;

INSERT INTO nexus_ops.purchase_order_line_items (po_id,line_number,item_identifier,description,ordered_quantity,unit_price)
SELECT po.po_id, 1,
       CASE WHEN po.po_number = 'PO-4B-1002' THEN 'SKU-LIC-01' ELSE 'SKU-HOST-01' END,
       CASE WHEN po.po_number = 'PO-4B-1002' THEN 'Software license' ELSE 'Hosting appliance' END,
       CASE WHEN po.po_number = 'PO-4B-1002' THEN 4 ELSE 10 END,
       CASE WHEN po.po_number = 'PO-4B-1002' THEN 25.00 ELSE 12.50 END
FROM nexus_ops.purchase_orders po
WHERE po.po_number IN ('PO-4B-1002','PO-4B-1010','PO-4B-1011','PO-4B-1012','PO-4B-1013','PO-4B-1015','PO-4B-1016','PO-4B-1020')
ON CONFLICT (po_id,line_number) DO NOTHING;

INSERT INTO nexus_ops.purchase_order_line_items (po_id,line_number,item_identifier,description,ordered_quantity,unit_price)
SELECT po.po_id, 2, 'SKU-SSD-01', 'SSD storage', 5, 20.00
FROM nexus_ops.purchase_orders po WHERE po.po_number='PO-4B-1020'
ON CONFLICT (po_id,line_number) DO NOTHING;

INSERT INTO nexus_ops.goods_receipts (receipt_number,po_id,supplier_id,received_at,status,metadata)
SELECT 'GR-' || po.po_number, po.po_id, po.supplier_id, '2026-11-12', 'posted', '{"fixture":"phase-9c"}'::jsonb
FROM nexus_ops.purchase_orders po
WHERE po.po_number IN ('PO-4B-1010','PO-4B-1011','PO-4B-1012','PO-4B-1013','PO-4B-1015','PO-4B-1016','PO-4B-1020')
ON CONFLICT (receipt_number) DO NOTHING;

INSERT INTO nexus_ops.goods_receipt_line_items (goods_receipt_id,po_line_id,item_identifier,received_quantity)
SELECT gr.goods_receipt_id, pol.po_line_id, pol.item_identifier, pol.ordered_quantity
FROM nexus_ops.goods_receipts gr
JOIN nexus_ops.purchase_orders po ON po.po_id=gr.po_id
JOIN nexus_ops.purchase_order_line_items pol ON pol.po_id=po.po_id
WHERE gr.receipt_number LIKE 'GR-PO-4B-%'
  AND NOT EXISTS (
    SELECT 1 FROM nexus_ops.goods_receipt_line_items x
    WHERE x.goods_receipt_id = gr.goods_receipt_id AND x.po_line_id = pol.po_line_id
  );

COMMIT;
