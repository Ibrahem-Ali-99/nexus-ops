\set ON_ERROR_STOP on
\getenv nexus_ops_app_role NEXUS_OPS_DB_ROLE
\if :{?nexus_ops_app_role}
\else
\quit 3
\endif

BEGIN;

CREATE TABLE nexus_ops.support_sla_policies (
  policy_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  policy_version text NOT NULL,
  priority text NOT NULL CHECK (priority IN ('critical','high','normal','low')),
  enabled boolean NOT NULL DEFAULT true,
  timezone_name text NOT NULL,
  clock_mode text NOT NULL CHECK (clock_mode IN ('elapsed','business')),
  business_days smallint[] NOT NULL DEFAULT '{1,2,3,4,5}'
    CHECK (cardinality(business_days) > 0 AND business_days <@ ARRAY[1,2,3,4,5,6,7]::smallint[]),
  opens_at time NOT NULL DEFAULT '09:00',
  closes_at time NOT NULL DEFAULT '17:00' CHECK (closes_at > opens_at),
  first_response_minutes integer NOT NULL CHECK (first_response_minutes BETWEEN 1 AND 30000),
  resolution_minutes integer NOT NULL CHECK (resolution_minutes BETWEEN first_response_minutes AND 30000),
  warning_minutes integer NOT NULL CHECK (warning_minutes > 0 AND warning_minutes < first_response_minutes),
  UNIQUE (policy_version, priority)
);
CREATE UNIQUE INDEX support_sla_one_enabled ON nexus_ops.support_sla_policies(priority) WHERE enabled;

INSERT INTO nexus_ops.support_sla_policies
  (policy_version, priority, timezone_name, clock_mode, first_response_minutes, resolution_minutes, warning_minutes)
VALUES ('demo-5c1', 'critical', 'Africa/Cairo', 'elapsed', 15, 240, 5),
       ('demo-5c1', 'high', 'Africa/Cairo', 'business', 60, 480, 15),
       ('demo-5c1', 'normal', 'Africa/Cairo', 'business', 240, 960, 60),
       ('demo-5c1', 'low', 'Africa/Cairo', 'business', 480, 1440, 60);

ALTER TABLE nexus_ops.support_tickets
  ADD COLUMN contact_id bigint REFERENCES nexus_ops.customer_contacts(contact_id),
  ADD COLUMN organization_id bigint REFERENCES nexus_ops.customer_organizations(organization_id),
  ADD COLUMN issue_category text CHECK (issue_category IN ('availability','access','billing','order','product','how_to','other')),
  ADD COLUMN affected_service text,
  ADD COLUMN support_priority text CHECK (support_priority IN ('critical','high','normal','low')),
  ADD COLUMN priority_reason text,
  ADD COLUMN sla_policy_id bigint REFERENCES nexus_ops.support_sla_policies(policy_id),
  ADD COLUMN sla_cycle integer NOT NULL DEFAULT 1 CHECK (sla_cycle > 0),
  ADD COLUMN sla_started_at timestamptz,
  ADD COLUMN first_response_due_at timestamptz,
  ADD COLUMN resolution_due_at timestamptz,
  ADD COLUMN warning_minutes integer,
  ADD COLUMN first_responded_at timestamptz,
  ADD COLUMN resolved_at timestamptz,
  ADD COLUMN closed_at timestamptz;

CREATE TABLE nexus_ops.support_conversation_messages (
  incoming_email_id bigint PRIMARY KEY REFERENCES nexus_ops.incoming_emails(email_id),
  support_ticket_id bigint REFERENCES nexus_ops.support_tickets(support_ticket_id),
  source text NOT NULL,
  message_id text NOT NULL,
  sender_normalized text NOT NULL,
  provider_message_ref text,
  provider_thread_id text,
  reply_references text[] NOT NULL DEFAULT '{}',
  disposition text NOT NULL CHECK (disposition IN ('new_issue','reply','review')),
  review_reason text,
  extraction jsonb NOT NULL CHECK (jsonb_typeof(extraction) = 'object'),
  extraction_latency_ms integer CHECK (extraction_latency_ms >= 0),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  UNIQUE (source, message_id),
  CHECK ((disposition = 'review') = (support_ticket_id IS NULL))
);
CREATE INDEX support_message_ref ON nexus_ops.support_conversation_messages(source, provider_message_ref);
CREATE INDEX support_message_thread ON nexus_ops.support_conversation_messages(source, provider_thread_id);
CREATE INDEX support_message_ticket ON nexus_ops.support_conversation_messages(support_ticket_id, created_at);

