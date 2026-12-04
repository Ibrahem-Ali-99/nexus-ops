"""Run inside the dashboard container. HTTP fixtures stay on its own loopback."""

import json
import tempfile
import threading
from datetime import UTC, datetime, timedelta
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

from monitoring import LocalHealth, activation_snapshot
from server import http_probe


class ProbeFixture(BaseHTTPRequestHandler):
    visits = []

    def do_GET(self):
        ProbeFixture.visits.append(self.path)
        if self.path == "/redirect":
            self.send_response(302)
            self.send_header("Location", "/unvisited")
        else:
            self.send_response(200 if self.path == "/available" else 503)
        self.end_headers()

    def log_message(self, *_args):
        pass


server = ThreadingHTTPServer(("127.0.0.1", 0), ProbeFixture)
base = f"http://127.0.0.1:{server.server_port}"
worker = threading.Thread(target=server.serve_forever, daemon=True)
worker.start()
try:
    assert http_probe(base + "/available", (200,), "healthy") == "healthy"
    assert http_probe(base + "/degraded", (200,), "healthy") == "degraded"
    assert http_probe(base + "/redirect", (200,), "healthy") == "degraded"
    assert "/unvisited" not in ProbeFixture.visits
finally:
    server.shutdown()
    server.server_close()
    worker.join()
assert http_probe(base + "/available", (200,), "healthy") == "unavailable"

health = LocalHealth()
first = health.snapshot({"Fixture": lambda: "healthy"})[0]
health._checked_at -= timedelta(seconds=30)
second = health.snapshot({"Fixture": lambda: "unavailable"})[0]
assert second["checked_at"] > first["checked_at"]
assert second["last_success_at"] == first["last_success_at"]
assert second["status"] == "unavailable"

now = datetime.now(UTC)
with tempfile.TemporaryDirectory(dir="/dev/shm") as folder:
    path = Path(folder)
    assert activation_snapshot(path, now)["status"] == "unprobed"
    snapshot = path / "workflow-activation.json"
    sample = {"checked_at": (now - timedelta(minutes=16)).isoformat(),
              "workflows": [{"id": "test", "name": "Fixture", "state": "inactive"}]}
    snapshot.write_text(json.dumps(sample), encoding="utf-8")
    assert activation_snapshot(path, now)["status"] == "stale"
    assert activation_snapshot(path, now)["workflows"][0]["state"] == "inactive"
    sample["checked_at"] = now.isoformat()
    snapshot.write_text(json.dumps(sample), encoding="utf-8")
    assert activation_snapshot(path, now)["status"] == "current"
    snapshot.write_text("{malformed", encoding="utf-8")
    assert activation_snapshot(path, now)["status"] == "unprobed"
print("Healthy/degraded/unavailable HTTP probes, last success, and current/stale/missing activation snapshots passed.")
