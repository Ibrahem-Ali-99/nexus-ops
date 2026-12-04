#!/usr/bin/env bash
# Create .env.9b-greenfield with fresh secrets and non-colliding loopback ports.
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
template_path="$repo_root/.env.example"
env_path="$repo_root/.env.9b-greenfield"

if [[ -e "$env_path" ]]; then
  echo ".env.9b-greenfield already exists. Refusing to overwrite." >&2
  exit 1
fi

command -v openssl >/dev/null 2>&1 || {
  echo "openssl is required to generate local secrets" >&2
  exit 1
}

umask 077
postgres_password="$(openssl rand -hex 24)"
n8n_database_password="$(openssl rand -hex 24)"
nexus_ops_password="$(openssl rand -hex 24)"
n8n_encryption_key="$(openssl rand -hex 32)"
espocrm_db_root_password="$(openssl rand -hex 24)"
espocrm_db_password="$(openssl rand -hex 24)"
espocrm_admin_password="$(openssl rand -hex 24)"

sed \
  -e "s/^POSTGRES_PASSWORD=.*/POSTGRES_PASSWORD=$postgres_password/" \
  -e "s/^POSTGRES_NON_ROOT_PASSWORD=.*/POSTGRES_NON_ROOT_PASSWORD=$n8n_database_password/" \
  -e "s/^NEXUS_OPS_DB_PASSWORD=.*/NEXUS_OPS_DB_PASSWORD=$nexus_ops_password/" \
  -e "s/^N8N_ENCRYPTION_KEY=.*/N8N_ENCRYPTION_KEY=$n8n_encryption_key/" \
  -e "s/^ESPOCRM_DB_ROOT_PASSWORD=.*/ESPOCRM_DB_ROOT_PASSWORD=$espocrm_db_root_password/" \
  -e "s/^ESPOCRM_DB_PASSWORD=.*/ESPOCRM_DB_PASSWORD=$espocrm_db_password/" \
  -e "s/^ESPOCRM_ADMIN_PASSWORD=.*/ESPOCRM_ADMIN_PASSWORD=$espocrm_admin_password/" \
  -e "s/^N8N_HOST_PORT=.*/N8N_HOST_PORT=5779/" \
  -e "s/^ESPOCRM_HOST_PORT=.*/ESPOCRM_HOST_PORT=5780/" \
  -e "s/^DASHBOARD_HOST_PORT=.*/DASHBOARD_HOST_PORT=5790/" \
  "$template_path" > "$env_path"

# Ensure ports exist even if .env.example lacks them.
grep -q '^N8N_HOST_PORT=' "$env_path" || echo 'N8N_HOST_PORT=5779' >> "$env_path"
grep -q '^ESPOCRM_HOST_PORT=' "$env_path" || echo 'ESPOCRM_HOST_PORT=5780' >> "$env_path"
grep -q '^DASHBOARD_HOST_PORT=' "$env_path" || echo 'DASHBOARD_HOST_PORT=5790' >> "$env_path"

chmod 600 "$env_path"
echo "Created $env_path for isolated greenfield project nexus-ops-9b-greenfield."