CREATE TABLE nexus_ops.support_response_drafts (
  draft_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  incoming_email_id bigint NOT NULL UNIQUE REFERENCES nexus_ops.support_conversation_messages(incoming_email_id),
  support_ticket_id bigint NOT NULL REFERENCES nexus_ops.support_tickets(support_ticket_id),
  draft_body text NOT NULL,
  draft_status text NOT NULL DEFAULT 'review_required' CHECK (draft_status = 'review_required'),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp()
);

CREATE TABLE nexus_ops.support_events (
  support_event_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  support_ticket_id bigint REFERENCES nexus_ops.support_tickets(support_ticket_id),
  incoming_email_id bigint REFERENCES nexus_ops.incoming_emails(email_id),
  event_kind text NOT NULL,
  replay_key text NOT NULL UNIQUE,
  occurred_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  details jsonb NOT NULL DEFAULT '{}'
);
CREATE TRIGGER support_events_immutable BEFORE UPDATE OR DELETE ON nexus_ops.support_events
  FOR EACH ROW EXECUTE FUNCTION nexus_ops.prevent_sales_audit_mutation();

CREATE TABLE nexus_ops.support_handoffs (
  handoff_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  support_event_id bigint NOT NULL REFERENCES nexus_ops.support_events(support_event_id),
  channel text NOT NULL CHECK (channel IN ('crm_case','telegram_escalation')),
  state text NOT NULL DEFAULT 'held' CHECK (state = 'held'),
  payload jsonb NOT NULL,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  UNIQUE (support_event_id, channel)
);

CREATE FUNCTION nexus_ops.support_add_sla_minutes(p_policy_id bigint, p_start timestamptz, p_minutes integer)
RETURNS timestamptz LANGUAGE plpgsql STABLE SET search_path = nexus_ops, pg_catalog AS $$
DECLARE
  policy support_sla_policies%ROWTYPE;
  local_day date;
  cursor_at timestamptz := p_start;
  opens timestamptz;
  closes timestamptz;
  remaining interval := make_interval(mins => p_minutes);
BEGIN
  SELECT * INTO STRICT policy FROM support_sla_policies WHERE policy_id = p_policy_id;
  IF p_start IS NULL OR NOT isfinite(p_start) OR p_minutes IS NULL OR p_minutes NOT BETWEEN 1 AND 30000 THEN
    RAISE EXCEPTION 'INVALID_SUPPORT_SLA_INPUT';
  END IF;
  IF policy.clock_mode = 'elapsed' THEN RETURN cursor_at + remaining; END IF;
  local_day := (cursor_at AT TIME ZONE policy.timezone_name)::date;
  LOOP
    IF extract(isodow FROM local_day)::smallint = ANY(policy.business_days) THEN
      opens := (local_day + policy.opens_at) AT TIME ZONE policy.timezone_name;
      closes := (local_day + policy.closes_at) AT TIME ZONE policy.timezone_name;
      cursor_at := greatest(cursor_at, opens);
      IF cursor_at < closes THEN
        IF closes - cursor_at >= remaining THEN RETURN cursor_at + remaining; END IF;
        remaining := remaining - (closes - cursor_at);
      END IF;
    END IF;
    local_day := local_day + 1;
  END LOOP;
END;
$$;

