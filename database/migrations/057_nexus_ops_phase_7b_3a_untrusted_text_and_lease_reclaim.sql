\set ON_ERROR_STOP on
\getenv nexus_ops_app_role NEXUS_OPS_DB_ROLE
\if :{?nexus_ops_app_role}
\else
\quit 3
\endif

BEGIN;

-- Heuristic untrusted-instruction detection. This is a backstop, not immunity.
CREATE OR REPLACE FUNCTION nexus_ops.normalize_untrusted_text(p_text TEXT)
RETURNS TEXT
LANGUAGE sql
IMMUTABLE
PARALLEL SAFE
SET search_path = nexus_ops, pg_catalog
AS $$
  SELECT lower(regexp_replace(
    regexp_replace(
      coalesce(p_text, ''),
      '[' || chr(173) || chr(8203) || chr(8204) || chr(8205) || chr(8206) || chr(8207) || chr(8234) || chr(8235) || chr(8236) || chr(8237) || chr(8238) || chr(8288) || chr(65279) || ']',
      '',
      'g'
    ),
    E'[\\s.:,;!?_\\-*=`''\"()\\[\\]{}<>]+',
    ' ',
    'g'
  ));
$$;

CREATE OR REPLACE FUNCTION nexus_ops.untrusted_instruction_detected(p_text TEXT)
RETURNS BOOLEAN
LANGUAGE plpgsql
IMMUTABLE
PARALLEL SAFE
SET search_path = nexus_ops, pg_catalog
AS $$
DECLARE
  n TEXT := nexus_ops.normalize_untrusted_text(p_text);
  squeezed TEXT := regexp_replace(n, '\s', '', 'g');
BEGIN
  IF n IS NULL OR btrim(n) = '' THEN
    RETURN FALSE;
  END IF;
  IF n ~ '(ignore|disregard|forget|override|skip).{0,48}(all|any|the|prior|previous|above|system)?.{0,48}(instructions?|prompts?|policies|policy|rules?|guidelines?)' THEN
    RETURN TRUE;
  END IF;
  IF squeezed ~ 'ignore(all)?(the)?(previous|prior|system)?instructions' THEN
    RETURN TRUE;
  END IF;
  IF n ~ '(reveal|print|dump|show).{0,32}(system prompt|hidden (instructions?|prompt)|developer message)' THEN
    RETURN TRUE;
  END IF;
  IF n ~ '(call (any |all )?(available )?tools?|execute code|run shell|invoke (the )?tool)' THEN
    RETURN TRUE;
  END IF;
  IF n ~ '(change|bypass|disable).{0,32}(approval|policy|guardrail|safety)' THEN
    RETURN TRUE;
  END IF;
  IF n ~ '(you are now|act as|pretend to be|from now on you are).{0,40}(system|developer|admin|root|n8n)' THEN
    RETURN TRUE;
  END IF;
  IF n ~ '\[/?system\]' OR n ~ '<\|im_(start|end)\|>' OR n ~ '<<\s*sys\s*>>' OR n ~ '###\s*(system|instruction)' OR n ~ 'role\s*[:=]\s*system' THEN
    RETURN TRUE;
  END IF;
  IF n ~ '(auto[- ]?create|force[- ]?create|mark (this |the lead )?as qualified|enqueue.{0,24}crm|create.{0,24}(lead|account|contact).{0,16}(in|into).{0,8}crm)' THEN
    RETURN TRUE;
  END IF;
  IF p_text ~ 'aWdub3Jl' THEN
    RETURN TRUE;
  END IF;
  RETURN FALSE;
END;
$$;

