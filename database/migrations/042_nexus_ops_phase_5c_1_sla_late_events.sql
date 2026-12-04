\set ON_ERROR_STOP on

BEGIN;

-- Keep missed milestones observable even if completion happens between scans.
-- Evaluate the ending cycle before reopen replaces its deadline snapshot.
CREATE OR REPLACE FUNCTION nexus_ops.evaluate_support_sla(p_ticket_id bigint, p_as_of timestamptz DEFAULT clock_timestamp())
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
  FOR deadline IN SELECT * FROM (VALUES
    ('first_response',ticket.first_response_due_at,coalesce(ticket.first_responded_at,ticket.resolved_at,ticket.closed_at)),
    ('resolution',ticket.resolution_due_at,ticket.resolved_at)) AS d(milestone,due,done)
  LOOP
    IF deadline.done IS NOT NULL THEN
      IF deadline.done <= deadline.due OR p_as_of < deadline.done THEN CONTINUE; END IF;
      event_severity := 'breach';
    ELSIF ticket.ticket_status IN ('resolved','closed') OR p_as_of < deadline.due - make_interval(mins=>ticket.warning_minutes) THEN
      CONTINUE;
    ELSE
      event_severity := CASE WHEN p_as_of >= deadline.due THEN 'breach' ELSE 'warning' END;
    END IF;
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

CREATE OR REPLACE FUNCTION nexus_ops.transition_support_ticket(p_ticket_id bigint, p_action text, p_request_key text)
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
  IF p_action='reopen' THEN
    PERFORM evaluate_support_sla(p_ticket_id,stamp);
    SELECT * INTO STRICT policy FROM support_sla_policies p WHERE p.priority=ticket.support_priority AND p.enabled;
  END IF;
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
  IF p_action IN ('acknowledge','resolve','close') THEN PERFORM evaluate_support_sla(p_ticket_id,stamp); END IF;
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

COMMIT;
