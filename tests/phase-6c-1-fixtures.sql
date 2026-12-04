\set ON_ERROR_STOP on
BEGIN;
CREATE TEMP TABLE fixture_ids(name text PRIMARY KEY, record_id bigint) ON COMMIT DROP;
DO $$
DECLARE
  fixture text;
  marker text;
  cat text;
  sender text;
  mail bigint;
  attempt bigint;
  classification bigint;
  route bigint;
  ticket bigint;
  id bigint;
  task bigint;
  policy record;
  claim jsonb;
  tag text := 'phase5d1-6c1-'||txid_current()||'-';
  digest constant text := 'sha256:500a1f067a9f782620b40bee6f7b0c89e17ae61f686b92c24933e4ca4b2b8b41';
BEGIN
  IF EXISTS (SELECT FROM nexus_ops.phase5d_orchestration_policy WHERE live_enabled) THEN RAISE EXCEPTION 'Live gate must be closed'; END IF;
  SELECT recipient_user_id,recipient_chat_id INTO STRICT policy FROM nexus_ops.business_notification_recipient_policy WHERE enabled;
  FOR fixture IN SELECT unnest(ARRAY['approve','reject','review','expired','unauthorized','race','processing','human_review','ticket','crm','secret_notice'])
  LOOP
    marker := tag||fixture;
    sender := marker||'@ops.example.test';
    cat := CASE WHEN fixture IN ('ticket','crm') THEN 'support' ELSE 'operations' END;
    SELECT incoming_email_id INTO STRICT mail FROM nexus_ops.persist_valid_email(
      'phase5d1-synthetic',marker,sender,'Scoped Phase 6C.1 regression','Synthetic fixture',clock_timestamp(),false);
    SELECT attempt_id INTO STRICT attempt FROM nexus_ops.claim_email_classification(mail,'qwen3:8b',digest,'phase6c1-test',3);
    SELECT classification_result_id INTO STRICT classification FROM nexus_ops.persist_classification_result(
      attempt,mail,cat,'normal','Synthetic Phase 6C.1 fixture','Scoped regression',0.98,
      'model_reported',NULL,'qwen3:8b',digest,'phase6c1-test',1);
    SELECT routing_attempt_id INTO STRICT route FROM nexus_ops.claim_business_routing(mail,classification,cat,'normal',3);
    IF fixture IN ('ticket','crm') THEN
      SELECT ticket_id INTO STRICT ticket FROM nexus_ops.persist_support_message(route,mail,marker,marker,'{}',
        '{"issue_category":"other","issue_summary":"Synthetic operator verification","customer_email":null}',
        'valid',1);
      IF ticket IS NULL THEN RAISE EXCEPTION 'Fixture ticket not created'; END IF;
      IF fixture='crm' THEN
        claim := nexus_ops.claim_support_case_sync(ticket,marker);
        id := (claim->>'crm_sync_id')::bigint;
        PERFORM nexus_ops.finish_support_case_sync(id,marker,'retryable_failure',503,NULL,'service_unavailable',2,'phase6c1-fixture','create');
        INSERT INTO fixture_ids VALUES ('crm_ticket',ticket);
      ELSE id := ticket; END IF;
      INSERT INTO nexus_action.scope VALUES (fixture,id,clock_timestamp()+interval '2 hours');
    ELSIF fixture='processing' THEN
      PERFORM nexus_ops.record_business_routing_failure(route,mail,'retryable_failure','PHASE6C1_FIXTURE','Synthetic transient failure');
      id := route;
      INSERT INTO nexus_action.scope VALUES ('routing',id,clock_timestamp()+interval '2 hours');
    ELSIF fixture='human_review' THEN
      INSERT INTO nexus_ops.human_review_queue(routing_attempt_id,incoming_email_id,original_category,priority,reason_code,reason_description)
      VALUES(route,mail,cat,'normal','PHASE6C1_FIXTURE','Synthetic queue review') RETURNING review_id INTO id;
      INSERT INTO nexus_action.scope VALUES ('human_review',id,clock_timestamp()+interval '2 hours');
    ELSIF fixture='secret_notice' THEN
      INSERT INTO nexus_ops.notification_outbox(event_id,notification_type,recipient_user_id,recipient_chat_id,payload,idempotency_key,status,attempt_count,last_error)
      SELECT p.event_id::text,'phase6c1_fixture',policy.recipient_user_id,policy.recipient_chat_id,'{}',marker,'pending',1,'synthetic'
      FROM nexus_ops.processing_events p WHERE p.incoming_email_id=mail AND p.event_type='email_persisted' RETURNING notification_id INTO id;
      INSERT INTO nexus_action.scope VALUES ('notification',id,clock_timestamp()+interval '2 hours');
    ELSE
      INSERT INTO nexus_ops.operations_tasks(routing_attempt_id,incoming_email_id,requester_email,task_summary,priority)
      VALUES(route,mail,sender,'Synthetic decision fixture','normal') RETURNING operations_task_id INTO task;
      INSERT INTO nexus_ops.approval_requests(token_hash,callback_token,entity_type,entity_id,requested_action,authorized_user_ids,expected_chat_id,expires_at)
      VALUES(md5(marker||'-hash'),md5(marker),'operations_task',task::text,'approve',
        ARRAY[policy.recipient_user_id+CASE WHEN fixture='unauthorized' THEN 1 ELSE 0 END],policy.recipient_chat_id,
        clock_timestamp()+CASE WHEN fixture='expired' THEN interval '-1 hour' ELSE interval '2 hours' END)
      RETURNING approval_id INTO id;
      INSERT INTO nexus_action.scope VALUES ('approval',id,clock_timestamp()+interval '2 hours');
    END IF;
    INSERT INTO fixture_ids VALUES (fixture,id);
  END LOOP;
END;
$$;
SELECT jsonb_object_agg(name,record_id) FROM fixture_ids;
COMMIT;
