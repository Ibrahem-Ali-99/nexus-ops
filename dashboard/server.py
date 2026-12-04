import hashlib
import hmac
import os
import secrets
import threading
import time
from collections import deque
from dataclasses import dataclass
from datetime import UTC, datetime
from enum import StrEnum
from pathlib import Path
from typing import Annotated
from urllib.error import HTTPError, URLError
from urllib.request import HTTPRedirectHandler, build_opener
from uuid import UUID

import psycopg
from fastapi import Depends, FastAPI, HTTPException, Query, Request, Response
from fastapi import Path as RoutePath
from fastapi.exceptions import RequestValidationError
from fastapi.responses import FileResponse, JSONResponse
from fastapi.staticfiles import StaticFiles
from psycopg.rows import dict_row
from pydantic import BaseModel, ConfigDict, Field
from starlette.middleware.trustedhost import TrustedHostMiddleware

from monitoring import EVENT_COLUMNS, FAILURE_FILTER, PERCENTILES, LocalHealth, activation_snapshot


app = FastAPI(docs_url=None, redoc_url=None, openapi_url=None)
app.add_middleware(TrustedHostMiddleware, allowed_hosts=["127.0.0.1", "localhost"])
port = os.getenv("DASHBOARD_HOST_PORT", "5690")
origins = {f"http://{host}:{port}" for host in ("127.0.0.1", "localhost")}
settings_dir = Path("/run/dashboard")
database_password = (settings_dir / "database-password").read_text().strip()
salt, verifier = (bytes.fromhex(value) for value in (settings_dir / "operator-verifier").read_text().strip().split(":"))
action_verifier_file = settings_dir / "action-verifier"
action_password_file = settings_dir / "action-database-password"
action_verifier = tuple(bytes.fromhex(value) for value in action_verifier_file.read_text().strip().split(":")) if action_verifier_file.is_file() and action_password_file.is_file() else None
database_name = os.environ["REPORTING_DATABASE"]
cookie_name = "nexus_dashboard_session"
session_lifetime = 8 * 60 * 60
session_lock = threading.Lock()
action_attempts: deque[float] = deque()
next_login = 0.0


@dataclass(frozen=True)
class OperatorSession:
    digest: bytes
    expires: float
    actions: bool
    csrf: str


session: OperatorSession | None = None


class Origin(StrEnum):
    all = "all"
    live = "live"
    synthetic = "synthetic"
    historical = "historical"
    unattributed = "unattributed"


class Topic(StrEnum):
    all = "all"
    email = "email"
    classification = "classification"
    routing = "routing"
    sales = "sales"
    invoices = "invoices"
    approvals = "approvals"
    support = "support"
    crm = "crm"
    notifications = "notifications"


class Resource(StrEnum):
    email = "email"
    invoice = "invoice"
    sale = "sale"
    ticket = "ticket"
    review = "review"
    approval = "approval"
    crm = "crm"
    notification = "notification"
    error = "error"
    audit = "audit"


class ActionResource(StrEnum):
    approval = "approval"
    human_review = "human_review"
    ticket = "ticket"
    crm = "crm"
    routing = "routing"
    notification = "notification"


class ActionRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")
    action: str = Field(pattern=r"^[a-z_]{1,30}$")
    version: str = Field(pattern=r"^[a-f0-9]{32}$")
    request_key: UUID
    note: str = Field(default="", max_length=500)
    confirmed: bool = Field(strict=True)


class Login(BaseModel):
    password: str = Field(min_length=1, max_length=256)


Days = Annotated[int, Query(ge=0, le=365)]
Page = Annotated[int, Query(ge=1, le=1000)]
Limit = Annotated[int, Query(ge=1, le=100)]
Search = Annotated[str, Query(max_length=120)]
State = Annotated[str, Query(max_length=80, pattern=r"^[A-Za-z0-9_.:-]*$")]
RecordId = Annotated[int, RoutePath(ge=1, le=9007199254740991)]
TraceId = Annotated[str, RoutePath(pattern=r"^(email|gmail|attachment|document|approval|crm|notification):[1-9][0-9]{0,17}$")]
FILTER = """
    (%(origin)s = 'all' OR origin = %(origin)s)
    AND (%(days)s = 0 OR occurred_at >=
         (((CURRENT_TIMESTAMP AT TIME ZONE 'Africa/Cairo')::date - (%(days)s - 1))::timestamp
          AT TIME ZONE 'Africa/Cairo'))
"""


