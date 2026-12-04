#!/usr/bin/env bash
set -euo pipefail

# This script runs only during first-time PostgreSQL initialization.
# n8n uses a dedicated database user instead of the PostgreSQL bootstrap user.

if [[ -z "${POSTGRES_NON_ROOT_USER:-}" || -z "${POSTGRES_NON_ROOT_PASSWORD:-}" ]]; then
  echo "POSTGRES_NON_ROOT_USER and POSTGRES_NON_ROOT_PASSWORD are required" >&2
  exit 1
fi

psql -v ON_ERROR_STOP=1 \
  --username "${POSTGRES_USER}" \
  --dbname "${POSTGRES_DB}" \
  --variable="n8n_db=${POSTGRES_DB}" \
  --variable="n8n_user=${POSTGRES_NON_ROOT_USER}" <<'EOSQL'
\getenv n8n_password POSTGRES_NON_ROOT_PASSWORD
CREATE USER :"n8n_user" WITH PASSWORD :'n8n_password';
GRANT ALL PRIVILEGES ON DATABASE :"n8n_db" TO :"n8n_user";
GRANT CREATE ON SCHEMA public TO :"n8n_user";
EOSQL