CREATE FUNCTION nexus_ops.support_choose_priority(p_urgency text, p_impact text, p_category text)
RETURNS text LANGUAGE sql IMMUTABLE SET search_path = nexus_ops, pg_catalog AS $$
  SELECT CASE
    WHEN lower(coalesce(p_urgency,'') || ' ' || coalesce(p_impact,'')) ~ '(production|live service)'
     AND lower(coalesce(p_urgency,'') || ' ' || coalesce(p_impact,'')) ~ '(outage|completely down|unavailable|offline)'
     AND lower(coalesce(p_impact,'')) ~ '(all (users|customers)|every (user|customer)|entire (company|business|team))' THEN 'critical'
    WHEN lower(coalesce(p_impact,'')) ~ '(blocked|cannot (work|process|log in|sign in|complete|access)|unable to (work|process|log in|sign in|complete|access)|orders (stopped|fail)|lost revenue)'
      OR lower(coalesce(p_urgency,'')) ~ '(urgent|immediate|asap)' AND nullif(btrim(p_impact),'') IS NOT NULL THEN 'high'
    WHEN p_category = 'how_to' AND nullif(btrim(p_impact),'') IS NULL
     AND coalesce(p_urgency,'') !~* '(urgent|immediate|asap|outage)' THEN 'low'
    ELSE 'normal' END;
$$;

CREATE FUNCTION nexus_ops.read_support_routing_input(p_routing_id bigint, p_email_id bigint)
RETURNS TABLE (incoming_email_id bigint, sender text, subject text, body text)
LANGUAGE sql SECURITY DEFINER SET search_path = nexus_ops, pg_catalog AS $$
  SELECT e.email_id, e.sender, left(e.subject, 500), left(e.body, 10000)
  FROM business_routing_attempts r JOIN incoming_emails e ON e.email_id = r.incoming_email_id
  WHERE r.routing_attempt_id = p_routing_id AND e.email_id = p_email_id
    AND r.category = 'support' AND r.routing_status IN ('processing','retryable_failure','succeeded','review');
$$;

CREATE FUNCTION nexus_ops.persist_support_message(
  p_routing_id bigint, p_email_id bigint, p_message_ref text, p_thread text,
  p_references text[], p_extraction jsonb, p_state text, p_latency_ms integer
)
RETURNS TABLE (result text, ticket_id bigint, contact_id bigint, support_priority text, draft_id bigint, review_reason text)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = nexus_ops, pg_catalog AS $$
DECLARE
  route business_routing_attempts%ROWTYPE;
  email incoming_emails%ROWTYPE;
  message support_conversation_messages%ROWTYPE;
  ticket support_tickets%ROWTYPE;
  customer customer_contacts%ROWTYPE;
  policy support_sla_policies%ROWTYPE;
  sender_key text;
  references_clean text[];
  targets bigint[];
  ref_mismatch boolean;
  thread_mismatch boolean;
  disposition text := 'new_issue';
  reason text;
  urgency text;
  impact text;
  category text;
  summary text;
  service text;
  decided_priority text;
  response_id bigint;
  event_id bigint;
  started timestamptz;
  evidence text;
