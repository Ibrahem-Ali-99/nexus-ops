\set ON_ERROR_STOP on
\getenv nexus_ops_app_role NEXUS_OPS_DB_ROLE
\if :{?nexus_ops_app_role}
\else
\quit 3
\endif
BEGIN;

CREATE TABLE nexus_ops.phase5d_orchestration_policy (
  singleton boolean PRIMARY KEY DEFAULT true CHECK (singleton),
  live_enabled boolean NOT NULL DEFAULT false,
  email_floor bigint NOT NULL,
  crm_floor bigint NOT NULL
);
INSERT INTO nexus_ops.phase5d_orchestration_policy(email_floor,crm_floor)
SELECT coalesce((SELECT max(email_id) FROM nexus_ops.incoming_emails),0),
       coalesce((SELECT max(crm_sync_id) FROM nexus_ops.sales_crm_sync_queue),0);

CREATE TABLE nexus_ops.phase5d_crm_targets (
  kind text NOT NULL CHECK(kind IN ('sales','support')),
  subject_id bigint NOT NULL,
  email_id bigint NOT NULL REFERENCES nexus_ops.incoming_emails(email_id),
  lane text NOT NULL CHECK(lane IN ('live','synthetic')),
  revision bigint NOT NULL,
  finished_revision bigint NOT NULL DEFAULT 0,
  next_scan_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  sla_scan_at timestamptz,
  PRIMARY KEY(kind,subject_id)
);
CREATE INDEX phase5d_crm_due ON nexus_ops.phase5d_crm_targets(lane,next_scan_at) WHERE revision>finished_revision;

CREATE FUNCTION nexus_ops.phase5d_email_lane(p_email bigint)
RETURNS text LANGUAGE sql STABLE SET search_path=nexus_ops,pg_catalog AS $$
  SELECT CASE
    WHEN e.source='phase5d1-synthetic' AND e.message_id LIKE 'phase5d1-%' AND lower(e.sender) LIKE '%.test' THEN 'synthetic'
    WHEN e.source='gmail' AND lower(e.sender) !~ '\\.(test|invalid|example|localhost)$'
      AND lower(e.sender) !~ '@example\\.(com|org|net)$' THEN 'live'
  END
  FROM incoming_emails e CROSS JOIN phase5d_orchestration_policy p
  WHERE e.email_id=p_email AND e.email_id>p.email_floor;
$$;

CREATE FUNCTION nexus_ops.phase5d_enroll(p_kind text,p_id bigint,p_email bigint,p_revision bigint)
RETURNS void LANGUAGE plpgsql SET search_path=nexus_ops,pg_catalog AS $$
DECLARE lane_name text := phase5d_email_lane(p_email);
BEGIN
  IF lane_name IS NULL OR (lane_name='live' AND NOT (SELECT live_enabled FROM phase5d_orchestration_policy)) THEN RETURN; END IF;
  INSERT INTO phase5d_crm_targets AS t(kind,subject_id,email_id,lane,revision)
  VALUES(p_kind,p_id,p_email,lane_name,p_revision)
  ON CONFLICT(kind,subject_id) DO UPDATE SET revision=excluded.revision,next_scan_at=clock_timestamp()
  WHERE excluded.revision>t.revision;
END;
$$;

CREATE FUNCTION nexus_ops.phase5d_enroll_sales()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=nexus_ops,pg_catalog AS $$
BEGIN
  PERFORM phase5d_enroll('sales',i.inquiry_id,i.incoming_email_id,NEW.sales_audit_event_id)
  FROM sales_lead_inquiries i JOIN sales_leads l ON l.inquiry_id=i.inquiry_id
  WHERE i.inquiry_id=NEW.entity_id AND l.qualification_status='qualified' AND i.extraction_status='valid' AND NOT i.prompt_injection_detected;
  RETURN NEW;
END;
$$;
CREATE TRIGGER phase5d_enroll_sales AFTER INSERT ON nexus_ops.sales_audit_events
  FOR EACH ROW WHEN (NEW.event_type='sales_inquiry_processed' AND NEW.entity_type='inquiry')
  EXECUTE FUNCTION nexus_ops.phase5d_enroll_sales();

