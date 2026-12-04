#!/usr/bin/env python3
"""Create .env.9d-ci for disposable CI IQ (never overwrites operational .env)."""
from __future__ import annotations

import re
import secrets
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
TEMPLATE = ROOT / ".env.example"
TARGET = ROOT / ".env.9d-ci"


def main() -> int:
    force = "--force" in sys.argv
    if TARGET.exists() and not force:
        print(f"{TARGET.name} exists; refusing to overwrite (pass --force)")
        return 0
    text = TEMPLATE.read_text(encoding="utf-8")
    replacements = {
        "POSTGRES_PASSWORD": secrets.token_hex(24),
        "POSTGRES_NON_ROOT_PASSWORD": secrets.token_hex(24),
        "NEXUS_OPS_DB_PASSWORD": secrets.token_hex(24),
        "N8N_ENCRYPTION_KEY": secrets.token_hex(32),
        "ESPOCRM_DB_ROOT_PASSWORD": secrets.token_hex(24),
        "ESPOCRM_DB_PASSWORD": secrets.token_hex(24),
        "ESPOCRM_ADMIN_PASSWORD": secrets.token_hex(24),
        # Prefer ports that do not collide with operational (5679/5680/5690)
        # or Phase 9B greenfield (5779/5780/5790) when validating locally.
        "N8N_HOST_PORT": "5879",
        "ESPOCRM_HOST_PORT": "5880",
        "DASHBOARD_HOST_PORT": "5890",
    }
    for key, value in replacements.items():
        pattern = re.compile(rf"^{key}=.*$", re.M)
        if pattern.search(text):
            text = pattern.sub(f"{key}={value}", text)
        else:
            text += f"\n{key}={value}\n"
    # Marker for CI project
    if "NEXUS_OPS_CI_PROJECT=" not in text:
        text += "\nNEXUS_OPS_CI_PROJECT=nexus-ops-9d-ci\n"
    TARGET.write_text(text, encoding="utf-8", newline="\n")
    try:
        TARGET.chmod(0o600)
    except OSError:
        pass
    print(f"Wrote {TARGET.name}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