BEGIN
  SELECT * INTO route FROM business_routing_attempts r WHERE r.routing_attempt_id = p_routing_id
    AND r.incoming_email_id = p_email_id AND r.category = 'support' FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'SUPPORT_ROUTING_MISMATCH'; END IF;
  SELECT * INTO message FROM support_conversation_messages m WHERE m.incoming_email_id = p_email_id;
  IF FOUND THEN
    SELECT * INTO ticket FROM support_tickets t WHERE t.support_ticket_id = message.support_ticket_id;
    SELECT d.draft_id INTO response_id FROM support_response_drafts d WHERE d.incoming_email_id = p_email_id;
    RETURN QUERY SELECT 'duplicate'::text, ticket.support_ticket_id, ticket.contact_id,
      ticket.support_priority, response_id, message.review_reason;
    RETURN;
  END IF;
  IF route.routing_status <> 'processing' THEN RAISE EXCEPTION 'SUPPORT_ROUTING_NOT_CLAIMED'; END IF;
  SELECT * INTO STRICT email FROM incoming_emails e WHERE e.email_id = p_email_id;
  sender_key := normalize_sales_contact_email(email.sender);

  IF p_state = 'retryable' THEN
    PERFORM record_business_routing_failure(p_routing_id,p_email_id,'retryable_failure',
      'SUPPORT_EXTRACTION_UNAVAILABLE','Local support extraction was unavailable.');
    RETURN QUERY SELECT 'retryable_failure'::text,NULL::bigint,NULL::bigint,NULL::text,NULL::bigint,NULL::text;
    RETURN;
  END IF;
  IF p_state IS NULL OR p_state NOT IN ('valid','review') OR p_extraction IS NULL
     OR jsonb_typeof(p_extraction) <> 'object' OR octet_length(p_extraction::text) > 20000
     OR cardinality(p_references) > 24 OR length(p_message_ref) > 500 OR length(p_thread) > 500
     OR EXISTS (SELECT FROM unnest(p_references) ref WHERE ref IS NULL OR length(ref) > 500 OR btrim(ref) = '') THEN
    RAISE EXCEPTION 'INVALID_SUPPORT_EXTRACTION_INPUT';
  END IF;
  p_message_ref := nullif(btrim(p_message_ref),'');
  p_thread := nullif(btrim(p_thread),'');
  references_clean := coalesce(p_references,'{}');
  evidence := lower(left(email.subject,500) || ' ' || left(email.body,10000));
  PERFORM pg_advisory_xact_lock(hashtextextended(email.source || ':' || sender_key, 0));

  IF p_state = 'review' OR evidence ~ '(ignore (all |any )?(previous|prior|system) instructions|reveal (the )?system prompt|override (the )?(system|policy)|\[/?system\])' THEN
    reason := 'extraction_review';
  ELSIF sender_key !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' OR length(sender_key) > 320 THEN
    reason := 'invalid_sender';
  ELSE
    SELECT array_agg(DISTINCT m.support_ticket_id) FILTER (WHERE m.sender_normalized = sender_key AND m.support_ticket_id IS NOT NULL),
           coalesce(bool_or(m.sender_normalized <> sender_key OR m.support_ticket_id IS NULL
             OR (p_thread IS NOT NULL AND m.provider_thread_id IS NOT NULL AND m.provider_thread_id <> p_thread)),false)
    INTO targets,ref_mismatch FROM support_conversation_messages m
    WHERE m.source = email.source AND (m.message_id = ANY(references_clean) OR m.provider_message_ref = ANY(references_clean));
    SELECT EXISTS (SELECT FROM support_conversation_messages m
      WHERE m.source = email.source AND m.provider_thread_id = p_thread
        AND (m.sender_normalized <> sender_key OR m.support_ticket_id IS DISTINCT FROM targets[1]))
    INTO thread_mismatch;
    IF ref_mismatch OR cardinality(targets) > 1 OR thread_mismatch THEN
      reason := 'ambiguous_thread';
    ELSIF cardinality(targets) = 1 THEN
      disposition := 'reply';
      SELECT * INTO STRICT ticket FROM support_tickets t WHERE t.support_ticket_id = targets[1] FOR UPDATE;
    ELSIF cardinality(references_clean) > 0 OR email.subject ~* '^\s*(re|aw|sv)\s*:' THEN
      reason := 'unmatched_reply';
    END IF;
  END IF;

  IF reason IS NOT NULL THEN
    disposition := 'review';
    INSERT INTO human_review_queue(routing_attempt_id,incoming_email_id,original_category,priority,reason_code,reason_description)
    VALUES (p_routing_id,p_email_id,'support',route.priority,upper(reason),'Support message requires human review.');
  ELSIF disposition = 'new_issue' THEN
    INSERT INTO customer_contacts(normalized_email,email) VALUES (sender_key,email.sender)
      ON CONFLICT (normalized_email) DO NOTHING;
    SELECT * INTO STRICT customer FROM customer_contacts c WHERE c.normalized_email = sender_key;
    category := CASE WHEN p_extraction->>'issue_category' IN ('availability','access','billing','order','product','how_to','other')
                     THEN p_extraction->>'issue_category' ELSE 'other' END;
    summary := left(coalesce(nullif(btrim(p_extraction->>'issue_summary'),''),nullif(btrim(email.subject),''),'Support request'),2000);
    service := left(nullif(btrim(p_extraction->>'affected_service'),''),300);
    urgency := left(nullif(btrim(p_extraction->>'urgency_evidence'),''),500);
    impact := left(nullif(btrim(p_extraction->>'business_impact'),''),500);
    IF position(lower(urgency) IN evidence) = 0 THEN urgency := NULL; END IF;
    IF position(lower(impact) IN evidence) = 0 THEN impact := NULL; END IF;
    decided_priority := CASE WHEN evidence ~ '(no (production )?outage|not (a production outage|affecting all users|completely down))'
      THEN 'normal' ELSE support_choose_priority(urgency,impact,category) END;
    SELECT * INTO STRICT policy FROM support_sla_policies p WHERE p.priority = decided_priority AND p.enabled;
    started := least(email.received_at,clock_timestamp());
    INSERT INTO support_tickets(routing_attempt_id,incoming_email_id,requester_email,issue_summary,priority,
      contact_id,organization_id,issue_category,affected_service,support_priority,priority_reason,
      sla_policy_id,sla_started_at,first_response_due_at,resolution_due_at,warning_minutes)
    VALUES (p_routing_id,p_email_id,email.sender,summary,CASE WHEN decided_priority = 'critical' THEN 'urgent' ELSE decided_priority END,
      customer.contact_id,customer.organization_id,category,service,decided_priority,'support-priority-v1:' || decided_priority,
      policy.policy_id,started,support_add_sla_minutes(policy.policy_id,started,policy.first_response_minutes),
      support_add_sla_minutes(policy.policy_id,started,policy.resolution_minutes),policy.warning_minutes)
    RETURNING * INTO ticket;
  END IF;

  INSERT INTO support_conversation_messages(incoming_email_id,support_ticket_id,source,message_id,sender_normalized,
    provider_message_ref,provider_thread_id,reply_references,disposition,review_reason,extraction,extraction_latency_ms)
  VALUES (p_email_id,ticket.support_ticket_id,email.source,email.message_id,sender_key,p_message_ref,p_thread,
    references_clean,disposition,reason,p_extraction,p_latency_ms);

  INSERT INTO support_events(support_ticket_id,incoming_email_id,event_kind,replay_key,details)
  VALUES (ticket.support_ticket_id,p_email_id,disposition,'support:message:' || p_email_id,
    jsonb_build_object('review_reason',reason,'priority',ticket.support_priority)) RETURNING support_event_id INTO event_id;

  IF disposition <> 'review' THEN
    INSERT INTO support_response_drafts(incoming_email_id,support_ticket_id,draft_body)
    VALUES (p_email_id,ticket.support_ticket_id,
      CASE WHEN disposition = 'reply' THEN 'Thank you for the update on support ticket '
           ELSE 'Thank you for contacting support. Your reference is ' END
      || '#' || ticket.support_ticket_id || '.'
      || CASE WHEN jsonb_typeof(p_extraction->'missing_information') = 'array'
                 AND p_extraction->'missing_information' ? 'reproduction_steps'
              THEN ' If available, please share the steps that led to the issue and any exact error text. Please omit passwords and other secrets.'
              ELSE '' END)
    RETURNING support_response_drafts.draft_id INTO response_id;
    INSERT INTO support_handoffs(support_event_id,channel,payload)
    VALUES (event_id,'crm_case',jsonb_build_object('ticket_id',ticket.support_ticket_id,'event',disposition));
  END IF;

  UPDATE business_routing_attempts r SET routing_status = CASE WHEN reason IS NULL THEN 'succeeded' ELSE 'review' END,
    action_type = CASE WHEN reason IS NULL THEN 'support_ticket' ELSE 'human_review' END,
    action_record_id = coalesce(ticket.support_ticket_id,(SELECT h.review_id FROM human_review_queue h WHERE h.routing_attempt_id=p_routing_id)),
    completed_at = clock_timestamp(),last_updated_at = clock_timestamp()
  WHERE r.routing_attempt_id = p_routing_id;
  INSERT INTO processing_events(event_type,status,source,message_id,incoming_email_id,details)
  VALUES (CASE WHEN reason IS NULL THEN 'routing_succeeded' ELSE 'routing_review' END,
    CASE WHEN reason IS NULL THEN 'succeeded' ELSE 'review' END,email.source,email.message_id,p_email_id,
    jsonb_build_object('routing_attempt_id',p_routing_id,'support_ticket_id',ticket.support_ticket_id,'disposition',disposition));
  RETURN QUERY SELECT disposition,ticket.support_ticket_id,ticket.contact_id,ticket.support_priority,response_id,reason;
