\set ON_ERROR_STOP on
\set QUIET 1
\getenv nexus_ops_app_role NEXUS_OPS_DB_ROLE
\if :{?nexus_ops_app_role}
\else
\quit 3
\endif

BEGIN;

-- Phase 5A correction: budget, company and timeline are useful but optional;
-- only missing core sales facts or explicit ambiguity force human review.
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
    v_status := 'review'; v_lifecycle := 'new'; v_reason := 'EXTRACTION_REQUIRES_REVIEW';
  ELSIF v_inquiry.prompt_injection_detected THEN
    v_status := 'review'; v_lifecycle := 'new'; v_reason := 'PROMPT_INJECTION_DETECTED';
  ELSIF EXISTS (
    SELECT 1 FROM jsonb_array_elements_text(v_inquiry.missing_information) AS missing(field_name)
     WHERE missing.field_name NOT IN ('company_name', 'contact_name', 'budget_amount', 'budget_currency', 'purchase_timeline')
  ) THEN
    v_status := 'review'; v_lifecycle := 'nurture'; v_reason := 'MISSING_REQUIRED_SALES_INFORMATION';
  ELSIF nullif(btrim(coalesce(v_inquiry.product_interest, '')), '') IS NULL THEN
    v_status := 'review'; v_lifecycle := 'nurture'; v_reason := 'PRODUCT_INTEREST_UNCLEAR';
  ELSIF nullif(btrim(coalesce(v_inquiry.customer_requirements, '')), '') IS NULL
        AND v_inquiry.budget_amount IS NULL
        AND nullif(btrim(coalesce(v_inquiry.purchase_timeline, '')), '') IS NULL THEN
    v_status := 'review'; v_lifecycle := 'nurture'; v_reason := 'QUALIFICATION_SIGNAL_AMBIGUOUS';
  ELSE
    v_status := 'qualified'; v_lifecycle := 'qualified';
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
  VALUES ('sales_lead', v_lead.sales_lead_id, 'lead_qualified', 'sales:lead:' || v_lead.sales_lead_id || ':qualification:' || v_status, 'system', jsonb_build_object('inquiry_id', v_inquiry.inquiry_id, 'qualification_status', v_status, 'lifecycle_state', v_lifecycle, 'reason', v_reason))
  ON CONFLICT (replay_key) DO NOTHING;

  RETURN QUERY SELECT v_inquiry.inquiry_id, v_lead.sales_lead_id, v_status, v_lifecycle, v_reason, v_task_id;
END;
$$;

REVOKE ALL PRIVILEGES ON FUNCTION nexus_ops.qualify_sales_lead(BIGINT) FROM PUBLIC, :"nexus_ops_app_role";
GRANT EXECUTE ON FUNCTION nexus_ops.qualify_sales_lead(BIGINT) TO :"nexus_ops_app_role";

COMMIT;
\set QUIET 0