def connect():
    return psycopg.connect(
        host="postgres", dbname=database_name, user="nexus_dashboard", password=database_password,
        connect_timeout=3, row_factory=dict_row,
        options="-c default_transaction_read_only=on -c statement_timeout=5000 -c jit=off",
    )


def action_connection():
    return psycopg.connect(
        host="postgres", dbname=database_name, user="nexus_dashboard_action",
        password=action_password_file.read_text().strip(), connect_timeout=3, row_factory=dict_row,
    )


@app.middleware("http")
async def secure_headers(request: Request, call_next):
    response = await call_next(request)
    response.headers["X-Content-Type-Options"] = "nosniff"
    response.headers["Referrer-Policy"] = "no-referrer"
    response.headers["Content-Security-Policy"] = "default-src 'none'; script-src 'self'; style-src 'self'; connect-src 'self'; img-src 'self'; font-src 'self'; base-uri 'none'; frame-ancestors 'none'; form-action 'self'"
    if request.url.path.startswith("/api/"):
        response.headers["Cache-Control"] = "no-store"
    return response


@app.exception_handler(RequestValidationError)
async def invalid_request(_request: Request, _error: RequestValidationError):
    return JSONResponse({"detail": "Invalid request parameters."}, status_code=422)


@app.exception_handler(psycopg.Error)
async def database_error(request: Request, error: psycopg.Error):
    if request.url.path.startswith("/api/actions/"):
        if isinstance(error, (psycopg.errors.LockNotAvailable, psycopg.errors.SerializationFailure)):
            return JSONResponse({"outcome": "busy"}, status_code=409)
        return JSONResponse({"detail": "Action service is temporarily unavailable."}, status_code=503)
    return JSONResponse({"detail": "Reporting database is temporarily unavailable."}, status_code=503)


def require_origin(request: Request):
    if request.headers.get("origin") not in origins:
        raise HTTPException(403, "Use the dashboard's local origin.")


def require_operator(request: Request) -> OperatorSession:
    token = request.cookies.get(cookie_name, "")
    digest = hashlib.sha256(token.encode()).digest()
    with session_lock:
        current = session
        if current is None or time.monotonic() >= current.expires or not hmac.compare_digest(digest, current.digest):
            raise HTTPException(401, "Sign in to view dashboard data.")
        return current


@app.post("/api/session", status_code=204, dependencies=[Depends(require_origin)])
def login(value: Login, response: Response):
    global next_login, session
    with session_lock:
        now = time.monotonic()
        if now < next_login:
            raise HTTPException(429, "Wait a moment before trying again.", headers={"Retry-After": "2"})
        next_login = now + 2
        supplied = hashlib.pbkdf2_hmac("sha256", value.password.encode(), salt, 600000, dklen=32)
        read_access = hmac.compare_digest(supplied, verifier)
        can_act = False
        if action_verifier:
            action_salt, expected = action_verifier
            alternate = hashlib.pbkdf2_hmac("sha256", value.password.encode(), action_salt, 600000, dklen=32)
            can_act = hmac.compare_digest(alternate, expected)
        if not read_access and not can_act:
            raise HTTPException(401, "Invalid operator password.")
        token = secrets.token_urlsafe(32)
        session = OperatorSession(hashlib.sha256(token.encode()).digest(), now + session_lifetime, can_act, secrets.token_urlsafe(32))
    response.set_cookie(cookie_name, token, max_age=session_lifetime, httponly=True, samesite="strict", path="/api")


@app.get("/api/session")
def session_status(operator: Annotated[OperatorSession, Depends(require_operator)]):
    return {"role": "operator", "access": "scoped_actions" if operator.actions else "read_only"}


