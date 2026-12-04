#!/usr/bin/env python3
"""Export sanitized precomputed dashboard fixtures for Phase 9F public showcase.

Reads the greenfield loopback dashboard only. Never writes to operational stacks.
Does not deploy publicly.
"""

from __future__ import annotations

import hashlib
import json
import re
import sys
from datetime import datetime, timezone
from pathlib import Path
from typing import Any
from urllib.error import HTTPError, URLError
from urllib.parse import parse_qsl, urlencode, urlsplit

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))

from phase_9e_common import dashboard_login, dashboard_port  # noqa: E402

OUT = ROOT / "dashboard" / "public" / "showcase-data"
ORIGINS = ("live", "all", "synthetic", "historical", "unattributed")
DAYS = ("7", "30", "90", "0")
RESOURCES = (
    "email", "invoice", "sale", "ticket", "review", "approval",
    "audit", "crm", "notification", "error",
)

EMAIL_RE = re.compile(r"[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}", re.I)
IPV4_RE = re.compile(r"\b(?:\d{1,3}\.){3}\d{1,3}\b")
PATH_RE = re.compile(r"(?i)(?:[A-Z]:\\|\\\\|/home/|/Users/|/var/lib/|/opt/)[^\s\"']+")
SECRETISH = re.compile(
    r"(?i)\b(password|passwd|secret|token|api[_-]?key|authorization|bearer|postgres://|mongodb://)\b"
)
HOSTISH = re.compile(
    r"(?i)\b(localhost|127\.0\.0\.1|0\.0\.0\.0|nexus-ops|greenfield|espocrm|ollama|n8n)[:.]?\b"
)

SUPPLIER_POOL = (
    "Showcase Industrial Supply",
    "Northwind Fixture Co",
    "Cedar Ridge Parts",
    "Harborline Logistics",
    "Summit Office Materials",
)
CUSTOMER_POOL = (
    "Jordan Lee",
    "Sam Rivera",
    "Casey Nguyen",
    "Avery Brooks",
    "Riley Chen",
)
ORG_POOL = (
    "Showcase Analytics Ltd",
    "Redwood Pilot Group",
    "Lumen Field Services",
    "Beacon Manufacturing",
    "Orbit Support Desk",
)


def stable_pick(value: str, pool: tuple[str, ...]) -> str:
    digest = hashlib.sha256(value.encode("utf-8")).hexdigest()
    return pool[int(digest[:8], 16) % len(pool)]


def sanitize_string(value: str) -> str:
    text = EMAIL_RE.sub("operator@showcase.example", value)
    text = IPV4_RE.sub("0.0.0.0", text)
    text = PATH_RE.sub("[redacted-path]", text)
    if SECRETISH.search(text):
        text = "[redacted]"
    text = text.replace("nexus-ops-9b-greenfield", "showcase-fixture")
    text = text.replace("nexus-ops", "showcase")
    return text


def sanitize(node: Any, key: str | None = None) -> Any:
    if isinstance(node, dict):
        out: dict[str, Any] = {}
        for child_key, child in node.items():
            out[child_key] = sanitize(child, child_key)
        return out
    if isinstance(node, list):
        return [sanitize(item, key) for item in node]
    if isinstance(node, str):
        lowered = (key or "").lower()
        if lowered in {"supplier", "vendor"}:
            return stable_pick(node, SUPPLIER_POOL)
        if lowered in {"customer", "contact", "actor"} and "@" not in node and " " in node:
            return stable_pick(node, CUSTOMER_POOL)
        if lowered in {"organization", "company", "account"}:
            return stable_pick(node, ORG_POOL)
        if lowered in {"email", "from", "to", "reply_to"} and "@" in node:
            return "correspondent@showcase.example"
        if lowered in {"workflow", "name"} and HOSTISH.search(node):
            return sanitize_string(node)
        return sanitize_string(node)
    return node


def rewrite_health(payload: dict[str, Any], stamped: str) -> dict[str, Any]:
    services = []
    for row in payload.get("services") or []:
        services.append(
            {
                "name": row.get("name"),
                "status": "not_probed",
                "checked_at": stamped,
                "last_success_at": None,
            }
        )
    return {
        "services": services,
        "showcase": {
            "mode": "precomputed",
            "live_services": False,
            "note": "Public showcase serves a frozen health snapshot. Live infrastructure is not connected.",
        },
    }


def fetch_json(opener, base: str, path: str) -> Any:
    url = base.rstrip("/") + "/" + path.lstrip("/")
    with opener.open(url, timeout=90) as response:
        return json.loads(response.read().decode("utf-8"))


def route_key(path: str) -> str:
    split = urlsplit(path if "://" not in path else path)
    raw = split.path
    if raw.startswith("api/"):
        raw = raw[4:]
    elif raw.startswith("/api/"):
        raw = raw[5:]
    query = urlencode(sorted(parse_qsl(split.query, keep_blank_values=True)))
    return raw + (("?" + query) if query else "")


def file_for(key: str) -> str:
    digest = hashlib.sha256(key.encode("utf-8")).hexdigest()[:16]
    safe = re.sub(r"[^a-zA-Z0-9]+", "-", key).strip("-")[:80] or "route"
    return f"routes/{safe}-{digest}.json"


