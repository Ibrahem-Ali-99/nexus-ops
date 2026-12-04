"""Read-only monitoring query expressions and bounded local health snapshots."""

import json
import re
import threading
from concurrent.futures import ThreadPoolExecutor
from datetime import UTC, datetime, timedelta
from pathlib import Path


PERCENTILES = """
    SELECT metric,count(*) AS samples,
      CASE WHEN count(*)>=3 THEN round((percentile_cont(.5) WITHIN GROUP (ORDER BY ms))::numeric,1)::float END AS median_ms,
      CASE WHEN count(*)>=20 THEN round((percentile_cont(.95) WITHIN GROUP (ORDER BY ms))::numeric,1)::float END AS p95_ms,
      CASE WHEN count(*)>=100 THEN round((percentile_cont(.99) WITHIN GROUP (ORDER BY ms))::numeric,1)::float END AS p99_ms
    FROM nexus_reporting.monitor_latency
"""

EVENT_COLUMNS = """
    trace,event_key,occurred_at,origin,stage,state,resource,record_id,attempt,execution_id,audit,
    CASE
      WHEN state='abandoned' THEN 'stale_execution_or_claim'
      WHEN error_category ~* '(timeout|deadline)' THEN 'timeout'
      WHEN error_category ~* '(auth|permission|unauthori|forbidden)' THEN 'authorization'
      WHEN error_category ~* '(unavailable|connect|network|503)' THEN 'service_unavailable'
      WHEN error_category ~* '(conflict|ambiguous|identity)' THEN 'correlation_or_conflict'
      WHEN error_category ~* '(invalid|schema|parsing|json|validation)' THEN 'validation'
      WHEN error_category ~* '(attachment|file|mime|document)' THEN 'document_or_attachment'
      WHEN stage='notification' AND state='failed' THEN 'delivery_error'
      WHEN state='failed' THEN 'processing_error'
    END AS error_category
"""

FAILURE_FILTER = """
    state IN ('failed','abandoned')
    AND (NOT audit OR event_key ~ '^(audit|gmail|crm-attempt|notification):')
    AND (%(stage)s='' OR stage=%(stage)s)
"""


def activation_snapshot(directory: Path, now: datetime):
    try:
        path = directory / "workflow-activation.json"
        if path.stat().st_size > 32_768:
            raise ValueError
        data = json.loads(path.read_text(encoding="utf-8"))
        checked_at = datetime.fromisoformat(data["checked_at"])
        if not checked_at.tzinfo or checked_at > now + timedelta(seconds=30):
            raise ValueError
        rows = data["workflows"]
        if not isinstance(rows, list) or not 1 <= len(rows) <= 50:
            raise ValueError
        workflows = []
        seen = set()
        for row in rows:
            key, name, state = row["id"], row["name"], row["state"]
            if (not isinstance(key, str) or not re.fullmatch(r"[A-Za-z0-9_-]{1,50}", key) or key in seen
                    or not isinstance(name, str) or not re.fullmatch(r"[A-Za-z0-9 ._-]{1,80}", name)
                    or state not in ("active", "inactive", "unknown")):
                raise ValueError
            seen.add(key)
            workflows.append({"id": key, "name": name, "state": state})
        return {"status": "stale" if now - checked_at > timedelta(minutes=15) else "current",
                "checked_at": checked_at, "workflows": workflows}
    except (OSError, ValueError, KeyError, TypeError, OverflowError):
        return {"status": "unprobed", "checked_at": None, "workflows": []}


class LocalHealth:
    """Demand-driven checks share a short cache and keep the last successful timestamp."""

    def __init__(self):
        self._lock = threading.Lock()
        self._checked_at = None
        self._last_ok = {}
        self._services = []

    def snapshot(self, probes):
        with self._lock:
            now = datetime.now(UTC)
            if self._checked_at is not None and now - self._checked_at < timedelta(seconds=10):
                return self._services
            with ThreadPoolExecutor(max_workers=4) as pool:
                checks = {name: pool.submit(probe) for name, probe in probes.items()}
                states = {name: job.result() for name, job in checks.items()}
            self._checked_at = datetime.now(UTC)
            result = []
            for name, state in states.items():
                if state in ("healthy", "reachable"):
                    self._last_ok[name] = self._checked_at
                result.append({"name": name, "status": state, "checked_at": self._checked_at,
                               "last_success_at": self._last_ok.get(name)})
            for name in ("EspoCRM database", "EspoCRM daemon"):
                result.append({"name": name, "status": "not_probed", "checked_at": None, "last_success_at": None})
            self._services = result
            return result
