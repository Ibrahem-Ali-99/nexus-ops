\set ON_ERROR_STOP on
BEGIN;

-- Phase 3C.5: durable, redacted operational telemetry for Telegram polling
-- and callback acknowledgement. These events are not business decisions.
CREATE TABLE IF NOT EXISTS nexus_ops.telegram_operational_events (
  operational_event_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  event_type TEXT NOT NULL CHECK (event_type IN (
    'callback_acknowledged',
    'callback_acknowledgement_failed',
    'invalid_update',
    'offset_advance_failed',
    'polling_error'
  )),
  update_id BIGINT NULL CHECK (update_id IS NULL OR update_id >= 0),
  callback_query_id TEXT NULL CHECK (callback_query_id IS NULL OR btrim(callback_query_id) <> ''),
  approval_id BIGINT NULL
    REFERENCES nexus_ops.approval_requests (approval_id) ON DELETE SET NULL,
  error_code TEXT NULL CHECK (error_code IS NULL OR btrim(error_code) <> ''),
  error_message TEXT NULL CHECK (error_message IS NULL OR char_length(error_message) <= 2000),
  metadata JSONB NOT NULL DEFAULT '{}'::JSONB
    CHECK (jsonb_typeof(metadata) = 'object'),
  occurred_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE INDEX IF NOT EXISTS idx_telegram_operational_events_time
  ON nexus_ops.telegram_operational_events (occurred_at, operational_event_id);
CREATE INDEX IF NOT EXISTS idx_telegram_operational_events_update
  ON nexus_ops.telegram_operational_events (update_id, occurred_at);

CREATE OR REPLACE FUNCTION nexus_ops.record_telegram_operational_event(
  p_event_type TEXT,
  p_update_id BIGINT DEFAULT NULL,
  p_callback_query_id TEXT DEFAULT NULL,
  p_approval_id BIGINT DEFAULT NULL,
  p_error_code TEXT DEFAULT NULL,
  p_error_message TEXT DEFAULT NULL,
  p_metadata JSONB DEFAULT '{}'::JSONB
)
RETURNS BIGINT
LANGUAGE SQL
SECURITY DEFINER
SET search_path = nexus_ops, pg_catalog
AS $$
  INSERT INTO nexus_ops.telegram_operational_events (
    event_type, update_id, callback_query_id, approval_id,
    error_code, error_message, metadata
  ) VALUES (
    p_event_type,
    p_update_id,
    NULLIF(btrim(p_callback_query_id), ''),
    p_approval_id,
    NULLIF(left(btrim(p_error_code), 200), ''),
    NULLIF(left(COALESCE(p_error_message, ''), 2000), ''),
    CASE WHEN p_metadata IS NULL OR jsonb_typeof(p_metadata) <> 'object'
      THEN '{}'::JSONB ELSE p_metadata END
  )
  RETURNING operational_event_id;
$$;

COMMIT;
