# Phase 2.2 — Database Preparation

## Scope

This phase prepares database persistence for NEXUS OPS without modifying the existing n8n workflow. The workflow remains inactive and unpublished.

## Database and role

- Database: `n8n` (the existing private Compose PostgreSQL database)
- Isolated schema: `nexus_ops`
- Application role: `nexus_ops_app`
- Password variable: `NEXUS_OPS_DB_PASSWORD` in the local ignored `.env`
- Role variable: `NEXUS_OPS_DB_ROLE` in the local ignored `.env`

The role is separate from n8n's database role and is configured as `NOSUPERUSER`, `NOCREATEDB`, `NOCREATEROLE`, `NOINHERIT`, `NOREPLICATION`, and `NOBYPASSRLS`. Its only schema privilege is `USAGE` on `nexus_ops`; it has no direct table or sequence privileges. Persistence is exposed through two narrowly scoped `SECURITY DEFINER` functions.

PostgreSQL remains private to the Compose network. The database has no host port mapping.

## Schema

### `nexus_ops.incoming_emails`

Stores valid normalized emails. It includes sender, subject, body, received timestamp, attachment flag, source, message ID, and lifecycle timestamps. The unique constraint on `(source, message_id)` is the atomic duplicate-prevention boundary.

### `nexus_ops.rejected_inputs`

Stores rejected-input metadata without copying the email body or sender. It keeps source, optional message ID, raw timestamp text, error codes, and structured validation error details.

### `nexus_ops.processing_events`

Stores low-sensitivity processing events with `accepted`, `duplicate`, or `rejected` status. Event details contain operational metadata such as error codes or attachment presence, not email content.

Indexes cover received time, creation time, source/message lookup, and event status.

## Database functions

- `nexus_ops.persist_valid_email(...)`: inserts a valid email with `ON CONFLICT (source, message_id) DO NOTHING`, then records either `email_persisted`/`accepted` or `email_duplicate`/`duplicate` in the same transaction. Concurrent submissions are serialized by the unique constraint.
- `nexus_ops.record_rejected_input(...)`: records a rejected-input summary and corresponding `email_rejected`/`rejected` event in one transaction.

If either function fails, its transaction fails; callers must not report success.

## Reproducible migration mechanism

- `scripts/apply-nexus-ops-migrations.ps1` is the Windows runner; `scripts/apply-nexus-ops-migrations.sh` is the POSIX runner.
- The runners create `nexus_ops.schema_migrations`, record one normalized-SQL SHA-256 checksum per version, and skip already-tracked migrations only after validating name and checksum.
- A database that predates tracking is structurally baselined for the versions whose objects already exist. This preserves data and avoids replaying historical constraint migrations against newer rows.
- New versions must be applied strictly in numeric order. Editing an applied migration fails checksum validation; changes require a new migration file.

The runners pass the role settings into the private PostgreSQL container without printing the password. The migration uses psql environment variables and never contains a secret.

## Verification

- Initial migration created the isolated role, schema, tables, indexes, functions, and grants.
- Repeated migration execution is safe because completed versions are checksum-verified and skipped; historical SQL is not replayed.
- Legacy databases are upgraded by baseline recording for existing versions, followed by normal application of only missing versions.
- Application-role connectivity succeeded as `nexus_ops_app` against `n8n`.
- Synthetic function checks returned `accepted`, then `duplicate`, and `rejected` as expected.
- Two concurrent submissions for the same `(source, message_id)` returned exactly one `accepted` and one `duplicate`.
- Direct application-role `SELECT` and `INSERT` privileges on `nexus_ops.incoming_emails` are false; function execution is true.
- Direct access to the n8n internal `public.workflow_entity` table was denied as expected.
- Synthetic verification rows were removed; final synthetic row counts were zero.
- `.env` is ignored by Git; only the placeholder variable is tracked in `.env.example`.

## n8n credential configuration

After this preparation, create a credential manually in n8n because no credential-management MCP tool is available:

- Credential type: `Postgres`
- Name: `NEXUS OPS PostgreSQL`
- Host: `postgres`
- Port: `5432`
- Database: `n8n`
- User: `nexus_ops_app`
- Password: the local `.env` value of `NEXUS_OPS_DB_PASSWORD`
- SSL: disabled for the private Compose network

Do not use the n8n database role for workflow business-data access. Phase 2.2 workflow modification is intentionally deferred until this credential exists in n8n.