def store(routes: dict[str, str], key: str, payload: Any) -> None:
    relative = file_for(key)
    target = OUT / relative
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_text(json.dumps(payload, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    routes[key] = relative.replace("\\", "/")


def main() -> int:
    stamped = datetime.now(timezone.utc).replace(microsecond=0).isoformat()
    if OUT.exists():
        for path in OUT.rglob("*"):
            if path.is_file():
                path.unlink()
    OUT.mkdir(parents=True, exist_ok=True)
    (OUT / "routes").mkdir(exist_ok=True)

    opener = dashboard_login()
    base = f"http://127.0.0.1:{dashboard_port()}"
    routes: dict[str, str] = {}
    # Preserve first-seen order (newest-first from workspace lists) so page-1 rows have details.
    record_ids: dict[str, list[int]] = {name: [] for name in RESOURCES}
    errors: list[str] = []

    def capture(path: str, transform=None) -> Any | None:
        key = route_key(path if path.startswith("api/") else "api/" + path)
        try:
            payload = fetch_json(opener, base, path if path.startswith("api/") else "api/" + path)
        except (HTTPError, URLError, TimeoutError, json.JSONDecodeError) as exc:
            errors.append(f"{path}: {exc}")
            return None
        payload = sanitize(payload)
        if transform:
            payload = transform(payload)
        store(routes, key, payload)
        return payload

    capture("session")
    capture("health", lambda payload: rewrite_health(payload, stamped))

    for origin in ORIGINS:
        for days in DAYS:
            qs = urlencode({"origin": origin, "days": days})
            capture(f"overview?{qs}")
            capture(f"activity?{qs}&limit=6")
            capture(f"activity?{qs}&limit=10")
            capture(f"opportunities?{qs}")
            capture(f"monitoring/summary?{qs}")
            capture(f"monitoring/queues?{qs}")
            capture(f"monitoring/traces?{qs}&limit=20")
            capture(f"monitoring/failures?{qs}&limit=20")
            capture(f"monitoring/executions?{qs}&limit=20")
            for resource in RESOURCES:
                list_path = f"workspace/{resource}?{qs}&limit=15&page=1"
                payload = capture(list_path)
                if not payload:
                    continue
                for item in payload.get("items") or []:
                    rid = item.get("record_id")
                    if isinstance(rid, int) and rid not in record_ids[resource]:
                        record_ids[resource].append(rid)
                if payload.get("has_next") and origin == "all" and days == "0":
                    capture(f"workspace/{resource}?{qs}&limit=15&page=2")

    capture("monitoring/incidents")
    capture("monitoring/workflows")

    detail_budget = {
        "email": 12,
        "invoice": 15,
        "sale": 8,
        "ticket": 8,
        "review": 10,
        "approval": 10,
        "audit": 8,
        "crm": 6,
        "notification": 6,
        "error": 4,
    }
    for resource, ids in record_ids.items():
        for record_id in ids[: detail_budget.get(resource, 6)]:
            capture(f"workspace/{resource}/{record_id}?limit=20&page=1")

    def store_actions(resource: str, record_id: int) -> None:
        payload = capture(f"actions/{resource}/{record_id}")
        if isinstance(payload, dict):
            payload["enabled"] = False
            payload["actions"] = []
            payload["showcase_read_only"] = True
            store(routes, route_key(f"api/actions/{resource}/{record_id}"), payload)

    # Approval / action history (read-only). Paths must match ActionResource + UI id rules.
    for record_id in (record_ids.get("ticket") or [])[:8]:
        store_actions("ticket", record_id)
    for record_id in (record_ids.get("crm") or [])[:6]:
        store_actions("crm", record_id)
    for record_id in (record_ids.get("email") or [])[:6]:
        if record_id < 1_000_000_000_000:
            store_actions("routing", record_id)

    review_list = None
    try:
        review_list = fetch_json(
            opener, base, "api/workspace/review?" + urlencode({"origin": "all", "days": "0", "limit": "40", "page": "1"})
        )
    except (HTTPError, URLError, TimeoutError, json.JSONDecodeError) as exc:
        errors.append(f"workspace/review(action-scan): {exc}")
    for item in (review_list or {}).get("items") or []:
        attributes = item.get("attributes") or {}
        if isinstance(attributes.get("approval"), int):
            store_actions("approval", attributes["approval"])
        if isinstance(attributes.get("review_key"), int):
            store_actions("human_review", attributes["review_key"])

    meta = {
        "phase": "9F",
        "kind": "public_showcase_fixtures",
        "generated_at": stamped,
        "source": {
            "project": "nexus-ops-9b-greenfield",
            "dashboard_host": "127.0.0.1 (export only; not published)",
            "label": "Sanitized precomputed records from verified NEXUS OPS workflows",
            "live_ai_workflows": False,
            "acceptance_evidence": "eval/results/phase-9c-acceptance-results.json",
        },
        "disclosure": (
            "This public environment uses precomputed, sanitized business records. "
            "It does not execute live AI workflows and does not connect to operational infrastructure."
        ),
        "links": {
            "github": "https://github.com/Ibrahem-Ali-99/nexus-ops",
            "ci": "https://github.com/Ibrahem-Ali-99/nexus-ops/actions",
            "acceptance": "https://github.com/Ibrahem-Ali-99/nexus-ops/blob/main/docs/phase-9c-end-to-end-acceptance.md",
        },
        "route_count": len(routes),
        "errors": errors,
    }
    (OUT / "meta.json").write_text(json.dumps(meta, indent=2) + "\n", encoding="utf-8")
    manifest = {
        "version": 1,
        "generated_at": stamped,
        "routes": routes,
        "fallback": {
            "session": {"role": "operator", "access": "read_only"},
            "health": rewrite_health({"services": [
                {"name": "PostgreSQL"}, {"name": "n8n"}, {"name": "Ollama"},
                {"name": "EspoCRM"}, {"name": "Dashboard API"},
            ]}, stamped),
        },
    }
    (OUT / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
    print(json.dumps({"ok": not errors, "routes": len(routes), "errors": errors, "out": str(OUT)}, indent=2))
    return 0 if not errors else 1


if __name__ == "__main__":
    raise SystemExit(main())
