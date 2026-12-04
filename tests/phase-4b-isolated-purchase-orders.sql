\set ON_ERROR_STOP on
BEGIN;

INSERT INTO nexus_ops.purchase_orders (po_number, supplier_id, currency, ordered_at, status, subtotal, tax, discounts, total_amount, metadata)
SELECT v.po_number, s.supplier_id, 'USD', '2026-11-11', 'fully_received', v.subtotal::NUMERIC, v.tax::NUMERIC, 0, v.total_amount::NUMERIC, '{"fixture":"phase-4b-isolated"}'::jsonb
FROM (VALUES
  ('PO-4B-1010','SUP-ACME-4B','225.00','40.50','265.50'),
  ('PO-4B-1011','SUP-ACME-4B','125.00','22.50','147.50'),
  ('PO-4B-1012','SUP-ACME-4B','125.00','22.50','147.50'),
  ('PO-4B-1013','SUP-ACME-4B','125.00','22.50','147.50'),
  ('PO-4B-1014','SUP-ACME-4B','125.00','22.50','147.50'),
  ('PO-4B-1015','SUP-ACME-4B','125.00','22.50','147.50'),
  ('PO-4B-1016','SUP-ACME-4B','125.00','22.50','147.50'),
  ('PO-4B-1017','SUP-ACME-4B','125.00','22.50','147.50'),
  ('PO-4B-1018','SUP-ACME-4B','125.00','22.50','147.50'),
  ('PO-4B-1019','SUP-ACME-4B','125.00','22.50','147.50'),
  ('PO-4B-1020','SUP-ACME-4B','125.00','22.50','147.50')
) AS v(po_number,supplier_code,subtotal,tax,total_amount)
JOIN nexus_ops.suppliers s ON s.supplier_code = v.supplier_code
ON CONFLICT (po_number) DO NOTHING;

INSERT INTO nexus_ops.purchase_order_line_items (po_id,line_number,item_identifier,description,ordered_quantity,unit_price)
SELECT po.po_id, 1, 'SKU-HOST-01', 'Hosting appliance', 10, 12.50
FROM nexus_ops.purchase_orders po
WHERE po.po_number IN ('PO-4B-1010','PO-4B-1011','PO-4B-1012','PO-4B-1013','PO-4B-1014','PO-4B-1015','PO-4B-1016','PO-4B-1017','PO-4B-1018','PO-4B-1019','PO-4B-1020')
ON CONFLICT (po_id,line_number) DO NOTHING;
INSERT INTO nexus_ops.purchase_order_line_items (po_id,line_number,item_identifier,description,ordered_quantity,unit_price)
SELECT po.po_id, 2, 'SKU-SSD-01', 'SSD storage', 5, 20.00
FROM nexus_ops.purchase_orders po WHERE po.po_number='PO-4B-1010'
ON CONFLICT (po_id,line_number) DO NOTHING;

INSERT INTO nexus_ops.goods_receipts (receipt_number,po_id,supplier_id,received_at,status,metadata)
SELECT 'GR-' || po.po_number, po.po_id, po.supplier_id, '2026-11-12', CASE WHEN po.po_number IN ('PO-4B-1017','PO-4B-1019') THEN 'partial' ELSE 'posted' END, '{"fixture":"phase-4b-isolated"}'::jsonb
FROM nexus_ops.purchase_orders po
WHERE po.po_number IN ('PO-4B-1010','PO-4B-1011','PO-4B-1012','PO-4B-1013','PO-4B-1014','PO-4B-1015','PO-4B-1016','PO-4B-1017','PO-4B-1018','PO-4B-1019','PO-4B-1020')
ON CONFLICT (receipt_number) DO NOTHING;
INSERT INTO nexus_ops.goods_receipt_line_items (goods_receipt_id,po_line_id,item_identifier,received_quantity)
SELECT gr.goods_receipt_id, pol.po_line_id, pol.item_identifier, CASE WHEN po.po_number IN ('PO-4B-1017','PO-4B-1019') THEN 6 ELSE pol.ordered_quantity END
FROM nexus_ops.goods_receipts gr
JOIN nexus_ops.purchase_orders po ON po.po_id=gr.po_id
JOIN nexus_ops.purchase_order_line_items pol ON pol.po_id=po.po_id
WHERE po.po_number IN ('PO-4B-1010','PO-4B-1011','PO-4B-1012','PO-4B-1013','PO-4B-1014','PO-4B-1015','PO-4B-1016','PO-4B-1017','PO-4B-1018','PO-4B-1019','PO-4B-1020')
ON CONFLICT (goods_receipt_id,po_line_id) DO NOTHING;

COMMIT;