@app.delete("/api/session", status_code=204, dependencies=[Depends(require_origin)])
def logout(response: Response, operator: Annotated[OperatorSession, Depends(require_operator)]):
    global session
    with session_lock:
        if session is operator:
            session = None
    response.delete_cookie(cookie_name, path="/api", httponly=True, samesite="strict")


@app.get("/api/overview", dependencies=[Depends(require_operator)])
def overview(origin: Origin = Origin.all, days: Days = 30):
    params = {"origin": origin.value, "days": days}
    with connect() as db:
        db.execute("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ READ ONLY")
        grouped = db.execute(f"""
            SELECT metric, status, origin, count(*) AS count FROM nexus_reporting.facts
            WHERE {FILTER} GROUP BY metric, status, origin ORDER BY metric, count DESC, status, origin
        """, params).fetchall()
        trend = db.execute(f"""
            SELECT (occurred_at AT TIME ZONE 'Africa/Cairo')::date AS day, count(*) AS count
            FROM nexus_reporting.facts WHERE metric = 'email' AND {FILTER}
            GROUP BY day ORDER BY day
        """, params).fetchall()
        deadlines = db.execute(f"""
            SELECT record_id, origin, priority, status, milestone, due_at, overdue
            FROM nexus_reporting.support_deadlines WHERE {FILTER}
            ORDER BY due_at, record_id, milestone LIMIT 8
        """, params).fetchall()
        overdue = db.execute(f"""
            SELECT count(DISTINCT record_id) AS tickets, count(*) AS milestones
            FROM nexus_reporting.support_deadlines WHERE overdue AND {FILTER}
        """, params).fetchone()
        delivery = db.execute(f"""
            SELECT attributes->>'eligibility' AS state, count(*) AS count
            FROM nexus_reporting.workspace WHERE resource='notification' AND {FILTER}
            GROUP BY 1 ORDER BY 1
        """, params).fetchall()
        snapshot = db.execute(f"""
            SELECT CURRENT_TIMESTAMP AS refreshed_at, max(occurred_at) AS latest_at
            FROM nexus_reporting.facts WHERE {FILTER}
        """, params).fetchone()
    return {"groups": grouped, "trend": trend, "deadlines": deadlines, "overdue": overdue,
            "delivery": delivery, "snapshot": snapshot}


@app.get("/api/activity", dependencies=[Depends(require_operator)])
def activity(origin: Origin = Origin.all, days: Days = 30, topic: Topic = Topic.all,
             page: Page = 1, limit: Limit = 10):
    params = {"origin": origin.value, "days": days, "topic": topic.value,
              "limit": limit + 1, "offset": (page - 1) * limit}
    with connect() as db:
        rows = db.execute(f"""
            SELECT metric, record_id, occurred_at, origin, status FROM nexus_reporting.facts
            WHERE metric <> 'support_priority' AND (%(topic)s = 'all' OR metric = %(topic)s) AND {FILTER}
            ORDER BY occurred_at DESC, metric, record_id DESC LIMIT %(limit)s OFFSET %(offset)s
        """, params).fetchall()
    return {"items": rows[:limit], "page": page, "limit": limit, "has_next": page < 1000 and len(rows) > limit}


def page_result(rows, page, limit):
    return {"items": rows[:limit], "page": page, "limit": limit, "has_next": page < 1000 and len(rows) > limit}


@app.get("/api/workspace/{resource}", dependencies=[Depends(require_operator)])
def workspace_list(resource: Resource, origin: Origin = Origin.live, days: Days = 30,
                   search: Search = "", status: State = "", page: Page = 1, limit: Limit = 15):
    params = {"resource": resource.value, "origin": origin.value, "days": days, "search": search.strip(),
              "status": status, "limit": limit + 1, "offset": (page - 1) * limit}
    with connect() as db:
        rows = db.execute(f"""
            SELECT resource, record_id, occurred_at, origin, status, title, attributes
            FROM nexus_reporting.workspace
            WHERE resource=%(resource)s AND {FILTER} AND (%(status)s='' OR status=%(status)s)
            AND (%(search)s='' OR strpos(lower(concat_ws(' ', title, status, origin, record_id, attributes::text)),lower(%(search)s))>0)
            ORDER BY occurred_at DESC NULLS LAST, record_id DESC LIMIT %(limit)s OFFSET %(offset)s
        """, params).fetchall()
    return page_result(rows, page, limit)


