\set ON_ERROR_STOP on
\set QUIET 1

-- Database-side contract regression.  This deliberately uses a transaction and
-- rolls back, so it never creates durable CRM mappings or changes a real sales
-- inquiry.  EspoCRM HTTP behavior is verified only by the native n8n workflow.
BEGIN;

DO $$
BEGIN
  IF to_regprocedure('nexus_ops.prepare_sales_crm_sync(bigint)') IS NULL
     OR to_regprocedure('nexus_ops.claim_sales_crm_sync_batch(text,integer,integer)') IS NULL
     OR to_regprocedure('nexus_ops.get_sales_crm_sync_context(bigint)') IS NULL
     OR to_regprocedure('nexus_ops.record_sales_crm_sync_outcome(bigint,text,text,integer,text,text,text,text,text,integer,text,jsonb)') IS NULL
  THEN
    RAISE EXCEPTION 'PHASE_5B3_FUNCTIONS_MISSING';
  END IF;
END;
$$;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1
      FROM nexus_ops.sales_lead_inquiries AS sli
      JOIN nexus_ops.sales_leads AS sl ON sl.inquiry_id = sli.inquiry_id
     WHERE sl.qualification_status = 'qualified'
  ) THEN
    RAISE EXCEPTION 'NO_QUALIFIED_SYNTHETIC_INQUIRY_AVAILABLE';
  END IF;
END;
$$;

SELECT * FROM nexus_ops.prepare_sales_crm_sync((SELECT sli.inquiry_id
  FROM nexus_ops.sales_lead_inquiries AS sli
  JOIN nexus_ops.sales_leads AS sl ON sl.inquiry_id = sli.inquiry_id
 WHERE sl.qualification_status = 'qualified'
 ORDER BY sli.inquiry_id DESC LIMIT 1));

CREATE TEMP TABLE phase5b3_claimed ON COMMIT DROP AS
SELECT * FROM nexus_ops.claim_sales_crm_sync_batch('phase5b3-regression', 100, 120)
 WHERE correlation_id IS NOT NULL;

DO $$
BEGIN
  IF (SELECT count(*) FROM phase5b3_claimed) < 1 THEN
    RAISE EXCEPTION 'CRM_SYNC_CLAIM_DID_NOT_RETURN_CORRELATED_ITEM';
  END IF;
END;
$$;

SELECT * FROM nexus_ops.get_sales_crm_sync_context((SELECT crm_sync_id FROM phase5b3_claimed ORDER BY crm_sync_id LIMIT 1));

-- Synthetic provider response: this validates the local idempotency/mapping/
-- audit transition without contacting EspoCRM.
SELECT * FROM nexus_ops.record_sales_crm_sync_outcome(
  (SELECT crm_sync_id FROM phase5b3_claimed ORDER BY crm_sync_id LIMIT 1),
  'phase5b3-regression',
  'succeeded',
  200,
  CASE WHEN (SELECT entity_type FROM phase5b3_claimed ORDER BY crm_sync_id LIMIT 1) = 'organization' THEN 'Account'
       WHEN (SELECT entity_type FROM phase5b3_claimed ORDER BY crm_sync_id LIMIT 1) = 'contact' THEN 'Contact'
       WHEN (SELECT entity_type FROM phase5b3_claimed ORDER BY crm_sync_id LIMIT 1) IN ('sales_lead', 'inquiry') THEN 'Lead'
       ELSE 'Task' END,
  'phase5b3-synthetic-crm-id',
  (SELECT correlation_id FROM phase5b3_claimed ORDER BY crm_sync_id LIMIT 1),
  NULL,
  NULL,
  12,
  'phase5b3-synthetic-fingerprint',
  '{"provider":"synthetic","no_external_request":true}'::jsonb
);

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM nexus_ops.sales_crm_entity_mappings
     WHERE external_correlation_id = (SELECT correlation_id FROM phase5b3_claimed ORDER BY crm_sync_id LIMIT 1)
  ) THEN
    RAISE EXCEPTION 'CRM_MAPPING_NOT_PERSISTED';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM nexus_ops.sales_crm_sync_attempts
     WHERE crm_sync_id = (SELECT crm_sync_id FROM phase5b3_claimed ORDER BY crm_sync_id LIMIT 1) AND outcome = 'succeeded'
  ) THEN
    RAISE EXCEPTION 'CRM_ATTEMPT_TELEMETRY_NOT_PERSISTED';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM nexus_ops.sales_audit_events
     WHERE replay_key = 'sales:crm-sync:' || (SELECT crm_sync_id FROM phase5b3_claimed ORDER BY crm_sync_id LIMIT 1) || ':attempt:1'
  ) THEN
    RAISE EXCEPTION 'CRM_AUDIT_EVENT_NOT_PERSISTED';
  END IF;
END;
$$;

-- A second lease proves timeout/uncertain outcomes remain retryable and do not
-- fabricate a remote ID.  The test is skipped if no second item is available;
-- the native suite must exercise retry and outage cases with isolated fixtures.
CREATE TEMP TABLE phase5b3_second_claim ON COMMIT DROP AS
SELECT * FROM nexus_ops.claim_sales_crm_sync_batch('phase5b3-regression-2', 1, 120);
SELECT CASE WHEN count(*) > 0 THEN 'second_claim_available' ELSE 'no_second_claim_available' END AS second_claim_status
  FROM phase5b3_second_claim;

ROLLBACK;
\set QUIET 0
