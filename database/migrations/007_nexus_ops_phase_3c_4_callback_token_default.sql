\set ON_ERROR_STOP on
BEGIN;

-- Preserve compatibility with existing approval producers that do not yet
-- provide callback_token explicitly. The default is generated in PostgreSQL
-- and is exact-matched by the Telegram resolver.
CREATE TABLE IF NOT EXISTS nexus_ops.telegram_callback_token_default_policy (
  policy_name TEXT PRIMARY KEY CHECK (policy_name = 'postgres_generated_md5'),
  enabled_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

INSERT INTO nexus_ops.telegram_callback_token_default_policy (policy_name)
VALUES ('postgres_generated_md5')
ON CONFLICT (policy_name) DO NOTHING;

ALTER TABLE nexus_ops.approval_requests
  ALTER COLUMN callback_token SET DEFAULT
    md5(clock_timestamp()::TEXT || random()::TEXT || pg_backend_pid()::TEXT);

COMMIT;
