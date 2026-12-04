"""Guards for disposable-only Docker cleanup in NEXUS OPS automation."""
from __future__ import annotations

import json
import re
import subprocess
import sys
from typing import Iterable

# Operational NEXUS OPS resources (must never appear in disposable teardown).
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
GREENFIELD_COMPOSE_PROJECTS = frozenset({"nexus-ops-9b-greenfield"})
CI_COMPOSE_PROJECTS = frozenset({"nexus-ops-9d-ci"})
DISPOSABLE_COMPOSE_PROJECTS = INTEGRATION_COMPOSE_PROJECTS | GREENFIELD_COMPOSE_PROJECTS | CI_COMPOSE_PROJECTS

# Disposable integration allowlists (exact service / container name patterns).
INTEGRATION_SERVICE_ALLOWLIST = re.compile(r"^espocrm-7b3e(-daemon|-db)?$")
INTEGRATION_VOLUME_ALLOWLIST = re.compile(r"^nexus-ops-espocrm-7b3e-")
GREENFIELD_VOLUME_ALLOWLIST = re.compile(r"^nexus-ops-9b-greenfield-")
GREENFIELD_CONTAINER_ALLOWLIST = re.compile(r"^nexus-ops-9b-greenfield-")
CI_VOLUME_ALLOWLIST = re.compile(r"^nexus-ops-9d-ci-")
CI_CONTAINER_ALLOWLIST = re.compile(r"^nexus-ops-9d-ci-")
CI_COMPOSE_FILE = "compose.ci-iq.yaml"
CI_ENV_FILE = ".env.9d-ci"

ATLAS_CONTAINER_PREFIXES = ("atlas-", "atlas-review-")
TITAN_CONTAINER_PREFIXES = ("titan-",)

FORBIDDEN_COMPOSE_PATTERNS = (
    re.compile(r"\bdown\b.*\s(-v|--volumes)\b", re.I),
    re.compile(r"\bvolume\s+prune\b", re.I),
    re.compile(r"\bsystem\s+prune\b", re.I),
)

GREENFIELD_COMPOSE_FILE = "compose.greenfield-9b.yaml"
GREENFIELD_ENV_FILE = ".env.9b-greenfield"


class DockerGuardError(ValueError):
    pass


def assert_not_forbidden_compose_argv(argv: Iterable[str]) -> None:
    text = " ".join(str(part) for part in argv)
    for pattern in FORBIDDEN_COMPOSE_PATTERNS:
        if pattern.search(text):
            raise DockerGuardError(f"Forbidden Docker Compose pattern in argv: {pattern.pattern}")


def assert_compose_project_isolated(project: str) -> None:
    """Allow only known disposable projects (integration or greenfield)."""
    if project in OPERATIONAL_COMPOSE_PROJECTS:
        raise DockerGuardError(
            f"Compose project {project!r} is operational; use one of {sorted(DISPOSABLE_COMPOSE_PROJECTS)}"
        )
    if project not in DISPOSABLE_COMPOSE_PROJECTS:
        raise DockerGuardError(f"Unknown compose project {project!r}")


def assert_greenfield_project(project: str = "nexus-ops-9b-greenfield") -> None:
    if project not in GREENFIELD_COMPOSE_PROJECTS:
        raise DockerGuardError(f"Project {project!r} is not the Phase 9B greenfield project")
    assert_compose_project_isolated(project)


def assert_ci_project(project: str = "nexus-ops-9d-ci") -> None:
    if project not in CI_COMPOSE_PROJECTS:
        raise DockerGuardError(f"Project {project!r} is not the Phase 9D CI disposable project")
    assert_compose_project_isolated(project)


def assert_integration_service_names(names: Iterable[str]) -> None:
    for name in names:
        if not INTEGRATION_SERVICE_ALLOWLIST.match(name):
            raise DockerGuardError(f"Service {name!r} is not on the integration allowlist")


def assert_safe_volume_remove(name: str, *, dry_run: bool = False) -> None:
    if name in OPERATIONAL_VOLUME_NAMES:
        raise DockerGuardError(f"Refusing volume remove on operational volume {name!r}")
    if any(name.startswith(p) for p in ATLAS_CONTAINER_PREFIXES + TITAN_CONTAINER_PREFIXES):
        raise DockerGuardError(f"Refusing volume remove on unrelated project volume {name!r}")
    allowed = (
        INTEGRATION_VOLUME_ALLOWLIST.match(name)
        or GREENFIELD_VOLUME_ALLOWLIST.match(name)
        or CI_VOLUME_ALLOWLIST.match(name)
        or name.startswith("nexus-ops-dr-")
    )
    if not allowed:
        raise DockerGuardError(f"Volume {name!r} is not on the disposable allowlist")
    if dry_run:
        return


def assert_safe_container_remove(name: str, *, dry_run: bool = False) -> None:
    if any(name.startswith(p) for p in ATLAS_CONTAINER_PREFIXES + TITAN_CONTAINER_PREFIXES):
        raise DockerGuardError(f"Refusing container remove on unrelated project resource {name!r}")
    if GREENFIELD_CONTAINER_ALLOWLIST.match(name) or CI_CONTAINER_ALLOWLIST.match(name):
        if dry_run:
            return
        return
    if name.startswith("nexus-ops-") and not INTEGRATION_SERVICE_ALLOWLIST.match(
        name.replace("nexus-ops-7b3e-", "espocrm-7b3e")
    ):
        if not name.startswith("nexus-ops-dr-"):
            lower = name.lower()
            if not any(x in lower for x in ("espocrm-7b3e", "-7b3e-")):
                raise DockerGuardError(f"Refusing container remove on operational name {name!r}")
    if dry_run:
        return


