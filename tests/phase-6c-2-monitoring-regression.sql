\set ON_ERROR_STOP on
BEGIN;
DO $$
DECLARE
  first_run integer := 2062160;
  result jsonb;
  item record;
  outbox_before bigint;
  historical_digest text;
BEGIN
  IF NOT EXISTS (SELECT FROM nexus_ops.phase5d_orchestration_policy
    WHERE NOT live_enabled AND email_floor=163 AND crm_floor=334) THEN
    RAISE EXCEPTION 'Live policy changed';
  END IF;
  SELECT md5(string_agg(to_jsonb(q)::text,'|' ORDER BY crm_sync_id)) INTO historical_digest
  FROM nexus_ops.sales_crm_sync_queue q WHERE crm_sync_id<=64 AND sync_status='pending';
  IF historical_digest IS DISTINCT FROM 'f49fd8d30c701933364f1216e0725afe' THEN RAISE EXCEPTION 'Historical CRM history changed'; END IF;
  SELECT count(*) INTO outbox_before FROM nexus_ops.notification_outbox;
  -- This transaction provides a deterministic probe test without stopping shared services or touching real samples.
  FOR item IN SELECT * FROM (VALUES (0,'unavailable',0,0),(1,'degraded',1,0),
      (2,'unavailable',0,0),(3,'healthy',0,1)) t(offset_id,probe,opened,recovered)
  LOOP
    result := nexus_monitor.evaluate(first_run+item.offset_id,jsonb_build_object('ollama',item.probe));
    IF result->>'outcome'<>'recorded' OR (result->>'opened')::integer<>item.opened
      OR (result->>'recovered')::integer<>item.recovered THEN RAISE EXCEPTION 'Unexpected incident result: %',result; END IF;
    UPDATE nexus_monitor.samples SET checked_at=checked_at-interval '61 seconds'
    WHERE execution_id=first_run+item.offset_id;
  END LOOP;
  IF nexus_monitor.evaluate(first_run,'{"ollama":"healthy"}') IS DISTINCT FROM '{"outcome":"duplicate"}'::jsonb THEN
    RAISE EXCEPTION 'The same native execution sampled twice';
  END IF;
  IF (SELECT count(*) FROM nexus_monitor.incidents WHERE signal='ollama_health'
        AND opened_execution=first_run+1 AND recovered_execution=first_run+3)<>1
    OR (SELECT count(*) FROM nexus_monitor.outbox_intents WHERE idempotency_key LIKE 'monitoring:%'
        AND dispatch_policy='disabled')<2 THEN RAISE EXCEPTION 'Incident or outbox intent did not deduplicate'; END IF;
  IF outbox_before<>(SELECT count(*) FROM nexus_ops.notification_outbox)
     OR EXISTS (SELECT FROM nexus_ops.notification_outbox WHERE nexus_ops.phase5d_notification_live(event_id,payload)) THEN
    RAISE EXCEPTION 'Outbox isolation failed';
  END IF;
  IF EXISTS (SELECT FROM nexus_reporting.monitor_queue WHERE queue='crm' AND record_id<=64
    AND eligibility IN ('eligible','candidate')) THEN RAISE EXCEPTION 'Historical queue entered the live backlog'; END IF;
  IF EXISTS (SELECT FROM nexus_reporting.monitor_events GROUP BY trace,event_key HAVING count(*)>1) THEN
    RAISE EXCEPTION 'Duplicate timeline evidence within one correlation';
  END IF;
  IF NOT EXISTS (SELECT FROM nexus_reporting.monitor_traces WHERE association='unlinked') THEN
    RAISE EXCEPTION 'Unlinked records are missing';
  END IF;
  IF EXISTS (SELECT FROM nexus_reporting.monitor_latency WHERE ms<0 OR ms IS NULL) THEN
    RAISE EXCEPTION 'Invalid latency measurement';
  END IF;
  BEGIN
    PERFORM nexus_monitor.evaluate(first_run+4,'{"ollama":"untrusted","arbitrary":"target"}');
    RAISE EXCEPTION 'Malformed probe was accepted';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM<>'INVALID_MONITOR_OBSERVATION' THEN RAISE; END IF;
  END;
  RAISE NOTICE 'Monitoring incident open/deduplicate/recover, malformed input, correlation and outbox isolation passed';
END;
$$;
SET LOCAL ROLE nexus_dashboard;
DO $$
BEGIN
  PERFORM trace FROM nexus_reporting.monitor_traces LIMIT 1;
  PERFORM execution_id FROM nexus_reporting.read_monitor_native() LIMIT 1;
  BEGIN
    PERFORM data FROM public.execution_data LIMIT 0;
    RAISE EXCEPTION 'Raw native execution payload grant leaked';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  BEGIN
    PERFORM nexus_monitor.evaluate(2062165,'{}');
    RAISE EXCEPTION 'Reporting role can mutate monitor state';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
END;
$$;
ROLLBACK;
