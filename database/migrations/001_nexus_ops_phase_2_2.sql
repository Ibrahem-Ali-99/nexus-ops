\set ON_ERROR_STOP on
\set QUIET 1
\getenv nexus_ops_app_role NEXUS_OPS_DB_ROLE
\getenv nexus_ops_app_password NEXUS_OPS_DB_PASSWORD
\getenv nexus_ops_database POSTGRES_DB

\if :{?nexus_ops_app_role}
\else
\quit 3
\endif
\if :{?nexus_ops_app_password}
\else
\quit 3
\endif
\if :{?nexus_ops_database}
\else
\quit 3
\endif

BEGIN;

-- The application role is deliberately separate from the n8n database role.
\o /dev/null
SELECT format(
  'CREATE ROLE %I LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOINHERIT NOREPLICATION NOBYPASSRLS PASSWORD %L',
  :'nexus_ops_app_role',
  :'nexus_ops_app_password'
)
WHERE NOT EXISTS (
  SELECT 1 FROM pg_roles WHERE rolname = :'nexus_ops_app_role'
);
\gexec

SELECT format(
  'ALTER ROLE %I LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOINHERIT NOREPLICATION NOBYPASSRLS PASSWORD %L',
  :'nexus_ops_app_role',
  :'nexus_ops_app_password'
)
WHERE EXISTS (
  SELECT 1 FROM pg_roles WHERE rolname = :'nexus_ops_app_role'
);
\gexec
\o

REVOKE ALL PRIVILEGES ON DATABASE :"nexus_ops_database" FROM :"nexus_ops_app_role";
GRANT CONNECT ON DATABASE :"nexus_ops_database" TO :"nexus_ops_app_role";
REVOKE TEMPORARY ON DATABASE :"nexus_ops_database" FROM :"nexus_ops_app_role";

CREATE SCHEMA IF NOT EXISTS nexus_ops AUTHORIZATION CURRENT_USER;
REVOKE ALL PRIVILEGES ON SCHEMA public FROM :"nexus_ops_app_role";
REVOKE ALL PRIVILEGES ON ALL TABLES IN SCHEMA public FROM :"nexus_ops_app_role";
REVOKE ALL PRIVILEGES ON ALL SEQUENCES IN SCHEMA public FROM :"nexus_ops_app_role";
REVOKE ALL PRIVILEGES ON ALL FUNCTIONS IN SCHEMA public FROM :"nexus_ops_app_role";
REVOKE ALL PRIVILEGES ON SCHEMA nexus_ops FROM :"nexus_ops_app_role";
GRANT USAGE ON SCHEMA nexus_ops TO :"nexus_ops_app_role";

CREATE TABLE IF NOT EXISTS nexus_ops.incoming_emails (
  email_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  source TEXT NOT NULL CHECK (btrim(source) <> ''),
  message_id TEXT NOT NULL CHECK (btrim(message_id) <> ''),
  sender TEXT NOT NULL CHECK (btrim(sender) <> ''),
  subject TEXT NOT NULL DEFAULT '',
  body TEXT NOT NULL DEFAULT '',
  received_at TIMESTAMPTZ NOT NULL,
  has_attachments BOOLEAN NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT uq_incoming_emails_source_message UNIQUE (source, message_id)
);

