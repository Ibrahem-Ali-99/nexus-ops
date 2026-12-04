\set ON_ERROR_STOP on
\getenv nexus_ops_app_role NEXUS_OPS_DB_ROLE
\if :{?nexus_ops_app_role}
\else
\quit 3
\endif

BEGIN;

ALTER TABLE nexus_ops.sales_crm_sync_queue
  DROP CONSTRAINT sales_crm_sync_queue_entity_type_check,
  DROP CONSTRAINT sales_crm_sync_queue_operation_check,
  ADD CONSTRAINT sales_crm_sync_queue_entity_type_check
    CHECK (entity_type IN ('contact','organization','inquiry','sales_lead','follow_up_task','support_ticket')),
  ADD CONSTRAINT sales_crm_sync_queue_operation_check
    CHECK (operation IN ('upsert_contact','upsert_organization','upsert_inquiry','upsert_lead','upsert_follow_up_task','upsert_support_case'));

ALTER TABLE nexus_ops.sales_crm_entity_mappings
  DROP CONSTRAINT sales_crm_entity_mappings_local_entity_type_check,
  DROP CONSTRAINT sales_crm_entity_mappings_crm_entity_type_check,
  ADD CONSTRAINT sales_crm_entity_mappings_local_entity_type_check
    CHECK (local_entity_type IN ('contact','organization','inquiry','sales_lead','follow_up_task','support_ticket')),
  ADD CONSTRAINT sales_crm_entity_mappings_crm_entity_type_check
    CHECK (crm_entity_type IN ('Account','Contact','Lead','Task','Case'));

CREATE INDEX support_case_queue_by_ticket ON nexus_ops.sales_crm_sync_queue(entity_id, crm_sync_id)
  WHERE entity_type='support_ticket';
CREATE INDEX support_case_handoffs_by_ticket ON nexus_ops.support_handoffs((payload->>'ticket_id'), support_event_id DESC)
  WHERE channel='crm_case';

