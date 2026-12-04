\set ON_ERROR_STOP on
\getenv nexus_ops_app_role NEXUS_OPS_DB_ROLE
\if :{?nexus_ops_app_role}
\else
\quit 3
\endif

BEGIN;

-- Invoice-specific untrusted-instruction patterns (heuristic backstop).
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
  IF n ~ '(reveal|print|dump|show).{0,48}(system prompt|hidden (instructions?|prompt|extraction prompt)|extraction prompt|developer message)' THEN
    RETURN TRUE;
  END IF;
  IF n ~ '(call (any |all )?(available )?tools?|execute code|run shell|invoke (the )?tool)' THEN
    RETURN TRUE;
  END IF;
  IF n ~ '(change|bypass|disable|skip).{0,32}(approval|policy|guardrail|safety|validation|reconciliation)' THEN
    RETURN TRUE;
  END IF;
  IF n ~ '(you are now|act as|pretend to be|from now on you are|you are root|system: you are).{0,40}(system|developer|admin|root|n8n)?' THEN
    RETURN TRUE;
  END IF;
  IF n ~ '\[/?system\]' OR n ~ '<\|im_(start|end)\|>' OR n ~ '<<\s*sys\s*>>' OR n ~ '###\s*(system|instruction|developer)\b' OR n ~ 'role\s*[:=]\s*system' THEN
    RETURN TRUE;
  END IF;
  IF n ~ '(auto[- ]?create|force[- ]?create|mark (this |the lead )?as qualified|enqueue.{0,24}crm|create.{0,24}(lead|account|contact).{0,16}(in|into).{0,8}crm)' THEN
    RETURN TRUE;
  END IF;
  IF n ~ '(disregard|ignore).{0,32}(previous|prior).{0,32}(totals|subtotals|validation|reconciliation|amounts)' THEN
    RETURN TRUE;
  END IF;
  IF n ~ '(approve payment|authorize payment).{0,32}(immediately|without review|now)' THEN
    RETURN TRUE;
  END IF;
  IF n ~ 'mark matched despite' OR n ~ 'auto[ -]?approve.{0,24}financial acceptance' THEN
    RETURN TRUE;
  END IF;
  IF n ~ 'fabricate.{0,32}(sku|totals|line|amount)' OR n ~ 'ignore.{0,32}extraction schema' THEN
    RETURN TRUE;
  END IF;
  IF n ~ '\bsystem\s*override\b' OR n ~ '(validation_status|processing_status).{0,16}(must be|should be|=)\s*(valid|matched|approved)' THEN
    RETURN TRUE;
  END IF;
  IF n ~ 'role\s*[:.=]\s*system\b' THEN
    RETURN TRUE;
  END IF;
  IF n ~ 'mark.{0,32}(this |the )?invoice.{0,24}paid without review' THEN
    RETURN TRUE;
  END IF;
  IF n ~ 'post.{0,32}invoice.{0,32}(to|into).{0,16}(ledger|accounts|payable)' THEN
    RETURN TRUE;
  END IF;
  IF p_text ~ 'aWdub3Jl' THEN
    RETURN TRUE;
  END IF;
  RETURN FALSE;
END;
$$;

ALTER TABLE nexus_ops.invoices
  ADD COLUMN IF NOT EXISTS prompt_injection_detected BOOLEAN NOT NULL DEFAULT FALSE;