@app.get("/api/workspace/{resource}/{record_id}", dependencies=[Depends(require_operator)])
def workspace_detail(resource: Resource, record_id: RecordId, section: State = "", page: Page = 1, limit: Limit = 20):
    params = {"resource": resource.value, "id": record_id, "section": section,
              "limit": limit + 1, "offset": (page - 1) * limit}
    with connect() as db:
        db.execute("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ READ ONLY")
        record = db.execute("""
            SELECT resource, record_id, occurred_at, origin, status, title, attributes
            FROM nexus_reporting.workspace WHERE resource=%(resource)s AND record_id=%(id)s
        """, params).fetchone()
        if record is None:
            raise HTTPException(404, "Record not found.")
        sections = db.execute("""
            SELECT section, count(*) AS count FROM nexus_reporting.workspace_events
            WHERE resource=%(resource)s AND record_id=%(id)s GROUP BY section ORDER BY section
        """, params).fetchall()
        events = db.execute("""
            SELECT event_id, occurred_at, section, title, status, attributes
            FROM nexus_reporting.workspace_events WHERE resource=%(resource)s AND record_id=%(id)s
            AND (%(section)s='' OR section=%(section)s)
            ORDER BY occurred_at DESC NULLS LAST, event_id DESC LIMIT %(limit)s OFFSET %(offset)s
        """, params).fetchall()
    return {"record": record, "sections": sections, "events": page_result(events, page, limit)}


@app.get("/api/opportunities", dependencies=[Depends(require_operator)])
def opportunities(origin: Origin = Origin.live, days: Days = 30):
    with connect() as db:
        rows = db.execute(f"""
            SELECT origin, currency, count(*) AS count, sum(budget)::text AS declared_budget
            FROM nexus_reporting.opportunity_summary WHERE {FILTER}
            GROUP BY origin, currency ORDER BY origin, currency
        """, {"origin": origin.value, "days": days}).fetchall()
    return {"items": rows}


@app.get("/api/actions/{resource}/{record_id}")
def available_actions(resource: ActionResource, record_id: RecordId,
                      operator: Annotated[OperatorSession, Depends(require_operator)]):
    with connect() as db:
        history = db.execute("""
            SELECT event_id,actor,action,outcome,occurred_at,note_present,recovery_status,finished_at
            FROM nexus_reporting.operator_events WHERE resource=%s AND record_id=%s
            ORDER BY event_id DESC LIMIT 20
        """, (resource.value, record_id)).fetchall()
    result = {"actions": [], "history": history, "enabled": operator.actions}
    if operator.actions:
        with action_connection() as db:
            result.update(db.execute("SELECT nexus_action.capabilities(%s,%s) AS result",
                                     (resource.value, record_id)).fetchone()["result"])
        result["csrf"] = operator.csrf
    return result


@app.post("/api/actions/{resource}/{record_id}", dependencies=[Depends(require_origin)])
def submit_action(resource: ActionResource, record_id: RecordId, action: ActionRequest, request: Request,
                  operator: Annotated[OperatorSession, Depends(require_operator)]):
    if not operator.actions:
        raise HTTPException(403, "This session has reporting access only.")
    if not hmac.compare_digest(request.headers.get("X-Nexus-CSRF", "").encode(), operator.csrf.encode()):
        raise HTTPException(403, "Action verification failed.")
    if not action.confirmed or any(ord(char) < 32 or ord(char) == 127 for char in action.note):
        raise HTTPException(422, "Confirm the action and provide a valid note.")
    with session_lock:
        now = time.monotonic()
        while action_attempts and action_attempts[0] <= now - 60:
            action_attempts.popleft()
        if len(action_attempts) >= 20:
            raise HTTPException(429, "Action limit reached. Wait and try again.", headers={"Retry-After": "60"})
        action_attempts.append(now)
    with action_connection() as db:
        result = db.execute("SELECT nexus_action.submit(%s,%s,%s,%s,%s,%s) AS result", (
            resource.value, record_id, action.action, action.version, action.request_key, action.note.strip(),
        )).fetchone()["result"]
    status = {
        "completed": 200, "queued": 202, "held": 202, "unauthorized": 403,
        "note_required": 422, "invalid": 422,
    }.get(result["outcome"], 409)
    return JSONResponse(result, status_code=status)


