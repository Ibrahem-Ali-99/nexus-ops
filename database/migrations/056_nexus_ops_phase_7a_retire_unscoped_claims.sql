\set ON_ERROR_STOP on
\getenv nexus_ops_app_role NEXUS_OPS_DB_ROLE
\if :{?nexus_ops_app_role}
\else
\quit 3
\endif
BEGIN;

-- Current callable workflows use the scoped CRM claim and closed-gate
-- notification claim. Retain the old definitions for historical evidence and
-- owner-run rollback regressions without granting the workflow role a bypass.
REVOKE EXECUTE ON FUNCTION nexus_ops.claim_notification_outbox(integer),
  nexus_ops.claim_sales_crm_sync_batch(text,integer,integer) FROM PUBLIC;
REVOKE EXECUTE ON FUNCTION nexus_ops.claim_notification_outbox(integer),
  nexus_ops.claim_sales_crm_sync_batch(text,integer,integer) FROM :"nexus_ops_app_role";

COMMIT;
