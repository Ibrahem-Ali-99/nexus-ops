#!/usr/bin/env python3
"""CLI for the Phase 7B.4 standalone commercial calculator.

Examples:
  py -3 eval/commercial/run_calculator.py
  py -3 eval/commercial/run_calculator.py --scenario eval/commercial/scenarios/moderate.illustrative.json
  py -3 eval/commercial/run_calculator.py --all --out eval/results/phase-7b-4-commercial-results.json
"""

from __future__ import annotations

import argparse
import json
import sys
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

from eval.commercial.calculator import FORMULAS, calculate_scenario  # noqa: E402

SCENARIO_DIR = Path(__file__).resolve().parent / "scenarios"
DEFAULT_SCENARIOS = [
    SCENARIO_DIR / "unmeasured.template.json",
    SCENARIO_DIR / "conservative.illustrative.json",
    SCENARIO_DIR / "moderate.illustrative.json",
    SCENARIO_DIR / "optimistic.illustrative.json",
]
DEFAULT_OUT = ROOT / "eval" / "results" / "phase-7b-4-commercial-results.json"


def _load(path: Path) -> dict:
    return json.loads(path.read_text(encoding="utf-8"))


def _run_one(path: Path) -> dict:
    scenario = _load(path)
    result = calculate_scenario(scenario)
    result["scenario_path"] = str(path.relative_to(ROOT)).replace("\\", "/")
    return result


def build_results(paths: list[Path]) -> dict:
    scenarios = [_run_one(path) for path in paths]
    return {
        "phase": "7B.4",
        "kind": "commercial_impact_roi_assessment",
        "generated_utc": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "calculator": "eval/commercial/run_calculator.py",
        "formulas": FORMULAS,
        "evidence_pack": "eval/commercial/evidence/measured-evidence-7b3f.json",
        "disclaimer": (
            "Illustrative scenario outputs are modeled estimates under labeled "
            "assumptions. They are not measured operator savings and not proven "
            "customer ROI. Null inputs remain null."
        ),
        "scenarios": scenarios,
        "value_proposition_refs": [
            "docs/phase-7b-4-commercial-impact.md"
        ],
    }


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="NEXUS OPS Phase 7B.4 commercial calculator")
    parser.add_argument("--scenario", type=Path, help="Single scenario JSON path")
    parser.add_argument("--all", action="store_true", help="Run default scenario set")
    parser.add_argument(
        "--out",
        type=Path,
        default=None,
        help="Write machine-readable results JSON (default with --all)",
    )
    parser.add_argument("--pretty", action="store_true", help="Pretty-print JSON to stdout")
    args = parser.parse_args(argv)

    if args.scenario:
        paths = [args.scenario]
    else:
        paths = DEFAULT_SCENARIOS
        args.all = True

    payload = build_results(paths)
    text = json.dumps(payload, indent=2 if args.pretty or args.out else None, ensure_ascii=True)

    out = args.out
    if out is None and args.all and not args.scenario:
        out = DEFAULT_OUT
    if out is not None:
        out.parent.mkdir(parents=True, exist_ok=True)
        out.write_text(json.dumps(payload, indent=2, ensure_ascii=True) + "\n", encoding="utf-8")
        print(f"wrote {out}")

    if args.pretty or out is None:
        print(text)
    else:
        # Concise stdout summary
        for sc in payload["scenarios"]:
            summary = sc.get("summary") or {}
            print(
                f"{sc.get('scenario_id')}: status={sc.get('status')} "
                f"hours_saved={summary.get('hours_saved')} "
                f"monthly_net={summary.get('monthly_net_benefit')} "
                f"roi={summary.get('roi_annual_on_setup')}"
            )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
