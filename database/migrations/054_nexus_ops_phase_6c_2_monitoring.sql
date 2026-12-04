\set ON_ERROR_STOP on
\getenv nexus_ops_app_role NEXUS_OPS_DB_ROLE
\if :{?nexus_ops_app_role}
\else
\quit 3
\endif
BEGIN;

CREATE VIEW nexus_reporting.monitor_outcomes WITH (security_barrier=true) AS
SELECT metric,origin,occurred_at,status FROM nexus_reporting.facts
WHERE metric IN ('email','invoices','sales','support_priority','crm','notifications')
UNION ALL
SELECT 'routing',o.origin,coalesce(r.completed_at,r.last_updated_at),
       CASE WHEN r.routing_status='succeeded' AND (r.approval_required OR r.approval_id IS NOT NULL
                    OR EXISTS(SELECT FROM nexus_ops.human_review_queue h WHERE h.routing_attempt_id=r.routing_attempt_id)) THEN 'human_review'
            WHEN r.routing_status='succeeded' THEN 'automated'
            WHEN r.routing_status='review' THEN 'human_review'
            ELSE r.routing_status END
FROM nexus_ops.business_routing_attempts r JOIN nexus_reporting.email_origin o ON o.email_id=r.incoming_email_id
UNION ALL
SELECT 'duplicate_prevention',d.origin,a.occurred_at,'document'
FROM nexus_ops.invoice_audit_events a JOIN nexus_reporting.monitor_documents d USING(document_id)
WHERE a.event_type='duplicate_prevented'
UNION ALL
SELECT 'duplicate_prevention',o.origin,p.created_at,
       CASE WHEN p.event_type LIKE 'routing_%' THEN 'routing' WHEN p.event_type LIKE 'classification_%' THEN 'classification' ELSE 'intake' END
FROM nexus_ops.processing_events p JOIN nexus_reporting.email_origin o ON o.email_id=p.incoming_email_id WHERE p.status='duplicate';

CREATE VIEW nexus_reporting.monitor_sla WITH (security_barrier=true) AS
WITH cycles AS (
  SELECT t.support_ticket_id,t.sla_cycle AS cycle,t.first_response_due_at,t.resolution_due_at,
         t.first_responded_at,t.resolved_at,t.closed_at AS cycle_end
  FROM nexus_ops.support_tickets t WHERE t.sla_policy_id IS NOT NULL
  UNION ALL
  SELECT e.support_ticket_id,(e.details->>'cycle')::integer-1,
         CASE WHEN pg_input_is_valid(e.details->>'previous_first_response_due_at','timestamptz')
           THEN (e.details->>'previous_first_response_due_at')::timestamptz END,
         CASE WHEN pg_input_is_valid(e.details->>'previous_resolution_due_at','timestamptz')
           THEN (e.details->>'previous_resolution_due_at')::timestamptz END,
         prior.first_response,prior.resolution,e.occurred_at
  FROM nexus_ops.support_events e
  LEFT JOIN LATERAL (
    SELECT min(x.occurred_at) FILTER (WHERE x.event_kind='acknowledge') AS first_response,
           min(x.occurred_at) FILTER (WHERE x.event_kind='resolve') AS resolution
    FROM nexus_ops.support_events x WHERE x.support_ticket_id=e.support_ticket_id
     AND x.details->>'cycle'=((e.details->>'cycle')::integer-1)::text AND x.occurred_at<=e.occurred_at
  ) prior ON true
  WHERE e.event_kind='reopen' AND e.details->>'cycle' ~ '^[1-9][0-9]{0,7}$'
)
SELECT c.support_ticket_id,c.cycle,m.milestone,m.deadline AS occurred_at,o.origin,
       CASE WHEN m.completed_at<=m.deadline THEN 'met'
            WHEN m.completed_at>m.deadline OR m.deadline<coalesce(c.cycle_end,CURRENT_TIMESTAMP) THEN 'missed'
            WHEN c.cycle_end IS NOT NULL THEN 'closed_before_due' ELSE 'pending' END AS status
FROM cycles c JOIN nexus_ops.support_tickets t USING(support_ticket_id)
JOIN nexus_reporting.email_origin o ON o.email_id=t.incoming_email_id
CROSS JOIN LATERAL (VALUES ('first_response',c.first_response_due_at,c.first_responded_at),
                          ('resolution',c.resolution_due_at,c.resolved_at)) m(milestone,deadline,completed_at)
