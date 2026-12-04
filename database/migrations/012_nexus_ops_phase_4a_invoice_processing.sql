\set ON_ERROR_STOP on
\set QUIET 1
\getenv nexus_ops_app_role NEXUS_OPS_DB_ROLE
\if :{?nexus_ops_app_role}
\else
\quit 3
\endif
BEGIN;

-- Phase 4A: durable invoice/document processing foundation.
-- Document content is evidence only. This migration performs no payment,
-- email, approval, or other irreversible external action.

CREATE TABLE IF NOT EXISTS nexus_ops.invoice_documents (
  document_id BIGSERIAL PRIMARY KEY,
  source TEXT NOT NULL,
  source_document_id TEXT NOT NULL,
  file_name TEXT NOT NULL DEFAULT '',
  mime_type TEXT NOT NULL,
  size_bytes BIGINT NOT NULL CHECK (size_bytes >= 0),
  sha256 CHAR(64) NOT NULL CHECK (sha256 ~ '^[0-9a-f]{64}$'),
  integrity_status TEXT NOT NULL CHECK (integrity_status IN ('valid', 'invalid', 'review')),
  document_status TEXT NOT NULL CHECK (document_status IN ('received', 'extracted', 'validated', 'review', 'invalid', 'duplicate', 'failed')),
  extraction_method TEXT NOT NULL CHECK (extraction_method IN ('pdf_text', 'tesseract', 'none')),
  metadata JSONB NOT NULL DEFAULT '{}'::jsonb,
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  UNIQUE (source, source_document_id),
  UNIQUE (sha256)
);

CREATE TABLE IF NOT EXISTS nexus_ops.invoice_processing_attempts (
  attempt_id BIGSERIAL PRIMARY KEY,
  document_id BIGINT NOT NULL REFERENCES nexus_ops.invoice_documents(document_id) ON DELETE RESTRICT,
  attempt_number INTEGER NOT NULL CHECK (attempt_number > 0),
  status TEXT NOT NULL CHECK (status IN ('received', 'text_extracted', 'ocr_extracted', 'extracted', 'validated', 'review', 'invalid', 'duplicate', 'failed')),
  extraction_method TEXT NOT NULL CHECK (extraction_method IN ('pdf_text', 'tesseract', 'none')),
  started_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  completed_at TIMESTAMPTZ,
  latency_ms INTEGER CHECK (latency_ms IS NULL OR latency_ms >= 0),
  error_code TEXT,
  validation_errors JSONB NOT NULL DEFAULT '[]'::jsonb,
  extraction_evidence JSONB NOT NULL DEFAULT '{}'::jsonb,
  raw_text_sha256 CHAR(64) CHECK (raw_text_sha256 IS NULL OR raw_text_sha256 ~ '^[0-9a-f]{64}$'),
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  UNIQUE (document_id, attempt_number)
);

