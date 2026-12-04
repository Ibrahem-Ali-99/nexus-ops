\set ON_ERROR_STOP on
\getenv nexus_ops_app_role NEXUS_OPS_DB_ROLE
\if :{?nexus_ops_app_role}
\else
\quit 3
\endif

BEGIN;

-- Qualify column names: RETURNS TABLE exposes crm_sync_id into the function
-- namespace and made the 057 reclaim UPDATE ambiguous.
CREATE OR REPLACE FUNCTION nexus_ops.claim_sales_crm_sync_for_inquiry(
  p_inquiry_id BIGINT, p_worker_id TEXT, p_lease_seconds INTEGER
)
RETURNS TABLE (
  crm_sync_id BIGINT, entity_type TEXT, entity_id BIGINT, operation TEXT,
  payload JSONB, correlation_id TEXT, attempt_count INTEGER,
  current_crm_entity_id TEXT, account_crm_id TEXT, contact_crm_id TEXT,
  lead_crm_id TEXT, account_name TEXT, contact_email TEXT, contact_name TEXT
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = nexus_ops, pg_catalog
AS $$
DECLARE
  v_scope RECORD;
  v_queue_id BIGINT;
BEGIN
  IF nullif(btrim(p_worker_id), '') IS NULL
     OR p_lease_seconds IS NULL OR p_lease_seconds NOT BETWEEN 100 AND 900 THEN
    RAISE EXCEPTION 'INVALID_CRM_SYNC_CLAIM_ARGUMENTS';
  END IF;

  SELECT l.sales_lead_id, c.contact_id, o.organization_id,
         o.organization_name, c.email, c.display_name, t.follow_up_task_id
    INTO v_scope
    FROM sales_lead_inquiries AS i
    JOIN sales_leads AS l ON l.inquiry_id = i.inquiry_id
    LEFT JOIN customer_contacts AS c ON c.contact_id = i.contact_id
    LEFT JOIN customer_organizations AS o ON o.organization_id = c.organization_id
    LEFT JOIN sales_follow_up_tasks AS t ON t.sales_lead_id = l.sales_lead_id
   WHERE i.inquiry_id = p_inquiry_id
     AND l.qualification_status = 'qualified'
     AND i.extraction_status = 'valid'
     AND NOT i.prompt_injection_detected;
  IF NOT FOUND THEN RETURN; END IF;

  SELECT q.crm_sync_id INTO v_queue_id
    FROM (VALUES
      (1, 'organization', v_scope.organization_id, 'sales:crm:organization:'),
      (2, 'contact', v_scope.contact_id, 'sales:crm:contact:'),
      (3, 'sales_lead', v_scope.sales_lead_id, 'sales:crm:lead:'),
      (4, 'follow_up_task', v_scope.follow_up_task_id, 'sales:crm:follow-up-task:')
    ) AS s(position, kind, local_id, key_prefix)
    JOIN sales_crm_sync_queue AS q ON q.idempotency_key = s.key_prefix || s.local_id
   WHERE q.sync_status <> 'succeeded'
   ORDER BY s.position
   LIMIT 1;

  PERFORM 1 FROM sales_crm_sync_queue AS q
   WHERE q.crm_sync_id = v_queue_id
   FOR UPDATE SKIP LOCKED;
  IF NOT FOUND THEN RETURN; END IF;

  IF EXISTS (
    SELECT 1 FROM sales_crm_sync_queue AS q
     WHERE q.crm_sync_id = v_queue_id
       AND q.sync_status = 'in_progress'
       AND q.lease_expires_at IS NOT NULL
       AND q.lease_expires_at <= clock_timestamp()
  ) THEN
    PERFORM record_sales_crm_sync_outcome(
      q.crm_sync_id, q.lease_owner, 'uncertain', NULL, NULL, NULL,
      q.correlation_id, 'timeout_uncertain', 'CRM synchronization lease expired.'
    ) FROM sales_crm_sync_queue AS q
     WHERE q.crm_sync_id = v_queue_id AND q.sync_status = 'in_progress'
       AND q.lease_expires_at <= clock_timestamp();
    UPDATE sales_crm_sync_queue AS q
       SET next_attempt_at = clock_timestamp()
     WHERE q.crm_sync_id = v_queue_id AND q.sync_status = 'retryable_failure';
  END IF;

  RETURN QUERY
  WITH claimed AS (
    UPDATE sales_crm_sync_queue AS q
       SET sync_status = 'in_progress', attempt_count = q.attempt_count + 1,
           lease_owner = p_worker_id,
           lease_expires_at = clock_timestamp() + make_interval(secs => p_lease_seconds),
           last_attempt_at = clock_timestamp(), updated_at = clock_timestamp()
     WHERE q.crm_sync_id = v_queue_id AND q.sync_status IN ('pending', 'retryable_failure')
       AND (q.next_attempt_at IS NULL OR q.next_attempt_at <= clock_timestamp())
    RETURNING q.crm_sync_id, q.entity_type, q.entity_id, q.operation, q.payload,
              q.correlation_id, q.attempt_count
  )
  SELECT c.crm_sync_id, c.entity_type, c.entity_id, c.operation, c.payload,
         c.correlation_id, c.attempt_count, current_map.crm_entity_id,
         account_map.crm_entity_id, contact_map.crm_entity_id, lead_map.crm_entity_id,
         v_scope.organization_name, v_scope.email, v_scope.display_name
    FROM claimed AS c
    LEFT JOIN sales_crm_entity_mappings AS current_map
      ON (current_map.local_entity_type, current_map.local_entity_id) = (c.entity_type, c.entity_id)
    LEFT JOIN sales_crm_entity_mappings AS account_map
      ON account_map.local_entity_type = 'organization' AND account_map.local_entity_id = v_scope.organization_id
    LEFT JOIN sales_crm_entity_mappings AS contact_map
      ON contact_map.local_entity_type = 'contact' AND contact_map.local_entity_id = v_scope.contact_id
    LEFT JOIN sales_crm_entity_mappings AS lead_map
      ON lead_map.local_entity_type = 'sales_lead' AND lead_map.local_entity_id = v_scope.sales_lead_id;
END;
$$;

REVOKE ALL ON FUNCTION nexus_ops.claim_sales_crm_sync_for_inquiry(BIGINT, TEXT, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION nexus_ops.claim_sales_crm_sync_for_inquiry(BIGINT, TEXT, INTEGER) TO :"nexus_ops_app_role";

COMMIT;
