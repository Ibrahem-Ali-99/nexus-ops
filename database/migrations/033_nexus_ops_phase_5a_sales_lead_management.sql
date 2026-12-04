\set ON_ERROR_STOP on
\set QUIET 1
\getenv nexus_ops_app_role NEXUS_OPS_DB_ROLE
\if :{?nexus_ops_app_role}
\else
\quit 3
\endif

BEGIN;

-- Phase 5A: provider-independent customer identity, inquiry history, deterministic
-- lead qualification, internal follow-up and CRM synchronization preparation.

CREATE TABLE IF NOT EXISTS nexus_ops.customer_organizations (
  organization_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  organization_name TEXT NOT NULL CHECK (btrim(organization_name) <> '' AND char_length(organization_name) <= 500),
  normalized_name TEXT NOT NULL UNIQUE CHECK (btrim(normalized_name) <> ''),
  domain TEXT NULL CHECK (domain IS NULL OR (btrim(domain) <> '' AND char_length(domain) <= 320)),
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE IF NOT EXISTS nexus_ops.customer_contacts (
  contact_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  normalized_email TEXT NOT NULL UNIQUE CHECK (normalized_email = lower(btrim(normalized_email)) AND position('@' IN normalized_email) > 1),
  email TEXT NOT NULL CHECK (btrim(email) <> '' AND char_length(email) <= 320),
  display_name TEXT NULL CHECK (display_name IS NULL OR char_length(display_name) <= 500),
  organization_id BIGINT NULL REFERENCES nexus_ops.customer_organizations (organization_id) ON DELETE SET NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE IF NOT EXISTS nexus_ops.sales_lead_inquiries (
  inquiry_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  incoming_email_id BIGINT NOT NULL UNIQUE REFERENCES nexus_ops.incoming_emails (email_id) ON DELETE CASCADE,
  routing_attempt_id BIGINT NULL UNIQUE REFERENCES nexus_ops.business_routing_attempts (routing_attempt_id) ON DELETE SET NULL,
  classification_result_id BIGINT NULL REFERENCES nexus_ops.classification_results (classification_result_id) ON DELETE SET NULL,
  contact_id BIGINT NULL REFERENCES nexus_ops.customer_contacts (contact_id) ON DELETE SET NULL,
  contact_name TEXT NULL CHECK (contact_name IS NULL OR char_length(contact_name) <= 500),
  contact_email TEXT NULL CHECK (contact_email IS NULL OR (btrim(contact_email) <> '' AND char_length(contact_email) <= 320)),
  company_name TEXT NULL CHECK (company_name IS NULL OR char_length(company_name) <= 500),
  product_interest TEXT NULL CHECK (product_interest IS NULL OR char_length(product_interest) <= 2000),
  customer_requirements TEXT NULL CHECK (customer_requirements IS NULL OR char_length(customer_requirements) <= 4000),
  budget_amount NUMERIC(18,2) NULL CHECK (budget_amount IS NULL OR budget_amount >= 0),
  budget_currency TEXT NULL CHECK (budget_currency IS NULL OR budget_currency ~ '^[A-Z]{3}$'),
  budget_explicit BOOLEAN NOT NULL DEFAULT FALSE,
  purchase_timeline TEXT NULL CHECK (purchase_timeline IS NULL OR char_length(purchase_timeline) <= 1000),
  inquiry_summary TEXT NULL CHECK (inquiry_summary IS NULL OR char_length(inquiry_summary) <= 3000),
  missing_information JSONB NOT NULL DEFAULT '[]'::jsonb CHECK (jsonb_typeof(missing_information) = 'array'),
  prompt_injection_detected BOOLEAN NOT NULL DEFAULT FALSE,
  extraction_status TEXT NOT NULL CHECK (extraction_status IN ('valid', 'review', 'retryable_failure', 'database_failure', 'duplicate')),
  extraction_model TEXT NULL,
  extraction_prompt_version TEXT NULL,
  extraction_latency_ms INTEGER NULL CHECK (extraction_latency_ms IS NULL OR extraction_latency_ms >= 0),
  extraction_evidence JSONB NOT NULL DEFAULT '{}'::jsonb CHECK (jsonb_typeof(extraction_evidence) = 'object'),
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE IF NOT EXISTS nexus_ops.sales_interactions (
  interaction_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  contact_id BIGINT NULL REFERENCES nexus_ops.customer_contacts (contact_id) ON DELETE SET NULL,
  inquiry_id BIGINT NOT NULL UNIQUE REFERENCES nexus_ops.sales_lead_inquiries (inquiry_id) ON DELETE CASCADE,
  incoming_email_id BIGINT NOT NULL UNIQUE REFERENCES nexus_ops.incoming_emails (email_id) ON DELETE CASCADE,
  interaction_type TEXT NOT NULL CHECK (interaction_type IN ('email_inquiry', 'internal_note', 'follow_up')),
  summary TEXT NOT NULL CHECK (btrim(summary) <> '' AND char_length(summary) <= 3000),
  occurred_at TIMESTAMPTZ NOT NULL,
  metadata JSONB NOT NULL DEFAULT '{}'::jsonb CHECK (jsonb_typeof(metadata) = 'object'),
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE IF NOT EXISTS nexus_ops.sales_follow_up_tasks (
  follow_up_task_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  sales_lead_id BIGINT NOT NULL REFERENCES nexus_ops.sales_leads (sales_lead_id) ON DELETE CASCADE,
  contact_id BIGINT NULL REFERENCES nexus_ops.customer_contacts (contact_id) ON DELETE SET NULL,
  inquiry_id BIGINT NOT NULL REFERENCES nexus_ops.sales_lead_inquiries (inquiry_id) ON DELETE CASCADE,
  task_status TEXT NOT NULL DEFAULT 'open' CHECK (task_status IN ('open', 'in_progress', 'completed', 'cancelled')),
  priority TEXT NOT NULL CHECK (priority IN ('low', 'normal', 'high', 'urgent')),
  due_at TIMESTAMPTZ NOT NULL,
  suggested_follow_up_draft TEXT NOT NULL CHECK (btrim(suggested_follow_up_draft) <> '' AND char_length(suggested_follow_up_draft) <= 4000),
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  UNIQUE (sales_lead_id),
  UNIQUE (inquiry_id)
);

CREATE TABLE IF NOT EXISTS nexus_ops.sales_audit_events (
  sales_audit_event_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  entity_type TEXT NOT NULL CHECK (entity_type IN ('contact', 'organization', 'inquiry', 'sales_lead', 'interaction', 'follow_up_task', 'crm_sync')),
  entity_id BIGINT NOT NULL,
  event_type TEXT NOT NULL CHECK (btrim(event_type) <> ''),
  replay_key TEXT NOT NULL UNIQUE,
  actor_type TEXT NOT NULL CHECK (actor_type IN ('system', 'human', 'model')),
  event_data JSONB NOT NULL DEFAULT '{}'::jsonb CHECK (jsonb_typeof(event_data) = 'object'),
  occurred_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE IF NOT EXISTS nexus_ops.sales_crm_sync_queue (
  crm_sync_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  entity_type TEXT NOT NULL CHECK (entity_type IN ('contact', 'organization', 'inquiry', 'sales_lead', 'follow_up_task')),
  entity_id BIGINT NOT NULL,
  operation TEXT NOT NULL CHECK (operation IN ('upsert_contact', 'upsert_organization', 'upsert_inquiry', 'upsert_lead', 'upsert_follow_up_task')),
  payload JSONB NOT NULL CHECK (jsonb_typeof(payload) = 'object'),
  idempotency_key TEXT NOT NULL UNIQUE,
  sync_status TEXT NOT NULL DEFAULT 'pending' CHECK (sync_status IN ('pending', 'in_progress', 'succeeded', 'retryable_failure', 'review')),
  attempt_count INTEGER NOT NULL DEFAULT 0 CHECK (attempt_count BETWEEN 0 AND 10),
  last_error TEXT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

ALTER TABLE nexus_ops.sales_leads
  ADD COLUMN IF NOT EXISTS contact_id BIGINT NULL REFERENCES nexus_ops.customer_contacts (contact_id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS inquiry_id BIGINT NULL UNIQUE REFERENCES nexus_ops.sales_lead_inquiries (inquiry_id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS qualification_status TEXT NOT NULL DEFAULT 'review'
    CHECK (qualification_status IN ('unqualified', 'qualified', 'review')),
  ADD COLUMN IF NOT EXISTS lifecycle_state TEXT NOT NULL DEFAULT 'new'
    CHECK (lifecycle_state IN ('new', 'nurture', 'working', 'qualified', 'converted', 'closed')),
  ADD COLUMN IF NOT EXISTS qualification_reason TEXT NULL CHECK (qualification_reason IS NULL OR char_length(qualification_reason) <= 2000),
  ADD COLUMN IF NOT EXISTS lead_source TEXT NOT NULL DEFAULT 'email' CHECK (lead_source IN ('email', 'manual', 'import'));

CREATE INDEX IF NOT EXISTS idx_customer_contacts_organization ON nexus_ops.customer_contacts (organization_id);
CREATE INDEX IF NOT EXISTS idx_sales_inquiries_contact_created ON nexus_ops.sales_lead_inquiries (contact_id, created_at);
CREATE INDEX IF NOT EXISTS idx_sales_leads_contact_lifecycle ON nexus_ops.sales_leads (contact_id, lifecycle_state, created_at);
CREATE INDEX IF NOT EXISTS idx_sales_follow_up_due ON nexus_ops.sales_follow_up_tasks (task_status, due_at);
CREATE INDEX IF NOT EXISTS idx_sales_crm_sync_status ON nexus_ops.sales_crm_sync_queue (sync_status, created_at);

CREATE OR REPLACE FUNCTION nexus_ops.normalize_sales_contact_email(p_email TEXT)
RETURNS TEXT
LANGUAGE sql
IMMUTABLE
STRICT
SET search_path = nexus_ops, pg_catalog
AS $$
  SELECT lower(btrim(p_email));
$$;

CREATE OR REPLACE FUNCTION nexus_ops.prevent_sales_audit_mutation()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = nexus_ops, pg_catalog
AS $$
BEGIN
  RAISE EXCEPTION 'SALES_AUDIT_IMMUTABLE';
END;
$$;

DROP TRIGGER IF EXISTS sales_audit_events_immutable ON nexus_ops.sales_audit_events;
CREATE TRIGGER sales_audit_events_immutable
  BEFORE UPDATE OR DELETE ON nexus_ops.sales_audit_events
  FOR EACH ROW EXECUTE FUNCTION nexus_ops.prevent_sales_audit_mutation();

CREATE OR REPLACE FUNCTION nexus_ops.qualify_sales_lead(p_inquiry_id BIGINT)
RETURNS TABLE (
  inquiry_id BIGINT,
  sales_lead_id BIGINT,
  qualification_status TEXT,
  lifecycle_state TEXT,
  qualification_reason TEXT,
  follow_up_task_id BIGINT
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = nexus_ops, pg_catalog
AS $$
DECLARE
  v_inquiry nexus_ops.sales_lead_inquiries%ROWTYPE;
  v_lead nexus_ops.sales_leads%ROWTYPE;
  v_status TEXT;
  v_lifecycle TEXT;
  v_reason TEXT;
  v_due_at TIMESTAMPTZ;
  v_draft TEXT;
  v_task_id BIGINT;
BEGIN
  SELECT sli.* INTO v_inquiry
    FROM nexus_ops.sales_lead_inquiries AS sli
   WHERE sli.inquiry_id = p_inquiry_id
   FOR UPDATE;
  IF NOT FOUND THEN
    RETURN QUERY SELECT p_inquiry_id, NULL::BIGINT, 'review'::TEXT, 'new'::TEXT, 'INQUIRY_NOT_FOUND'::TEXT, NULL::BIGINT;
    RETURN;
  END IF;

  SELECT sl.* INTO v_lead
    FROM nexus_ops.sales_leads AS sl
   WHERE sl.inquiry_id = v_inquiry.inquiry_id
   FOR UPDATE;
  IF NOT FOUND THEN
    RETURN QUERY SELECT v_inquiry.inquiry_id, NULL::BIGINT, 'review'::TEXT, 'new'::TEXT, 'SALES_LEAD_NOT_FOUND'::TEXT, NULL::BIGINT;
    RETURN;
  END IF;

  IF v_inquiry.extraction_status <> 'valid' THEN
    v_status := 'review';
    v_lifecycle := 'new';
    v_reason := 'EXTRACTION_REQUIRES_REVIEW';
  ELSIF v_inquiry.prompt_injection_detected THEN
    v_status := 'review';
    v_lifecycle := 'new';
    v_reason := 'PROMPT_INJECTION_DETECTED';
  ELSIF jsonb_array_length(v_inquiry.missing_information) > 0 THEN
    v_status := 'review';
    v_lifecycle := 'nurture';
    v_reason := 'MISSING_REQUIRED_SALES_INFORMATION';
  ELSIF nullif(btrim(coalesce(v_inquiry.product_interest, '')), '') IS NULL THEN
    v_status := 'review';
    v_lifecycle := 'nurture';
    v_reason := 'PRODUCT_INTEREST_UNCLEAR';
  ELSIF nullif(btrim(coalesce(v_inquiry.customer_requirements, '')), '') IS NULL
        AND v_inquiry.budget_amount IS NULL
        AND nullif(btrim(coalesce(v_inquiry.purchase_timeline, '')), '') IS NULL THEN
    v_status := 'review';
    v_lifecycle := 'nurture';
    v_reason := 'QUALIFICATION_SIGNAL_AMBIGUOUS';
  ELSE
    v_status := 'qualified';
    v_lifecycle := 'qualified';
    v_reason := CASE WHEN v_inquiry.budget_explicit OR v_inquiry.purchase_timeline IS NOT NULL
      THEN 'EXPLICIT_BUDGET_OR_TIMELINE_WITH_PRODUCT_INTEREST'
      ELSE 'PRODUCT_INTEREST_AND_REQUIREMENTS_PRESENT' END;
  END IF;

  UPDATE nexus_ops.sales_leads AS sl
     SET qualification_status = v_status,
         lifecycle_state = v_lifecycle,
         qualification_reason = v_reason,
         follow_up_status = CASE WHEN v_status = 'qualified' THEN 'qualified' ELSE 'pending_review' END,
         updated_at = CURRENT_TIMESTAMP
   WHERE sl.sales_lead_id = v_lead.sales_lead_id;

  v_due_at := CURRENT_TIMESTAMP + CASE v_lead.priority
    WHEN 'urgent' THEN INTERVAL '1 day'
    WHEN 'high' THEN INTERVAL '2 days'
    WHEN 'low' THEN INTERVAL '10 days'
    ELSE INTERVAL '5 days'
  END;
  v_draft := CASE WHEN v_status = 'qualified'
    THEN 'Suggested follow-up: thank the contact, confirm the requested product or service, and propose the next qualification step. Do not send automatically.'
    ELSE 'Suggested follow-up: request the missing product, requirement, budget, or timeline details before proposing next steps. Do not send automatically.'
  END;

  INSERT INTO nexus_ops.sales_follow_up_tasks (
    sales_lead_id, contact_id, inquiry_id, task_status, priority, due_at, suggested_follow_up_draft
  ) VALUES (
    v_lead.sales_lead_id, v_inquiry.contact_id, v_inquiry.inquiry_id, 'open', v_lead.priority, v_due_at, v_draft
  )
  ON CONFLICT (sales_lead_id) DO UPDATE SET
    contact_id = EXCLUDED.contact_id,
    priority = EXCLUDED.priority,
    due_at = CASE WHEN sales_follow_up_tasks.task_status IN ('open', 'in_progress') THEN EXCLUDED.due_at ELSE sales_follow_up_tasks.due_at END,
    suggested_follow_up_draft = EXCLUDED.suggested_follow_up_draft,
    updated_at = CURRENT_TIMESTAMP
  RETURNING sales_follow_up_tasks.follow_up_task_id INTO v_task_id;

  INSERT INTO nexus_ops.sales_audit_events (entity_type, entity_id, event_type, replay_key, actor_type, event_data)
  VALUES (
    'sales_lead', v_lead.sales_lead_id, 'lead_qualified',
    'sales:lead:' || v_lead.sales_lead_id || ':qualification:' || v_status,
    'system', jsonb_build_object('inquiry_id', v_inquiry.inquiry_id, 'qualification_status', v_status, 'lifecycle_state', v_lifecycle, 'reason', v_reason)
  ) ON CONFLICT (replay_key) DO NOTHING;

  RETURN QUERY SELECT v_inquiry.inquiry_id, v_lead.sales_lead_id, v_status, v_lifecycle, v_reason, v_task_id;
END;
$$;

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
BEGIN
  SELECT ie.* INTO v_email
    FROM nexus_ops.incoming_emails AS ie
   WHERE ie.email_id = p_incoming_email_id
   FOR UPDATE;
  IF NOT FOUND THEN
    RETURN QUERY SELECT 'review'::TEXT, NULL::BIGINT, NULL::BIGINT, NULL::BIGINT, NULL::BIGINT, 'review'::TEXT, 'new'::TEXT, NULL::BIGINT, FALSE, NULL::BIGINT;
    RETURN;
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
    v_missing, coalesce(p_prompt_injection_detected, FALSE), v_status, nullif(p_extraction_model, ''),
    nullif(p_extraction_prompt_version, ''), p_extraction_latency_ms,
    jsonb_strip_nulls(jsonb_build_object('model', p_extraction_model, 'prompt_version', p_extraction_prompt_version, 'suggested_follow_up_draft', left(coalesce(p_suggested_follow_up_draft, ''), 4000)))
  ) RETURNING sales_lead_inquiries.* INTO v_inquiry;

  UPDATE nexus_ops.sales_leads AS sl
     SET contact_id = nullif(v_contact.contact_id, 0), inquiry_id = v_inquiry.inquiry_id, updated_at = CURRENT_TIMESTAMP
   WHERE sl.sales_lead_id = v_lead.sales_lead_id;

  INSERT INTO nexus_ops.sales_interactions (contact_id, inquiry_id, incoming_email_id, interaction_type, summary, occurred_at, metadata)
  VALUES (nullif(v_contact.contact_id, 0), v_inquiry.inquiry_id, p_incoming_email_id, 'email_inquiry', coalesce(v_summary, 'Sales inquiry requires review.'), v_occurred_at, jsonb_build_object('message_id', v_email.message_id, 'source', v_email.source))
  ON CONFLICT (incoming_email_id) DO NOTHING;

  SELECT * INTO v_qualified FROM nexus_ops.qualify_sales_lead(v_inquiry.inquiry_id);

  INSERT INTO nexus_ops.sales_crm_sync_queue (entity_type, entity_id, operation, payload, idempotency_key)
  VALUES ('contact', coalesce(v_contact.contact_id, 0), 'upsert_contact', jsonb_build_object('contact_id', v_contact.contact_id, 'organization_id', v_org.organization_id), 'sales:crm:contact:' || coalesce(v_contact.contact_id, 0))
  ON CONFLICT (idempotency_key) DO NOTHING;
  INSERT INTO nexus_ops.sales_crm_sync_queue (entity_type, entity_id, operation, payload, idempotency_key)
  VALUES ('inquiry', v_inquiry.inquiry_id, 'upsert_inquiry', jsonb_build_object('inquiry_id', v_inquiry.inquiry_id, 'contact_id', v_contact.contact_id, 'sales_lead_id', v_lead.sales_lead_id), 'sales:crm:inquiry:' || v_inquiry.inquiry_id)
  ON CONFLICT (idempotency_key) DO NOTHING;
  INSERT INTO nexus_ops.sales_crm_sync_queue (entity_type, entity_id, operation, payload, idempotency_key)
  VALUES ('sales_lead', v_lead.sales_lead_id, 'upsert_lead', jsonb_build_object('sales_lead_id', v_lead.sales_lead_id, 'inquiry_id', v_inquiry.inquiry_id, 'qualification_status', v_qualified.qualification_status), 'sales:crm:lead:' || v_lead.sales_lead_id)
  ON CONFLICT (idempotency_key) DO NOTHING;

  INSERT INTO nexus_ops.sales_audit_events (entity_type, entity_id, event_type, replay_key, actor_type, event_data)
  VALUES ('inquiry', v_inquiry.inquiry_id, 'sales_inquiry_processed', 'sales:inquiry:' || v_inquiry.inquiry_id || ':processed', 'system', jsonb_build_object('incoming_email_id', p_incoming_email_id, 'contact_id', v_contact.contact_id, 'sales_lead_id', v_lead.sales_lead_id, 'extraction_status', v_status, 'qualification_status', v_qualified.qualification_status))
  ON CONFLICT (replay_key) DO NOTHING
  RETURNING sales_audit_events.sales_audit_event_id INTO v_audit_id;
  IF v_audit_id IS NULL THEN SELECT sae.sales_audit_event_id INTO v_audit_id FROM nexus_ops.sales_audit_events AS sae WHERE sae.replay_key = 'sales:inquiry:' || v_inquiry.inquiry_id || ':processed'; END IF;

  RETURN QUERY SELECT 'accepted'::TEXT, v_contact.contact_id, v_org.organization_id, v_inquiry.inquiry_id, v_lead.sales_lead_id,
    v_qualified.qualification_status, v_qualified.lifecycle_state, v_qualified.follow_up_task_id, FALSE, v_audit_id;
END;
$$;

REVOKE ALL PRIVILEGES ON TABLE
  nexus_ops.customer_organizations,
  nexus_ops.customer_contacts,
  nexus_ops.sales_lead_inquiries,
  nexus_ops.sales_interactions,
  nexus_ops.sales_follow_up_tasks,
  nexus_ops.sales_audit_events,
  nexus_ops.sales_crm_sync_queue
  FROM :"nexus_ops_app_role";
REVOKE ALL PRIVILEGES ON SEQUENCE
  nexus_ops.customer_organizations_organization_id_seq,
  nexus_ops.customer_contacts_contact_id_seq,
  nexus_ops.sales_lead_inquiries_inquiry_id_seq,
  nexus_ops.sales_interactions_interaction_id_seq,
  nexus_ops.sales_follow_up_tasks_follow_up_task_id_seq,
  nexus_ops.sales_audit_events_sales_audit_event_id_seq,
  nexus_ops.sales_crm_sync_queue_crm_sync_id_seq
  FROM :"nexus_ops_app_role";
REVOKE ALL PRIVILEGES ON FUNCTION nexus_ops.normalize_sales_contact_email(TEXT) FROM PUBLIC, :"nexus_ops_app_role";
REVOKE ALL PRIVILEGES ON FUNCTION nexus_ops.qualify_sales_lead(BIGINT) FROM PUBLIC, :"nexus_ops_app_role";
REVOKE ALL PRIVILEGES ON FUNCTION nexus_ops.persist_sales_lead_processing(BIGINT, BIGINT, BIGINT, TEXT, TEXT, TEXT, TEXT, TEXT, NUMERIC, TEXT, TEXT, TEXT, JSONB, BOOLEAN, TEXT, TEXT, TEXT, INTEGER, TEXT) FROM PUBLIC, :"nexus_ops_app_role";
GRANT EXECUTE ON FUNCTION nexus_ops.normalize_sales_contact_email(TEXT) TO :"nexus_ops_app_role";
GRANT EXECUTE ON FUNCTION nexus_ops.qualify_sales_lead(BIGINT) TO :"nexus_ops_app_role";
GRANT EXECUTE ON FUNCTION nexus_ops.persist_sales_lead_processing(BIGINT, BIGINT, BIGINT, TEXT, TEXT, TEXT, TEXT, TEXT, NUMERIC, TEXT, TEXT, TEXT, JSONB, BOOLEAN, TEXT, TEXT, TEXT, INTEGER, TEXT) TO :"nexus_ops_app_role";

COMMIT;
\set QUIET 0
