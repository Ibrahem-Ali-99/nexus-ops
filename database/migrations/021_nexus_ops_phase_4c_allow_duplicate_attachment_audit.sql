\set ON_ERROR_STOP on
\set QUIET 1
\getenv nexus_ops_app_role NEXUS_OPS_DB_ROLE
\if :{?nexus_ops_app_role}
\else
\quit 3
\endif
BEGIN;

-- Multiple Gmail messages may contain the same document. Keep each attachment
-- audit record while using invoice_documents.sha256 as the canonical document
-- dedupe key.
DROP INDEX IF EXISTS nexus_ops.uq_gmail_attachment_sha256;
CREATE INDEX IF NOT EXISTS ix_gmail_attachment_sha256
  ON nexus_ops.gmail_attachment_intake (sha256) WHERE sha256 IS NOT NULL;

COMMIT;
\set QUIET 0