CREATE FUNCTION nexus_ops.phase5d_enroll_support()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=nexus_ops,pg_catalog AS $$
BEGIN
  PERFORM phase5d_enroll('support',t.support_ticket_id,t.incoming_email_id,NEW.support_event_id)
  FROM support_events e JOIN support_tickets t ON t.support_ticket_id=e.support_ticket_id
  WHERE e.support_event_id=NEW.support_event_id AND t.sla_policy_id IS NOT NULL;
  RETURN NEW;
END;
$$;
CREATE TRIGGER phase5d_enroll_support AFTER INSERT ON nexus_ops.support_handoffs
  FOR EACH ROW WHEN (NEW.channel='crm_case') EXECUTE FUNCTION nexus_ops.phase5d_enroll_support();

CREATE VIEW nexus_ops.phase5d_sales_members AS
SELECT i.inquiry_id,member.entity_type,member.entity_id,member.key_prefix || member.entity_id AS queue_key
FROM nexus_ops.sales_lead_inquiries i JOIN nexus_ops.sales_leads l ON l.inquiry_id=i.inquiry_id
LEFT JOIN nexus_ops.customer_contacts c ON c.contact_id=i.contact_id
LEFT JOIN nexus_ops.sales_follow_up_tasks f ON f.inquiry_id=i.inquiry_id
CROSS JOIN LATERAL (VALUES ('organization',c.organization_id,'sales:crm:organization:'),
 ('contact',c.contact_id,'sales:crm:contact:'),('sales_lead',l.sales_lead_id,'sales:crm:lead:'),
 ('follow_up_task',f.follow_up_task_id,'sales:crm:follow-up-task:')) member(entity_type,entity_id,key_prefix)
WHERE member.entity_id IS NOT NULL;

CREATE FUNCTION nexus_ops.phase5d_orchestration_input(p_kind text,p_id bigint)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path=nexus_ops,pg_catalog AS $$
  SELECT coalesce((
    SELECT jsonb_build_object('result',CASE
      WHEN NOT p.live_enabled AND t.lane='live' THEN 'live_disabled'
      WHEN t.revision<=t.finished_revision THEN 'complete'
      WHEN t.next_scan_at>clock_timestamp() THEN 'deferred'
      WHEN t.kind='sales' AND EXISTS (
        SELECT FROM phase5d_sales_members m JOIN sales_crm_sync_queue q ON q.idempotency_key=m.queue_key
        WHERE m.inquiry_id=t.subject_id AND q.crm_sync_id<=p.crm_floor AND q.sync_status<>'succeeded'
      ) THEN 'historical_dependency'
      WHEN (t.kind='sales' AND EXISTS (
        SELECT FROM phase5d_sales_members m JOIN sales_crm_sync_queue q ON q.idempotency_key=m.queue_key
        WHERE m.inquiry_id=t.subject_id AND q.sync_status='review'
      )) OR (t.kind='support' AND EXISTS (
        SELECT FROM sales_crm_sync_queue q WHERE q.entity_type='support_ticket' AND q.entity_id=t.subject_id AND q.sync_status='review'
      )) THEN 'requires_review'
      ELSE 'ready' END,'kind',t.kind,'subject_id',t.subject_id,'lane',t.lane,'revision',t.revision)
    FROM phase5d_crm_targets t CROSS JOIN phase5d_orchestration_policy p
    WHERE t.kind=p_kind AND t.subject_id=p_id
  ),'{"result":"ineligible"}'::jsonb);
$$;