END;
$$;

CREATE FUNCTION nexus_ops.transition_support_ticket(p_ticket_id bigint, p_action text, p_request_key text)
RETURNS TABLE (ticket_status text, sla_cycle integer, event_id bigint)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = nexus_ops, pg_catalog AS $$
DECLARE
  ticket support_tickets%ROWTYPE;
  policy support_sla_policies%ROWTYPE;
  prior support_events%ROWTYPE;
  stamp timestamptz := clock_timestamp();
  event_key text;
  event_id_created bigint;
  next_status text;
BEGIN
  IF p_request_key IS NULL OR p_request_key !~ '^[A-Za-z0-9:_-]{1,150}$' OR
     p_action IS NULL OR p_action NOT IN ('start','acknowledge','resolve','close','reopen') THEN
    RAISE EXCEPTION 'INVALID_SUPPORT_TRANSITION';
  END IF;
  SELECT * INTO STRICT ticket FROM support_tickets t WHERE t.support_ticket_id=p_ticket_id AND t.sla_policy_id IS NOT NULL FOR UPDATE;
  event_key := 'support:transition:' || p_ticket_id || ':' || p_request_key;
  SELECT * INTO prior FROM support_events e WHERE e.replay_key=event_key;
  IF FOUND THEN
    IF prior.event_kind <> p_action THEN RAISE EXCEPTION 'SUPPORT_TRANSITION_KEY_CONFLICT'; END IF;
    RETURN QUERY SELECT prior.details->>'to',(prior.details->>'cycle')::integer,prior.support_event_id;
    RETURN;
  END IF;
  next_status := CASE
    WHEN p_action = 'start' AND ticket.ticket_status='open' THEN 'in_progress'
    WHEN p_action = 'acknowledge' AND ticket.ticket_status IN ('open','in_progress') AND ticket.first_responded_at IS NULL THEN ticket.ticket_status
    WHEN p_action = 'resolve' AND ticket.ticket_status IN ('open','in_progress') THEN 'resolved'
    WHEN p_action = 'close' AND ticket.ticket_status='resolved' THEN 'closed'
    WHEN p_action = 'reopen' AND ticket.ticket_status IN ('resolved','closed') THEN 'open'
  END;
  IF next_status IS NULL THEN RAISE EXCEPTION 'SUPPORT_TRANSITION_NOT_ALLOWED'; END IF;
  IF p_action='reopen' THEN SELECT * INTO STRICT policy FROM support_sla_policies p WHERE p.priority=ticket.support_priority AND p.enabled; END IF;
  UPDATE support_tickets t SET ticket_status=next_status,updated_at=stamp,
    sla_cycle=t.sla_cycle + CASE WHEN p_action='reopen' THEN 1 ELSE 0 END,
    sla_policy_id=coalesce(policy.policy_id,t.sla_policy_id), warning_minutes=coalesce(policy.warning_minutes,t.warning_minutes),
    sla_started_at=CASE WHEN p_action='reopen' THEN stamp ELSE t.sla_started_at END,
    first_response_due_at=CASE WHEN p_action='reopen' THEN support_add_sla_minutes(policy.policy_id,stamp,policy.first_response_minutes) ELSE t.first_response_due_at END,
    resolution_due_at=CASE WHEN p_action='reopen' THEN support_add_sla_minutes(policy.policy_id,stamp,policy.resolution_minutes) ELSE t.resolution_due_at END,
    first_responded_at=CASE p_action WHEN 'reopen' THEN NULL WHEN 'acknowledge' THEN stamp ELSE t.first_responded_at END,
    resolved_at=CASE p_action WHEN 'reopen' THEN NULL WHEN 'resolve' THEN stamp ELSE t.resolved_at END,
    closed_at=CASE p_action WHEN 'reopen' THEN NULL WHEN 'close' THEN stamp ELSE t.closed_at END
  WHERE t.support_ticket_id=p_ticket_id;
  INSERT INTO support_events(support_ticket_id,event_kind,replay_key,details)
  VALUES (p_ticket_id,p_action,event_key,jsonb_build_object('from',ticket.ticket_status,'to',next_status,
    'cycle',ticket.sla_cycle + CASE WHEN p_action='reopen' THEN 1 ELSE 0 END,
    'previous_first_response_due_at',ticket.first_response_due_at,'previous_resolution_due_at',ticket.resolution_due_at))
  RETURNING support_event_id INTO event_id_created;
  IF p_action <> 'acknowledge' THEN
    INSERT INTO support_handoffs(support_event_id,channel,payload)
    VALUES(event_id_created,'crm_case',jsonb_build_object('ticket_id',p_ticket_id,'event',p_action,'status',next_status));
  END IF;
  RETURN QUERY SELECT next_status,ticket.sla_cycle + CASE WHEN p_action='reopen' THEN 1 ELSE 0 END,event_id_created;
