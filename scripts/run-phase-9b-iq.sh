#!/usr/bin/env bash
# Linux-first wrapper for Phase 9B isolated greenfield IQ.
set -euo pipefail
repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root"
python3 scripts/docker_resource_guard.py assert-greenfield
python3 scripts/run_phase_9b_iq.py
