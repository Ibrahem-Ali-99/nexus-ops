"""Guards for disposable-only Docker cleanup in NEXUS OPS automation."""
from __future__ import annotations

import re
import sys
from typing import Iterable

# Operational NEXUS OPS resources (must never appear in integration teardown).
OPERATIONAL_VOLUME_NAMES = frozenset(
    {
        "nexus-ops-postgres-data",
        "nexus-ops-n8n-data",
        "nexus-ops-ollama-models",
        "nexus-ops-espocrm-data",
        "nexus-ops-espocrm-db-data",
        "nexus-ops-espocrm-custom",
        "nexus-ops-espocrm-custom-client",
    }
)

OPERATIONAL_CONTAINER_PREFIXES = ("nexus-ops-",)
OPERATIONAL_COMPOSE_PROJECTS = frozenset({"nexus-ops"})

INTEGRATION_COMPOSE_PROJECTS = frozenset({"nexus-ops-7b3e"})

# Disposable integration allowlists (exact service / container name patterns).
INTEGRATION_SERVICE_ALLOWLIST = re.compile(r"^espocrm-7b3e(-daemon|-db)?$")
INTEGRATION_VOLUME_ALLOWLIST = re.compile(r"^nexus-ops-espocrm-7b3e-")

ATLAS_CONTAINER_PREFIXES = ("atlas-", "atlas-review-")

FORBIDDEN_COMPOSE_PATTERNS = (
    re.compile(r"\bdown\b.*\s(-v|--volumes)\b", re.I),
    re.compile(r"\bvolume\s+prune\b", re.I),
    re.compile(r"\bsystem\s+prune\b", re.I),
)


class DockerGuardError(ValueError):
    pass


def assert_not_forbidden_compose_argv(argv: Iterable[str]) -> None:
    text = " ".join(str(part) for part in argv)
    for pattern in FORBIDDEN_COMPOSE_PATTERNS:
        if pattern.search(text):
            raise DockerGuardError(f"Forbidden Docker Compose pattern in argv: {pattern.pattern}")


def assert_compose_project_isolated(project: str) -> None:
    if project in OPERATIONAL_COMPOSE_PROJECTS:
        raise DockerGuardError(f"Compose project {project!r} is operational; use {sorted(INTEGRATION_COMPOSE_PROJECTS)}")
    if project not in INTEGRATION_COMPOSE_PROJECTS:
        raise DockerGuardError(f"Unknown compose project {project!r}")


def assert_integration_service_names(names: Iterable[str]) -> None:
    for name in names:
        if not INTEGRATION_SERVICE_ALLOWLIST.match(name):
            raise DockerGuardError(f"Service {name!r} is not on the integration allowlist")


def assert_safe_volume_remove(name: str, *, dry_run: bool = False) -> None:
    if name in OPERATIONAL_VOLUME_NAMES:
        raise DockerGuardError(f"Refusing volume remove on operational volume {name!r}")
    if any(name.startswith(p) for p in ATLAS_CONTAINER_PREFIXES):
        raise DockerGuardError(f"Refusing volume remove on ATLAS-like name {name!r}")
    if not INTEGRATION_VOLUME_ALLOWLIST.match(name) and not name.startswith("nexus-ops-dr-"):
        raise DockerGuardError(f"Volume {name!r} is not on the disposable allowlist")
    if dry_run:
        return


def assert_safe_container_remove(name: str, *, dry_run: bool = False) -> None:
    if any(name.startswith(p) for p in ATLAS_CONTAINER_PREFIXES):
        raise DockerGuardError(f"Refusing container remove on ATLAS resource {name!r}")
    if name.startswith("nexus-ops-") and not INTEGRATION_SERVICE_ALLOWLIST.match(name.replace("nexus-ops-7b3e-", "espocrm-7b3e")):
        # Allow nexus-ops-dr-* restore drill containers only when prefixed disposable
        if not name.startswith("nexus-ops-dr-"):
            lower = name.lower()
            if not any(x in lower for x in ("espocrm-7b3e", "-7b3e-")):
                raise DockerGuardError(f"Refusing container remove on operational name {name!r}")
    if dry_run:
        return


def integration_rm_argv(service_names: list[str], project: str = "nexus-ops-7b3e") -> list[str]:
    """Build a guarded `compose rm -fv` argv (no down -v)."""
    assert_compose_project_isolated(project)
    assert_integration_service_names(service_names)
    argv = [
        "compose",
        "--project-name",
        project,
        "-f",
        "compose.integration-7b3e.yaml",
        "rm",
        "-fv",
        *service_names,
    ]
    assert_not_forbidden_compose_argv(argv)
    return argv


def scan_scripts_for_forbidden(root: str) -> list[tuple[str, int, str]]:
    import pathlib

    hits: list[tuple[str, int, str]] = []
    for path in pathlib.Path(root).rglob("*"):
        if path.suffix not in {".ps1", ".py", ".sh", ".mjs"}:
            continue
        if "docker_resource_guard" in path.name:
            continue
        try:
            text = path.read_text(encoding="utf-8")
        except OSError:
            continue
        for idx, line in enumerate(text.splitlines(), 1):
            stripped = line.strip()
            if stripped.startswith("#"):
                continue
            if "down -v" in line or "down --volumes" in line:
                hits.append((str(path.relative_to(root)), idx, line.strip()))
    return hits


def main() -> int:
    if len(sys.argv) < 2:
        print("usage: docker_resource_guard.py audit-scripts|dry-run-integration-rm", file=sys.stderr)
        return 2
    cmd = sys.argv[1]
    if cmd == "audit-scripts":
        root = __import__("pathlib").Path(__file__).resolve().parents[1]
        hits = scan_scripts_for_forbidden(str(root / "scripts"))
        if hits:
            for path, line_no, line in hits:
                print(f"{path}:{line_no}: {line}")
            return 1
        print("OK: no down -v in scripts/")
        return 0
    if cmd == "dry-run-integration-rm":
        try:
            assert_safe_container_remove("nexus-ops-postgres-1", dry_run=True)
        except DockerGuardError:
            pass
        else:
            print("FAIL: operational container was allowed", file=sys.stderr)
            return 1
        try:
            assert_safe_volume_remove("nexus-ops-postgres-data", dry_run=True)
        except DockerGuardError:
            pass
        else:
            print("FAIL: operational volume was allowed", file=sys.stderr)
            return 1
        integration_rm_argv(["espocrm-7b3e", "espocrm-7b3e-db", "espocrm-7b3e-daemon"])
        print("OK: dry-run integration cleanup and negative operational checks")
        return 0
    print(f"unknown command {cmd}", file=sys.stderr)
    return 2


if __name__ == "__main__":
    raise SystemExit(main())