WHERE m.deadline IS NOT NULL;

CREATE VIEW nexus_reporting.monitor_queue WITH (security_barrier=true) AS
SELECT 'crm'::text AS queue,q.crm_sync_id AS record_id,f.origin,q.created_at AS occurred_at,q.attempt_count,
       q.lease_expires_at<CURRENT_TIMESTAMP AS expired_lease,
       q.attempt_count>=10 AND q.sync_status<>'succeeded' AS exhausted,
       CASE WHEN q.crm_sync_id<=p.crm_floor THEN 'held_historical'
            WHEN f.origin='synthetic' THEN 'isolated_synthetic'
            WHEN f.origin<>'live' THEN 'unattributed'
            WHEN q.attempt_count>=10 THEN 'exhausted'
            WHEN q.sync_status='review' THEN 'review'
            WHEN NOT p.live_enabled THEN 'held_gate'
            WHEN q.lease_owner IS NOT NULL AND q.lease_expires_at IS NULL THEN 'blocked'
            WHEN q.lease_expires_at>=CURRENT_TIMESTAMP THEN 'leased'
            WHEN q.next_attempt_at>CURRENT_TIMESTAMP THEN 'deferred'
            WHEN NOT EXISTS (SELECT FROM nexus_ops.phase5d_crm_targets t WHERE t.lane='live' AND t.revision>t.finished_revision
                AND (t.kind='support' AND q.entity_type='support_ticket' AND q.entity_id=t.subject_id
                  OR t.kind='sales' AND EXISTS (SELECT FROM nexus_ops.phase5d_sales_members m
                          WHERE m.inquiry_id=t.subject_id AND m.queue_key=q.idempotency_key))) THEN 'blocked'
            ELSE 'candidate' END AS eligibility
FROM nexus_ops.sales_crm_sync_queue q JOIN nexus_reporting.facts f ON f.metric='crm' AND f.record_id=q.crm_sync_id
CROSS JOIN nexus_ops.phase5d_orchestration_policy p WHERE q.sync_status<>'succeeded'
UNION ALL
SELECT 'notification',n.notification_id,f.origin,n.created_at,n.attempt_count,n.lease_until<CURRENT_TIMESTAMP,
       n.attempt_count>=20 AND n.status<>'sent',
       CASE WHEN n.status<>'sent' AND n.attempt_count>=20 THEN 'exhausted'
            WHEN f.origin='synthetic' THEN 'isolated_synthetic'
            WHEN f.origin='historical' THEN 'held_historical'
            WHEN n.status IN ('dead','failed') THEN 'terminal'
            ELSE nexus_reporting.delivery_eligibility(n.notification_id) END
FROM nexus_ops.notification_outbox n JOIN nexus_reporting.facts f ON f.metric='notifications' AND f.record_id=n.notification_id
WHERE n.status<>'sent'
UNION ALL
SELECT 'routing',b.routing_attempt_id,o.origin,b.claimed_at,b.attempt_number,
       b.routing_status='processing' AND b.claimed_at<CURRENT_TIMESTAMP-interval '10 minutes',
       b.attempt_number>=3 AND b.routing_status='retryable_failure',
       CASE WHEN o.origin='synthetic' THEN 'isolated_synthetic' WHEN o.origin='historical' THEN 'held_historical'
            WHEN o.origin<>'live' THEN 'unattributed'
            WHEN b.attempt_number>=3 AND b.routing_status='retryable_failure' THEN 'exhausted'
            WHEN NOT p.live_enabled THEN 'held_gate'
            WHEN b.routing_status='processing' AND b.claimed_at>=CURRENT_TIMESTAMP-interval '10 minutes' THEN 'leased'
            WHEN b.category='operations' AND b.action_record_id IS NULL AND b.approval_id IS NULL THEN 'candidate'
            ELSE 'review' END
FROM nexus_ops.business_routing_attempts b JOIN nexus_reporting.email_origin o ON o.email_id=b.incoming_email_id
CROSS JOIN nexus_ops.phase5d_orchestration_policy p
WHERE b.routing_status IN ('processing','retryable_failure','review');

CREATE SCHEMA nexus_monitor;
REVOKE ALL ON SCHEMA nexus_monitor FROM PUBLIC;

