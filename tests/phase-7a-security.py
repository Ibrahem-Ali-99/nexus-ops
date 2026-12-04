"""Run in the dashboard image to verify security boundaries without network access."""

import hashlib
from unittest.mock import patch

from fastapi import HTTPException
from starlette.requests import Request

import server


def request(headers):
    return Request({"type": "http", "headers": [(key.encode(), value.encode()) for key, value in headers.items()]})


def rejected(code, operation, *args):
    try:
        operation(*args)
    except HTTPException as failure:
        assert failure.status_code == code
    else:
        raise AssertionError(f"Expected HTTP {code}")


cookie = "phase-7a-synthetic-session"
active = server.OperatorSession(hashlib.sha256(cookie.encode()).digest(), 101, False, "fixture-csrf")
session_request = request({"cookie": f"{server.cookie_name}={cookie}"})
with patch.object(server, "session", active), patch.object(server.time, "monotonic", return_value=100):
    assert server.require_operator(session_request) == active
    assert server.session_status(active)["access"] == "read_only"
    rejected(401, server.require_operator, request({}))
with patch.object(server, "session", active), patch.object(server.time, "monotonic", return_value=101):
    rejected(401, server.require_operator, session_request)
rejected(403, server.require_origin, request({"origin": "http://untrusted.test"}))
rejected(403, server.require_origin, request({}))
server.require_origin(request({"origin": "http://127.0.0.1:" + server.port}))

action = server.ActionRequest(action="resolve", version="a" * 32,
                               request_key="00000000-0000-4000-8000-000000000007", note="release audit fixture", confirmed=True)
rejected(403, server.submit_action, server.ActionResource.ticket, 42, action, request({}), active)
operator = server.OperatorSession(active.digest, active.expires, True, active.csrf)
rejected(403, server.submit_action, server.ActionResource.ticket, 42, action,
         request({"x-nexus-csrf": "invalid"}), operator)
with server.action_connection() as database:
    item = database.execute("SELECT nexus_action.capabilities(%s,%s) AS result", ("ticket", 42)).fetchone()
    assert item["result"] == {"actions": [], "reason": "unauthorized"}
with server.connect() as database:
    available = database.execute("SELECT count(*) AS n FROM nexus_reporting.workspace WHERE strpos(title,%s)>0",
                                 ("O'Reilly test fixture",)).fetchone()["n"]
    assert isinstance(available, int)

print("Expiration, session identity, origin and CSRF, record scope and prepared query checks passed.")
