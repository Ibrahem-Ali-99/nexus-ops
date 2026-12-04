\set ON_ERROR_STOP on
\getenv nexus_ops_app_role NEXUS_OPS_DB_ROLE
\if :{?nexus_ops_app_role}
\else
\quit 3
\endif

BEGIN;

CREATE INDEX support_notification_ticket ON nexus_ops.notification_outbox ((payload->>'support_ticket_id'))
  WHERE notification_type IN ('support_critical','support_sla_warning','support_sla_breach');

CREATE FUNCTION nexus_ops.enqueue_support_event_notification(p_support_event_id bigint)
RETURNS TABLE (outcome text, outbox_id bigint)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = nexus_ops, pg_catalog AS $$
DECLARE
  event support_events%ROWTYPE;
  ticket support_tickets%ROWTYPE;
  recipient business_notification_recipient_policy%ROWTYPE;
  message_type text;
  message_summary text;
  milestone_label text;
  generated record;
  synthetic boolean;
BEGIN
  SELECT * INTO STRICT event FROM support_events e WHERE e.support_event_id = p_support_event_id;
  IF event.support_ticket_id IS NULL THEN RETURN; END IF;
  SELECT * INTO STRICT ticket FROM support_tickets t WHERE t.support_ticket_id = event.support_ticket_id FOR UPDATE;

  IF event.event_kind IN ('resolve','close') THEN
    UPDATE notification_outbox n
       SET status='dead', last_error='SUPPORT_TICKET_RESOLVED_OR_CLOSED', updated_at=clock_timestamp()
     WHERE n.payload->>'support_ticket_id'=ticket.support_ticket_id::text
       AND n.notification_type IN ('support_critical','support_sla_warning','support_sla_breach')
       AND n.status IN ('pending','failed')
       AND ticket.ticket_status IN ('resolved','closed')
       AND event.details->>'cycle'=ticket.sla_cycle::text;
    RETURN;
  END IF;

  IF ticket.ticket_status NOT IN ('open','in_progress') THEN RETURN; END IF;
  IF event.event_kind='new_issue' AND ticket.support_priority='critical' AND ticket.sla_cycle=1 THEN
    message_type := 'support_critical';
    message_summary := 'A critical support ticket requires review.';
  ELSIF event.event_kind IN ('sla_warning','sla_breach') AND event.details->>'cycle'=ticket.sla_cycle::text THEN
    milestone_label := CASE event.details->>'milestone' WHEN 'first_response' THEN 'First response' WHEN 'resolution' THEN 'Resolution' END;
    IF milestone_label IS NULL THEN RETURN; END IF;
    message_type := 'support_' || event.event_kind;
    message_summary := milestone_label || CASE event.event_kind WHEN 'sla_warning' THEN ' deadline approaching.' ELSE ' deadline breached.' END;
  ELSE
    RETURN;
  END IF;

  SELECT * INTO recipient FROM business_notification_recipient_policy p WHERE p.policy_name='default_private_chat' AND p.enabled;
  IF NOT FOUND THEN RETURN QUERY SELECT 'recipient_policy_unavailable'::text,NULL::bigint; RETURN; END IF;
  synthetic := normalize_sales_contact_email(ticket.requester_email) LIKE '%.test';

  SELECT * INTO STRICT generated FROM enqueue_notification(
    'support-event:' || p_support_event_id, NULL, message_type, recipient.recipient_user_id, recipient.recipient_chat_id,
    jsonb_build_object('business_record',jsonb_build_object('entity_type','support_ticket','entity_id',ticket.support_ticket_id),
      'category','support','priority',ticket.support_priority,'summary',message_summary,
      'required_action','Review the internal support ticket.','approval_required',false,
      'support_ticket_id',ticket.support_ticket_id,'sla_cycle',ticket.sla_cycle,
      'milestone',event.details->>'milestone','due_at',event.details->'due_at'),
    'support:telegram:' || event.replay_key);
  IF synthetic AND generated.enqueue_status='enqueued' THEN
    UPDATE notification_outbox n SET status='dead',last_error='SUPPORT_SYNTHETIC_DELIVERY_SUPPRESSED',updated_at=clock_timestamp()
    WHERE n.notification_id=generated.notification_id AND n.status='pending';
  END IF;
  RETURN QUERY SELECT generated.enqueue_status,generated.notification_id;
END;
$$;

CREATE FUNCTION nexus_ops.route_support_event_notification()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = nexus_ops, pg_catalog AS $$
BEGIN
  PERFORM enqueue_support_event_notification(NEW.support_event_id);
  RETURN NEW;
END;
$$;

CREATE TRIGGER support_events_enqueue_notification AFTER INSERT ON nexus_ops.support_events
  FOR EACH ROW WHEN (NEW.event_kind IN ('new_issue','resolve','close','sla_warning','sla_breach'))
  EXECUTE FUNCTION nexus_ops.route_support_event_notification();

CREATE FUNCTION nexus_ops.monitor_support_sla(
  p_limit integer, p_ticket_id bigint DEFAULT NULL, p_as_of timestamptz DEFAULT clock_timestamp()
)
RETURNS TABLE (ticket_id bigint, new_event_count integer)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = nexus_ops, pg_catalog AS $$
DECLARE
  candidate_id bigint;
BEGIN
  IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 OR p_as_of IS NULL OR NOT isfinite(p_as_of)
     OR p_ticket_id <= 0 THEN
    RAISE EXCEPTION 'INVALID_SUPPORT_SLA_MONITOR_INPUT';
  END IF;
  FOR candidate_id IN
    SELECT t.support_ticket_id FROM support_tickets t
    WHERE t.sla_policy_id IS NOT NULL AND t.ticket_status IN ('open','in_progress')
      AND (p_ticket_id IS NULL OR t.support_ticket_id=p_ticket_id)
      AND EXISTS (
        SELECT FROM (VALUES ('first_response',t.first_response_due_at,t.first_responded_at),
                            ('resolution',t.resolution_due_at,t.resolved_at)) d(milestone,due,done)
        WHERE d.done IS NULL AND p_as_of >= d.due - make_interval(mins=>t.warning_minutes)
          AND NOT EXISTS (SELECT FROM support_events e WHERE e.replay_key =
            'support:sla:' || t.support_ticket_id || ':' || t.sla_cycle || ':' || d.milestone || ':' ||
              CASE WHEN p_as_of >= d.due THEN 'breach' ELSE 'warning' END)
          AND NOT EXISTS (SELECT FROM support_events e WHERE p_as_of < d.due AND e.replay_key =
            'support:sla:' || t.support_ticket_id || ':' || t.sla_cycle || ':' || d.milestone || ':breach')
      )
    ORDER BY least(t.first_response_due_at,t.resolution_due_at),t.support_ticket_id
    FOR UPDATE OF t SKIP LOCKED LIMIT p_limit
  LOOP
    RETURN QUERY SELECT candidate_id,count(*)::integer FROM evaluate_support_sla(candidate_id,p_as_of);
  END LOOP;
END;
$$;

REVOKE ALL ON FUNCTION nexus_ops.enqueue_support_event_notification(bigint),
  nexus_ops.route_support_event_notification(),nexus_ops.monitor_support_sla(integer,bigint,timestamptz) FROM PUBLIC, :"nexus_ops_app_role";
GRANT EXECUTE ON FUNCTION nexus_ops.monitor_support_sla(integer,bigint,timestamptz) TO :"nexus_ops_app_role";

COMMIT;
