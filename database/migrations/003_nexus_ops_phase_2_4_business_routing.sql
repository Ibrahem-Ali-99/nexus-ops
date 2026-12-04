\set ON_ERROR_STOP on
\set QUIET 1
\getenv nexus_ops_app_role NEXUS_OPS_DB_ROLE
\getenv nexus_ops_database POSTGRES_DB

\if :{?nexus_ops_app_role}
\else
\quit 3
\endif
\if :{?nexus_ops_database}
\else
\quit 3
\endif

BEGIN;

ALTER TABLE nexus_ops.processing_events
  DROP CONSTRAINT IF EXISTS processing_events_event_type_check;
ALTER TABLE nexus_ops.processing_events
  ADD CONSTRAINT processing_events_event_type_check
  CHECK (event_type IN (
    'email_persisted', 'email_duplicate', 'email_rejected',
    'classification_succeeded', 'classification_duplicate',
    'classification_retryable_failure', 'classification_review',
    'routing_claimed', 'routing_succeeded', 'routing_duplicate',
    'routing_retryable_failure', 'routing_review'
  ));

ALTER TABLE nexus_ops.processing_events
  DROP CONSTRAINT IF EXISTS processing_events_status_check;
ALTER TABLE nexus_ops.processing_events
  ADD CONSTRAINT processing_events_status_check
  CHECK (status IN (
    'accepted', 'duplicate', 'rejected', 'processing', 'succeeded',
    'retryable_failure', 'review'
  ));