def monitor_filter(origin: Origin, days: int):
    return {"origin": origin.value, "days": days}


@app.get("/api/monitoring/summary", dependencies=[Depends(require_operator)])
def monitor_summary(origin: Origin = Origin.live, days: Days = 30):
    params = monitor_filter(origin, days)
    with connect() as db:
        db.execute("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ READ ONLY")
        outcomes = db.execute(f"""
            SELECT metric,status,count(*) AS count FROM nexus_reporting.monitor_outcomes
            WHERE {FILTER} GROUP BY metric,status ORDER BY metric,status
        """, params).fetchall()
        latency = db.execute(f"{PERCENTILES} WHERE {FILTER} GROUP BY metric ORDER BY metric", params).fetchall()
        throughput = db.execute(f"""
            SELECT (occurred_at AT TIME ZONE 'Africa/Cairo')::date AS day,metric,count(*) AS count
            FROM nexus_reporting.monitor_outcomes WHERE {FILTER}
                AND (metric='email' OR (metric='routing' AND status IN ('automated','human_review')))
            GROUP BY 1,2 ORDER BY 1,2
        """, params).fetchall()
        retries = db.execute(f"""
            SELECT stage,count(DISTINCT event_key) AS total,
              count(DISTINCT event_key) FILTER (WHERE attempt>1) AS retried,
              count(DISTINCT event_key) FILTER (WHERE state='completed') AS completed,
              count(DISTINCT event_key) FILTER (WHERE state IN ('failed','abandoned')) AS failed
            FROM nexus_reporting.monitor_events WHERE {FILTER}
              AND attempt>0 AND stage IN ('classification','routing','document_processing','crm','notification')
              AND (stage<>'crm' OR event_key LIKE 'crm-attempt:%%')
            GROUP BY stage ORDER BY stage
        """, params).fetchall()
        sla = db.execute(f"""
            SELECT milestone,status,count(*) AS count FROM nexus_reporting.monitor_sla
            WHERE {FILTER} GROUP BY milestone,status ORDER BY milestone,status
        """, params).fetchall()
    return {"observed_at": datetime.now(UTC), "outcomes": outcomes, "latency": latency,
            "throughput": throughput, "retries": retries, "sla": sla}


@app.get("/api/monitoring/queues", dependencies=[Depends(require_operator)])
def monitor_queues(origin: Origin = Origin.live, days: Days = 30):
    with connect() as db:
        rows = db.execute(f"""
            SELECT queue,eligibility,count(*) AS count,min(occurred_at) AS oldest_at,
              greatest(0,extract(epoch FROM CURRENT_TIMESTAMP - min(occurred_at)))::bigint AS oldest_age_seconds,
              count(*) FILTER (WHERE expired_lease) AS expired_leases,
              count(*) FILTER (WHERE exhausted) AS exhausted
            FROM nexus_reporting.monitor_queue WHERE {FILTER}
            GROUP BY queue,eligibility ORDER BY queue,eligibility
        """, monitor_filter(origin, days)).fetchall()
    return {"observed_at": datetime.now(UTC), "items": rows}


