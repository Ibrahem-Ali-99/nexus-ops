\set ON_ERROR_STOP on
\set QUIET 1
\getenv nexus_ops_app_role NEXUS_OPS_DB_ROLE
\if :{?nexus_ops_app_role}
\else
\quit 3
\endif

BEGIN;

-- Corrective follow-on to migration 036.  Phase 5A queue payloads represent
-- integration-owned fields as a JSON array; retain that durable representation
-- instead of rejecting a valid mapping during outcome recording.
ALTER TABLE nexus_ops.sales_crm_entity_mappings
  DROP CONSTRAINT IF EXISTS sales_crm_entity_mappings_field_ownership_check;
ALTER TABLE nexus_ops.sales_crm_entity_mappings
  ADD CONSTRAINT sales_crm_entity_mappings_field_ownership_check
  CHECK (jsonb_typeof(field_ownership) IN ('object', 'array'));

COMMIT;
\set QUIET 0
