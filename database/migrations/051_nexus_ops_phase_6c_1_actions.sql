\set ON_ERROR_STOP on
\getenv nexus_ops_app_role NEXUS_OPS_DB_ROLE
\if :{?nexus_ops_app_role}
\else
\quit 3
\endif
BEGIN;

DO $$
BEGIN
  IF NOT EXISTS (SELECT FROM pg_catalog.pg_roles WHERE rolname='nexus_dashboard_action') THEN
    CREATE ROLE nexus_dashboard_action NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOINHERIT NOREPLICATION NOBYPASSRLS;
  ELSIF EXISTS (
    SELECT FROM pg_catalog.pg_roles WHERE rolname='nexus_dashboard_action'
      AND (rolsuper OR rolcreatedb OR rolcreaterole OR rolinherit OR rolreplication OR rolbypassrls)
  ) THEN
    RAISE EXCEPTION 'The existing dashboard action role has elevated attributes';
  END IF;
END;
$$;
ALTER ROLE nexus_dashboard_action SET statement_timeout = '5s';
ALTER ROLE nexus_dashboard_action SET lock_timeout = '3s';
ALTER ROLE nexus_dashboard_action SET search_path = pg_catalog;
CREATE SCHEMA nexus_action;
REVOKE ALL ON SCHEMA nexus_action FROM PUBLIC;

