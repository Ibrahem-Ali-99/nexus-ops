#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
env_file="$repo_root/.env"
migration_directory="$repo_root/database/migrations"

[[ -f "$env_file" ]] || { echo ".env is required" >&2; exit 1; }
[[ -d "$migration_directory" ]] || { echo "Migration directory is missing" >&2; exit 1; }

set -a
# shellcheck disable=SC1090
source "$env_file"
set +a
: "${POSTGRES_USER:?POSTGRES_USER is required in .env}"
: "${NEXUS_OPS_DB_ROLE:?NEXUS_OPS_DB_ROLE is required in .env}"
: "${NEXUS_OPS_DB_PASSWORD:?NEXUS_OPS_DB_PASSWORD is required in .env}"

database_name="${NEXUS_OPS_DATABASE:-${POSTGRES_DB:-n8n}}"
up_to_version="${NEXUS_OPS_MIGRATIONS_UP_TO:-0}"

psql_query() {
  local sql="$1"
  docker compose --env-file "$env_file" exec -T \
    -e "POSTGRES_DB=$database_name" \
    -e NEXUS_OPS_DB_ROLE -e NEXUS_OPS_DB_PASSWORD \
    postgres psql -Atq -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$database_name" -c "$sql"
}

psql_file() {
  docker compose --env-file "$env_file" exec -T \
    -e "POSTGRES_DB=$database_name" \
    -e NEXUS_OPS_DB_ROLE -e NEXUS_OPS_DB_PASSWORD \
    postgres psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$database_name" -f -
}

psql_query "DO \$\$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_namespace WHERE nspname = 'nexus_ops') THEN
    EXECUTE 'CREATE SCHEMA nexus_ops';
  END IF;
END
\$\$;" >/dev/null

if [[ "$(psql_query "SELECT CASE WHEN to_regclass('nexus_ops.schema_migrations') IS NULL THEN 0 ELSE 1 END;")" == "0" ]]; then
psql_query "CREATE TABLE nexus_ops.schema_migrations (
  version INTEGER PRIMARY KEY,
  migration_name TEXT NOT NULL UNIQUE,
  checksum CHAR(64) NOT NULL CHECK (checksum ~ '^[0-9a-f]{64}$'),
  applied_mode TEXT NOT NULL CHECK (applied_mode IN ('applied', 'baseline')),
  applied_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  applied_by TEXT NOT NULL DEFAULT CURRENT_USER
);" >/dev/null
fi

detected_version=0
for check in \
  "to_regclass('nexus_ops.incoming_emails') IS NOT NULL AND to_regclass('nexus_ops.processing_events') IS NOT NULL" \
  "to_regclass('nexus_ops.classification_results') IS NOT NULL AND to_regclass('nexus_ops.classification_attempts') IS NOT NULL" \
  "to_regclass('nexus_ops.business_routing_attempts') IS NOT NULL AND to_regclass('nexus_ops.sales_leads') IS NOT NULL" \
  "to_regclass('nexus_ops.approval_requests') IS NOT NULL AND to_regclass('nexus_ops.notification_outbox') IS NOT NULL AND to_regclass('nexus_ops.telegram_polling_state') IS NOT NULL" \
  "to_regprocedure('nexus_ops.resolve_approval_for_telegram(bigint,text,text,bigint,bigint,text,text)') IS NOT NULL" \
  "to_regclass('nexus_ops.telegram_callback_token_policy') IS NOT NULL" \
  "to_regclass('nexus_ops.telegram_callback_token_default_policy') IS NOT NULL" \
  "to_regclass('nexus_ops.telegram_operational_events') IS NOT NULL AND to_regprocedure('nexus_ops.record_telegram_operational_event(text,bigint,text,bigint,text,text,jsonb)') IS NOT NULL"; do
  if [[ "$(psql_query "SELECT CASE WHEN $check THEN 1 ELSE 0 END;")" == "1" ]]; then
    detected_version=$((detected_version + 1))
  fi
done

mapfile -t migration_files < <(find "$migration_directory" -maxdepth 1 -type f -name '*.sql' -printf '%f\n' | sort -V)
(( ${#migration_files[@]} > 0 )) || { echo 'No SQL migrations found' >&2; exit 1; }

for migration_name in "${migration_files[@]}"; do
  [[ "$migration_name" =~ ^([0-9]+)_ ]] || { echo "Invalid migration filename: $migration_name" >&2; exit 1; }
  version=$((10#${BASH_REMATCH[1]}))
  (( up_to_version == 0 || version <= up_to_version )) || continue
  migration_file="$migration_directory/$migration_name"
  checksum="$(sed 's/\r$//' "$migration_file" | sha256sum | awk '{print $1}')"
  tracked="$(psql_query "SELECT migration_name || '|' || checksum || '|' || applied_mode FROM nexus_ops.schema_migrations WHERE version = $version;")"

  if [[ -n "$tracked" ]]; then
    IFS='|' read -r tracked_name tracked_checksum tracked_mode <<< "$tracked"
    [[ "$tracked_name" == "$migration_name" && "$tracked_checksum" == "$checksum" ]] || {
      echo "Migration checksum/name mismatch for version $version" >&2; exit 1;
    }
    echo "Skipped $migration_name ($tracked_mode; checksum verified)."
    continue
  fi

  if (( version <= detected_version )); then
    psql_query "INSERT INTO nexus_ops.schema_migrations (version, migration_name, checksum, applied_mode) VALUES ($version, '$migration_name', '$checksum', 'baseline');" >/dev/null
    echo "Baselined $migration_name (existing schema preserved; checksum recorded)."
    continue
  fi
  (( version == detected_version + 1 )) || { echo "Cannot apply $migration_name: non-contiguous schema state" >&2; exit 1; }

  ledger="INSERT INTO nexus_ops.schema_migrations (version, migration_name, checksum, applied_mode) VALUES ($version, '$migration_name', '$checksum', 'applied');"
  commits="$(grep -Ec '^COMMIT;[[:space:]]*$' "$migration_file" || true)"
  if [[ "$commits" == 1 ]]; then
    awk -v ledger="$ledger" '/^COMMIT;[[:space:]]*$/ { print ledger } { print }' "$migration_file" | psql_file
  elif [[ "$commits" == 0 ]] && ! grep -Eq '^[[:space:]]*(BEGIN|ROLLBACK);[[:space:]]*$' "$migration_file"; then
    { printf '%s\n' 'BEGIN;'; cat "$migration_file"; printf '\n%s\n' "$ledger" 'COMMIT;'; } | psql_file
  else
    echo "Cannot record $migration_name in one migration transaction." >&2
    exit 1
  fi
  detected_version=$version
  echo "Applied $migration_name (checksum recorded)."
done

echo "NEXUS OPS migrations verified through version $detected_version in database '$database_name'."
