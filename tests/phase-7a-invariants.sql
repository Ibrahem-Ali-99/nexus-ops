\set ON_ERROR_STOP on
BEGIN READ ONLY;
DO $$
DECLARE
  history_count bigint;
  history_digest text;
BEGIN
  SELECT count(*),md5(string_agg(to_jsonb(q)::text,'|' ORDER BY crm_sync_id))
    INTO history_count,history_digest FROM nexus_ops.sales_crm_sync_queue q
    WHERE crm_sync_id<=64 AND sync_status='pending';
  IF history_count<>42 OR history_digest IS DISTINCT FROM 'f49fd8d30c701933364f1216e0725afe' THEN
    RAISE EXCEPTION 'Historical pending queue changed';
  END IF;
  IF NOT EXISTS(SELECT FROM nexus_ops.phase5d_orchestration_policy WHERE NOT live_enabled AND email_floor=163 AND crm_floor=334) OR
     EXISTS(SELECT FROM public.workflow_entity WHERE (active OR "activeVersionId" IS NOT NULL) AND id IN
      ('8Slynt5QWZyRplji','ewD5oN27OCwcmPAv','Pk4eQueT4LwS4ce7','NxOpsPh5D1CrmJob','NxOpsPh5C2SlaMon','NxOpsPh6C2Mon')) THEN
    RAISE EXCEPTION 'External activation or cutoff invariant changed';
  END IF;
  IF EXISTS(SELECT FROM nexus_ops.notification_outbox WHERE status IN ('pending','claimed')
          AND nexus_ops.phase5d_notification_live(event_id,payload)) OR
     EXISTS(SELECT FROM nexus_ops.notification_outbox WHERE lease_until IS NOT NULL) OR
     EXISTS(SELECT FROM nexus_ops.telegram_polling_state WHERE lease_until IS NOT NULL OR lease_token IS NOT NULL) OR
     EXISTS(SELECT FROM nexus_ops.sales_crm_sync_queue WHERE lease_owner IS NOT NULL OR lease_expires_at IS NOT NULL) THEN
    RAISE EXCEPTION 'Unexpected dispatch eligibility or lease';
  END IF;
  IF (SELECT count(*) FROM nexus_reporting.monitor_native WHERE execution_id IN (1776,1777) AND state='abandoned')<>2 THEN
    RAISE EXCEPTION 'Stale execution evidence is absent or changed';
  END IF;
  IF NOT EXISTS(SELECT FROM nexus_reporting.monitor_traces WHERE association='unlinked') THEN
    RAISE EXCEPTION 'Older unlinked evidence is absent';
  END IF;
  IF has_function_privilege('nexus_ops_app','nexus_ops.claim_notification_outbox(integer)','EXECUTE') OR
     has_function_privilege('nexus_ops_app','nexus_ops.claim_sales_crm_sync_batch(text,integer,integer)','EXECUTE') OR
     NOT has_function_privilege('nexus_ops_app','nexus_ops.claim_phase5d_live_notification(integer)','EXECUTE') OR
     NOT has_function_privilege('nexus_ops_app','nexus_ops.claim_sales_crm_sync_for_inquiry(bigint,text,integer)','EXECUTE') THEN
    RAISE EXCEPTION 'Runtime claim privileges do not match the managed workflow scope';
  END IF;
END;
$$;
SET LOCAL ROLE nexus_ops_app;
DO $$
BEGIN
  BEGIN
    PERFORM nexus_ops.claim_notification_outbox(120);
    RAISE EXCEPTION 'Legacy dispatch claim unexpectedly succeeded';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  BEGIN
    PERFORM nexus_ops.claim_sales_crm_sync_batch('phase7a-denied',1,120);
    RAISE EXCEPTION 'Legacy global CRM claim unexpectedly succeeded';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
END;
$$;
ROLLBACK;