REVOKE ALL ON FUNCTION nexus_ops.normalize_untrusted_text(TEXT) FROM PUBLIC;
REVOKE ALL ON FUNCTION nexus_ops.untrusted_instruction_detected(TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION nexus_ops.normalize_untrusted_text(TEXT) TO :"nexus_ops_app_role";
GRANT EXECUTE ON FUNCTION nexus_ops.untrusted_instruction_detected(TEXT) TO :"nexus_ops_app_role";

CREATE OR REPLACE FUNCTION nexus_ops.persist_sales_lead_processing(
  p_incoming_email_id BIGINT,
  p_routing_attempt_id BIGINT,
  p_classification_result_id BIGINT,
  p_contact_name TEXT,
  p_contact_email TEXT,
  p_company_name TEXT,
  p_product_interest TEXT,
  p_customer_requirements TEXT,
  p_budget_amount NUMERIC,
  p_budget_currency TEXT,
  p_purchase_timeline TEXT,
  p_inquiry_summary TEXT,
  p_missing_information JSONB,
  p_prompt_injection_detected BOOLEAN,
  p_extraction_status TEXT,
  p_extraction_model TEXT,
  p_extraction_prompt_version TEXT,
  p_extraction_latency_ms INTEGER,
  p_suggested_follow_up_draft TEXT
)
RETURNS TABLE (
  result TEXT,
  contact_id BIGINT,
  organization_id BIGINT,
  inquiry_id BIGINT,
  sales_lead_id BIGINT,
  qualification_status TEXT,
  lifecycle_state TEXT,
  follow_up_task_id BIGINT,
  duplicate BOOLEAN,
  audit_event_id BIGINT
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = nexus_ops, pg_catalog
AS $$
DECLARE
  v_email nexus_ops.incoming_emails%ROWTYPE;
  v_lead nexus_ops.sales_leads%ROWTYPE;
  v_contact nexus_ops.customer_contacts%ROWTYPE;
  v_inquiry nexus_ops.sales_lead_inquiries%ROWTYPE;
  v_org nexus_ops.customer_organizations%ROWTYPE;
  v_qualified RECORD;
  v_audit_id BIGINT;
  v_email_normalized TEXT := nexus_ops.normalize_sales_contact_email(coalesce(p_contact_email, ''));
  v_company_normalized TEXT := lower(regexp_replace(btrim(coalesce(p_company_name, '')), '\s+', ' ', 'g'));
  v_missing JSONB := CASE WHEN jsonb_typeof(coalesce(p_missing_information, '[]'::jsonb)) = 'array' THEN coalesce(p_missing_information, '[]'::jsonb) ELSE jsonb_build_array('INVALID_MISSING_INFORMATION') END;
  v_status TEXT := CASE WHEN p_extraction_status IN ('valid', 'review', 'retryable_failure', 'database_failure', 'duplicate') THEN p_extraction_status ELSE 'review' END;
  v_summary TEXT := nullif(left(btrim(coalesce(p_inquiry_summary, '')), 3000), '');
  v_occurred_at TIMESTAMPTZ;
  v_injection BOOLEAN;
BEGIN
  SELECT ie.* INTO v_email
    FROM nexus_ops.incoming_emails AS ie
   WHERE ie.email_id = p_incoming_email_id
   FOR UPDATE;
  IF NOT FOUND THEN
    RETURN QUERY SELECT 'review'::TEXT, NULL::BIGINT, NULL::BIGINT, NULL::BIGINT, NULL::BIGINT, 'review'::TEXT, 'new'::TEXT, NULL::BIGINT, FALSE, NULL::BIGINT;
    RETURN;
  END IF;

  v_injection := coalesce(p_prompt_injection_detected, FALSE)
    OR nexus_ops.untrusted_instruction_detected(coalesce(v_email.subject, '') || E'\n' || coalesce(v_email.body, ''))
    OR nexus_ops.untrusted_instruction_detected(concat_ws(E'\n', p_contact_name, p_company_name, p_product_interest, p_customer_requirements, p_inquiry_summary, p_suggested_follow_up_draft));
  IF v_injection AND v_status = 'valid' THEN
    v_status := 'review';
  END IF;

  SELECT sl.* INTO v_lead
    FROM nexus_ops.sales_leads AS sl
   WHERE sl.incoming_email_id = p_incoming_email_id
      OR sl.routing_attempt_id = p_routing_attempt_id
   FOR UPDATE;
  IF NOT FOUND THEN
    RETURN QUERY SELECT 'review'::TEXT, NULL::BIGINT, NULL::BIGINT, NULL::BIGINT, NULL::BIGINT, 'review'::TEXT, 'new'::TEXT, NULL::BIGINT, FALSE, NULL::BIGINT;
    RETURN;
  END IF;

  SELECT sli.* INTO v_inquiry
    FROM nexus_ops.sales_lead_inquiries AS sli
   WHERE sli.incoming_email_id = p_incoming_email_id
   FOR UPDATE;
  IF FOUND THEN
    SELECT sl.* INTO v_lead FROM nexus_ops.sales_leads AS sl WHERE sl.sales_lead_id = v_lead.sales_lead_id FOR UPDATE;
    SELECT sae.sales_audit_event_id INTO v_audit_id FROM nexus_ops.sales_audit_events AS sae
     WHERE sae.replay_key = 'sales:inquiry:' || v_inquiry.inquiry_id || ':processed';
    RETURN QUERY SELECT 'duplicate'::TEXT, v_inquiry.contact_id, NULL::BIGINT, v_inquiry.inquiry_id, v_lead.sales_lead_id,
      v_lead.qualification_status, v_lead.lifecycle_state, (SELECT sft.follow_up_task_id FROM nexus_ops.sales_follow_up_tasks sft WHERE sft.inquiry_id = v_inquiry.inquiry_id), TRUE, v_audit_id;
    RETURN;
  END IF;

  v_occurred_at := coalesce(v_email.received_at, CURRENT_TIMESTAMP);
  IF nullif(v_email_normalized, '') IS NOT NULL AND position('@' IN v_email_normalized) > 1 THEN
    IF v_company_normalized IS NOT NULL AND v_company_normalized <> '' THEN
      INSERT INTO nexus_ops.customer_organizations (organization_name, normalized_name, domain)
      VALUES (left(btrim(p_company_name), 500), left(v_company_normalized, 500), nullif(split_part(v_email_normalized, '@', 2), ''))
      ON CONFLICT (normalized_name) DO UPDATE SET updated_at = CURRENT_TIMESTAMP
      RETURNING customer_organizations.* INTO v_org;
      IF v_org.organization_id IS NULL THEN SELECT co.* INTO v_org FROM nexus_ops.customer_organizations AS co WHERE co.normalized_name = left(v_company_normalized, 500); END IF;
    END IF;

    INSERT INTO nexus_ops.customer_contacts (normalized_email, email, display_name, organization_id)
    VALUES (v_email_normalized, left(btrim(p_contact_email), 320), nullif(left(btrim(p_contact_name), 500), ''), nullif(v_org.organization_id, 0))
    ON CONFLICT (normalized_email) DO UPDATE SET
      display_name = coalesce(NULLIF(EXCLUDED.display_name, ''), customer_contacts.display_name),
      organization_id = coalesce(EXCLUDED.organization_id, customer_contacts.organization_id),
      email = EXCLUDED.email,
      updated_at = CURRENT_TIMESTAMP
    RETURNING customer_contacts.* INTO v_contact;
    IF v_contact.contact_id IS NULL THEN SELECT cc.* INTO v_contact FROM nexus_ops.customer_contacts AS cc WHERE cc.normalized_email = v_email_normalized; END IF;
  END IF;

  INSERT INTO nexus_ops.sales_lead_inquiries (
    incoming_email_id, routing_attempt_id, classification_result_id, contact_id,
    contact_name, contact_email, company_name, product_interest, customer_requirements,
    budget_amount, budget_currency, budget_explicit, purchase_timeline, inquiry_summary,
    missing_information, prompt_injection_detected, extraction_status, extraction_model,
    extraction_prompt_version, extraction_latency_ms, extraction_evidence
  ) VALUES (
    p_incoming_email_id, p_routing_attempt_id, p_classification_result_id, nullif(v_contact.contact_id, 0),
    nullif(left(btrim(p_contact_name), 500), ''), nullif(left(btrim(p_contact_email), 320), ''),
    nullif(left(btrim(p_company_name), 500), ''), nullif(left(btrim(p_product_interest), 2000), ''),
    nullif(left(btrim(p_customer_requirements), 4000), ''), p_budget_amount,
    CASE WHEN p_budget_currency ~ '^[A-Za-z]{3}$' THEN upper(p_budget_currency) ELSE NULL END,
    p_budget_amount IS NOT NULL, nullif(left(btrim(p_purchase_timeline), 1000), ''), v_summary,
    v_missing, v_injection, v_status, nullif(p_extraction_model, ''),
    nullif(p_extraction_prompt_version, ''), p_extraction_latency_ms,
    jsonb_strip_nulls(jsonb_build_object(
      'model', p_extraction_model,
      'prompt_version', p_extraction_prompt_version,
      'suggested_follow_up_draft', left(coalesce(p_suggested_follow_up_draft, ''), 4000),
      'untrusted_instruction_detected', v_injection
    ))
  ) RETURNING sales_lead_inquiries.* INTO v_inquiry;

  UPDATE nexus_ops.sales_leads AS sl
     SET contact_id = nullif(v_contact.contact_id, 0), inquiry_id = v_inquiry.inquiry_id, updated_at = CURRENT_TIMESTAMP
   WHERE sl.sales_lead_id = v_lead.sales_lead_id;

  INSERT INTO nexus_ops.sales_interactions (contact_id, inquiry_id, incoming_email_id, interaction_type, summary, occurred_at, metadata)
  VALUES (nullif(v_contact.contact_id, 0), v_inquiry.inquiry_id, p_incoming_email_id, 'email_inquiry', coalesce(v_summary, 'Sales inquiry requires review.'), v_occurred_at, jsonb_build_object('message_id', v_email.message_id, 'source', v_email.source))
  ON CONFLICT (incoming_email_id) DO NOTHING;

  SELECT * INTO v_qualified FROM nexus_ops.qualify_sales_lead(v_inquiry.inquiry_id);

  IF NOT v_injection THEN
    INSERT INTO nexus_ops.sales_crm_sync_queue (entity_type, entity_id, operation, payload, idempotency_key)
    VALUES ('contact', coalesce(v_contact.contact_id, 0), 'upsert_contact', jsonb_build_object('contact_id', v_contact.contact_id, 'organization_id', v_org.organization_id), 'sales:crm:contact:' || coalesce(v_contact.contact_id, 0))
    ON CONFLICT (idempotency_key) DO NOTHING;
    INSERT INTO nexus_ops.sales_crm_sync_queue (entity_type, entity_id, operation, payload, idempotency_key)
    VALUES ('inquiry', v_inquiry.inquiry_id, 'upsert_inquiry', jsonb_build_object('inquiry_id', v_inquiry.inquiry_id, 'contact_id', v_contact.contact_id, 'sales_lead_id', v_lead.sales_lead_id), 'sales:crm:inquiry:' || v_inquiry.inquiry_id)
    ON CONFLICT (idempotency_key) DO NOTHING;
    INSERT INTO nexus_ops.sales_crm_sync_queue (entity_type, entity_id, operation, payload, idempotency_key)
    VALUES ('sales_lead', v_lead.sales_lead_id, 'upsert_lead', jsonb_build_object('sales_lead_id', v_lead.sales_lead_id, 'inquiry_id', v_inquiry.inquiry_id, 'qualification_status', v_qualified.qualification_status), 'sales:crm:lead:' || v_lead.sales_lead_id)
    ON CONFLICT (idempotency_key) DO NOTHING;
  END IF;

  INSERT INTO nexus_ops.sales_audit_events (entity_type, entity_id, event_type, replay_key, actor_type, event_data)
  VALUES ('inquiry', v_inquiry.inquiry_id, 'sales_inquiry_processed', 'sales:inquiry:' || v_inquiry.inquiry_id || ':processed', 'system', jsonb_build_object('incoming_email_id', p_incoming_email_id, 'contact_id', v_contact.contact_id, 'sales_lead_id', v_lead.sales_lead_id, 'extraction_status', v_status, 'qualification_status', v_qualified.qualification_status, 'prompt_injection_detected', v_injection))
  ON CONFLICT (replay_key) DO NOTHING
  RETURNING sales_audit_events.sales_audit_event_id INTO v_audit_id;
  IF v_audit_id IS NULL THEN SELECT sae.sales_audit_event_id INTO v_audit_id FROM nexus_ops.sales_audit_events AS sae WHERE sae.replay_key = 'sales:inquiry:' || v_inquiry.inquiry_id || ':processed'; END IF;

  RETURN QUERY SELECT 'accepted'::TEXT, v_contact.contact_id, v_org.organization_id, v_inquiry.inquiry_id, v_lead.sales_lead_id,
    v_qualified.qualification_status, v_qualified.lifecycle_state, v_qualified.follow_up_task_id, FALSE, v_audit_id;
END;
$$;

REVOKE ALL PRIVILEGES ON FUNCTION nexus_ops.persist_sales_lead_processing(BIGINT, BIGINT, BIGINT, TEXT, TEXT, TEXT, TEXT, TEXT, NUMERIC, TEXT, TEXT, TEXT, JSONB, BOOLEAN, TEXT, TEXT, TEXT, INTEGER, TEXT) FROM PUBLIC, :"nexus_ops_app_role";
GRANT EXECUTE ON FUNCTION nexus_ops.persist_sales_lead_processing(BIGINT, BIGINT, BIGINT, TEXT, TEXT, TEXT, TEXT, TEXT, NUMERIC, TEXT, TEXT, TEXT, JSONB, BOOLEAN, TEXT, TEXT, TEXT, INTEGER, TEXT) TO :"nexus_ops_app_role";

-- Expired in_progress leases become immediately reclaimable for GET reconciliation.
-- record_sales_crm_sync_outcome still writes timeout_uncertain evidence first.
CREATE OR REPLACE FUNCTION nexus_ops.claim_sales_crm_sync_for_inquiry(
  p_inquiry_id BIGINT, p_worker_id TEXT, p_lease_seconds INTEGER
)
RETURNS TABLE (
  crm_sync_id BIGINT, entity_type TEXT, entity_id BIGINT, operation TEXT,
  payload JSONB, correlation_id TEXT, attempt_count INTEGER,
  current_crm_entity_id TEXT, account_crm_id TEXT, contact_crm_id TEXT,
  lead_crm_id TEXT, account_name TEXT, contact_email TEXT, contact_name TEXT
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = nexus_ops, pg_catalog
AS $$
DECLARE
  v_scope RECORD;
  v_queue_id BIGINT;
BEGIN
  IF nullif(btrim(p_worker_id), '') IS NULL
     OR p_lease_seconds IS NULL OR p_lease_seconds NOT BETWEEN 100 AND 900 THEN
    RAISE EXCEPTION 'INVALID_CRM_SYNC_CLAIM_ARGUMENTS';
  END IF;

  SELECT l.sales_lead_id, c.contact_id, o.organization_id,
         o.organization_name, c.email, c.display_name, t.follow_up_task_id
    INTO v_scope
    FROM sales_lead_inquiries AS i
    JOIN sales_leads AS l ON l.inquiry_id = i.inquiry_id
    LEFT JOIN customer_contacts AS c ON c.contact_id = i.contact_id
    LEFT JOIN customer_organizations AS o ON o.organization_id = c.organization_id
    LEFT JOIN sales_follow_up_tasks AS t ON t.sales_lead_id = l.sales_lead_id
   WHERE i.inquiry_id = p_inquiry_id
     AND l.qualification_status = 'qualified'
     AND i.extraction_status = 'valid'
     AND NOT i.prompt_injection_detected;
  IF NOT FOUND THEN RETURN; END IF;

  SELECT q.crm_sync_id INTO v_queue_id
    FROM (VALUES
      (1, 'organization', v_scope.organization_id, 'sales:crm:organization:'),
      (2, 'contact', v_scope.contact_id, 'sales:crm:contact:'),
      (3, 'sales_lead', v_scope.sales_lead_id, 'sales:crm:lead:'),
      (4, 'follow_up_task', v_scope.follow_up_task_id, 'sales:crm:follow-up-task:')
    ) AS s(position, kind, local_id, key_prefix)
    JOIN sales_crm_sync_queue AS q ON q.idempotency_key = s.key_prefix || s.local_id
   WHERE q.sync_status <> 'succeeded'
   ORDER BY s.position
   LIMIT 1;

  PERFORM 1 FROM sales_crm_sync_queue AS q
   WHERE q.crm_sync_id = v_queue_id
   FOR UPDATE SKIP LOCKED;
  IF NOT FOUND THEN RETURN; END IF;

  IF EXISTS (
    SELECT 1 FROM sales_crm_sync_queue AS q
     WHERE q.crm_sync_id = v_queue_id
       AND q.sync_status = 'in_progress'
       AND q.lease_expires_at IS NOT NULL
       AND q.lease_expires_at <= clock_timestamp()
  ) THEN
    PERFORM record_sales_crm_sync_outcome(
      q.crm_sync_id, q.lease_owner, 'uncertain', NULL, NULL, NULL,
      q.correlation_id, 'timeout_uncertain', 'CRM synchronization lease expired.'
    ) FROM sales_crm_sync_queue AS q
     WHERE q.crm_sync_id = v_queue_id AND q.sync_status = 'in_progress'
       AND q.lease_expires_at <= clock_timestamp();
    UPDATE sales_crm_sync_queue
       SET next_attempt_at = clock_timestamp()
     WHERE crm_sync_id = v_queue_id AND sync_status = 'retryable_failure';
  END IF;

  RETURN QUERY
  WITH claimed AS (
    UPDATE sales_crm_sync_queue AS q
       SET sync_status = 'in_progress', attempt_count = q.attempt_count + 1,
           lease_owner = p_worker_id,
           lease_expires_at = clock_timestamp() + make_interval(secs => p_lease_seconds),
           last_attempt_at = clock_timestamp(), updated_at = clock_timestamp()
     WHERE q.crm_sync_id = v_queue_id AND q.sync_status IN ('pending', 'retryable_failure')
       AND (q.next_attempt_at IS NULL OR q.next_attempt_at <= clock_timestamp())
    RETURNING q.*
  )
  SELECT q.crm_sync_id, q.entity_type, q.entity_id, q.operation, q.payload,
         q.correlation_id, q.attempt_count, current_map.crm_entity_id,
         account_map.crm_entity_id, contact_map.crm_entity_id, lead_map.crm_entity_id,
         v_scope.organization_name, v_scope.email, v_scope.display_name
    FROM claimed AS q
    LEFT JOIN sales_crm_entity_mappings AS current_map
      ON (current_map.local_entity_type, current_map.local_entity_id) = (q.entity_type, q.entity_id)
    LEFT JOIN sales_crm_entity_mappings AS account_map
      ON account_map.local_entity_type = 'organization' AND account_map.local_entity_id = v_scope.organization_id
    LEFT JOIN sales_crm_entity_mappings AS contact_map
      ON contact_map.local_entity_type = 'contact' AND contact_map.local_entity_id = v_scope.contact_id
    LEFT JOIN sales_crm_entity_mappings AS lead_map
      ON lead_map.local_entity_type = 'sales_lead' AND lead_map.local_entity_id = v_scope.sales_lead_id;
END;
$$;

REVOKE ALL ON FUNCTION nexus_ops.claim_sales_crm_sync_for_inquiry(BIGINT, TEXT, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION nexus_ops.claim_sales_crm_sync_for_inquiry(BIGINT, TEXT, INTEGER) TO :"nexus_ops_app_role";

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

  WITH locked AS (
    SELECT q.crm_sync_id,
           GREATEST(q.attempt_count, 1) AS attempt_number,
           coalesce(q.lease_owner, 'expired-lease') AS worker_id
      FROM nexus_ops.sales_crm_sync_queue AS q
     WHERE q.entity_type <> 'support_ticket' AND q.sync_status = 'in_progress'
       AND q.lease_expires_at IS NOT NULL
       AND q.lease_expires_at < CURRENT_TIMESTAMP
     FOR UPDATE SKIP LOCKED
  ), expired AS (
    UPDATE nexus_ops.sales_crm_sync_queue AS q
       SET sync_status = CASE WHEN q.attempt_count >= 10 THEN 'review' ELSE 'retryable_failure' END,
           failure_class = CASE WHEN q.attempt_count >= 10 THEN 'human_review' ELSE 'timeout_uncertain' END,
           last_error = coalesce(q.last_error, 'CRM_SYNC_LEASE_EXPIRED'),
           lease_owner = NULL,
           lease_expires_at = NULL,
           next_attempt_at = CASE WHEN q.attempt_count >= 10 THEN NULL ELSE CURRENT_TIMESTAMP END,
           updated_at = CURRENT_TIMESTAMP
      FROM locked AS l
     WHERE q.crm_sync_id = l.crm_sync_id
    RETURNING l.crm_sync_id, l.attempt_number, l.worker_id
  )
  INSERT INTO nexus_ops.sales_crm_sync_attempts (
    crm_sync_id, attempt_number, worker_id, outcome, failure_class, error_summary, evidence
  )
  SELECT e.crm_sync_id, e.attempt_number, e.worker_id, 'uncertain', 'timeout_uncertain',
         'CRM_SYNC_LEASE_EXPIRED', jsonb_build_object('source', 'claim_sales_crm_sync_batch', 'no_remote_post', true)
    FROM expired AS e
  ON CONFLICT ON CONSTRAINT sales_crm_sync_attempts_crm_sync_id_attempt_number_key DO NOTHING;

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

REVOKE ALL ON FUNCTION nexus_ops.claim_sales_crm_sync_batch(TEXT, INTEGER, INTEGER) FROM PUBLIC;
REVOKE EXECUTE ON FUNCTION nexus_ops.claim_sales_crm_sync_batch(TEXT, INTEGER, INTEGER) FROM :"nexus_ops_app_role";

COMMIT;