@app.get("/api/monitoring/traces", dependencies=[Depends(require_operator)])
def monitor_traces(origin: Origin = Origin.live, days: Days = 30, search: State = "",
                   page: Page = 1, limit: Limit = 20):
    params = monitor_filter(origin, days) | {"search": search.strip().lower(), "offset": (page-1)*limit, "limit": limit+1}
    with connect() as db:
        rows = db.execute(f"""
            SELECT trace,origin,occurred_at,association FROM nexus_reporting.monitor_traces
            WHERE {FILTER} AND (%(search)s='' OR strpos(trace,%(search)s)>0)
            ORDER BY occurred_at DESC NULLS LAST,trace LIMIT %(limit)s OFFSET %(offset)s
        """, params).fetchall()
    return page_result(rows, page, limit)


@app.get("/api/monitoring/traces/{trace}", dependencies=[Depends(require_operator)])
def monitor_trace(trace: TraceId, page: Page = 1, limit: Limit = 30):
    params = {"trace": trace, "limit": limit+1, "offset": (page-1)*limit}
    with connect() as db:
        header = db.execute("""
            SELECT trace,origin,occurred_at,association FROM nexus_reporting.monitor_traces WHERE trace=%s
        """, (trace,)).fetchone()
        if header is None:
            raise HTTPException(404, "No monitoring trace matches that reference.")
        rows = db.execute(f"""
            SELECT {EVENT_COLUMNS} FROM nexus_reporting.monitor_events WHERE trace=%(trace)s
            ORDER BY occurred_at NULLS LAST,event_key LIMIT %(limit)s OFFSET %(offset)s
        """, params).fetchall()
        links = db.execute("""
            SELECT resource,record_id FROM nexus_reporting.monitor_links WHERE trace=%s
            ORDER BY resource,record_id LIMIT 100
        """, (trace,)).fetchall()
    return {"trace": header, "events": page_result(rows, page, limit), "links": links}


@app.get("/api/monitoring/failures", dependencies=[Depends(require_operator)])
def monitor_failures(origin: Origin = Origin.live, days: Days = 30, stage: State = "", search: State = "",
                     page: Page = 1, limit: Limit = 20):
    params = monitor_filter(origin, days) | {"stage": stage, "search": search.strip().lower(),
                                            "offset": (page-1)*limit, "limit": limit+1}
    with connect() as db:
        rows = db.execute(f"""
            WITH failures AS (
                SELECT {EVENT_COLUMNS} FROM nexus_reporting.monitor_events WHERE {FILTER} AND {FAILURE_FILTER}
                  AND (%(search)s='' OR strpos(trace,%(search)s)>0)
                ORDER BY occurred_at DESC NULLS LAST,event_key,trace LIMIT %(limit)s OFFSET %(offset)s
            )
            SELECT f.*,coalesce((SELECT q.eligibility FROM nexus_reporting.monitor_queue q
               WHERE q.queue=CASE WHEN f.resource='error' THEN 'routing' ELSE f.resource END AND q.record_id=f.record_id
            ), CASE WHEN f.origin IN ('historical','synthetic') THEN 'isolated' ELSE 'no_open_queue_record' END) AS eligibility
            FROM failures f ORDER BY occurred_at DESC NULLS LAST,event_key,trace
        """, params).fetchall()
    return page_result(rows, page, limit)


@app.get("/api/monitoring/executions", dependencies=[Depends(require_operator)])
def monitor_executions(origin: Origin = Origin.live, days: Days = 30, state: State = "",
                       page: Page = 1, limit: Limit = 20):
    params = monitor_filter(origin, days) | {"state": state, "offset": (page-1)*limit, "limit": limit+1}
    with connect() as db:
        rows = db.execute(f"""
            WITH links AS (
              SELECT execution_id,CASE WHEN count(DISTINCT origin)=1 THEN min(origin) END AS origin,
                     CASE WHEN count(DISTINCT trace)=1 THEN min(trace) END AS trace
              FROM nexus_reporting.monitor_events WHERE execution_id IS NOT NULL GROUP BY execution_id
            ), executions AS (
              SELECT n.execution_id,n.workflow,n.mode,n.state,n.occurred_at,n.started_at,n.stopped_at,n.retry_of,n.recovered_by,
                     coalesce(links.origin,'unattributed') AS origin,links.trace
              FROM nexus_reporting.monitor_native n LEFT JOIN links USING(execution_id)
            )
            SELECT * FROM executions WHERE {FILTER}
              AND (%(state)s='' OR state=%(state)s OR (%(state)s='retried' AND retry_of IS NOT NULL))
            ORDER BY occurred_at DESC NULLS LAST,execution_id DESC LIMIT %(limit)s OFFSET %(offset)s
        """, params).fetchall()
    return page_result(rows, page, limit)


