"""Automated tests for the Phase 7B.4 standalone commercial calculator."""
from __future__ import annotations

import json
import sys
import unittest
from copy import deepcopy
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

from eval.commercial.calculator import FORMULAS, calculate_scenario  # noqa: E402
from eval.commercial.run_calculator import build_results, DEFAULT_SCENARIOS  # noqa: E402

SCENARIO_DIR = ROOT / "eval" / "commercial" / "scenarios"


def _load(name: str) -> dict:
    return json.loads((SCENARIO_DIR / name).read_text(encoding="utf-8"))


class CommercialCalculatorTests(unittest.TestCase):
    def test_formulas_documented(self):
        for key in (
            "hours_saved",
            "gross_labor_savings",
            "recurring_opex",
            "monthly_net_benefit",
            "roi_annual_on_setup",
            "double_counting_rule",
        ):
            self.assertIn(key, FORMULAS)

    def test_unmeasured_template_does_not_invent_roi(self):
        scenario = _load("unmeasured.template.json")
        result = calculate_scenario(scenario)
        self.assertEqual(result["status"], "insufficient_assumptions")
        summary = result["summary"]
        self.assertIsNone(summary["hours_saved"])
        self.assertIsNone(summary["gross_labor_savings"])
        self.assertIsNone(summary["monthly_net_benefit"])
        self.assertIsNone(summary["roi_annual_on_setup"])
        # Measured routing rates may be present, but labor times remain null.
        self.assertIsNone(result["lanes"]["email_triage"]["manual_hours"])

    def test_null_electricity_not_invented(self):
        scenario = _load("moderate.illustrative.json")
        result = calculate_scenario(scenario)
        opex = result["operating_cost"]
        self.assertIsNone(opex["electricity_kwh"])
        self.assertIsNone(opex["electricity_cost"])
        self.assertIsNotNone(opex["recurring_operational_cost"])
        self.assertEqual(result["summary"]["paid_ai_api_monthly"], 0.0)

    def test_email_lane_math(self):
        scenario = {
            "scenario_id": "unit-email",
            "kind": "illustrative",
            "aggregation_mode": "email_only",
            "labor": {"loaded_labor_rate_per_hour": {"value": 60, "provenance": "test"}},
            "email": {
                "monthly_email_volume": {"value": 120, "provenance": "test"},
                "manual_triage_minutes": {"value": 5, "provenance": "test"},
                "automatic_routing_coverage": {"value": 0.5, "provenance": "test"},
                "human_review_rate": {"value": 0.5, "provenance": "test"},
                "incorrect_routing_rate": {"value": 0.0, "provenance": "test"},
                "auto_route_residual_minutes": {"value": 0.0, "provenance": "test"},
                "human_review_minutes": {"value": 2.0, "provenance": "test"},
                "incorrect_routing_remediation_minutes": {"value": 0.0, "provenance": "test"},
            },
            "cost": {
                "paid_ai_api_monthly_cost": {"value": 0, "provenance": "test"},
                "hardware_acquisition_cost": {"value": 1200, "provenance": "test"},
                "depreciation_months": {"value": 12, "provenance": "test"},
                "monthly_hosting_cost": {"value": 0, "provenance": "test"},
                "monthly_other_infrastructure_cost": {"value": 0, "provenance": "test"},
                "monthly_maintenance_hours": {"value": 0, "provenance": "test"},
                "monthly_qa_review_hours": {"value": 0, "provenance": "test"},
                "monthly_error_remediation_hours": {"value": 0, "provenance": "test"},
                "monthly_backup_overhead_hours": {"value": 0, "provenance": "test"},
                "one_time_setup_cost": {"value": 600, "provenance": "test"},
                "installation_onboarding_cost": {"value": 0, "provenance": "test"},
            },
            "sensitivity": {"enabled": False},
        }
        result = calculate_scenario(scenario)
        # manual = 120*5/60 = 10h; assisted minutes = 0.5*0 + 0.5*2 + 0 = 1; assisted=2h
        self.assertAlmostEqual(result["summary"]["manual_hours"], 10.0)
        self.assertAlmostEqual(result["summary"]["assisted_hours"], 2.0)
        self.assertAlmostEqual(result["summary"]["hours_saved"], 8.0)
        self.assertAlmostEqual(result["summary"]["gross_labor_savings"], 480.0)
        # recurring = hardware 1200/12 = 100
        self.assertAlmostEqual(result["summary"]["recurring_operational_cost"], 100.0)
        self.assertAlmostEqual(result["summary"]["monthly_net_benefit"], 380.0)
        self.assertAlmostEqual(result["summary"]["annual_net_benefit"], 4560.0)
        self.assertAlmostEqual(result["summary"]["setup_payback_months"], 600.0 / 380.0)
        self.assertAlmostEqual(result["summary"]["roi_annual_on_setup"], (4560.0 - 600.0) / 600.0)
        self.assertAlmostEqual(result["summary"]["cost_per_transaction"], 100.0 / 120.0)
        self.assertAlmostEqual(result["summary"]["break_even_monthly_volume"], 100.0 / ((8.0 / 120.0) * 60.0))

    def test_invoice_never_skips_verification_semantics(self):
        scenario = _load("moderate.illustrative.json")
        note = calculate_scenario(scenario)["lanes"]["invoice_processing"]["safety_note"]
        self.assertIn("not treated as safe autonomous", note.lower())

    def test_combined_mode_does_not_require_overlapping_triage_inside_downstream(self):
        """Downstream lane manuals are independent of email triage minutes."""
        moderate = _load("moderate.illustrative.json")
        email_only = deepcopy(moderate)
        email_only["aggregation_mode"] = "email_only"
        email_only["sensitivity"] = {"enabled": False}
        sales_only = deepcopy(moderate)
        sales_only["aggregation_mode"] = "sales_only"
        sales_only["sensitivity"] = {"enabled": False}
        combined = deepcopy(moderate)
        combined["aggregation_mode"] = "combined"
        combined["sensitivity"] = {"enabled": False}

        e = calculate_scenario(email_only, include_sensitivity=False)
        s = calculate_scenario(sales_only, include_sensitivity=False)
        c = calculate_scenario(combined, include_sensitivity=False)

        self.assertAlmostEqual(
            c["lanes"]["email_triage"]["hours_saved"],
            e["summary"]["hours_saved"],
        )
        self.assertAlmostEqual(
            c["lanes"]["sales_operations"]["hours_saved"],
            s["summary"]["hours_saved"],
        )
        # Combined hours_saved equals sum of lane hours_saved (no hidden re-triage).
        lane_sum = sum(
            lane["hours_saved"]
            for lane in c["lanes"].values()
            if lane["hours_saved"] is not None
        )
        self.assertAlmostEqual(c["summary"]["hours_saved"], lane_sum)

    def test_sensitivity_runs(self):
        scenario = _load("conservative.illustrative.json")
        result = calculate_scenario(scenario)
        sens = result["sensitivity"]
        self.assertTrue(sens["enabled"])
        self.assertGreater(len(sens["runs"]), 0)
        axes = {run["axis"] for run in sens["runs"]}
        self.assertIn("automatic_routing_coverage", axes)
        self.assertIn("human_review_minutes", axes)
        self.assertIn("loaded_labor_rate_per_hour", axes)
        self.assertIn("monthly_transaction_scale", axes)

    def test_default_scenario_bundle_builds(self):
        payload = build_results(DEFAULT_SCENARIOS)
        self.assertEqual(payload["phase"], "7B.4")
        self.assertEqual(len(payload["scenarios"]), 4)
        statuses = {sc["scenario_id"]: sc["status"] for sc in payload["scenarios"]}
        self.assertEqual(statuses["unmeasured-template"], "insufficient_assumptions")
        self.assertEqual(statuses["conservative-illustrative"], "illustrative_modeled_estimate")
        self.assertEqual(statuses["moderate-illustrative"], "illustrative_modeled_estimate")
        self.assertEqual(statuses["optimistic-illustrative"], "illustrative_modeled_estimate")

    def test_legacy_smoke_commercial_model_still_null_safe(self):
        from eval.metrics import commercial_model

        assumptions = json.loads(
            (ROOT / "eval" / "datasets" / "commercial-assumptions.example.json").read_text(
                encoding="utf-8"
            )
        )
        legacy = commercial_model(assumptions)
        self.assertEqual(legacy["status"], "insufficient_assumptions")
        self.assertIsNone(legacy["monthly_roi"])


if __name__ == "__main__":
    unittest.main()
