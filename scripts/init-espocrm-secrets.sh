#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "$BASH_SOURCE")/.." && pwd)"
env_path="$repo_root/.env"

[[ -f "$env_path" ]] || {
  echo ".env is missing. Run scripts/init-secrets.sh first." >&2
  exit 1
}
command -v openssl >/dev/null 2>&1 || {
  echo "openssl is required to generate local secrets" >&2
  exit 1
}

umask 077
set_env() {
  local name="$1"
  local value="$2"
  if grep -q "^$name=" "$env_path"; then
    if grep -q "^$name=CHANGE_ME_" "$env_path"; then
      sed -i "s#^$name=.*#$name=$value#" "$env_path"
    fi
  else
    printf '%s=%s\n' "$name" "$value" >> "$env_path"
  fi
}

set_env ESPOCRM_HOST_PORT 5680
set_env ESPOCRM_DB_NAME espocrm
set_env ESPOCRM_DB_USER espocrm
set_env ESPOCRM_DB_ROOT_PASSWORD "$(openssl rand -hex 24)"
set_env ESPOCRM_DB_PASSWORD "$(openssl rand -hex 24)"
set_env ESPOCRM_ADMIN_USERNAME admin
set_env ESPOCRM_ADMIN_PASSWORD "$(openssl rand -hex 24)"

chmod 600 "$env_path"
echo "EspoCRM local configuration ensured. Secret values were not printed."
