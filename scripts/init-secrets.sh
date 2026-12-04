#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
template_path="$repo_root/.env.example"
env_path="$repo_root/.env"

if [[ -e "$env_path" ]]; then
  echo ".env already exists. Refusing to overwrite local secrets." >&2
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
  "$template_path" > "$env_path"

chmod 600 "$env_path"
echo "Created $env_path with fresh local secrets."
echo "Keep .env private and back up N8N_ENCRYPTION_KEY separately."