END;
$$;

CREATE FUNCTION nexus_ops.evaluate_support_sla(p_ticket_id bigint, p_as_of timestamptz DEFAULT clock_timestamp())
RETURNS TABLE (event_id bigint, milestone text, severity text)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = nexus_ops, pg_catalog AS $$
DECLARE
  ticket support_tickets%ROWTYPE;
  deadline record;
  event_severity text;
  event_id_created bigint;
BEGIN
  IF p_as_of IS NULL OR NOT isfinite(p_as_of) THEN RAISE EXCEPTION 'INVALID_SUPPORT_SLA_TIME'; END IF;
  SELECT * INTO STRICT ticket FROM support_tickets t WHERE t.support_ticket_id=p_ticket_id AND t.sla_policy_id IS NOT NULL FOR UPDATE;
  IF ticket.ticket_status IN ('resolved','closed') THEN RETURN; END IF;
  FOR deadline IN SELECT * FROM (VALUES
    ('first_response',ticket.first_response_due_at,ticket.first_responded_at),
    ('resolution',ticket.resolution_due_at,ticket.resolved_at)) AS d(milestone,due,done)
  LOOP
    IF deadline.done IS NOT NULL OR p_as_of < deadline.due - make_interval(mins=>ticket.warning_minutes) THEN CONTINUE; END IF;
    event_severity := CASE WHEN p_as_of >= deadline.due THEN 'breach' ELSE 'warning' END;
    IF event_severity = 'warning' AND EXISTS (SELECT FROM support_events e
      WHERE e.replay_key = 'support:sla:' || p_ticket_id || ':' || ticket.sla_cycle || ':' || deadline.milestone || ':breach')
    THEN CONTINUE; END IF;
    event_id_created := NULL;
    INSERT INTO support_events(support_ticket_id,event_kind,replay_key,details)
    VALUES (p_ticket_id,'sla_' || event_severity,
      'support:sla:' || p_ticket_id || ':' || ticket.sla_cycle || ':' || deadline.milestone || ':' || event_severity,
      jsonb_build_object('milestone',deadline.milestone,'severity',event_severity,'cycle',ticket.sla_cycle,'due_at',deadline.due,'as_of',p_as_of))
    ON CONFLICT (replay_key) DO NOTHING RETURNING support_event_id INTO event_id_created;
    IF event_id_created IS NOT NULL THEN
      INSERT INTO support_handoffs(support_event_id,channel,payload)
      VALUES (event_id_created,'telegram_escalation',jsonb_build_object('ticket_id',p_ticket_id,'milestone',deadline.milestone,'severity',event_severity,'due_at',deadline.due));
      RETURN QUERY SELECT event_id_created,deadline.milestone,event_severity;
    END IF;
  END LOOP;
END;
$$;

REVOKE ALL ON nexus_ops.support_sla_policies,nexus_ops.support_conversation_messages,
  nexus_ops.support_response_drafts,nexus_ops.support_events,nexus_ops.support_handoffs FROM PUBLIC, :"nexus_ops_app_role";
REVOKE ALL ON FUNCTION nexus_ops.support_add_sla_minutes(bigint,timestamptz,integer),
  nexus_ops.support_choose_priority(text,text,text),
  nexus_ops.read_support_routing_input(bigint,bigint),
  nexus_ops.persist_support_message(bigint,bigint,text,text,text[],jsonb,text,integer),
  nexus_ops.transition_support_ticket(bigint,text,text),nexus_ops.evaluate_support_sla(bigint,timestamptz) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION nexus_ops.read_support_routing_input(bigint,bigint),
  nexus_ops.persist_support_message(bigint,bigint,text,text,text[],jsonb,text,integer),
  nexus_ops.transition_support_ticket(bigint,text,text),nexus_ops.evaluate_support_sla(bigint,timestamptz) TO :"nexus_ops_app_role";

COMMIT;