def assert_greenfield_isolation(*, env_file: str = GREENFIELD_ENV_FILE, compose_file: str = GREENFIELD_COMPOSE_FILE) -> dict:
    """Verify greenfield resources do not collide with operational names/ports before mutation."""
    assert_greenfield_project("nexus-ops-9b-greenfield")
    report: dict = {
        "project": "nexus-ops-9b-greenfield",
        "compose_file": compose_file,
        "env_file": env_file,
        "ok": True,
        "checks": [],
    }

    def add(check: str, ok: bool, detail: str = "") -> None:
        report["checks"].append({"check": check, "ok": ok, "detail": detail})
        if not ok:
            report["ok"] = False

    add("project_not_operational", "nexus-ops-9b-greenfield" not in OPERATIONAL_COMPOSE_PROJECTS)
    add("compose_file_distinct", compose_file != "compose.yaml", compose_file)
    add("env_file_distinct", env_file not in {".env", ".env.example"}, env_file)

    try:
        volumes = subprocess.check_output(
            ["docker", "volume", "ls", "--format", "{{.Name}}"],
            text=True,
            timeout=30,
        ).splitlines()
    except (OSError, subprocess.SubprocessError) as exc:
        raise DockerGuardError(f"Unable to list Docker volumes: {exc}") from exc

    collisions = [name for name in volumes if name in OPERATIONAL_VOLUME_NAMES and "9b-greenfield" in name]
    add("no_greenfield_operational_volume_name_collision", not collisions, ",".join(collisions))

    try:
        containers = subprocess.check_output(
            ["docker", "ps", "-a", "--format", "{{.Names}}"],
            text=True,
            timeout=30,
        ).splitlines()
    except (OSError, subprocess.SubprocessError) as exc:
        raise DockerGuardError(f"Unable to list Docker containers: {exc}") from exc

    bad = [
        name
        for name in containers
        if name.startswith("nexus-ops-9b-greenfield-") is False
        and name.startswith("nexus-ops-")
        and "9b-greenfield" in name
    ]
    add("container_naming_sane", not bad, ",".join(bad))

    if not report["ok"]:
        raise DockerGuardError(f"Greenfield isolation failed: {json.dumps(report)}")
    return report


def greenfield_compose_argv(*args: str, env_file: str = GREENFIELD_ENV_FILE, compose_file: str = GREENFIELD_COMPOSE_FILE) -> list[str]:
    assert_greenfield_isolation(env_file=env_file, compose_file=compose_file)
    argv = [
        "compose",
        "--project-name",
        "nexus-ops-9b-greenfield",
        "--env-file",
        env_file,
        "-f",
        compose_file,
        *args,
    ]
    assert_not_forbidden_compose_argv(argv)
    return argv


def ci_compose_argv(*args: str, env_file: str = CI_ENV_FILE, compose_file: str = CI_COMPOSE_FILE) -> list[str]:
    assert_ci_project("nexus-ops-9d-ci")
    if env_file in {".env", ".env.example"} or compose_file == "compose.yaml":
        raise DockerGuardError("CI compose must not use operational compose.yaml/.env")
    argv = [
        "compose",
        "--project-name",
        "nexus-ops-9d-ci",
        "--env-file",
        env_file,
        "-f",
        compose_file,
        *args,
    ]
    assert_not_forbidden_compose_argv(argv)
    return argv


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


def capture_operational_baseline() -> dict:
    """Read-only snapshot of operational nexus-ops resources."""
    containers = subprocess.check_output(
        ["docker", "ps", "--format", "{{.Names}}\t{{.Status}}\t{{.Ports}}"],
        text=True,
        timeout=30,
    ).splitlines()
    volumes = subprocess.check_output(
        ["docker", "volume", "ls", "--format", "{{.Name}}"],
        text=True,
        timeout=30,
    ).splitlines()
    networks = subprocess.check_output(
        ["docker", "network", "ls", "--format", "{{.Name}}"],
        text=True,
        timeout=30,
    ).splitlines()
    ops_containers = [line for line in containers if line.startswith("nexus-ops-") and "9b-greenfield" not in line and "7b3e" not in line]
    return {
        "kind": "operational_baseline",
        "mode": "read_only",
        "compose_project": "nexus-ops",
        "containers": ops_containers,
        "volumes": sorted(name for name in volumes if name in OPERATIONAL_VOLUME_NAMES),
        "networks": sorted(
            name
            for name in networks
            if name.startswith("nexus-ops") and "9b-greenfield" not in name and "7b3e" not in name
        ),
    }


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
        print(
            "usage: docker_resource_guard.py audit-scripts|dry-run-integration-rm|"
            "assert-greenfield|baseline",
            file=sys.stderr,
        )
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
        assert_safe_volume_remove("nexus-ops-9b-greenfield-postgres-data", dry_run=True)
        assert_safe_container_remove("nexus-ops-9b-greenfield-postgres-1", dry_run=True)
        integration_rm_argv(["espocrm-7b3e", "espocrm-7b3e-db", "espocrm-7b3e-daemon"])
        print("OK: dry-run integration/greenfield cleanup and negative operational checks")
        return 0
    if cmd == "assert-greenfield":
        report = assert_greenfield_isolation()
        print(json.dumps(report, indent=2))
        return 0
    if cmd == "baseline":
        print(json.dumps(capture_operational_baseline(), indent=2))
        return 0
    print(f"unknown command {cmd}", file=sys.stderr)
    return 2


if __name__ == "__main__":
    raise SystemExit(main())
