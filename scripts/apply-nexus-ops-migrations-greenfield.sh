#!/usr/bin/env bash
# Apply NEXUS OPS migrations against the Phase 9B greenfield Compose project only.
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root"

env_file="${NEXUS_OPS_ENV_FILE:-.env.9b-greenfield}"
compose_file="${NEXUS_OPS_COMPOSE_FILE:-compose.greenfield-9b.yaml}"
project_name="${NEXUS_OPS_COMPOSE_PROJECT:-nexus-ops-9b-greenfield}"
migration_directory="$repo_root/database/migrations"

[[ -f "$env_file" ]] || { echo "$env_file is required" >&2; exit 1; }
[[ -f "$compose_file" ]] || { echo "$compose_file is required" >&2; exit 1; }

py -3 "$repo_root/scripts/docker_resource_guard.py" assert-greenfield >/dev/null

set -a
# shellcheck disable=SC1090
source "$env_file"
set +a
: "${POSTGRES_USER:?POSTGRES_USER is required}"
: "${NEXUS_OPS_DB_ROLE:?NEXUS_OPS_DB_ROLE is required}"
: "${NEXUS_OPS_DB_PASSWORD:?NEXUS_OPS_DB_PASSWORD is required}"

database_name="${NEXUS_OPS_DATABASE:-${POSTGRES_DB:-n8n}}"
up_to_version="${NEXUS_OPS_MIGRATIONS_UP_TO:-0}"

compose() {
  docker compose --project-name "$project_name" --env-file "$env_file" -f "$compose_file" "$@"
}

psql_query() {
  local sql="$1"
  compose exec -T \
    -e "POSTGRES_DB=$database_name" \
    -e NEXUS_OPS_DB_ROLE -e NEXUS_OPS_DB_PASSWORD \
    postgres psql -Atq -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$database_name" -c "$sql"
}

psql_file() {
  compose exec -T \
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
    IFS='|' read -r tracked_name tracked_checksum tracked_mode <<<"$tracked"
    [[ "$tracked_name" == "$migration_name" && "$tracked_checksum" == "$checksum" ]] || {
      echo "Migration ledger mismatch at $version" >&2
      exit 1
    }
    echo "skip $migration_name ($tracked_mode)"
    continue
  fi
  echo "apply $migration_name"
  sed 's/\r$//' "$migration_file" | psql_file >/dev/null
  psql_query "INSERT INTO nexus_ops.schema_migrations(version, migration_name, checksum, applied_mode)
              VALUES ($version, '$migration_name', '$checksum', 'applied');" >/dev/null
done

tip="$(psql_query "SELECT COALESCE(MAX(version),0) FROM nexus_ops.schema_migrations;")"
echo "greenfield migrations complete tip=$tip project=$project_name"