CREATE TABLE nexus_action.scope (
  resource text NOT NULL CHECK (resource IN ('approval','human_review','ticket','crm','routing','notification')),
  record_id bigint NOT NULL CHECK (record_id > 0),
  expires_at timestamptz NOT NULL,
  PRIMARY KEY (resource, record_id)
);
CREATE TABLE nexus_action.audit (
  event_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  request_key uuid NOT NULL UNIQUE,
  actor text NOT NULL DEFAULT 'local-operator' CHECK (actor='local-operator'),
  resource text NOT NULL,
  record_id bigint NOT NULL,
  action text NOT NULL,
  version text NOT NULL,
  note text NOT NULL,
  outcome text NOT NULL,
  occurred_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
CREATE INDEX dashboard_audit_record ON nexus_action.audit(resource,record_id,event_id DESC);
CREATE TRIGGER dashboard_audit_immutable BEFORE UPDATE OR DELETE OR TRUNCATE ON nexus_action.audit
FOR EACH STATEMENT EXECUTE FUNCTION nexus_ops.prevent_sales_audit_mutation();

CREATE TABLE nexus_action.recovery (
  request_id bigint PRIMARY KEY REFERENCES nexus_action.audit(event_id),
  resource text NOT NULL CHECK (resource IN ('crm','routing','notification')),
  record_id bigint NOT NULL,
  version text NOT NULL,
  status text NOT NULL CHECK (status IN ('queued','held','running','completed','failed')),
  worker text,
  started_at timestamptz,
  finished_at timestamptz,
  UNIQUE (resource,record_id,version)
);

CREATE FUNCTION nexus_action.capabilities(p_resource text,p_id bigint) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE
  item record;
  stamp timestamptz;
  choices text[] := '{}';
  reason text := 'ineligible';
BEGIN
  IF NOT EXISTS (SELECT FROM nexus_action.scope s WHERE s.resource=p_resource AND s.record_id=p_id AND s.expires_at>clock_timestamp()) THEN
    RETURN jsonb_build_object('actions',choices,'reason','unauthorized');
  END IF;
  CASE p_resource
    WHEN 'approval' THEN
      SELECT a.*, EXISTS (SELECT FROM nexus_ops.business_notification_recipient_policy p
        WHERE p.enabled AND p.recipient_user_id=ANY(a.authorized_user_ids) AND p.recipient_chat_id=a.expected_chat_id) AS permitted
      INTO item FROM nexus_ops.approval_requests a WHERE a.approval_id=p_id;
      IF FOUND THEN
        stamp := item.updated_at;
        IF NOT item.permitted OR item.entity_type NOT IN ('invoice','sales_lead','finance_request','operations_task','human_review') THEN
          reason := 'unauthorized';
        ELSIF item.state <> 'pending' THEN reason := 'terminal';
        ELSIF item.expires_at <= clock_timestamp() THEN reason := 'expired';
        ELSE choices := ARRAY['approve','reject','review']; END IF;
      END IF;
    WHEN 'human_review' THEN
      SELECT * INTO item FROM nexus_ops.human_review_queue h WHERE h.review_id=p_id;
      IF FOUND THEN
        stamp := item.updated_at;
        choices := CASE item.review_status WHEN 'pending' THEN ARRAY['acknowledge_review']
          WHEN 'in_progress' THEN ARRAY['resolve_review'] ELSE '{}' END;
      END IF;
    WHEN 'ticket' THEN
      SELECT * INTO item FROM nexus_ops.support_tickets t WHERE t.support_ticket_id=p_id AND t.sla_policy_id IS NOT NULL;
      IF FOUND THEN
        stamp := item.updated_at;
        choices := CASE item.ticket_status WHEN 'open' THEN ARRAY['start','resolve']
          WHEN 'in_progress' THEN ARRAY['resolve'] WHEN 'resolved' THEN ARRAY['close','reopen']
          WHEN 'closed' THEN ARRAY['reopen'] ELSE '{}' END;
        IF item.ticket_status IN ('open','in_progress') AND item.first_responded_at IS NULL THEN
          choices := array_append(choices,'acknowledge');
        END IF;
      END IF;
    WHEN 'crm' THEN
      SELECT q.*,p.crm_floor INTO item FROM nexus_ops.sales_crm_sync_queue q
      CROSS JOIN nexus_ops.phase5d_orchestration_policy p WHERE q.crm_sync_id=p_id;
      IF FOUND THEN
        stamp := item.updated_at;
        IF p_id>item.crm_floor AND item.entity_type='support_ticket' AND item.sync_status='retryable_failure'
           AND item.attempt_count<10 AND item.lease_owner IS NULL AND item.lease_expires_at IS NULL
           AND EXISTS(SELECT FROM nexus_ops.phase5d_crm_targets t WHERE t.kind='support' AND t.subject_id=item.entity_id
                      AND t.revision>t.finished_revision)
           AND item.crm_sync_id=(SELECT min(q.crm_sync_id) FROM nexus_ops.sales_crm_sync_queue q
              WHERE q.entity_type='support_ticket' AND q.entity_id=item.entity_id AND q.sync_status<>'succeeded') THEN
          choices := ARRAY['request_retry'];
        END IF;
      END IF;
    WHEN 'routing' THEN
      SELECT r.*,nexus_ops.phase5d_email_lane(r.incoming_email_id) AS lane INTO item
      FROM nexus_ops.business_routing_attempts r WHERE r.routing_attempt_id=p_id;
      IF FOUND THEN
        stamp := item.last_updated_at;
        IF item.category='operations' AND item.routing_status='retryable_failure' AND item.attempt_number<3
           AND item.lane IN ('synthetic','live') AND item.action_record_id IS NULL AND item.approval_id IS NULL THEN
          choices := ARRAY['request_retry'];
        END IF;
      END IF;
    WHEN 'notification' THEN
      SELECT n.*, EXISTS (SELECT FROM nexus_ops.business_notification_recipient_policy p WHERE p.enabled
        AND n.recipient_user_id=p.recipient_user_id AND n.recipient_chat_id=p.recipient_chat_id) AS permitted
      INTO item FROM nexus_ops.notification_outbox n WHERE n.notification_id=p_id;
      IF FOUND THEN
        stamp := item.updated_at;
        IF item.permitted AND item.status='pending' AND item.attempt_count BETWEEN 1 AND 19
           AND item.last_error IS NOT NULL AND item.lease_until IS NULL AND item.provider_message_id IS NULL
           AND item.sent_at IS NULL AND nexus_ops.phase5d_email_lane(nexus_ops.phase5d_notification_email(item.event_id,item.payload))='live' THEN
          choices := ARRAY['request_retry'];
        END IF;
      END IF;
    ELSE NULL;
  END CASE;
  IF choices=ARRAY['request_retry'] AND EXISTS(
    SELECT FROM nexus_action.recovery r WHERE r.resource=p_resource AND r.record_id=p_id
      AND r.version=md5(extract(epoch FROM stamp)::text)) THEN
    choices := '{}'; reason := 'already_requested';
  END IF;
  RETURN jsonb_build_object('actions',choices,'version',md5(extract(epoch FROM stamp)::text),
                            'reason',CASE WHEN cardinality(choices)>0 THEN 'available' ELSE reason END);
END;
$$;

CREATE FUNCTION nexus_action.submit(p_resource text,p_id bigint,p_action text,p_version text,p_key uuid,p_note text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE
  previous nexus_action.audit%ROWTYPE;
  allowed jsonb;
  result text;
  v_state text;
  event bigint;
BEGIN
  IF p_resource NOT IN ('approval','human_review','ticket','crm','routing','notification') OR p_resource IS NULL
     OR p_id IS NULL OR p_id<1 OR p_action IS NULL OR p_action !~ '^[a-z_]{1,30}$'
     OR p_version IS NULL OR p_version !~ '^[a-f0-9]{32}$' OR p_key IS NULL
     OR p_note IS NULL OR length(p_note)>500 OR p_note ~ '[[:cntrl:]]' THEN
    RETURN jsonb_build_object('outcome','invalid');
  END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(p_key::text,661));
  SELECT * INTO previous FROM nexus_action.audit a WHERE a.request_key=p_key;
  IF FOUND THEN
    IF (previous.resource,previous.record_id,previous.action,previous.version,previous.note)
       IS DISTINCT FROM (p_resource,p_id,p_action,p_version,p_note) THEN
      RETURN jsonb_build_object('outcome','idempotency_conflict');
    END IF;
    RETURN jsonb_build_object('outcome',previous.outcome,'event_id',previous.event_id,'replayed',true);
  END IF;

  -- Lock the same approval row as the Telegram resolver before checking its state.
  -- Every decision and its audit are committed in the same transaction.
  PERFORM 1 FROM nexus_action.scope
    WHERE resource=p_resource AND record_id=p_id AND expires_at>clock_timestamp() FOR SHARE;
  IF FOUND THEN
    CASE p_resource
      WHEN 'approval' THEN PERFORM 1 FROM nexus_ops.approval_requests WHERE approval_id=p_id FOR UPDATE;
      WHEN 'human_review' THEN PERFORM 1 FROM nexus_ops.human_review_queue WHERE review_id=p_id FOR UPDATE;
      WHEN 'ticket' THEN PERFORM 1 FROM nexus_ops.support_tickets WHERE support_ticket_id=p_id FOR UPDATE;
      WHEN 'crm' THEN PERFORM 1 FROM nexus_ops.sales_crm_sync_queue WHERE crm_sync_id=p_id FOR UPDATE;
      WHEN 'routing' THEN PERFORM 1 FROM nexus_ops.business_routing_attempts WHERE routing_attempt_id=p_id FOR UPDATE;
      WHEN 'notification' THEN PERFORM 1 FROM nexus_ops.notification_outbox WHERE notification_id=p_id FOR UPDATE;
    END CASE;
  END IF;
  allowed := nexus_action.capabilities(p_resource,p_id);
  IF allowed->>'reason' IN ('unauthorized','terminal','expired','already_requested') THEN result := allowed->>'reason';
  ELSIF allowed->>'version' IS DISTINCT FROM p_version THEN result := 'stale';
  ELSIF NOT (allowed->'actions' ? p_action) THEN result := 'ineligible';
  ELSIF p_action<>'start' AND length(btrim(p_note))<8 THEN result := 'note_required';
  ELSE
    IF p_resource='approval' THEN
      v_state := CASE p_action WHEN 'approve' THEN 'approved' WHEN 'reject' THEN 'rejected' ELSE 'review' END;
      UPDATE nexus_ops.approval_requests SET state=v_state, responded_at=clock_timestamp(),
        responded_by_user_id=NULL,response_source='dashboard',decision_reason=p_note,updated_at=clock_timestamp() WHERE approval_id=p_id;
      PERFORM nexus_ops.apply_business_approval_decision(p_id,v_state);
      INSERT INTO nexus_ops.approval_events(approval_id,event_type,replay_key,response_source,metadata)
        VALUES(p_id,v_state,'dashboard:'||p_key,'dashboard',jsonb_build_object('reason_present',true,'business_record_applied',true));
      UPDATE nexus_ops.notification_outbox SET payload=payload||jsonb_build_object('resolved_status',v_state,'resolved_at',clock_timestamp()),
        updated_at=clock_timestamp() WHERE approval_id=p_id;
      result := 'completed';
    ELSIF p_resource='human_review' THEN
      UPDATE nexus_ops.human_review_queue SET review_status=CASE p_action WHEN 'acknowledge_review' THEN 'in_progress' ELSE 'resolved' END,
        updated_at=clock_timestamp() WHERE review_id=p_id;
      result := 'completed';
    ELSIF p_resource='ticket' THEN
      PERFORM nexus_ops.transition_support_ticket(p_id,p_action,'dashboard:'||p_key);
      result := 'completed';
    ELSE result := CASE p_resource WHEN 'notification' THEN 'held' ELSE 'queued' END;
    END IF;
  END IF;
  INSERT INTO nexus_action.audit(request_key,resource,record_id,action,version,note,outcome)
    VALUES(p_key,p_resource,p_id,p_action,p_version,p_note,result) RETURNING event_id INTO event;
  IF result IN ('queued','held') THEN
    INSERT INTO nexus_action.recovery(request_id,resource,record_id,version,status) VALUES(event,p_resource,p_id,p_version,result);
  END IF;
  RETURN jsonb_build_object('outcome',result,'event_id',event,'replayed',false);
END;
$$;

REVOKE ALL ON FUNCTION nexus_action.capabilities(text,bigint),nexus_action.submit(text,bigint,text,text,uuid,text) FROM PUBLIC;
GRANT USAGE ON SCHEMA nexus_action TO nexus_dashboard_action;
GRANT EXECUTE ON FUNCTION nexus_action.capabilities(text,bigint),nexus_action.submit(text,bigint,text,text,uuid,text) TO nexus_dashboard_action;
COMMIT;
