"""Negative tests: operational Docker resources must not pass integration cleanup guards."""
from __future__ import annotations

import unittest

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
from docker_resource_guard import (
    DockerGuardError,
    assert_not_forbidden_compose_argv,
    assert_safe_container_remove,
    assert_safe_volume_remove,
    assert_greenfield_project,
    assert_ci_project,
    integration_rm_argv,
    scan_scripts_for_forbidden,
)
ROOT = Path(__file__).resolve().parents[1]


class DockerResourceGuardTests(unittest.TestCase):
    def test_rejects_down_v(self):
        with self.assertRaises(DockerGuardError):
            assert_not_forbidden_compose_argv(["compose", "down", "-v"])

    def test_rejects_operational_volume(self):
        with self.assertRaises(DockerGuardError):
            assert_safe_volume_remove("nexus-ops-postgres-data")

    def test_rejects_operational_container(self):
        with self.assertRaises(DockerGuardError):
            assert_safe_container_remove("nexus-ops-postgres-1")

    def test_allows_integration_services_argv(self):
        argv = integration_rm_argv(["espocrm-7b3e", "espocrm-7b3e-db", "espocrm-7b3e-daemon"])
        self.assertIn("nexus-ops-7b3e", argv)
        self.assertIn("rm", argv)

    def test_scripts_tree_has_no_down_v(self):
        hits = scan_scripts_for_forbidden(str(ROOT / "scripts"))
        self.assertEqual(hits, [], msg=str(hits))

    def test_allows_greenfield_volume_and_rejects_operational_project(self):
        assert_safe_volume_remove("nexus-ops-9b-greenfield-postgres-data", dry_run=True)
        assert_safe_container_remove("nexus-ops-9b-greenfield-postgres-1", dry_run=True)
        assert_greenfield_project("nexus-ops-9b-greenfield")
        with self.assertRaises(DockerGuardError):
            assert_greenfield_project("nexus-ops")

    def test_allows_ci_disposable_project(self):
        assert_safe_volume_remove("nexus-ops-9d-ci-postgres-data", dry_run=True)
        assert_safe_container_remove("nexus-ops-9d-ci-postgres-1", dry_run=True)
        assert_ci_project("nexus-ops-9d-ci")
        with self.assertRaises(DockerGuardError):
            assert_ci_project("nexus-ops")


if __name__ == "__main__":
    unittest.main()