CREATE TABLE IF NOT EXISTS nexus_ops.rejected_inputs (
  rejected_input_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  source TEXT NOT NULL CHECK (btrim(source) <> ''),
  message_id TEXT NULL CHECK (message_id IS NULL OR btrim(message_id) <> ''),
  received_at_raw TEXT NULL,
  error_codes TEXT[] NOT NULL CHECK (cardinality(error_codes) > 0),
  error_details JSONB NOT NULL DEFAULT '[]'::jsonb CHECK (jsonb_typeof(error_details) = 'array'),
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE IF NOT EXISTS nexus_ops.processing_events (
  event_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  event_type TEXT NOT NULL CHECK (event_type IN ('email_persisted', 'email_duplicate', 'email_rejected')),
  status TEXT NOT NULL CHECK (status IN ('accepted', 'duplicate', 'rejected')),
  source TEXT NOT NULL CHECK (btrim(source) <> ''),
  message_id TEXT NULL CHECK (message_id IS NULL OR btrim(message_id) <> ''),
  incoming_email_id BIGINT NULL REFERENCES nexus_ops.incoming_emails (email_id) ON DELETE SET NULL,
  details JSONB NOT NULL DEFAULT '{}'::jsonb CHECK (jsonb_typeof(details) = 'object'),
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE INDEX IF NOT EXISTS idx_incoming_emails_received_at
  ON nexus_ops.incoming_emails (received_at);
CREATE INDEX IF NOT EXISTS idx_incoming_emails_created_at
  ON nexus_ops.incoming_emails (created_at);
CREATE INDEX IF NOT EXISTS idx_rejected_inputs_created_at
  ON nexus_ops.rejected_inputs (created_at);
CREATE INDEX IF NOT EXISTS idx_processing_events_created_at
  ON nexus_ops.processing_events (created_at);
CREATE INDEX IF NOT EXISTS idx_processing_events_source_message
  ON nexus_ops.processing_events (source, message_id);
CREATE INDEX IF NOT EXISTS idx_processing_events_status
  ON nexus_ops.processing_events (status);

CREATE OR REPLACE FUNCTION nexus_ops.persist_valid_email(
  p_source TEXT,
  p_message_id TEXT,
  p_sender TEXT,
  p_subject TEXT,
  p_body TEXT,
  p_received_at TIMESTAMPTZ,
  p_has_attachments BOOLEAN
)
RETURNS TABLE (
  processing_status TEXT,
  incoming_email_id BIGINT,
  processing_event_id BIGINT
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = nexus_ops, pg_catalog
AS $function$
DECLARE
  v_email_id BIGINT;
  v_event_id BIGINT;
  v_status TEXT;
  v_event_type TEXT;
BEGIN
  INSERT INTO nexus_ops.incoming_emails (
    source,
    message_id,
    sender,
    subject,
    body,
    received_at,
    has_attachments
  )
  VALUES (
    btrim(p_source),
    btrim(p_message_id),
    lower(btrim(p_sender)),
    coalesce(p_subject, ''),
    coalesce(p_body, ''),
    p_received_at,
    p_has_attachments
  )
  ON CONFLICT (source, message_id) DO NOTHING
  RETURNING email_id INTO v_email_id;

  IF v_email_id IS NULL THEN
    SELECT email_id
      INTO v_email_id
      FROM nexus_ops.incoming_emails
     WHERE source = btrim(p_source)
       AND message_id = btrim(p_message_id);
    v_status := 'duplicate';
    v_event_type := 'email_duplicate';
  ELSE
    v_status := 'accepted';
    v_event_type := 'email_persisted';
  END IF;

  INSERT INTO nexus_ops.processing_events (
    event_type,
    status,
    source,
    message_id,
    incoming_email_id,
    details
  )
  VALUES (
    v_event_type,
    v_status,
    btrim(p_source),
    btrim(p_message_id),
    v_email_id,
    jsonb_build_object('has_attachments', p_has_attachments)
  )
  RETURNING event_id INTO v_event_id;

  RETURN QUERY SELECT v_status, v_email_id, v_event_id;
END;
$function$;

CREATE OR REPLACE FUNCTION nexus_ops.record_rejected_input(
  p_source TEXT,
  p_message_id TEXT,
  p_received_at_raw TEXT,
  p_error_codes TEXT[],
  p_error_details JSONB
)
RETURNS TABLE (
  processing_status TEXT,
  rejected_input_id BIGINT,
  processing_event_id BIGINT
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = nexus_ops, pg_catalog
AS $function$
DECLARE
  v_rejected_id BIGINT;
  v_event_id BIGINT;
BEGIN
  INSERT INTO nexus_ops.rejected_inputs (
    source,
    message_id,
    received_at_raw,
    error_codes,
    error_details
  )
  VALUES (
    coalesce(nullif(btrim(p_source), ''), 'unknown'),
    nullif(btrim(p_message_id), ''),
    p_received_at_raw,
    p_error_codes,
    coalesce(p_error_details, '[]'::jsonb)
  )
  RETURNING rejected_inputs.rejected_input_id INTO v_rejected_id;

  INSERT INTO nexus_ops.processing_events (
    event_type,
    status,
    source,
    message_id,
    details
  )
  VALUES (
    'email_rejected',
    'rejected',
    coalesce(nullif(btrim(p_source), ''), 'unknown'),
    nullif(btrim(p_message_id), ''),
    jsonb_build_object(
      'error_codes', p_error_codes,
      'error_count', cardinality(p_error_codes)
    )
  )
  RETURNING processing_events.event_id INTO v_event_id;

  RETURN QUERY SELECT 'rejected'::TEXT, v_rejected_id, v_event_id;
END;
$function$;

-- Functions are the only application write surface. No direct table access is granted.
REVOKE ALL PRIVILEGES ON ALL TABLES IN SCHEMA nexus_ops FROM :"nexus_ops_app_role";
REVOKE ALL PRIVILEGES ON ALL SEQUENCES IN SCHEMA nexus_ops FROM :"nexus_ops_app_role";
REVOKE ALL PRIVILEGES ON FUNCTION nexus_ops.persist_valid_email(TEXT, TEXT, TEXT, TEXT, TEXT, TIMESTAMPTZ, BOOLEAN) FROM PUBLIC;
REVOKE ALL PRIVILEGES ON FUNCTION nexus_ops.record_rejected_input(TEXT, TEXT, TEXT, TEXT[], JSONB) FROM PUBLIC;
REVOKE ALL PRIVILEGES ON FUNCTION nexus_ops.persist_valid_email(TEXT, TEXT, TEXT, TEXT, TEXT, TIMESTAMPTZ, BOOLEAN) FROM :"nexus_ops_app_role";
REVOKE ALL PRIVILEGES ON FUNCTION nexus_ops.record_rejected_input(TEXT, TEXT, TEXT, TEXT[], JSONB) FROM :"nexus_ops_app_role";
GRANT EXECUTE ON FUNCTION nexus_ops.persist_valid_email(TEXT, TEXT, TEXT, TEXT, TEXT, TIMESTAMPTZ, BOOLEAN) TO :"nexus_ops_app_role";
GRANT EXECUTE ON FUNCTION nexus_ops.record_rejected_input(TEXT, TEXT, TEXT, TEXT[], JSONB) TO :"nexus_ops_app_role";

COMMIT;
\set QUIET 0