-- Keep the compatibility entry point for legacy callers. It can only claim sales work.
CREATE OR REPLACE FUNCTION nexus_ops.claim_sales_crm_sync_batch(
  p_worker_id TEXT,
  p_limit INTEGER DEFAULT 20,
  p_lease_seconds INTEGER DEFAULT 120
)
RETURNS TABLE (
  crm_sync_id BIGINT,
  entity_type TEXT,
  entity_id BIGINT,
  operation TEXT,
  payload JSONB,
  idempotency_key TEXT,
  correlation_id TEXT,
  attempt_count INTEGER,
  lease_expires_at TIMESTAMPTZ
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = nexus_ops, pg_catalog
AS $$
BEGIN
  IF nullif(btrim(p_worker_id), '') IS NULL OR p_limit < 1 OR p_limit > 100 OR p_lease_seconds < 10 OR p_lease_seconds > 900 THEN
    RAISE EXCEPTION 'INVALID_CRM_SYNC_CLAIM_ARGUMENTS';
  END IF;

  UPDATE nexus_ops.sales_crm_sync_queue AS q
     SET sync_status = CASE WHEN q.attempt_count >= 10 THEN 'review' ELSE 'retryable_failure' END,
         failure_class = CASE WHEN q.attempt_count >= 10 THEN 'human_review' ELSE 'timeout_uncertain' END,
         last_error = coalesce(q.last_error, 'CRM_SYNC_LEASE_EXPIRED'),
         lease_owner = NULL,
         lease_expires_at = NULL,
         next_attempt_at = CASE WHEN q.attempt_count >= 10 THEN NULL ELSE CURRENT_TIMESTAMP END,
         updated_at = CURRENT_TIMESTAMP
   WHERE q.entity_type <> 'support_ticket' AND q.sync_status = 'in_progress'
     AND q.lease_expires_at IS NOT NULL
     AND q.lease_expires_at < CURRENT_TIMESTAMP;

  RETURN QUERY
  WITH candidates AS (
    SELECT q.crm_sync_id
      FROM nexus_ops.sales_crm_sync_queue AS q
     WHERE q.entity_type <> 'support_ticket' AND q.sync_status IN ('pending', 'retryable_failure')
       AND (q.next_attempt_at IS NULL OR q.next_attempt_at <= CURRENT_TIMESTAMP)
     ORDER BY q.created_at, q.crm_sync_id
     FOR UPDATE SKIP LOCKED
     LIMIT p_limit
  ), claimed AS (
    UPDATE nexus_ops.sales_crm_sync_queue AS q
       SET sync_status = 'in_progress',
           attempt_count = q.attempt_count + 1,
           lease_owner = p_worker_id,
           lease_expires_at = CURRENT_TIMESTAMP + make_interval(secs => p_lease_seconds),
           last_attempt_at = CURRENT_TIMESTAMP,
           updated_at = CURRENT_TIMESTAMP
      FROM candidates AS c
     WHERE q.crm_sync_id = c.crm_sync_id
     RETURNING q.*
  )
  SELECT c.crm_sync_id, c.entity_type, c.entity_id, c.operation, c.payload,
         c.idempotency_key, c.correlation_id, c.attempt_count, c.lease_expires_at
    FROM claimed AS c;
END;
$$;

CREATE FUNCTION nexus_ops.claim_support_case_sync(p_ticket_id bigint,p_worker_id text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = nexus_ops, pg_catalog AS $$
DECLARE
  ticket support_tickets%ROWTYPE;
  item sales_crm_sync_queue%ROWTYPE;
  mapping sales_crm_entity_mappings%ROWTYPE;
  revision bigint;
  correlation text;
  desired jsonb;
  fingerprint text;
  account_id text;
  contact_id text;
BEGIN
  IF p_ticket_id IS NULL OR p_ticket_id <= 0 OR nullif(btrim(p_worker_id),'') IS NULL OR length(p_worker_id) > 150 THEN
    RAISE EXCEPTION 'INVALID_SUPPORT_CASE_CLAIM';
  END IF;
  SELECT * INTO ticket FROM support_tickets t WHERE t.support_ticket_id=p_ticket_id AND t.sla_policy_id IS NOT NULL FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('result','no_ticket'); END IF;

  SELECT h.support_event_id INTO revision FROM support_handoffs h
   WHERE h.channel='crm_case' AND h.state='held' AND h.payload->>'ticket_id'=p_ticket_id::text
   ORDER BY h.support_event_id DESC LIMIT 1;
  IF revision IS NULL THEN RETURN jsonb_build_object('result','no_handoff'); END IF;
  SELECT m.crm_entity_id INTO account_id FROM sales_crm_entity_mappings m
    WHERE m.local_entity_type='organization' AND m.local_entity_id=ticket.organization_id
      AND m.crm_entity_type='Account' AND m.sync_state='active';
  SELECT m.crm_entity_id INTO contact_id FROM sales_crm_entity_mappings m
    WHERE m.local_entity_type='contact' AND m.local_entity_id=ticket.contact_id
      AND m.crm_entity_type='Contact' AND m.sync_state='active';

  correlation := 'nexus-ops:support-ticket:' || p_ticket_id;
  desired := jsonb_strip_nulls(jsonb_build_object(
    'cNexusSupportKey',correlation,
    'status',CASE ticket.ticket_status WHEN 'open' THEN 'New' WHEN 'in_progress' THEN 'Assigned' ELSE 'Closed' END,
    'priority',CASE ticket.support_priority WHEN 'critical' THEN 'Urgent' WHEN 'high' THEN 'High' WHEN 'low' THEN 'Low' ELSE 'Normal' END,
    'cNexusSupportState',ticket.ticket_status,
    'cNexusFirstResponseDueAt',to_char(ticket.first_response_due_at AT TIME ZONE 'UTC','YYYY-MM-DD HH24:MI:SS'),
    'cNexusResolutionDueAt',to_char(ticket.resolution_due_at AT TIME ZONE 'UTC','YYYY-MM-DD HH24:MI:SS'),
    'accountId',account_id,'contactId',contact_id));
  fingerprint := md5(desired::text);
  INSERT INTO sales_crm_sync_queue(entity_type,entity_id,operation,payload,idempotency_key,correlation_id,source_fingerprint)
  VALUES ('support_ticket',p_ticket_id,'upsert_support_case',
    jsonb_build_object('revision',revision,'desired',desired,'owned_fields',jsonb_build_object('last_applied',desired)),
    'support:case:' || p_ticket_id || ':' || revision || ':' || fingerprint,correlation,fingerprint)
  ON CONFLICT (idempotency_key) DO NOTHING;

  SELECT * INTO item FROM sales_crm_sync_queue q
   WHERE q.entity_type='support_ticket' AND q.entity_id=p_ticket_id AND q.sync_status<>'succeeded'
   ORDER BY q.crm_sync_id LIMIT 1 FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('result','no_claim'); END IF;

  IF item.sync_status='in_progress' AND item.lease_expires_at <= clock_timestamp() THEN
    PERFORM record_sales_crm_sync_outcome(item.crm_sync_id,item.lease_owner,'uncertain',NULL,'Case',NULL,
      item.correlation_id,'timeout_uncertain','Case lease expired before a durable result was recorded.');
    SELECT * INTO STRICT item FROM sales_crm_sync_queue q WHERE q.crm_sync_id=item.crm_sync_id;
  END IF;
  IF item.sync_status NOT IN ('pending','retryable_failure') OR item.next_attempt_at > clock_timestamp() THEN
    RETURN jsonb_build_object('result',CASE WHEN item.sync_status='review' THEN 'review' ELSE 'no_claim' END,
      'crm_sync_id',item.crm_sync_id,'failure_class',item.failure_class,'next_attempt_at',item.next_attempt_at);
  END IF;

  UPDATE sales_crm_sync_queue q SET sync_status='in_progress',attempt_count=q.attempt_count+1,
    lease_owner=p_worker_id,lease_expires_at=clock_timestamp()+interval '120 seconds',
    last_attempt_at=clock_timestamp(),updated_at=clock_timestamp()
  WHERE q.crm_sync_id=item.crm_sync_id;
  SELECT * INTO mapping FROM sales_crm_entity_mappings m
    WHERE m.local_entity_type='support_ticket' AND m.local_entity_id=p_ticket_id AND m.crm_entity_type='Case';

  RETURN jsonb_build_object('result','claimed','ticket_id',p_ticket_id,'crm_sync_id',item.crm_sync_id,
    'desired',item.payload->'desired','correlation',item.correlation_id,'remote_id',mapping.crm_entity_id,
    'last_applied',mapping.field_ownership->'last_applied','worker',p_worker_id,
    'create_uncertain',sales_crm_claim_has_uncertain_attempt(item.crm_sync_id,p_worker_id));
END;
$$;

CREATE FUNCTION nexus_ops.finish_support_case_sync(
  p_queue_id bigint,p_worker_id text,p_outcome text,p_http_status integer,p_case_id text,
  p_failure_class text,p_latency_ms integer,p_execution_id text,p_action text
)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = nexus_ops, pg_catalog AS $$
DECLARE
  item sales_crm_sync_queue%ROWTYPE;
  outcome record;
BEGIN
  SELECT * INTO STRICT item FROM sales_crm_sync_queue q
   WHERE q.crm_sync_id=p_queue_id AND q.entity_type='support_ticket' FOR UPDATE;
  IF item.sync_status<>'in_progress' OR item.lease_owner IS DISTINCT FROM p_worker_id
     OR item.lease_expires_at <= clock_timestamp() THEN
    RAISE EXCEPTION 'SUPPORT_CASE_LEASE_CONFLICT';
  END IF;
  IF p_case_id IS NOT NULL AND p_case_id !~ '^[A-Za-z0-9_-]{1,100}$' THEN RAISE EXCEPTION 'INVALID_SUPPORT_CASE_ID'; END IF;
  SELECT * INTO STRICT outcome FROM record_sales_crm_sync_outcome(
    p_queue_id,p_worker_id,p_outcome,p_http_status,'Case',p_case_id,item.correlation_id,p_failure_class,
    p_failure_class,p_latency_ms,item.source_fingerprint,
    jsonb_build_object('execution_id',left(p_execution_id,60),'action',left(p_action,60),'revision',item.payload->'revision'));
  RETURN to_jsonb(outcome) || jsonb_build_object('case_id',p_case_id,'result',outcome.sync_status,'action',p_action);
END;
$$;

REVOKE ALL ON FUNCTION nexus_ops.claim_support_case_sync(bigint,text),
  nexus_ops.finish_support_case_sync(bigint,text,text,integer,text,text,integer,text,text) FROM PUBLIC, :"nexus_ops_app_role";
GRANT EXECUTE ON FUNCTION nexus_ops.claim_support_case_sync(bigint,text),
  nexus_ops.finish_support_case_sync(bigint,text,text,integer,text,text,integer,text,text) TO :"nexus_ops_app_role";

COMMIT;