CREATE FUNCTION nexus_ops.phase5d_notification_email(p_event text,p_payload jsonb)
RETURNS bigint LANGUAGE sql STABLE SET search_path=nexus_ops,pg_catalog AS $$
  SELECT CASE
    WHEN p_event ~ '^phase5d-sales:[0-9]{1,18}$' THEN
      (SELECT incoming_email_id FROM sales_lead_inquiries WHERE inquiry_id=split_part(p_event,':',2)::bigint)
    WHEN p_event ~ '^support-event:[0-9]{1,18}$' THEN
      (SELECT t.incoming_email_id FROM support_events e JOIN support_tickets t USING(support_ticket_id)
       WHERE e.support_event_id=split_part(p_event,':',2)::bigint
         AND t.support_ticket_id::text=p_payload->>'support_ticket_id')
    WHEN p_event ~ '^[0-9]{1,18}$' THEN
      (SELECT incoming_email_id FROM processing_events WHERE event_id=p_event::bigint)
  END;
$$;

CREATE FUNCTION nexus_ops.phase5d_notification_live(p_event text,p_payload jsonb)
RETURNS boolean LANGUAGE sql STABLE SET search_path=nexus_ops,pg_catalog AS $$
  SELECT coalesce(live_enabled AND phase5d_email_lane(phase5d_notification_email(p_event,p_payload))='live',false)
  FROM phase5d_orchestration_policy;
$$;

CREATE FUNCTION nexus_ops.phase5d_attach_case_reference()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=nexus_ops,pg_catalog AS $$
DECLARE reference text;
BEGIN
  SELECT m.crm_entity_id INTO reference FROM support_events e
    JOIN sales_crm_entity_mappings m ON m.local_entity_type='support_ticket'
      AND m.local_entity_id=e.support_ticket_id AND m.crm_entity_type='Case'
    WHERE e.support_event_id=split_part(NEW.event_id,':',2)::bigint
      AND e.support_ticket_id::text=NEW.payload->>'support_ticket_id';
  IF reference IS NOT NULL AND jsonb_typeof(NEW.payload->'summary')='string' THEN
    NEW.payload := jsonb_set(NEW.payload,'{summary}',to_jsonb((NEW.payload->>'summary') || ' CRM reference: ' || reference))
      || jsonb_build_object('crm_reference',reference);
  END IF;
  RETURN NEW;
END;
$$;
CREATE TRIGGER phase5d_attach_case_reference BEFORE INSERT ON nexus_ops.notification_outbox
  FOR EACH ROW WHEN (NEW.event_id ~ '^support-event:[0-9]{1,18}$') EXECUTE FUNCTION nexus_ops.phase5d_attach_case_reference();

CREATE FUNCTION nexus_ops.claim_phase5d_live_notification(
  p_lease_seconds INTEGER DEFAULT 120
)
RETURNS SETOF nexus_ops.notification_outbox
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = nexus_ops, pg_catalog
AS $$
BEGIN
  UPDATE nexus_ops.notification_outbox AS expired
     SET status = 'dead',
         lease_until = NULL,
         last_error = COALESCE(last_error, 'notification retry limit reached'),
         updated_at = CURRENT_TIMESTAMP
   WHERE expired.status = 'claimed'
     AND phase5d_notification_live(expired.event_id,expired.payload)
     AND expired.lease_until < CURRENT_TIMESTAMP
     AND expired.attempt_count >= 20;

  RETURN QUERY
  WITH candidate AS (
    SELECT notification_id
      FROM nexus_ops.notification_outbox
     WHERE attempt_count < 20 AND phase5d_notification_live(event_id,payload)
       AND ((status = 'pending' AND available_at <= CURRENT_TIMESTAMP)
        OR (status = 'claimed' AND lease_until < CURRENT_TIMESTAMP))
     ORDER BY notification_id
     FOR UPDATE SKIP LOCKED
     LIMIT 1
  )
  UPDATE nexus_ops.notification_outbox AS o
     SET status = 'claimed',
         attempt_count = o.attempt_count + 1,
         claimed_at = CURRENT_TIMESTAMP,
         lease_until = CURRENT_TIMESTAMP + make_interval(secs => p_lease_seconds),
         updated_at = CURRENT_TIMESTAMP
    FROM candidate
   WHERE o.notification_id = candidate.notification_id
  RETURNING o.*;
