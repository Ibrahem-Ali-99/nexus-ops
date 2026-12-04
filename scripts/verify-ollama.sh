#!/usr/bin/env bash
# Portable Ollama verification (Linux-first). Uses compose project labels, not fixed container names.
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root"

env_file="${NEXUS_OPS_ENV_FILE:-.env}"
compose_file="${NEXUS_OPS_COMPOSE_FILE:-compose.yaml}"
project_name="${NEXUS_OPS_COMPOSE_PROJECT:-nexus-ops}"
model="${OLLAMA_MODEL:-qwen3:8b}"
expected_digest="${OLLAMA_MODEL_DIGEST:-sha256:500a1f067a9f782620b40bee6f7b0c89e17ae61f686b92c24933e4ca4b2b8b41}"

compose() {
  docker compose --project-name "$project_name" --env-file "$env_file" -f "$compose_file" "$@"
}

container_id="$(compose ps -q ollama)"
[[ -n "$container_id" ]] || { echo "Ollama service is not running for project $project_name" >&2; exit 1; }

health="$(docker inspect --format '{{.State.Health.Status}}' "$container_id")"
[[ "$health" == "healthy" ]] || { echo "Ollama health=$health" >&2; exit 1; }

compose exec -T ollama ollama list
show="$(compose exec -T ollama ollama show "$model" --modelfile || true)"
echo "$show"
if [[ -n "$expected_digest" ]]; then
  if ! grep -q "${expected_digest#sha256:}" <<<"$show" && ! compose exec -T ollama ollama list | grep -q "$model"; then
    echo "Unable to confirm model $model presence" >&2
    exit 1
  fi
fi

if command -v nvidia-smi >/dev/null 2>&1; then
  nvidia-smi || true
else
  echo "nvidia-smi not available on host; skip GPU host probe (container may still use GPU runtime)."
fi

echo "Ollama verification completed for project=$project_name model=$model"
