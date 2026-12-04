"""Create .env.9b-greenfield with fresh secrets (portable; does not touch .env)."""
from __future__ import annotations

import re
import secrets
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
TEMPLATE = ROOT / ".env.example"
TARGET = ROOT / ".env.9b-greenfield"


def main() -> int:
    if TARGET.exists():
        raise SystemExit(".env.9b-greenfield already exists. Refusing to overwrite.")
    text = TEMPLATE.read_text(encoding="utf-8")
    replacements = {
        "POSTGRES_PASSWORD": secrets.token_hex(24),
        "POSTGRES_NON_ROOT_PASSWORD": secrets.token_hex(24),
        "NEXUS_OPS_DB_PASSWORD": secrets.token_hex(24),
        "N8N_ENCRYPTION_KEY": secrets.token_hex(32),
        "ESPOCRM_DB_ROOT_PASSWORD": secrets.token_hex(24),
        "ESPOCRM_DB_PASSWORD": secrets.token_hex(24),
        "ESPOCRM_ADMIN_PASSWORD": secrets.token_hex(24),
        "N8N_HOST_PORT": "5779",
        "ESPOCRM_HOST_PORT": "5780",
        "DASHBOARD_HOST_PORT": "5790",
    }
    for key, value in replacements.items():
        pattern = re.compile(rf"^{key}=.*$", re.M)
        if pattern.search(text):
            text = pattern.sub(f"{key}={value}", text)
        else:
            text += f"\n{key}={value}\n"
    TARGET.write_text(text, encoding="utf-8", newline="\n")
    try:
        TARGET.chmod(0o600)
    except OSError:
        pass
    print(f"Created {TARGET.name} for project nexus-ops-9b-greenfield")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