CREATE TABLE nexus_monitor.thresholds (
  signal text PRIMARY KEY CHECK(signal IN ('routing_failures','crm_backlog','notification_backlog','overdue_processing',
                 'n8n_health','ollama_health','espocrm_health')),
  threshold integer NOT NULL CHECK(threshold BETWEEN 1 AND 100000),
  window_minutes integer NOT NULL CHECK(window_minutes BETWEEN 1 AND 1440),
  consecutive integer NOT NULL CHECK(consecutive BETWEEN 2 AND 10),
  minimum_spacing_seconds integer NOT NULL CHECK(minimum_spacing_seconds BETWEEN 1 AND 3600),
  enabled boolean NOT NULL DEFAULT true,
  CHECK (minimum_spacing_seconds < window_minutes*60)
);
INSERT INTO nexus_monitor.thresholds VALUES
 ('routing_failures',3,15,2,60,true), ('crm_backlog',10,10,2,60,true),
 ('notification_backlog',5,10,2,60,true), ('overdue_processing',1,15,2,60,true),
 ('n8n_health',1,10,2,60,true), ('ollama_health',1,10,2,60,true), ('espocrm_health',1,10,2,60,true);

CREATE TABLE nexus_monitor.evaluations (
  execution_id integer PRIMARY KEY CHECK(execution_id>0),
  checked_at timestamptz NOT NULL
);
CREATE TABLE nexus_monitor.samples (
  execution_id integer REFERENCES nexus_monitor.evaluations,
  signal text REFERENCES nexus_monitor.thresholds,
  checked_at timestamptz NOT NULL,
  value bigint NOT NULL CHECK (value>=0),
  breached boolean NOT NULL,
  streak integer NOT NULL CHECK(streak>=0),
  PRIMARY KEY(execution_id,signal)
);
CREATE INDEX monitor_samples_latest ON nexus_monitor.samples(signal,checked_at DESC);
CREATE TABLE nexus_monitor.incidents (
  incident_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  signal text NOT NULL REFERENCES nexus_monitor.thresholds,
  opened_at timestamptz NOT NULL,
  opened_execution integer NOT NULL REFERENCES nexus_monitor.evaluations,
  recovered_at timestamptz,
  recovered_execution integer REFERENCES nexus_monitor.evaluations,
  CHECK ((recovered_at IS NULL)=(recovered_execution IS NULL))
);
CREATE UNIQUE INDEX monitor_single_open_incident ON nexus_monitor.incidents(signal) WHERE recovered_at IS NULL;

