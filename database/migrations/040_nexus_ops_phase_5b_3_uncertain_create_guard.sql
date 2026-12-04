\set ON_ERROR_STOP on
\getenv nexus_ops_app_role NEXUS_OPS_DB_ROLE
\if :{?nexus_ops_app_role}
\else
\quit 3
\endif

BEGIN;

-- A timed-out POST may still commit after an empty lookup. Subsequent
-- transient read failures must not erase that ambiguity.
CREATE FUNCTION nexus_ops.sales_crm_claim_has_uncertain_attempt(
  p_crm_sync_id BIGINT, p_worker_id TEXT
)
RETURNS BOOLEAN
LANGUAGE sql
VOLATILE
SECURITY DEFINER
SET search_path = nexus_ops, pg_catalog
AS $$
  SELECT EXISTS (
    SELECT 1
      FROM sales_crm_sync_queue AS q
      JOIN sales_crm_sync_attempts AS a USING (crm_sync_id)
     WHERE q.crm_sync_id = p_crm_sync_id
       AND q.sync_status = 'in_progress' AND q.lease_owner = p_worker_id
       AND a.failure_class = 'timeout_uncertain'
  );
$$;

REVOKE ALL ON FUNCTION nexus_ops.sales_crm_claim_has_uncertain_attempt(BIGINT, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION nexus_ops.sales_crm_claim_has_uncertain_attempt(BIGINT, TEXT) TO :"nexus_ops_app_role";

COMMIT;