CREATE TABLE IF NOT EXISTS nexus_ops.invoices (
  invoice_id BIGSERIAL PRIMARY KEY,
  document_id BIGINT NOT NULL UNIQUE REFERENCES nexus_ops.invoice_documents(document_id) ON DELETE RESTRICT,
  invoice_number TEXT,
  supplier_name TEXT,
  supplier_tax_identifier TEXT,
  invoice_date DATE,
  due_date DATE,
  currency CHAR(3),
  purchase_order_reference TEXT,
  subtotal NUMERIC(20, 4),
  tax NUMERIC(20, 4),
  discounts NUMERIC(20, 4),
  total_amount NUMERIC(20, 4),
  validation_status TEXT NOT NULL CHECK (validation_status IN ('valid', 'review', 'invalid')),
  processing_status TEXT NOT NULL CHECK (processing_status IN ('extracted', 'validated', 'review', 'invalid')),
  extraction_confidence NUMERIC(5, 4) CHECK (extraction_confidence IS NULL OR extraction_confidence BETWEEN 0 AND 1),
  missing_fields TEXT[] NOT NULL DEFAULT ARRAY[]::TEXT[],
  uncertain_fields TEXT[] NOT NULL DEFAULT ARRAY[]::TEXT[],
  extraction_evidence JSONB NOT NULL DEFAULT '{}'::jsonb,
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_invoice_supplier_number
  ON nexus_ops.invoices (supplier_tax_identifier, invoice_number)
  WHERE supplier_tax_identifier IS NOT NULL AND invoice_number IS NOT NULL;

CREATE TABLE IF NOT EXISTS nexus_ops.invoice_line_items (
  line_item_id BIGSERIAL PRIMARY KEY,
  invoice_id BIGINT NOT NULL REFERENCES nexus_ops.invoices(invoice_id) ON DELETE CASCADE,
  line_number INTEGER NOT NULL CHECK (line_number > 0),
  description TEXT,
  quantity NUMERIC(20, 6),
  unit_price NUMERIC(20, 6),
  line_total NUMERIC(20, 4),
  tax_amount NUMERIC(20, 4),
  discount_amount NUMERIC(20, 4),
  currency CHAR(3),
  evidence JSONB NOT NULL DEFAULT '{}'::jsonb,
  UNIQUE (invoice_id, line_number)
);

CREATE TABLE IF NOT EXISTS nexus_ops.invoice_audit_events (
  audit_event_id BIGSERIAL PRIMARY KEY,
  document_id BIGINT REFERENCES nexus_ops.invoice_documents(document_id) ON DELETE RESTRICT,
  invoice_id BIGINT REFERENCES nexus_ops.invoices(invoice_id) ON DELETE RESTRICT,
  attempt_id BIGINT REFERENCES nexus_ops.invoice_processing_attempts(attempt_id) ON DELETE RESTRICT,
  event_type TEXT NOT NULL,
  status TEXT NOT NULL,
  metadata JSONB NOT NULL DEFAULT '{}'::jsonb,
  occurred_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE INDEX IF NOT EXISTS ix_invoice_attempts_document_created
  ON nexus_ops.invoice_processing_attempts (document_id, created_at DESC);
CREATE INDEX IF NOT EXISTS ix_invoice_audit_document_occurred
  ON nexus_ops.invoice_audit_events (document_id, occurred_at DESC);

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
      coalesce(p_extraction_evidence, '{}'::jsonb), NULLIF(p_raw_text_sha256, '')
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
    coalesce(p_extraction_evidence, '{}'::jsonb), NULLIF(p_raw_text_sha256, '')
  ) RETURNING invoice_processing_attempts.attempt_id INTO v_attempt_id;

  INSERT INTO nexus_ops.invoices (
    document_id, invoice_number, supplier_name, supplier_tax_identifier,
    invoice_date, due_date, currency, purchase_order_reference, subtotal, tax,
    discounts, total_amount, validation_status, processing_status,
    extraction_confidence, missing_fields, uncertain_fields, extraction_evidence
  ) VALUES (
    v_document_id, v_invoice_number, v_supplier_name, v_supplier_tax_identifier,
    v_invoice_date, v_due_date, v_currency, v_po_reference, v_subtotal, v_tax,
    v_discounts, v_total, v_validation_status, v_processing_status,
    v_confidence, coalesce(ARRAY(SELECT jsonb_array_elements_text(CASE WHEN jsonb_typeof(p_extraction->'missing_fields') = 'array' THEN p_extraction->'missing_fields' ELSE '[]'::jsonb END)), ARRAY[]::TEXT[]),
    coalesce(ARRAY(SELECT jsonb_array_elements_text(CASE WHEN jsonb_typeof(p_extraction->'uncertain_fields') = 'array' THEN p_extraction->'uncertain_fields' ELSE '[]'::jsonb END)), ARRAY[]::TEXT[]),
    coalesce(p_extraction_evidence, '{}'::jsonb)
  ) RETURNING invoice_id INTO v_invoice_id;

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
      jsonb_build_object('result', v_result, 'validation_errors', v_server_errors, 'extraction_method', p_extraction_method));

  RETURN QUERY SELECT v_document_id, v_invoice_id, v_attempt_id, v_processing_status, v_result, FALSE, v_validation_status;
END;
$$;

REVOKE ALL PRIVILEGES ON ALL TABLES IN SCHEMA nexus_ops FROM :"nexus_ops_app_role";
REVOKE ALL PRIVILEGES ON ALL SEQUENCES IN SCHEMA nexus_ops FROM :"nexus_ops_app_role";
REVOKE ALL PRIVILEGES ON FUNCTION nexus_ops.persist_invoice_processing(TEXT, TEXT, TEXT, TEXT, BIGINT, TEXT, TEXT, TEXT, JSONB, JSONB, TEXT, INTEGER, JSONB, TEXT) FROM PUBLIC;
REVOKE ALL PRIVILEGES ON FUNCTION nexus_ops.persist_invoice_processing(TEXT, TEXT, TEXT, TEXT, BIGINT, TEXT, TEXT, TEXT, JSONB, JSONB, TEXT, INTEGER, JSONB, TEXT) FROM :"nexus_ops_app_role";
GRANT EXECUTE ON FUNCTION nexus_ops.persist_invoice_processing(TEXT, TEXT, TEXT, TEXT, BIGINT, TEXT, TEXT, TEXT, JSONB, JSONB, TEXT, INTEGER, JSONB, TEXT) TO :"nexus_ops_app_role";

COMMIT;
\set QUIET 0
