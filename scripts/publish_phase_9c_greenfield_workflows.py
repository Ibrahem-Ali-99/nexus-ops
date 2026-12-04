"""Publish greenfield NEXUS OPS child workflows so native executeWorkflow works.

Keeps live Gmail/Telegram publisher workflows inactive. Confined to
nexus-ops-9b-greenfield only.
"""
from __future__ import annotations

import json
import sys
import urllib.error
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
BASE = "http://127.0.0.1:5779"

# Live external publishers must remain inactive in greenfield acceptance.
# Must stay inactive per greenfield invariants / live-boundary policy.
SKIP_ACTIVATE = {
    "8Slynt5QWZyRplji",  # Gmail Ingestion
    "FCYxU2nBBba7BxZR",  # Gmail Attachment Intake
    "BAo8zWQICmtRR0P3",  # Gmail Selective Attachment Retrieval
    "ewD5oN27OCwcmPAv",  # Telegram Notification Dispatch
    "Pk4eQueT4LwS4ce7",  # Telegram Update Polling
    "NxOpsPh5D1CrmJob",  # Controlled CRM Background Recovery (scheduled)
    "NxOpsPh5C2SlaMon",  # Support SLA Monitoring (scheduled)
    "NxOpsPh6C1Rec",  # Dashboard Scoped Recovery helper
    "NxOpsPh6C1Cb",  # Synthetic Callback Resolver helper
    "NxOpsPh6C2Mon",  # Internal Monitoring Evaluation
    "NxOpsPh7ADoc",  # Synthetic Document Verification helper
}


def login() -> str:
    body = json.dumps(
        {
            "emailOrLdapLoginId": "greenfield-owner@example.com",
            "password": "Greenfield-Owner-9b!",
        }
    ).encode()
    req = urllib.request.Request(
        f"{BASE}/rest/login",
        data=body,
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    with urllib.request.urlopen(req, timeout=30) as resp:
        for h in resp.headers.get_all("Set-Cookie") or []:
            if h.startswith("n8n-auth="):
                return h.split(";", 1)[0].split("=", 1)[1]
    raise RuntimeError("n8n login did not return auth cookie")


def api(token: str, method: str, path: str, payload: dict | None = None) -> tuple[int, dict | str]:
    data = None if payload is None else json.dumps(payload).encode()
    req = urllib.request.Request(
        f"{BASE}{path}",
        data=data,
        headers={"Content-Type": "application/json", "Cookie": f"n8n-auth={token}"},
        method=method,
    )
    try:
        with urllib.request.urlopen(req, timeout=90) as resp:
            raw = resp.read()
            try:
                return resp.status, json.loads(raw.decode())
            except Exception:
                return resp.status, raw.decode(errors="replace")
    except urllib.error.HTTPError as e:
        raw = e.read()
        try:
            return e.code, json.loads(raw.decode())
        except Exception:
            return e.code, raw.decode(errors="replace")


def child_ids(nodes: list) -> set[str]:
    out: set[str] = set()
    for n in nodes or []:
        if n.get("type") != "n8n-nodes-base.executeWorkflow":
            continue
        wid = (n.get("parameters") or {}).get("workflowId")
        if isinstance(wid, dict):
            wid = wid.get("value")
        if isinstance(wid, str) and wid:
            out.add(wid)
    return out


def publish_all() -> dict:
    token = login()
    st, listing = api(token, "GET", "/rest/workflows?limit=250")
    if st >= 400:
        raise RuntimeError(f"workflow list failed: {st} {listing}")
    items = listing["data"] if isinstance(listing, dict) else []
    graphs: dict[str, dict] = {}
    deps: dict[str, set[str]] = {}
    for wid in [it["id"] for it in items]:
        st, payload = api(token, "GET", f"/rest/workflows/{wid}")
        if st >= 400:
            continue
        data = payload["data"] if isinstance(payload, dict) else {}
        graphs[wid] = data
        deps[wid] = child_ids(data.get("nodes") or [])

    remaining = set(graphs)
    published: list[str] = []
    skipped: list[str] = []
    failed: list[dict] = []

    while remaining:
        progress = False
        for wid in sorted(remaining, key=lambda x: graphs[x].get("name") or x):
            kids = deps.get(wid, set()) & set(graphs)
            if kids - set(published) - set(skipped):
                continue
            data = graphs[wid]
            if wid in SKIP_ACTIVATE:
                skipped.append(wid)
                remaining.remove(wid)
                progress = True
                continue
            if data.get("activeVersionId"):
                published.append(wid)
                remaining.remove(wid)
                progress = True
                continue
            vid = data.get("versionId")
            st, body = api(token, "POST", f"/rest/workflows/{wid}/activate", {"versionId": vid})
            if st < 400:
                published.append(wid)
                remaining.remove(wid)
                progress = True
                continue
            msg = body.get("message") if isinstance(body, dict) else str(body)
            if "which is not published" in str(msg):
                continue
            # Harness workflows with only Manual Trigger, or missing Telegram creds:
            # CLI execute still works; record and move on.
            failed.append({"id": wid, "name": data.get("name"), "message": str(msg)[:240]})
            remaining.remove(wid)
            progress = True
        if not progress:
            for wid in sorted(remaining):
                failed.append(
                    {
                        "id": wid,
                        "name": graphs[wid].get("name"),
                        "message": "stuck unmet deps: " + ",".join(sorted(deps.get(wid, set()))),
                    }
                )
            break

    required = {
        "I724WXSqjLtgj8KI",
        "d985mCyNw8uhthna",
        "Hej2pv2UknkRax4L",
        "mQY0O3HhkFk2mtfG",
        "tntfnKg7zFTg6mH7",
    }
    missing = sorted(required - set(published))
    return {
        "ok": not missing,
        "published": published,
        "skipped_publishers": skipped,
        "failed": failed,
        "missing_required": missing,
    }


def main() -> int:
    try:
        result = publish_all()
    except Exception as exc:
        print(json.dumps({"ok": False, "error": str(exc)}), file=sys.stderr)
        return 1
    print(json.dumps(result, indent=2))
    return 0 if result.get("ok") else 1


if __name__ == "__main__":
    raise SystemExit(main())