END;
$$;

CREATE FUNCTION nexus_ops.phase5d_complete_orchestration(p_kind text,p_id bigint,p_revision bigint)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=nexus_ops,pg_catalog AS $$
DECLARE
  t phase5d_crm_targets%ROWTYPE;
  done boolean;
  ref text;
  sales_id bigint;
  recip business_notification_recipient_policy%ROWTYPE;
  notice bigint;
BEGIN
  IF p_kind='support' THEN
    PERFORM 1 FROM support_tickets WHERE support_ticket_id=p_id FOR UPDATE;
  END IF;
  SELECT * INTO t FROM phase5d_crm_targets x WHERE x.kind=p_kind AND x.subject_id=p_id FOR UPDATE;
  IF NOT FOUND OR p_revision IS DISTINCT FROM t.revision OR t.revision<=t.finished_revision THEN
    RETURN jsonb_build_object('result','unchanged');
  END IF;
  IF t.lane='live' AND NOT (SELECT live_enabled FROM phase5d_orchestration_policy) THEN
    RETURN jsonb_build_object('result','live_disabled');
  END IF;

  IF p_kind='sales' THEN
    SELECT sales_lead_id INTO sales_id FROM sales_leads WHERE inquiry_id=p_id AND qualification_status='qualified';
    IF sales_id IS NULL THEN RETURN jsonb_build_object('result','ineligible'); END IF;
    SELECT EXISTS (SELECT FROM phase5d_sales_members WHERE inquiry_id=p_id) AND NOT EXISTS (
      SELECT FROM phase5d_sales_members m LEFT JOIN sales_crm_sync_queue q ON q.idempotency_key=m.queue_key
      WHERE m.inquiry_id=p_id AND q.sync_status IS DISTINCT FROM 'succeeded'
    ) INTO done;
    SELECT crm_entity_id INTO ref FROM sales_crm_entity_mappings
     WHERE local_entity_type='sales_lead' AND local_entity_id=sales_id AND crm_entity_type='Lead';
    SELECT * INTO recip FROM business_notification_recipient_policy WHERE policy_name='default_private_chat' AND enabled;
    IF FOUND THEN
      SELECT notification_id INTO notice FROM enqueue_notification('phase5d-sales:' || p_id,NULL,'qualified_sales',
        recip.recipient_user_id,recip.recipient_chat_id,
        jsonb_build_object('category','sales','priority','normal','summary','A qualified sales inquiry is ready for review.',
         'business_record',jsonb_build_object('entity_type','sales_lead','entity_id',sales_id),
         'required_action','Review the qualification and follow-up draft.','approval_required',false),
        'phase5d:qualified-sales:' || p_id);
    END IF;
  ELSE
    SELECT EXISTS (SELECT FROM sales_crm_sync_queue q
      WHERE q.entity_type='support_ticket' AND q.entity_id=p_id AND q.sync_status='succeeded'
        AND q.payload->>'revision'=p_revision::text) INTO done;
    SELECT crm_entity_id INTO ref FROM sales_crm_entity_mappings
      WHERE local_entity_type='support_ticket' AND local_entity_id=p_id AND crm_entity_type='Case';
  END IF;

  UPDATE notification_outbox n SET
    payload=CASE WHEN ref IS NULL OR n.payload ? 'crm_reference' THEN n.payload ELSE
      jsonb_set(n.payload,'{summary}',to_jsonb((n.payload->>'summary') || ' CRM reference: ' || ref))
        || jsonb_build_object('crm_reference',ref) END,
    status=CASE WHEN t.lane='synthetic' THEN 'dead' ELSE n.status END,
    last_error=CASE WHEN t.lane='synthetic' AND n.status<>'dead' THEN 'PHASE5D_SYNTHETIC_DELIVERY_SUPPRESSED' ELSE n.last_error END,
    updated_at=clock_timestamp()
  WHERE n.status IN ('pending','dead') AND ((p_kind='sales' AND n.notification_id=notice)
    OR (p_kind='support' AND n.payload->>'support_ticket_id'=p_id::text AND n.event_id ~ '^support-event:[0-9]{1,18}$'))
    AND (ref IS NOT NULL AND NOT (n.payload ? 'crm_reference') OR t.lane='synthetic' AND n.status<>'dead');

  UPDATE phase5d_crm_targets x SET finished_revision=CASE WHEN done THEN p_revision ELSE x.finished_revision END,
    next_scan_at=clock_timestamp()+interval '10 seconds'
    WHERE x.kind=p_kind AND x.subject_id=p_id;
  RETURN jsonb_build_object('result',CASE WHEN done THEN 'complete' ELSE 'pending' END,
    'kind',p_kind,'subject_id',p_id,'lane',t.lane,'crm_reference',ref,'notification_id',notice);
