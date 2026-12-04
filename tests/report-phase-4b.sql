\set ON_ERROR_STOP on
SELECT 'migrations' AS metric, max(version)::TEXT || '/' || count(*)::TEXT FROM nexus_ops.schema_migrations;
SELECT 'suppliers' AS metric, count(*)::TEXT FROM nexus_ops.suppliers WHERE metadata->>'fixture' IN ('phase-4b','phase-4b-isolated');
SELECT 'purchase_orders' AS metric, count(*)::TEXT FROM nexus_ops.purchase_orders WHERE metadata->>'fixture' IN ('phase-4b','phase-4b-isolated');
SELECT 'goods_receipts' AS metric, count(*)::TEXT FROM nexus_ops.goods_receipts WHERE metadata->>'fixture' IN ('phase-4b','phase-4b-isolated');
SELECT 'reconciliation_results_by_status' AS metric, coalesce(string_agg(status || '=' || count::TEXT, ',' ORDER BY status),'')
FROM (SELECT status, count(*) FROM nexus_ops.invoice_reconciliation_results GROUP BY status) s;
SELECT 'reconciliation_attempts' AS metric, count(*)::TEXT || '|duplicates=' || count(*) FILTER (WHERE duplicate)::TEXT FROM nexus_ops.invoice_reconciliation_attempts;
SELECT 'reconciliation_audit_events' AS metric, count(*)::TEXT FROM nexus_ops.invoice_reconciliation_audit_events;
SELECT 'native_fixture_results' AS metric, coalesce(string_agg(i.invoice_number || '=' || r.status || '|latency_ms=' || r.latency_ms::TEXT, ',' ORDER BY i.invoice_id),'')
FROM nexus_ops.invoice_reconciliation_results r
JOIN nexus_ops.invoices i ON i.invoice_id=r.invoice_id
JOIN nexus_ops.invoice_documents d ON d.document_id=i.document_id
WHERE d.source LIKE 'phase-4b-test%';
SELECT 'function_security_definer' AS metric, prosecdef::TEXT FROM pg_proc WHERE oid='nexus_ops.reconcile_invoice(bigint,jsonb)'::regprocedure;
SELECT 'invoice_line_item_identifier' AS metric, count(*)::TEXT FROM information_schema.columns WHERE table_schema='nexus_ops' AND table_name='invoice_line_items' AND column_name='item_identifier';
SELECT 'app_table_privileges' AS metric, has_table_privilege('nexus_ops_app','nexus_ops.suppliers','SELECT')::TEXT || '|' || has_table_privilege('nexus_ops_app','nexus_ops.purchase_orders','SELECT')::TEXT;
SELECT 'app_function_privilege' AS metric, has_function_privilege('nexus_ops_app','nexus_ops.reconcile_invoice(bigint,jsonb)','EXECUTE')::TEXT;