@app.get("/api/monitoring/incidents", dependencies=[Depends(require_operator)])
def monitor_incidents(page: Page = 1, limit: Limit = 20):
    with connect() as db:
        rows = db.execute("""
            SELECT * FROM nexus_reporting.monitor_incidents
            ORDER BY opened_at DESC,incident_id DESC LIMIT %s OFFSET %s
        """, (limit+1, (page-1)*limit)).fetchall()
        thresholds = db.execute("""
            SELECT *,CASE WHEN checked_at IS NULL THEN 'unprobed'
                     WHEN checked_at<CURRENT_TIMESTAMP-make_interval(mins=>window_minutes) THEN 'stale'
                     WHEN breached THEN 'degraded' ELSE 'healthy' END AS freshness
            FROM nexus_reporting.monitor_thresholds ORDER BY signal
        """).fetchall()
    return {"incidents": page_result(rows, page, limit), "thresholds": thresholds, "external_delivery": "disabled"}


@app.get("/api/monitoring/workflows", dependencies=[Depends(require_operator)])
def monitor_workflows():
    return activation_snapshot(settings_dir, datetime.now(UTC))


class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, *_args, **_kwargs):
        return None


def http_probe(url: str, accepted: tuple[int, ...], label: str) -> str:
    try:
        with build_opener(NoRedirect()).open(url, timeout=2) as response:
            return label if response.status in accepted else "unavailable"
    except HTTPError as error:
        return label if error.code in accepted else "degraded"
    except (URLError, OSError):
        return "unavailable"


def database_available() -> bool:
    try:
        with connect() as db:
            db.execute("SELECT record_id FROM nexus_reporting.facts LIMIT 1").fetchone()
        return True
    except psycopg.Error:
        return False


@app.get("/healthz")
def readiness():
    if not database_available():
        raise HTTPException(503, "Dashboard is not ready.")
    return {"status": "ready"}


local_health = LocalHealth()


@app.get("/api/health", dependencies=[Depends(require_operator)])
def health():
    return {"services": local_health.snapshot({
        "PostgreSQL": lambda: "healthy" if database_available() else "unavailable",
        "n8n": lambda: http_probe("http://n8n:5678/healthz", (200,), "healthy"),
        "Ollama": lambda: http_probe("http://ollama:11434/api/tags", (200,), "healthy"),
        "EspoCRM": lambda: http_probe("http://espocrm/api/v1/App/user", (200, 401, 403), "reachable"),
        "Dashboard API": lambda: "healthy",
    })}


dist = Path(__file__).parent / "dist"
app.mount("/assets", StaticFiles(directory=dist / "assets"), name="assets")


@app.get("/favicon.ico", status_code=204, include_in_schema=False)
def favicon():
    return Response(status_code=204)


@app.get("/{route:path}", include_in_schema=False)
def workspace_shell(route: str):
    parts = route.split("/") if route else []
    sections = {"inbox", "finance", "sales", "support", "review", "monitoring", "audit"}
    if parts[:1] == ["monitoring"] and ((len(parts)==2 and parts[1] in
            {"performance","failures","traces","executions","incidents","records"})
            or (len(parts)==3 and parts[1]=="traces" and ":" in parts[2])):
        return FileResponse(dist / "index.html")
    if not parts or (parts[0] in sections and (
        len(parts) == 1 or (len(parts) == 2 and parts[1].isdigit())
        or (parts[0] in {"monitoring", "review"} and len(parts) == 3 and parts[2].isdigit()
            and parts[1] in {"crm", "notification", "error", "approval"})
    )):
        return FileResponse(dist / "index.html")
    raise HTTPException(404, "Page not found.")