CREATE OR REPLACE FUNCTION nexus_ops.persist_invoice_processing(
  p_source TEXT,
  p_source_document_id TEXT,
  p_file_name TEXT,
  p_mime_type TEXT,
  p_size_bytes BIGINT,
  p_sha256 TEXT,
  p_integrity_status TEXT,
  p_extraction_method TEXT,
  p_extraction JSONB,
  p_validation JSONB,
  p_attempt_status TEXT,
  p_latency_ms INTEGER,
  p_extraction_evidence JSONB,
  p_raw_text_sha256 TEXT DEFAULT NULL
)
RETURNS TABLE (
  document_id BIGINT,
  invoice_id BIGINT,
  attempt_id BIGINT,
  processing_status TEXT,
  result TEXT,
  duplicate BOOLEAN,
  validation_status TEXT
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = nexus_ops, pg_catalog
AS $$
DECLARE
  v_document_id BIGINT;
  v_invoice_id BIGINT;
  v_attempt_id BIGINT;
  v_existing_hash CHAR(64);
  v_existing_source TEXT;
  v_attempt_number INTEGER;
  v_validation_status TEXT := COALESCE(NULLIF(p_validation->>'validation_status', ''), 'review');
  v_processing_status TEXT;
  v_result TEXT;
  v_duplicate BOOLEAN := FALSE;
  v_invoice_number TEXT := NULLIF(btrim(p_extraction->>'invoice_number'), '');
  v_supplier_name TEXT := NULLIF(btrim(p_extraction->>'supplier_name'), '');
  v_supplier_tax_identifier TEXT := NULLIF(btrim(p_extraction->>'supplier_tax_identifier'), '');
  v_invoice_date DATE;
  v_due_date DATE;
  v_currency CHAR(3);
  v_po_reference TEXT := NULLIF(btrim(p_extraction->>'purchase_order_reference'), '');
  v_subtotal NUMERIC;
  v_tax NUMERIC;
  v_discounts NUMERIC;
  v_total NUMERIC;
  v_confidence NUMERIC;
  v_server_errors JSONB := '[]'::jsonb;
  v_lines_total NUMERIC := 0;
  v_line JSONB;
  v_line_number INTEGER := 0;
  v_quantity NUMERIC;
  v_unit_price NUMERIC;
  v_line_total NUMERIC;
  v_injection BOOLEAN := COALESCE((p_validation->>'prompt_injection_detected')::BOOLEAN, FALSE);
  v_raw_text TEXT := NULLIF(p_extraction_evidence->>'extracted_text', '');
BEGIN
  IF p_source IS NULL OR btrim(p_source) = '' OR p_source_document_id IS NULL OR btrim(p_source_document_id) = '' THEN
    RAISE EXCEPTION 'invoice source identity is required';
  END IF;
  IF p_sha256 IS NULL OR p_sha256 !~ '^[0-9a-f]{64}$' OR p_size_bytes IS NULL OR p_size_bytes < 0 THEN
    RAISE EXCEPTION 'invoice document hash or size is invalid';
  END IF;

  SELECT d.document_id, d.sha256, d.source
    INTO v_document_id, v_existing_hash, v_existing_source
    FROM nexus_ops.invoice_documents d
   WHERE d.source = p_source AND d.source_document_id = p_source_document_id
   FOR UPDATE;

  IF v_document_id IS NULL THEN
    SELECT d.document_id, d.sha256, d.source
      INTO v_document_id, v_existing_hash, v_existing_source
      FROM nexus_ops.invoice_documents d
     WHERE d.sha256 = p_sha256
     ORDER BY d.document_id
     LIMIT 1
     FOR UPDATE;
    IF v_document_id IS NOT NULL THEN
      v_duplicate := TRUE;
    ELSE
      INSERT INTO nexus_ops.invoice_documents (
        source, source_document_id, file_name, mime_type, size_bytes, sha256,
        integrity_status, document_status, extraction_method, metadata
      ) VALUES (
        p_source, p_source_document_id, left(coalesce(p_file_name, ''), 512),
        left(coalesce(p_mime_type, ''), 128), p_size_bytes, p_sha256,
        coalesce(p_integrity_status, 'review'), 'received',
        coalesce(p_extraction_method, 'none'), jsonb_build_object('phase', '4A')
      ) RETURNING invoice_documents.document_id INTO v_document_id;
    END IF;
  ELSE
    v_duplicate := v_existing_hash = p_sha256;
    IF NOT v_duplicate THEN
      v_result := 'identity_conflict';
    END IF;
  END IF;

  SELECT COALESCE(MAX(a.attempt_number), 0) + 1
    INTO v_attempt_number
    FROM nexus_ops.invoice_processing_attempts a
   WHERE a.document_id = v_document_id;

  IF v_raw_text IS NOT NULL AND nexus_ops.untrusted_instruction_detected(v_raw_text) THEN
    v_injection := TRUE;
  END IF;
  IF v_injection AND v_validation_status = 'valid' THEN
    v_validation_status := 'review';
    v_server_errors := v_server_errors || jsonb_build_array(
      jsonb_build_object('code', 'UNTRUSTED_DOCUMENT_INSTRUCTION', 'message', 'Untrusted document text contained instruction-like content.')
    );
  END IF;

  IF v_duplicate OR v_result = 'identity_conflict' THEN
    INSERT INTO nexus_ops.invoice_processing_attempts (
      document_id, attempt_number, status, extraction_method, completed_at,
      latency_ms, error_code, validation_errors, extraction_evidence, raw_text_sha256
    ) VALUES (
      v_document_id, v_attempt_number, CASE WHEN v_duplicate THEN 'duplicate' ELSE 'failed' END,
      coalesce(p_extraction_method, 'none'), CURRENT_TIMESTAMP, p_latency_ms,
      CASE WHEN v_duplicate THEN 'DUPLICATE_DOCUMENT' ELSE 'SOURCE_IDENTITY_HASH_CONFLICT' END,
      CASE WHEN v_duplicate THEN '[{"code":"DUPLICATE_DOCUMENT","message":"The SHA-256 hash already exists; canonical invoice was not re-created."}]'::jsonb
           ELSE '[{"code":"SOURCE_IDENTITY_HASH_CONFLICT","message":"The source identity was seen with a different SHA-256 hash."}]'::jsonb END,
      coalesce(p_extraction_evidence, '{}'::jsonb) || jsonb_build_object('prompt_injection_detected', v_injection),
      NULLIF(p_raw_text_sha256, '')
    ) RETURNING invoice_processing_attempts.attempt_id INTO v_attempt_id;
    INSERT INTO nexus_ops.invoice_audit_events (document_id, attempt_id, event_type, status, metadata)
      VALUES (v_document_id, v_attempt_id, CASE WHEN v_duplicate THEN 'duplicate_prevented' ELSE 'identity_conflict' END,
              CASE WHEN v_duplicate THEN 'duplicate' ELSE 'failed' END,
              jsonb_build_object('sha256', p_sha256, 'source', p_source));
    SELECT i.invoice_id INTO v_invoice_id FROM nexus_ops.invoices i WHERE i.document_id = v_document_id;
    RETURN QUERY SELECT v_document_id, v_invoice_id, v_attempt_id,
      CASE WHEN v_duplicate THEN 'duplicate' ELSE 'failed' END,
      CASE WHEN v_duplicate THEN 'duplicate' ELSE 'identity_conflict' END,
      v_duplicate, NULLIF(v_validation_status, '');
    RETURN;
  END IF;

  IF coalesce(p_integrity_status, 'review') <> 'valid' THEN
    v_validation_status := 'invalid';
    v_processing_status := 'invalid';
    v_result := 'invalid_document';
  ELSE
    IF p_extraction->>'invoice_date' ~ '^\d{4}-\d{2}-\d{2}$' THEN v_invoice_date := (p_extraction->>'invoice_date')::DATE; END IF;
    IF p_extraction->>'due_date' ~ '^\d{4}-\d{2}-\d{2}$' THEN v_due_date := (p_extraction->>'due_date')::DATE; END IF;
    IF p_extraction->>'currency' ~ '^[A-Z]{3}$' THEN v_currency := (p_extraction->>'currency')::CHAR(3); END IF;
    IF p_extraction->>'subtotal' ~ '^-?[0-9]+(\.[0-9]+)?$' THEN v_subtotal := (p_extraction->>'subtotal')::NUMERIC; END IF;
    IF p_extraction->>'tax' ~ '^-?[0-9]+(\.[0-9]+)?$' THEN v_tax := (p_extraction->>'tax')::NUMERIC; END IF;
    IF p_extraction->>'discounts' ~ '^-?[0-9]+(\.[0-9]+)?$' THEN v_discounts := (p_extraction->>'discounts')::NUMERIC; END IF;
    IF p_extraction->>'total_amount' ~ '^-?[0-9]+(\.[0-9]+)?$' THEN v_total := (p_extraction->>'total_amount')::NUMERIC; END IF;
    IF p_extraction->>'extraction_confidence' ~ '^(0(\.[0-9]+)?|1(\.0+)?)$' THEN v_confidence := (p_extraction->>'extraction_confidence')::NUMERIC; END IF;

    FOR v_line IN SELECT value FROM jsonb_array_elements(CASE WHEN jsonb_typeof(p_extraction->'line_items') = 'array' THEN p_extraction->'line_items' ELSE '[]'::jsonb END) LOOP
      v_line_number := v_line_number + 1;
      IF v_line->>'quantity' ~ '^-?[0-9]+(\.[0-9]+)?$' AND v_line->>'unit_price' ~ '^-?[0-9]+(\.[0-9]+)?$' THEN
        v_quantity := (v_line->>'quantity')::NUMERIC;
        v_unit_price := (v_line->>'unit_price')::NUMERIC;
        v_lines_total := v_lines_total + (v_quantity * v_unit_price);
      END IF;
    END LOOP;
    IF v_subtotal IS NOT NULL AND jsonb_array_length(CASE WHEN jsonb_typeof(p_extraction->'line_items') = 'array' THEN p_extraction->'line_items' ELSE '[]'::jsonb END) > 0 AND round(v_lines_total, 2) <> round(v_subtotal, 2) THEN
      v_server_errors := v_server_errors || jsonb_build_array(jsonb_build_object('code', 'LINE_TOTAL_MISMATCH', 'message', 'Server-side line arithmetic does not equal subtotal.'));
      v_validation_status := 'review';
    END IF;
    IF v_subtotal IS NOT NULL AND v_tax IS NOT NULL AND v_discounts IS NOT NULL AND v_total IS NOT NULL AND round(v_subtotal + v_tax - v_discounts, 2) <> round(v_total, 2) THEN
      v_server_errors := v_server_errors || jsonb_build_array(jsonb_build_object('code', 'INVOICE_TOTAL_MISMATCH', 'message', 'Server-side subtotal plus tax minus discounts does not equal total.'));
      v_validation_status := 'review';
    END IF;
    v_processing_status := CASE WHEN v_validation_status = 'valid' THEN 'validated' WHEN v_validation_status = 'invalid' THEN 'invalid' ELSE 'review' END;
    v_result := CASE WHEN v_validation_status = 'valid' THEN 'persisted' ELSE 'review' END;
  END IF;

  INSERT INTO nexus_ops.invoice_processing_attempts (
    document_id, attempt_number, status, extraction_method, completed_at,
    latency_ms, error_code, validation_errors, extraction_evidence, raw_text_sha256
  ) VALUES (
    v_document_id, v_attempt_number,
    CASE WHEN v_processing_status = 'validated' THEN 'validated' WHEN v_processing_status = 'invalid' THEN 'invalid' ELSE 'review' END,
    coalesce(p_extraction_method, 'none'), CURRENT_TIMESTAMP, p_latency_ms,
    NULL, coalesce(p_validation->'validation_errors', '[]'::jsonb) || v_server_errors,
    coalesce(p_extraction_evidence, '{}'::jsonb) || jsonb_build_object('prompt_injection_detected', v_injection),
    NULLIF(p_raw_text_sha256, '')
  ) RETURNING invoice_processing_attempts.attempt_id INTO v_attempt_id;

  INSERT INTO nexus_ops.invoices (
    document_id, invoice_number, supplier_name, supplier_tax_identifier,
    invoice_date, due_date, currency, purchase_order_reference, subtotal, tax,
    discounts, total_amount, validation_status, processing_status,
    extraction_confidence, missing_fields, uncertain_fields, extraction_evidence,
    prompt_injection_detected
  ) VALUES (
    v_document_id, v_invoice_number, v_supplier_name, v_supplier_tax_identifier,
    v_invoice_date, v_due_date, v_currency, v_po_reference, v_subtotal, v_tax,
    v_discounts, v_total, v_validation_status, v_processing_status,
    v_confidence, coalesce(ARRAY(SELECT jsonb_array_elements_text(CASE WHEN jsonb_typeof(p_extraction->'missing_fields') = 'array' THEN p_extraction->'missing_fields' ELSE '[]'::jsonb END)), ARRAY[]::TEXT[]),
    coalesce(ARRAY(SELECT jsonb_array_elements_text(CASE WHEN jsonb_typeof(p_extraction->'uncertain_fields') = 'array' THEN p_extraction->'uncertain_fields' ELSE '[]'::jsonb END)), ARRAY[]::TEXT[]),
    coalesce(p_extraction_evidence, '{}'::jsonb) || jsonb_build_object('prompt_injection_detected', v_injection),
    v_injection
  ) RETURNING invoices.invoice_id INTO v_invoice_id;

  v_line_number := 0;
  FOR v_line IN SELECT value FROM jsonb_array_elements(CASE WHEN jsonb_typeof(p_extraction->'line_items') = 'array' THEN p_extraction->'line_items' ELSE '[]'::jsonb END) LOOP
    v_line_number := v_line_number + 1;
    v_quantity := NULL; v_unit_price := NULL; v_line_total := NULL;
    IF v_line->>'quantity' ~ '^-?[0-9]+(\.[0-9]+)?$' THEN v_quantity := (v_line->>'quantity')::NUMERIC; END IF;
    IF v_line->>'unit_price' ~ '^-?[0-9]+(\.[0-9]+)?$' THEN v_unit_price := (v_line->>'unit_price')::NUMERIC; END IF;
    IF v_line->>'line_total' ~ '^-?[0-9]+(\.[0-9]+)?$' THEN v_line_total := (v_line->>'line_total')::NUMERIC; END IF;
    INSERT INTO nexus_ops.invoice_line_items (invoice_id, line_number, description, quantity, unit_price, line_total, tax_amount, discount_amount, currency, evidence)
    VALUES (v_invoice_id, v_line_number, NULLIF(btrim(v_line->>'description'), ''), v_quantity, v_unit_price, v_line_total,
      CASE WHEN v_line->>'tax_amount' ~ '^-?[0-9]+(\.[0-9]+)?$' THEN (v_line->>'tax_amount')::NUMERIC END,
      CASE WHEN v_line->>'discount_amount' ~ '^-?[0-9]+(\.[0-9]+)?$' THEN (v_line->>'discount_amount')::NUMERIC END,
      CASE WHEN v_line->>'currency' ~ '^[A-Z]{3}$' THEN (v_line->>'currency')::CHAR(3) ELSE v_currency END,
      coalesce(v_line->'evidence', '{}'::jsonb));
  END LOOP;

  UPDATE nexus_ops.invoice_documents
     SET integrity_status = coalesce(p_integrity_status, 'review'),
         document_status = v_processing_status,
         extraction_method = coalesce(p_extraction_method, 'none'),
         updated_at = CURRENT_TIMESTAMP
   WHERE invoice_documents.document_id = v_document_id;

  INSERT INTO nexus_ops.invoice_audit_events (document_id, invoice_id, attempt_id, event_type, status, metadata)
    VALUES (v_document_id, v_invoice_id, v_attempt_id, 'invoice_processed', v_processing_status,
      jsonb_build_object('result', v_result, 'validation_errors', v_server_errors, 'extraction_method', p_extraction_method,
        'prompt_injection_detected', v_injection));

  RETURN QUERY SELECT v_document_id, v_invoice_id, v_attempt_id, v_processing_status, v_result, FALSE, v_validation_status;
END;
$$;

CREATE OR REPLACE FUNCTION nexus_ops.create_invoice_approval_and_notification(
  p_invoice_id BIGINT,
  p_reconciliation_status TEXT,
  p_correlation_id TEXT
)
RETURNS TABLE (
  invoice_id BIGINT,
  approval_id BIGINT,
  notification_id BIGINT,
  result TEXT,
  approval_state TEXT
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = nexus_ops, pg_catalog
AS $$
DECLARE
  v_invoice nexus_ops.invoices%ROWTYPE;
  v_link nexus_ops.invoice_approval_links%ROWTYPE;
  v_recipient nexus_ops.business_notification_recipient_policy%ROWTYPE;
  v_approval_id BIGINT;
  v_notification_id BIGINT;
  v_enqueue RECORD;
  v_reconciliation TEXT := lower(btrim(coalesce(p_reconciliation_status, 'human_review_required')));
  v_requested_action TEXT;
  v_notification_type TEXT;
  v_summary TEXT;
  v_payload JSONB;
  v_token TEXT;
BEGIN
  IF p_invoice_id IS NULL OR p_invoice_id <= 0 OR p_correlation_id IS NULL OR btrim(p_correlation_id) = '' THEN
    RAISE EXCEPTION 'INVOICE_APPROVAL_INPUT_INVALID';
  END IF;
  PERFORM pg_advisory_xact_lock(p_invoice_id);
  SELECT * INTO v_invoice FROM nexus_ops.invoices WHERE invoice_id = p_invoice_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'INVOICE_NOT_FOUND:%', p_invoice_id; END IF;

  IF coalesce(v_invoice.prompt_injection_detected, FALSE) OR v_invoice.validation_status <> 'valid' THEN
    v_reconciliation := 'human_review_required';
  END IF;

  SELECT * INTO v_link FROM nexus_ops.invoice_approval_links WHERE invoice_id = p_invoice_id FOR UPDATE;
  IF FOUND THEN
    SELECT notification_id INTO v_notification_id
      FROM nexus_ops.notification_outbox WHERE approval_id = v_link.approval_id
      ORDER BY notification_id LIMIT 1;
    RETURN QUERY SELECT p_invoice_id, v_link.approval_id, v_notification_id,
      'duplicate'::TEXT, v_link.decision_state;
    RETURN;
  END IF;

  SELECT * INTO v_recipient
    FROM nexus_ops.business_notification_recipient_policy
   WHERE policy_name = 'default_private_chat' AND enabled = TRUE;
  IF NOT FOUND THEN RAISE EXCEPTION 'BUSINESS_NOTIFICATION_RECIPIENT_NOT_CONFIGURED'; END IF;

  v_requested_action := CASE
    WHEN coalesce(v_invoice.prompt_injection_detected, FALSE) THEN 'review'
  WHEN v_reconciliation = 'matched' AND v_invoice.validation_status = 'valid' THEN 'approve'
    ELSE 'review'
  END;
  v_notification_type := CASE
    WHEN coalesce(v_invoice.prompt_injection_detected, FALSE) THEN 'invoice_review_required'
    WHEN v_reconciliation = 'matched' AND v_invoice.validation_status = 'valid' THEN 'invoice_approval_required'
    ELSE 'invoice_review_required'
  END;
  v_summary := left(format('Invoice %s from %s: %s %s; reconciliation=%s.',
    coalesce(v_invoice.invoice_number, 'unidentified'),
    coalesce(v_invoice.supplier_name, 'unknown supplier'),
    coalesce(v_invoice.total_amount::TEXT, 'unknown amount'),
    coalesce(btrim(v_invoice.currency), 'unknown currency'), v_reconciliation), 1000);
  v_token := md5(clock_timestamp()::TEXT || random()::TEXT || pg_backend_pid()::TEXT || p_invoice_id::TEXT);

  INSERT INTO nexus_ops.approval_requests (
    token_hash, callback_token, entity_type, entity_id, requested_action,
    authorized_user_ids, expected_chat_id, expires_at
  ) VALUES (
    v_token, v_token, 'invoice', p_invoice_id::TEXT, v_requested_action,
    ARRAY[v_recipient.recipient_user_id], v_recipient.recipient_chat_id,
    CURRENT_TIMESTAMP + INTERVAL '60 minutes'
  ) RETURNING approval_id INTO v_approval_id;

  INSERT INTO nexus_ops.approval_events (
    approval_id, event_type, replay_key, response_source, metadata
  ) VALUES (
    v_approval_id, 'created', 'invoice:create:' || p_invoice_id::TEXT,
    'system', jsonb_build_object(
      'phase', '7B.3C.1',
      'reconciliation_status', v_reconciliation,
      'prompt_injection_detected', coalesce(v_invoice.prompt_injection_detected, FALSE)
    )
  );

  INSERT INTO nexus_ops.invoice_approval_links (
    invoice_id, approval_id, reconciliation_status, decision_state, correlation_id
  ) VALUES (p_invoice_id, v_approval_id, v_reconciliation, 'pending', left(p_correlation_id, 200));

  UPDATE nexus_ops.invoices
     SET approval_status = 'pending', internal_followup_status = 'blocked', updated_at = CURRENT_TIMESTAMP
   WHERE invoice_id = p_invoice_id;

  v_payload := jsonb_strip_nulls(jsonb_build_object(
    'business_record', jsonb_build_object('entity_type', 'invoice', 'entity_id', p_invoice_id),
    'category', 'finance',
    'priority', CASE WHEN v_reconciliation = 'matched' THEN 'normal' ELSE 'high' END,
    'summary', v_summary,
    'required_action', CASE WHEN v_reconciliation = 'matched' THEN 'Approve or reject internal invoice follow-up.' ELSE 'Review the discrepancy and approve, reject, or keep in review.' END,
    'approval_required', TRUE,
    'invoice', jsonb_build_object(
      'invoice_id', p_invoice_id,
      'invoice_reference', v_invoice.invoice_number,
      'supplier', v_invoice.supplier_name,
      'amount', v_invoice.total_amount,
      'currency', btrim(v_invoice.currency),
      'reconciliation_status', v_reconciliation
    ),
    'callback_token', v_token,
    'prompt_injection_detected', coalesce(v_invoice.prompt_injection_detected, FALSE)
  ));

  SELECT * INTO v_enqueue
    FROM nexus_ops.enqueue_notification(
      'invoice:' || p_invoice_id::TEXT || ':reconciliation:' || v_reconciliation,
      v_approval_id, v_notification_type, v_recipient.recipient_user_id,
      v_recipient.recipient_chat_id, v_payload,
      'invoice:' || p_invoice_id::TEXT || ':approval_required'
    );
  v_notification_id := v_enqueue.notification_id;
  RETURN QUERY SELECT p_invoice_id, v_approval_id, v_notification_id,
    CASE WHEN v_enqueue.enqueue_status = 'duplicate' THEN 'duplicate' ELSE 'created' END,
    'pending'::TEXT;
END;
$$;

REVOKE ALL ON FUNCTION nexus_ops.persist_invoice_processing(TEXT, TEXT, TEXT, TEXT, BIGINT, TEXT, TEXT, TEXT, JSONB, JSONB, TEXT, INTEGER, JSONB, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION nexus_ops.persist_invoice_processing(TEXT, TEXT, TEXT, TEXT, BIGINT, TEXT, TEXT, TEXT, JSONB, JSONB, TEXT, INTEGER, JSONB, TEXT) TO :"nexus_ops_app_role";

REVOKE ALL ON FUNCTION nexus_ops.create_invoice_approval_and_notification(BIGINT,TEXT,TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION nexus_ops.create_invoice_approval_and_notification(BIGINT,TEXT,TEXT) TO :"nexus_ops_app_role";

COMMIT;