CREATE TABLE IF NOT EXISTS nexus_ops.business_routing_attempts (
  routing_attempt_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  incoming_email_id BIGINT NOT NULL UNIQUE
    REFERENCES nexus_ops.incoming_emails (email_id) ON DELETE CASCADE,
  classification_result_id BIGINT NOT NULL UNIQUE
    REFERENCES nexus_ops.classification_results (classification_result_id) ON DELETE CASCADE,
  category TEXT NOT NULL CHECK (category IN ('sales', 'finance', 'support', 'operations', 'spam', 'other')),
  priority TEXT NOT NULL CHECK (priority IN ('low', 'normal', 'high', 'urgent')),
  routing_status TEXT NOT NULL CHECK (routing_status IN (
    'processing', 'succeeded', 'retryable_failure', 'review', 'duplicate'
  )),
  attempt_number INTEGER NOT NULL CHECK (attempt_number BETWEEN 1 AND 10),
  action_type TEXT NULL,
  action_record_id BIGINT NULL,
  failure_code TEXT NULL,
  failure_description TEXT NULL,
  claimed_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  completed_at TIMESTAMPTZ NULL,
  last_updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE IF NOT EXISTS nexus_ops.sales_leads (
  sales_lead_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  routing_attempt_id BIGINT NOT NULL UNIQUE
    REFERENCES nexus_ops.business_routing_attempts (routing_attempt_id) ON DELETE CASCADE,
  incoming_email_id BIGINT NOT NULL UNIQUE
    REFERENCES nexus_ops.incoming_emails (email_id) ON DELETE CASCADE,
  contact_email TEXT NOT NULL CHECK (btrim(contact_email) <> ''),
  inquiry_summary TEXT NOT NULL CHECK (btrim(inquiry_summary) <> '' AND char_length(inquiry_summary) <= 2000),
  priority TEXT NOT NULL CHECK (priority IN ('low', 'normal', 'high', 'urgent')),
  follow_up_status TEXT NOT NULL DEFAULT 'pending_review'
    CHECK (follow_up_status IN ('pending_review', 'contacted', 'qualified', 'closed')),
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE IF NOT EXISTS nexus_ops.finance_requests (
  finance_request_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  routing_attempt_id BIGINT NOT NULL UNIQUE
    REFERENCES nexus_ops.business_routing_attempts (routing_attempt_id) ON DELETE CASCADE,
  incoming_email_id BIGINT NOT NULL UNIQUE
    REFERENCES nexus_ops.incoming_emails (email_id) ON DELETE CASCADE,
  requester_email TEXT NOT NULL CHECK (btrim(requester_email) <> ''),
  request_type TEXT NOT NULL CHECK (request_type IN ('invoice', 'billing', 'payment', 'refund', 'tax', 'expense', 'other')),
  request_summary TEXT NOT NULL CHECK (btrim(request_summary) <> '' AND char_length(request_summary) <= 2000),
  priority TEXT NOT NULL CHECK (priority IN ('low', 'normal', 'high', 'urgent')),
  review_status TEXT NOT NULL DEFAULT 'pending_review'
    CHECK (review_status IN ('pending_review', 'in_review', 'approved_for_internal_followup', 'closed')),
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE IF NOT EXISTS nexus_ops.support_tickets (
  support_ticket_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  routing_attempt_id BIGINT NOT NULL UNIQUE
    REFERENCES nexus_ops.business_routing_attempts (routing_attempt_id) ON DELETE CASCADE,
  incoming_email_id BIGINT NOT NULL UNIQUE
    REFERENCES nexus_ops.incoming_emails (email_id) ON DELETE CASCADE,
  requester_email TEXT NOT NULL CHECK (btrim(requester_email) <> ''),
  issue_summary TEXT NOT NULL CHECK (btrim(issue_summary) <> '' AND char_length(issue_summary) <= 2000),
  priority TEXT NOT NULL CHECK (priority IN ('low', 'normal', 'high', 'urgent')),
  ticket_status TEXT NOT NULL DEFAULT 'open'
    CHECK (ticket_status IN ('open', 'in_progress', 'resolved', 'closed')),
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE IF NOT EXISTS nexus_ops.operations_tasks (
  operations_task_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  routing_attempt_id BIGINT NOT NULL UNIQUE
    REFERENCES nexus_ops.business_routing_attempts (routing_attempt_id) ON DELETE CASCADE,
  incoming_email_id BIGINT NOT NULL UNIQUE
    REFERENCES nexus_ops.incoming_emails (email_id) ON DELETE CASCADE,
  requester_email TEXT NOT NULL CHECK (btrim(requester_email) <> ''),
  task_summary TEXT NOT NULL CHECK (btrim(task_summary) <> '' AND char_length(task_summary) <= 2000),
  priority TEXT NOT NULL CHECK (priority IN ('low', 'normal', 'high', 'urgent')),
  completion_status TEXT NOT NULL DEFAULT 'pending'
    CHECK (completion_status IN ('pending', 'in_progress', 'completed', 'cancelled')),
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE IF NOT EXISTS nexus_ops.spam_quarantine (
  quarantine_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  routing_attempt_id BIGINT NOT NULL UNIQUE
    REFERENCES nexus_ops.business_routing_attempts (routing_attempt_id) ON DELETE CASCADE,
  incoming_email_id BIGINT NOT NULL UNIQUE
    REFERENCES nexus_ops.incoming_emails (email_id) ON DELETE CASCADE,
  sender_email TEXT NOT NULL CHECK (btrim(sender_email) <> ''),
  quarantine_reason TEXT NOT NULL CHECK (btrim(quarantine_reason) <> ''),
  is_reversible BOOLEAN NOT NULL DEFAULT TRUE CHECK (is_reversible = TRUE),
  quarantine_status TEXT NOT NULL DEFAULT 'quarantined'
    CHECK (quarantine_status IN ('quarantined', 'released', 'review')),
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE IF NOT EXISTS nexus_ops.human_review_queue (
  review_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  routing_attempt_id BIGINT NOT NULL UNIQUE
    REFERENCES nexus_ops.business_routing_attempts (routing_attempt_id) ON DELETE CASCADE,
  incoming_email_id BIGINT NOT NULL UNIQUE
    REFERENCES nexus_ops.incoming_emails (email_id) ON DELETE CASCADE,
  original_category TEXT NOT NULL CHECK (original_category IN ('sales', 'finance', 'support', 'operations', 'spam', 'other')),
  priority TEXT NOT NULL CHECK (priority IN ('low', 'normal', 'high', 'urgent')),
  reason_code TEXT NOT NULL CHECK (btrim(reason_code) <> ''),
  reason_description TEXT NOT NULL CHECK (btrim(reason_description) <> ''),
  review_status TEXT NOT NULL DEFAULT 'pending'
    CHECK (review_status IN ('pending', 'in_progress', 'resolved', 'dismissed')),
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE INDEX IF NOT EXISTS idx_business_routing_attempts_status
  ON nexus_ops.business_routing_attempts (routing_status, last_updated_at);
CREATE INDEX IF NOT EXISTS idx_business_routing_attempts_category
  ON nexus_ops.business_routing_attempts (category, claimed_at);
CREATE INDEX IF NOT EXISTS idx_sales_leads_follow_up
  ON nexus_ops.sales_leads (follow_up_status, created_at);
CREATE INDEX IF NOT EXISTS idx_finance_requests_review
  ON nexus_ops.finance_requests (review_status, created_at);
CREATE INDEX IF NOT EXISTS idx_support_tickets_status
  ON nexus_ops.support_tickets (ticket_status, created_at);
CREATE INDEX IF NOT EXISTS idx_operations_tasks_status
  ON nexus_ops.operations_tasks (completion_status, created_at);
CREATE INDEX IF NOT EXISTS idx_spam_quarantine_status
  ON nexus_ops.spam_quarantine (quarantine_status, created_at);
CREATE INDEX IF NOT EXISTS idx_human_review_queue_status
  ON nexus_ops.human_review_queue (review_status, created_at);

CREATE OR REPLACE FUNCTION nexus_ops.claim_business_routing(
  p_incoming_email_id BIGINT,
  p_classification_result_id BIGINT,
  p_category TEXT,
  p_priority TEXT,
  p_max_attempts INTEGER DEFAULT 3
)
RETURNS TABLE (
  claim_status TEXT,
  routing_attempt_id BIGINT,
  attempt_number INTEGER,
  routing_status TEXT,
  action_type TEXT,
  action_record_id BIGINT
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = nexus_ops, pg_catalog
AS $function$
DECLARE
  v_attempt nexus_ops.business_routing_attempts%ROWTYPE;
  v_actual_category TEXT;
  v_actual_priority TEXT;
BEGIN
  IF p_max_attempts < 1 OR p_max_attempts > 10 THEN
    p_max_attempts := 3;
  END IF;

  PERFORM 1 FROM nexus_ops.incoming_emails ie
   WHERE ie.email_id = p_incoming_email_id FOR UPDATE;
  IF NOT FOUND THEN
    RETURN QUERY SELECT 'review'::TEXT, NULL::BIGINT, NULL::INTEGER, 'review'::TEXT, NULL::TEXT, NULL::BIGINT;
    RETURN;
  END IF;

  SELECT cr.category, cr.priority INTO v_actual_category, v_actual_priority
    FROM nexus_ops.classification_results cr
   WHERE cr.classification_result_id = p_classification_result_id
     AND cr.incoming_email_id = p_incoming_email_id
     AND cr.processing_status = 'succeeded'
   FOR UPDATE;
  IF NOT FOUND OR v_actual_category <> p_category OR v_actual_priority <> p_priority THEN
    RETURN QUERY SELECT 'review'::TEXT, NULL::BIGINT, NULL::INTEGER, 'review'::TEXT, NULL::TEXT, NULL::BIGINT;
    RETURN;
  END IF;

  SELECT bra.* INTO v_attempt
    FROM nexus_ops.business_routing_attempts bra
   WHERE bra.incoming_email_id = p_incoming_email_id
   FOR UPDATE;

  IF FOUND THEN
    IF v_attempt.routing_status = 'succeeded' AND v_attempt.action_record_id IS NOT NULL THEN
      RETURN QUERY SELECT 'duplicate'::TEXT, v_attempt.routing_attempt_id, v_attempt.attempt_number,
        'duplicate'::TEXT, v_attempt.action_type, v_attempt.action_record_id;
      RETURN;
    END IF;
    IF v_attempt.routing_status = 'processing'
       AND v_attempt.claimed_at > CURRENT_TIMESTAMP - INTERVAL '10 minutes' THEN
      RETURN QUERY SELECT 'in_progress'::TEXT, v_attempt.routing_attempt_id, v_attempt.attempt_number,
        v_attempt.routing_status, v_attempt.action_type, v_attempt.action_record_id;
      RETURN;
    END IF;
    IF v_attempt.routing_status = 'processing' THEN
      UPDATE nexus_ops.business_routing_attempts
         SET routing_status = 'retryable_failure',
             failure_code = 'STALE_ROUTING_CLAIM',
             failure_description = 'The previous routing claim exceeded the recovery window.',
             completed_at = CURRENT_TIMESTAMP,
             last_updated_at = CURRENT_TIMESTAMP
       WHERE business_routing_attempts.routing_attempt_id = v_attempt.routing_attempt_id;
      v_attempt.routing_status := 'retryable_failure';
    END IF;
    IF v_attempt.routing_status = 'retryable_failure' AND v_attempt.attempt_number < p_max_attempts THEN
      UPDATE nexus_ops.business_routing_attempts
         SET routing_status = 'processing',
             attempt_number = v_attempt.attempt_number + 1,
             claimed_at = CURRENT_TIMESTAMP,
             completed_at = NULL,
             failure_code = NULL,
             failure_description = NULL,
             last_updated_at = CURRENT_TIMESTAMP
       WHERE business_routing_attempts.routing_attempt_id = v_attempt.routing_attempt_id
       RETURNING business_routing_attempts.* INTO v_attempt;
      RETURN QUERY SELECT 'claimed'::TEXT, v_attempt.routing_attempt_id, v_attempt.attempt_number,
        'processing'::TEXT, NULL::TEXT, NULL::BIGINT;
      RETURN;
    END IF;
    RETURN QUERY SELECT 'review'::TEXT, v_attempt.routing_attempt_id, v_attempt.attempt_number,
      v_attempt.routing_status, v_attempt.action_type, v_attempt.action_record_id;
    RETURN;
  END IF;

  INSERT INTO nexus_ops.business_routing_attempts (
    incoming_email_id, classification_result_id, category, priority,
    routing_status, attempt_number
  ) VALUES (
    p_incoming_email_id, p_classification_result_id, v_actual_category,
    v_actual_priority, 'processing', 1
  ) RETURNING business_routing_attempts.* INTO v_attempt;

  INSERT INTO nexus_ops.processing_events (
    event_type, status, source, message_id, incoming_email_id, details
  )
  SELECT 'routing_claimed', 'processing', ie.source, ie.message_id, ie.email_id,
    jsonb_build_object('routing_attempt_id', v_attempt.routing_attempt_id,
                       'attempt_number', v_attempt.attempt_number,
                       'category', v_actual_category, 'priority', v_actual_priority)
    FROM nexus_ops.incoming_emails ie WHERE ie.email_id = p_incoming_email_id;

  RETURN QUERY SELECT 'claimed'::TEXT, v_attempt.routing_attempt_id, 1,
    'processing'::TEXT, NULL::TEXT, NULL::BIGINT;
END;
$function$;

CREATE OR REPLACE FUNCTION nexus_ops.persist_business_action(
  p_routing_attempt_id BIGINT,
  p_incoming_email_id BIGINT,
  p_classification_result_id BIGINT,
  p_category TEXT,
  p_priority TEXT,
  p_summary TEXT,
  p_request_type TEXT,
  p_force_review BOOLEAN,
  p_review_reason_code TEXT,
  p_review_reason_description TEXT
)
RETURNS TABLE (
  action_status TEXT,
  action_type TEXT,
  action_record_id BIGINT,
  processing_event_id BIGINT
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = nexus_ops, pg_catalog
AS $function$
DECLARE
  v_attempt nexus_ops.business_routing_attempts%ROWTYPE;
  v_email nexus_ops.incoming_emails%ROWTYPE;
  v_classification nexus_ops.classification_results%ROWTYPE;
  v_action_type TEXT;
  v_action_id BIGINT;
  v_event_id BIGINT;
  v_category TEXT := lower(btrim(coalesce(p_category, '')));
  v_priority TEXT := lower(btrim(coalesce(p_priority, 'normal')));
  v_summary TEXT := left(coalesce(nullif(btrim(p_summary), ''), nullif(btrim(p_review_reason_description), ''), 'No usable summary was provided.'), 2000);
  v_force_review BOOLEAN := coalesce(p_force_review, FALSE);
BEGIN
  SELECT bra.* INTO v_attempt FROM nexus_ops.business_routing_attempts bra
   WHERE bra.routing_attempt_id = p_routing_attempt_id
     AND bra.incoming_email_id = p_incoming_email_id
   FOR UPDATE;
  IF NOT FOUND THEN
    RETURN QUERY SELECT 'review'::TEXT, 'human_review'::TEXT, NULL::BIGINT, NULL::BIGINT;
    RETURN;
  END IF;

  IF v_attempt.action_record_id IS NOT NULL AND v_attempt.routing_status = 'succeeded' THEN
    INSERT INTO nexus_ops.processing_events (event_type, status, source, message_id, incoming_email_id, details)
    SELECT 'routing_duplicate', 'duplicate', ie.source, ie.message_id, ie.email_id,
      jsonb_build_object('routing_attempt_id', p_routing_attempt_id,
                         'action_type', v_attempt.action_type,
                         'action_record_id', v_attempt.action_record_id)
      FROM nexus_ops.incoming_emails ie WHERE ie.email_id = p_incoming_email_id
    RETURNING event_id INTO v_event_id;
    RETURN QUERY SELECT 'duplicate'::TEXT, v_attempt.action_type, v_attempt.action_record_id, v_event_id;
    RETURN;
  END IF;

  SELECT ie.* INTO v_email FROM nexus_ops.incoming_emails ie
   WHERE ie.email_id = p_incoming_email_id;
  SELECT cr.* INTO v_classification FROM nexus_ops.classification_results cr
   WHERE cr.classification_result_id = p_classification_result_id
     AND cr.incoming_email_id = p_incoming_email_id;
  IF NOT FOUND OR v_classification.processing_status <> 'succeeded'
     OR v_classification.category <> v_category
     OR v_classification.priority <> v_priority THEN
    v_force_review := TRUE;
    v_category := coalesce(v_classification.category, 'other');
    v_priority := coalesce(v_classification.priority, 'normal');
    p_review_reason_code := coalesce(p_review_reason_code, 'CLASSIFICATION_MISMATCH');
    p_review_reason_description := coalesce(p_review_reason_description, 'Classification data did not match the routing input.');
  END IF;

  IF v_category = 'other' OR v_force_review THEN
    INSERT INTO nexus_ops.human_review_queue (
      routing_attempt_id, incoming_email_id, original_category, priority,
      reason_code, reason_description
    ) VALUES (
      p_routing_attempt_id, p_incoming_email_id, v_category, v_priority,
      left(coalesce(nullif(btrim(p_review_reason_code), ''), 'OTHER_CATEGORY_REVIEW'), 128),
      left(coalesce(nullif(btrim(p_review_reason_description), ''), 'The item requires human review.'), 2000)
    ) ON CONFLICT (routing_attempt_id) DO NOTHING
      RETURNING human_review_queue.review_id INTO v_action_id;
    IF v_action_id IS NULL THEN
      SELECT hrq.review_id INTO v_action_id FROM nexus_ops.human_review_queue hrq
       WHERE hrq.routing_attempt_id = p_routing_attempt_id;
    END IF;
    v_action_type := 'human_review';
  ELSIF v_category = 'sales' THEN
    INSERT INTO nexus_ops.sales_leads (
      routing_attempt_id, incoming_email_id, contact_email, inquiry_summary, priority
    ) VALUES (
      p_routing_attempt_id, p_incoming_email_id, v_email.sender, v_summary, v_priority
    ) ON CONFLICT (routing_attempt_id) DO NOTHING
      RETURNING sales_leads.sales_lead_id INTO v_action_id;
    IF v_action_id IS NULL THEN SELECT sl.sales_lead_id INTO v_action_id FROM nexus_ops.sales_leads sl WHERE sl.routing_attempt_id = p_routing_attempt_id; END IF;
    v_action_type := 'sales_lead';
  ELSIF v_category = 'finance' THEN
    INSERT INTO nexus_ops.finance_requests (
      routing_attempt_id, incoming_email_id, requester_email, request_type, request_summary, priority
    ) VALUES (
      p_routing_attempt_id, p_incoming_email_id, v_email.sender,
      CASE WHEN p_request_type IN ('invoice','billing','payment','refund','tax','expense') THEN p_request_type ELSE 'other' END,
      v_summary, v_priority
    ) ON CONFLICT (routing_attempt_id) DO NOTHING
      RETURNING finance_requests.finance_request_id INTO v_action_id;
    IF v_action_id IS NULL THEN SELECT fr.finance_request_id INTO v_action_id FROM nexus_ops.finance_requests fr WHERE fr.routing_attempt_id = p_routing_attempt_id; END IF;
    v_action_type := 'finance_request';
  ELSIF v_category = 'support' THEN
    INSERT INTO nexus_ops.support_tickets (
      routing_attempt_id, incoming_email_id, requester_email, issue_summary, priority
    ) VALUES (
      p_routing_attempt_id, p_incoming_email_id, v_email.sender, v_summary, v_priority
    ) ON CONFLICT (routing_attempt_id) DO NOTHING
      RETURNING support_tickets.support_ticket_id INTO v_action_id;
    IF v_action_id IS NULL THEN SELECT st.support_ticket_id INTO v_action_id FROM nexus_ops.support_tickets st WHERE st.routing_attempt_id = p_routing_attempt_id; END IF;
    v_action_type := 'support_ticket';
  ELSIF v_category = 'operations' THEN
    INSERT INTO nexus_ops.operations_tasks (
      routing_attempt_id, incoming_email_id, requester_email, task_summary, priority
    ) VALUES (
      p_routing_attempt_id, p_incoming_email_id, v_email.sender, v_summary, v_priority
    ) ON CONFLICT (routing_attempt_id) DO NOTHING
      RETURNING operations_tasks.operations_task_id INTO v_action_id;
    IF v_action_id IS NULL THEN SELECT ot.operations_task_id INTO v_action_id FROM nexus_ops.operations_tasks ot WHERE ot.routing_attempt_id = p_routing_attempt_id; END IF;
    v_action_type := 'operations_task';
  ELSIF v_category = 'spam' THEN
    INSERT INTO nexus_ops.spam_quarantine (
      routing_attempt_id, incoming_email_id, sender_email, quarantine_reason
    ) VALUES (
      p_routing_attempt_id, p_incoming_email_id, v_email.sender, v_summary
    ) ON CONFLICT (routing_attempt_id) DO NOTHING
      RETURNING spam_quarantine.quarantine_id INTO v_action_id;
    IF v_action_id IS NULL THEN SELECT sq.quarantine_id INTO v_action_id FROM nexus_ops.spam_quarantine sq WHERE sq.routing_attempt_id = p_routing_attempt_id; END IF;
    v_action_type := 'spam_quarantine';
  ELSE
    v_action_type := 'human_review';
    v_action_id := NULL;
  END IF;

  IF v_action_id IS NULL THEN
    UPDATE nexus_ops.business_routing_attempts
       SET routing_status = 'review', failure_code = 'UNSUPPORTED_CATEGORY',
           failure_description = 'The category did not map to a supported internal action.',
           completed_at = CURRENT_TIMESTAMP, last_updated_at = CURRENT_TIMESTAMP
     WHERE business_routing_attempts.routing_attempt_id = p_routing_attempt_id;
    RETURN QUERY SELECT 'review'::TEXT, v_action_type, NULL::BIGINT, NULL::BIGINT;
    RETURN;
  END IF;

  UPDATE nexus_ops.business_routing_attempts
     SET routing_status = 'succeeded', action_type = v_action_type,
         action_record_id = v_action_id, completed_at = CURRENT_TIMESTAMP,
         last_updated_at = CURRENT_TIMESTAMP
   WHERE business_routing_attempts.routing_attempt_id = p_routing_attempt_id;

  INSERT INTO nexus_ops.processing_events (event_type, status, source, message_id, incoming_email_id, details)
  VALUES ('routing_succeeded', 'succeeded', v_email.source, v_email.message_id, v_email.email_id,
    jsonb_build_object('routing_attempt_id', p_routing_attempt_id,
                       'action_type', v_action_type,
                       'action_record_id', v_action_id,
                       'category', v_category, 'priority', v_priority))
  RETURNING event_id INTO v_event_id;

  RETURN QUERY SELECT 'accepted'::TEXT, v_action_type, v_action_id, v_event_id;
END;
$function$;

CREATE OR REPLACE FUNCTION nexus_ops.record_business_routing_failure(
  p_routing_attempt_id BIGINT,
  p_incoming_email_id BIGINT,
  p_processing_status TEXT,
  p_failure_code TEXT,
  p_failure_description TEXT
)
RETURNS TABLE (
  failure_status TEXT,
  routing_attempt_id BIGINT,
  processing_event_id BIGINT
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = nexus_ops, pg_catalog
AS $function$
DECLARE
  v_event_id BIGINT;
  v_status TEXT := CASE WHEN p_processing_status = 'retryable_failure' THEN 'retryable_failure' ELSE 'review' END;
  v_event_type TEXT := CASE WHEN p_processing_status = 'retryable_failure' THEN 'routing_retryable_failure' ELSE 'routing_review' END;
BEGIN
  UPDATE nexus_ops.business_routing_attempts
     SET routing_status = v_status,
         failure_code = left(coalesce(p_failure_code, 'BUSINESS_ROUTING_FAILED'), 128),
         failure_description = left(coalesce(p_failure_description, 'Business routing did not complete.'), 2000),
         completed_at = CURRENT_TIMESTAMP,
         last_updated_at = CURRENT_TIMESTAMP
   WHERE business_routing_attempts.routing_attempt_id = p_routing_attempt_id
     AND business_routing_attempts.incoming_email_id = p_incoming_email_id
     AND business_routing_attempts.routing_status = 'processing';

  INSERT INTO nexus_ops.processing_events (event_type, status, source, message_id, incoming_email_id, details)
  SELECT v_event_type, v_status, ie.source, ie.message_id, ie.email_id,
    jsonb_build_object('routing_attempt_id', p_routing_attempt_id,
                       'failure_code', left(coalesce(p_failure_code, ''), 128),
                       'failure_description', left(coalesce(p_failure_description, ''), 500))
    FROM nexus_ops.incoming_emails ie WHERE ie.email_id = p_incoming_email_id
  RETURNING event_id INTO v_event_id;

  RETURN QUERY SELECT v_status, p_routing_attempt_id, v_event_id;
END;
$function$;

REVOKE ALL PRIVILEGES ON ALL TABLES IN SCHEMA nexus_ops FROM :"nexus_ops_app_role";
REVOKE ALL PRIVILEGES ON ALL SEQUENCES IN SCHEMA nexus_ops FROM :"nexus_ops_app_role";
REVOKE ALL PRIVILEGES ON FUNCTION nexus_ops.claim_business_routing(BIGINT, BIGINT, TEXT, TEXT, INTEGER) FROM PUBLIC;
REVOKE ALL PRIVILEGES ON FUNCTION nexus_ops.persist_business_action(BIGINT, BIGINT, BIGINT, TEXT, TEXT, TEXT, TEXT, BOOLEAN, TEXT, TEXT) FROM PUBLIC;
REVOKE ALL PRIVILEGES ON FUNCTION nexus_ops.record_business_routing_failure(BIGINT, BIGINT, TEXT, TEXT, TEXT) FROM PUBLIC;
REVOKE ALL PRIVILEGES ON FUNCTION nexus_ops.claim_business_routing(BIGINT, BIGINT, TEXT, TEXT, INTEGER) FROM :"nexus_ops_app_role";
REVOKE ALL PRIVILEGES ON FUNCTION nexus_ops.persist_business_action(BIGINT, BIGINT, BIGINT, TEXT, TEXT, TEXT, TEXT, BOOLEAN, TEXT, TEXT) FROM :"nexus_ops_app_role";
REVOKE ALL PRIVILEGES ON FUNCTION nexus_ops.record_business_routing_failure(BIGINT, BIGINT, TEXT, TEXT, TEXT) FROM :"nexus_ops_app_role";
GRANT EXECUTE ON FUNCTION nexus_ops.claim_business_routing(BIGINT, BIGINT, TEXT, TEXT, INTEGER) TO :"nexus_ops_app_role";
GRANT EXECUTE ON FUNCTION nexus_ops.persist_business_action(BIGINT, BIGINT, BIGINT, TEXT, TEXT, TEXT, TEXT, BOOLEAN, TEXT, TEXT) TO :"nexus_ops_app_role";
GRANT EXECUTE ON FUNCTION nexus_ops.record_business_routing_failure(BIGINT, BIGINT, TEXT, TEXT, TEXT) TO :"nexus_ops_app_role";

COMMIT;
\set QUIET 0