END;
$$;

CREATE FUNCTION nexus_ops.phase5d_due_crm(p_limit integer DEFAULT 25)
RETURNS TABLE(kind text,subject_id bigint)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=nexus_ops,pg_catalog AS $$
  SELECT t.kind,t.subject_id FROM phase5d_crm_targets t
    WHERE t.lane='live' AND t.revision>t.finished_revision AND t.next_scan_at<=clock_timestamp()
      AND phase5d_orchestration_input(t.kind,t.subject_id)->>'result'='ready'
    ORDER BY t.next_scan_at,t.subject_id LIMIT least(100,greatest(1,coalesce(p_limit,25)));
$$;

CREATE FUNCTION nexus_ops.phase5d_monitor_live_sla(p_limit integer DEFAULT 25)
RETURNS TABLE(ticket_id bigint,new_event_count integer)
LANGUAGE plpgsql SECURITY DEFINER SET search_path=nexus_ops,pg_catalog AS $$
DECLARE id bigint;
BEGIN
  IF NOT (SELECT live_enabled FROM phase5d_orchestration_policy) THEN RETURN; END IF;
  FOR id IN SELECT x.subject_id FROM phase5d_crm_targets x JOIN support_tickets t ON t.support_ticket_id=x.subject_id
    WHERE x.kind='support' AND x.lane='live' AND t.ticket_status IN ('open','in_progress')
    ORDER BY x.sla_scan_at NULLS FIRST, x.subject_id
    LIMIT least(100,greatest(1,coalesce(p_limit,25)))
  LOOP
    RETURN QUERY SELECT m.ticket_id,m.new_event_count FROM monitor_support_sla(1,id) m;
    UPDATE phase5d_crm_targets x SET sla_scan_at=clock_timestamp() WHERE x.kind='support' AND x.subject_id=id;
  END LOOP;
END;
$$;

REVOKE ALL ON nexus_ops.phase5d_orchestration_policy,nexus_ops.phase5d_crm_targets,nexus_ops.phase5d_sales_members FROM PUBLIC, :"nexus_ops_app_role";
REVOKE ALL ON FUNCTION nexus_ops.phase5d_email_lane(bigint),nexus_ops.phase5d_enroll(text,bigint,bigint,bigint),
 nexus_ops.phase5d_enroll_sales(),nexus_ops.phase5d_enroll_support(),nexus_ops.phase5d_orchestration_input(text,bigint),
 nexus_ops.phase5d_notification_email(text,jsonb),nexus_ops.phase5d_notification_live(text,jsonb),
 nexus_ops.phase5d_attach_case_reference(),
 nexus_ops.claim_phase5d_live_notification(integer),nexus_ops.phase5d_complete_orchestration(text,bigint,bigint),
 nexus_ops.phase5d_due_crm(integer),nexus_ops.phase5d_monitor_live_sla(integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION nexus_ops.phase5d_orchestration_input(text,bigint),nexus_ops.phase5d_complete_orchestration(text,bigint,bigint),
 nexus_ops.phase5d_due_crm(integer),nexus_ops.phase5d_monitor_live_sla(integer),
 nexus_ops.claim_phase5d_live_notification(integer) TO :"nexus_ops_app_role";

COMMIT;
