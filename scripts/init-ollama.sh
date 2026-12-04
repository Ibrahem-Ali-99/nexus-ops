#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root"

model="${OLLAMA_MODEL:-qwen3:8b}"

echo 'Starting the NEXUS OPS Ollama service without publishing port 11434...'
docker compose up -d ollama

deadline=$(( $(date +%s) + 180 ))
while true; do
  health="$(docker inspect --format '{{.State.Health.Status}}' nexus-ops-ollama-1 2>/dev/null || true)"
  if [[ "$health" == 'healthy' ]]; then break; fi
  if (( $(date +%s) >= deadline )); then
    echo "Ollama did not become healthy. Last status: ${health:-unknown}" >&2
    exit 1
  fi
  sleep 5
done

echo "Pulling $model into the persistent NEXUS OPS model volume..."
docker compose exec -T ollama ollama pull "$model"
echo 'Installed model metadata:'
docker compose exec -T ollama ollama show "$model" --modelfile
echo 'Installed model list:'
docker compose exec -T ollama ollama list
echo 'Ollama initialization completed.'