-- Bounded n8n-only sampler. It records evidence and never claims work or delivers alerts.
CREATE FUNCTION nexus_monitor.evaluate(p_execution integer,p_probe jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE
  stamp timestamptz := clock_timestamp();
  rule nexus_monitor.thresholds%ROWTYPE;
  prior nexus_monitor.samples%ROWTYPE;
  sample bigint;
  is_bad boolean;
  bad_checks integer;
  run_opened integer := 0;
  run_recovered integer := 0;
  change_count integer;
  probe_state text;
BEGIN
  IF p_execution IS NULL OR p_execution<1 OR jsonb_typeof(p_probe) IS DISTINCT FROM 'object'
     OR octet_length(p_probe::text)>256
     OR EXISTS(SELECT FROM jsonb_each_text(p_probe) p WHERE p.key NOT IN ('n8n','ollama','espocrm')
            OR p.value IS NULL OR p.value NOT IN ('healthy','degraded','unavailable')) THEN
    RAISE EXCEPTION 'INVALID_MONITOR_OBSERVATION';
  END IF;
  PERFORM pg_advisory_xact_lock(6722,1);
  stamp := clock_timestamp();
  INSERT INTO nexus_monitor.evaluations VALUES(p_execution,stamp) ON CONFLICT DO NOTHING;
  IF NOT FOUND THEN RETURN '{"outcome":"duplicate"}'; END IF;
  FOR rule IN SELECT * FROM nexus_monitor.thresholds WHERE enabled ORDER BY signal
  LOOP
    SELECT * INTO prior FROM nexus_monitor.samples WHERE signal=rule.signal ORDER BY checked_at DESC LIMIT 1;
    IF prior.checked_at>stamp-make_interval(secs=>rule.minimum_spacing_seconds) THEN CONTINUE; END IF;
    IF rule.signal LIKE '%_health' THEN
      probe_state := p_probe->>split_part(rule.signal,'_',1);
      IF probe_state IS NULL THEN CONTINUE; END IF;
      sample := (probe_state<>'healthy')::integer;
    ELSIF rule.signal IN ('crm_backlog','notification_backlog') THEN
      SELECT count(*) INTO sample FROM nexus_reporting.monitor_queue q
      WHERE q.queue=split_part(rule.signal,'_',1) AND q.eligibility IN ('candidate','eligible')
        AND q.occurred_at<=stamp-make_interval(mins=>rule.window_minutes);
    ELSIF rule.signal='routing_failures' THEN
      SELECT count(*) INTO sample FROM nexus_ops.processing_events e JOIN nexus_reporting.email_origin o
        ON o.email_id=e.incoming_email_id
      WHERE o.origin='live' AND e.event_type='routing_retryable_failure' AND e.created_at>=stamp-make_interval(mins=>rule.window_minutes);
    ELSE
      SELECT count(*) INTO sample FROM nexus_reporting.monitor_queue q WHERE q.queue='routing' AND q.origin='live'
        AND q.expired_lease AND q.occurred_at<=stamp-make_interval(mins=>rule.window_minutes);
    END IF;
    is_bad := sample>=rule.threshold;
    bad_checks := CASE WHEN NOT is_bad THEN 0
      WHEN prior.checked_at>=stamp-make_interval(mins=>rule.window_minutes) THEN prior.streak+1 ELSE 1 END;
    INSERT INTO nexus_monitor.samples VALUES(p_execution,rule.signal,stamp,sample,is_bad,bad_checks);
    IF is_bad AND bad_checks>=rule.consecutive THEN
      INSERT INTO nexus_monitor.incidents(signal,opened_at,opened_execution) VALUES(rule.signal,stamp,p_execution)
        ON CONFLICT (signal) WHERE recovered_at IS NULL DO NOTHING;
      GET DIAGNOSTICS change_count = ROW_COUNT;
      run_opened := run_opened+change_count;
    ELSIF NOT is_bad THEN
      UPDATE nexus_monitor.incidents SET recovered_at=stamp,recovered_execution=p_execution
      WHERE signal=rule.signal AND recovered_at IS NULL;
      GET DIAGNOSTICS change_count = ROW_COUNT;
      run_recovered := run_recovered+change_count;
    END IF;
  END LOOP;
  RETURN jsonb_build_object('outcome','recorded','opened',run_opened,'recovered',run_recovered);
END;
$$;

-- The outbox contract is prepared with stable intent keys. There is no enqueuer or delivery route.
CREATE VIEW nexus_monitor.outbox_intents AS
SELECT 'monitoring-incident:'||i.incident_id AS event_id,'monitoring_'||s.state AS notification_type,
       jsonb_build_object('incident_id',i.incident_id,'signal',i.signal,'state',s.state,'observed_at',s.at) AS payload,
       'monitoring:'||i.incident_id||':'||s.state AS idempotency_key,'disabled'::text AS dispatch_policy
FROM nexus_monitor.incidents i CROSS JOIN LATERAL (VALUES ('opened',i.opened_at),('recovered',i.recovered_at)) s(state,at)
WHERE s.at IS NOT NULL;

CREATE VIEW nexus_reporting.monitor_incidents WITH (security_barrier=true) AS
SELECT i.incident_id,i.signal,i.opened_at,i.opened_execution,i.recovered_at,i.recovered_execution,
       CASE WHEN i.recovered_at IS NULL THEN 'open' ELSE 'recovered' END AS status
FROM nexus_monitor.incidents i;

CREATE VIEW nexus_reporting.monitor_thresholds WITH (security_barrier=true) AS
SELECT t.signal,t.threshold,t.window_minutes,t.consecutive,t.minimum_spacing_seconds,t.enabled,
       s.checked_at,s.value,s.breached,s.streak
FROM nexus_monitor.thresholds t LEFT JOIN LATERAL (
  SELECT checked_at,value,breached,streak FROM nexus_monitor.samples WHERE signal=t.signal ORDER BY checked_at DESC LIMIT 1
) s ON true;

REVOKE ALL ON FUNCTION nexus_monitor.evaluate(integer,jsonb) FROM PUBLIC;
GRANT USAGE ON SCHEMA nexus_monitor TO :"nexus_ops_app_role";
GRANT EXECUTE ON FUNCTION nexus_monitor.evaluate(integer,jsonb) TO :"nexus_ops_app_role";
GRANT SELECT ON nexus_reporting.monitor_outcomes,nexus_reporting.monitor_sla,nexus_reporting.monitor_queue,
                nexus_reporting.monitor_incidents,nexus_reporting.monitor_thresholds TO nexus_dashboard;
COMMIT;
