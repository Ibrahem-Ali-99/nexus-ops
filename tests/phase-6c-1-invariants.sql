\set ON_ERROR_STOP on
BEGIN;
DO $$
DECLARE
  operation text;
  mail bigint;
  notice bigint;
  grant_result jsonb;
  decision jsonb;
BEGIN
  IF EXISTS (SELECT FROM nexus_ops.phase5d_orchestration_policy
             WHERE live_enabled OR email_floor<>163 OR crm_floor<>334) THEN
    RAISE EXCEPTION 'Unexpected live gate or cutoff';
  END IF;
  IF (SELECT count(*)=42 AND md5(string_agg(to_jsonb(q)::text,'|' ORDER BY crm_sync_id))
      ='f49fd8d30c701933364f1216e0725afe'
      FROM nexus_ops.sales_crm_sync_queue q WHERE crm_sync_id<=64 AND sync_status='pending') IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'Historical pending queue changed';
  END IF;
  FOR operation IN SELECT unnest(ARRAY[
    'UPDATE nexus_action.audit SET note=note WHERE false',
    'DELETE FROM nexus_action.audit WHERE false',
    'TRUNCATE nexus_action.audit'
  ]) LOOP
    BEGIN
      EXECUTE operation;
      RAISE EXCEPTION 'Audit mutation was allowed';
    EXCEPTION WHEN raise_exception THEN
      IF SQLERRM <> 'SALES_AUDIT_IMMUTABLE' THEN RAISE; END IF;
    WHEN feature_not_supported THEN
      IF operation <> 'TRUNCATE nexus_action.audit' OR NOT EXISTS (
        SELECT FROM pg_trigger WHERE tgrelid='nexus_action.audit'::regclass
          AND tgname='dashboard_audit_immutable' AND tgenabled='O' AND tgtype & 32 <> 0
      ) THEN RAISE; END IF;
    END;
  END LOOP;

  -- Only this rollback fixture is attributed to the live lane. The gate stays closed.
  SELECT incoming_email_id INTO STRICT mail FROM nexus_ops.persist_valid_email(
    'gmail','phase6c1-rollback-notice-'||txid_current(),'phase6c-fixture@nexus-demo.lab',
    'Synthetic delivery scope verification','Synthetic fixture',clock_timestamp(),false);
  INSERT INTO nexus_ops.notification_outbox(event_id,notification_type,recipient_user_id,recipient_chat_id,
                                            payload,idempotency_key,status,attempt_count,last_error)
  SELECT e.event_id::text,'phase6c1_scope_fixture',p.recipient_user_id,p.recipient_chat_id,
    '{}','phase6c1-rollback-notice-'||txid_current(),'pending',1,'synthetic transient error'
  FROM nexus_ops.processing_events e CROSS JOIN nexus_ops.business_notification_recipient_policy p
  WHERE e.incoming_email_id=mail AND e.event_type='email_persisted' AND p.enabled
  RETURNING notification_id INTO STRICT notice;
  INSERT INTO nexus_action.scope VALUES ('notification',notice,clock_timestamp()+interval '1 minute');
  grant_result := nexus_action.capabilities('notification',notice);
  IF grant_result->'actions' <> '["request_retry"]' THEN RAISE EXCEPTION 'Scoped retry unavailable'; END IF;
  decision := nexus_action.submit('notification',notice,'request_retry',grant_result->>'version',
                                  gen_random_uuid(),'Synthetic held recovery verification');
  IF decision->>'outcome' IS DISTINCT FROM 'held'
     OR nexus_action.prepare_recovery((decision->>'event_id')::bigint,'synthetic') IS DISTINCT FROM '{"status":"held"}'::jsonb
     OR NOT EXISTS(SELECT FROM nexus_ops.notification_outbox n WHERE notification_id=notice
       AND n.status='pending' AND n.attempt_count=1 AND n.lease_until IS NULL AND n.sent_at IS NULL
       AND NOT nexus_ops.phase5d_notification_live(n.event_id,n.payload))
  THEN RAISE EXCEPTION 'Closed-gate notification scope changed transport eligibility'; END IF;
  RAISE NOTICE 'Historical digest, immutable audit and held notification scope passed';
END;
$$;
ROLLBACK;
