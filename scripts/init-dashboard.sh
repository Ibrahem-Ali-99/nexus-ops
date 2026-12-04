#!/usr/bin/env bash
# POSIX dashboard secret bootstrap (Linux-first). Optional COMPOSE args for greenfield.
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root"

env_file="${NEXUS_OPS_ENV_FILE:-.env}"
compose_file="${NEXUS_OPS_COMPOSE_FILE:-compose.yaml}"
project_name="${NEXUS_OPS_COMPOSE_PROJECT:-nexus-ops}"
local_dir="${NEXUS_OPS_DASHBOARD_LOCAL:-.dashboard-local}"

[[ -f "$env_file" ]] || { echo "$env_file is required" >&2; exit 1; }
set -a
# shellcheck disable=SC1090
source "$env_file"
set +a
: "${POSTGRES_USER:?POSTGRES_USER is required}"
: "${POSTGRES_DB:?POSTGRES_DB is required}"

if [[ -d "$local_dir" && "${1:-}" != "--rotate" ]]; then
  echo "Dashboard secrets already exist in $local_dir. Pass --rotate to recreate." >&2
  exit 1
fi

mkdir -p "$local_dir/runtime"
chmod 700 "$local_dir" "$local_dir/runtime" || true

operator_password="$(openssl rand -hex 24)"
database_password="$(openssl rand -hex 32)"
salt_hex="$(openssl rand -hex 16)"

# Match Windows init-dashboard.ps1 PBKDF2-HMAC-SHA256 / 600000 / 32 bytes.
verifier="$(OPERATOR_PASSWORD="$operator_password" SALT_HEX="$salt_hex" python3 - <<'PY'
import hashlib, os
password = os.environ["OPERATOR_PASSWORD"].encode()
salt = bytes.fromhex(os.environ["SALT_HEX"])
dk = hashlib.pbkdf2_hmac("sha256", password, salt, 600000, dklen=32)
print(f"{salt.hex()}:{dk.hex()}")
PY
)"

printf '%s' "$operator_password" > "$local_dir/operator-password.txt"
printf '%s' "$verifier" > "$local_dir/runtime/operator-verifier"
printf '%s' "$database_password" > "$local_dir/runtime/database-password"
chmod 600 "$local_dir/operator-password.txt" "$local_dir/runtime/"* || true

compose() {
  docker compose --project-name "$project_name" --env-file "$env_file" -f "$compose_file" "$@"
}

printf "ALTER ROLE nexus_dashboard LOGIN PASSWORD '%s';\n" "$database_password" | \
  compose exec -T postgres psql -q -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -f -

echo "Dashboard credentials provisioned in $local_dir"
