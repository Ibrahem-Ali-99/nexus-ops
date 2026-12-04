"""Standalone commercial impact / ROI calculator for NEXUS OPS Phase 7B.4.

Null inputs remain null. Illustrative scenario values must be labeled in the
scenario JSON; this module never invents measured labor times or wattage.
"""

from __future__ import annotations

from copy import deepcopy
from typing import Any


FORMULAS = {
    "email_manual_hours": "V_e * T_manual_e / 60",
    "email_assisted_minutes_per_item": (
        "C_auto * T_auto_residual_e + R_review * T_review_e + R_incorrect * T_remediation_e"
    ),
    "email_assisted_hours": "V_e * assisted_minutes_per_item / 60",
    "invoice_manual_hours": "V_i * T_manual_i / 60",
    "invoice_assisted_minutes_per_item": (
        "S_native * T_assist_native + S_scanned * T_assist_scanned "
        "+ T_verify_i + R_correction_i * T_correction_i + T_recon_assist"
    ),
    "sales_manual_hours": "V_s * T_manual_s / 60",
    "sales_assisted_minutes_per_item": (
        "T_assist_s + R_correction_s * T_correction_s"
    ),
    "support_manual_hours": "V_t * T_manual_t / 60",
    "support_assisted_minutes_per_item": (
        "T_categorize_assist + T_draft_assist + T_review_t"
    ),
    "hours_saved": "manual_hours - assisted_hours",
    "gross_labor_savings": "hours_saved * W",
    "electricity_kwh": (
        "(P_active_w * H_active + P_idle_w * H_idle) / 1000"
    ),
    "electricity_cost": "electricity_kwh * price_per_kwh",
    "hardware_monthly": "hardware_acquisition_cost / (depreciation_months)",
    "recurring_opex": (
        "electricity_cost + hardware_monthly + hosting_monthly + maintenance_hours * W "
        "+ qa_hours * W + remediation_overhead_hours * W + backup_overhead_hours * W "
        "+ other_monthly + paid_ai_api_monthly"
    ),
    "monthly_net_benefit": "gross_labor_savings - recurring_opex",
    "annual_net_benefit": "12 * monthly_net_benefit",
    "cost_per_transaction": "recurring_opex / total_monthly_transactions",
    "setup_payback_months": "setup_cost / monthly_net_benefit  (if monthly_net_benefit > 0)",
    "roi_annual_on_setup": "(annual_net_benefit - setup_cost) / setup_cost  (if setup_cost > 0)",
    "break_even_volume_note": (
        "Solved numerically for a single volume scalar applied to the active "
        "aggregation mode when savings scale linearly with volume and opex has "
        "fixed + optional per-txn components."
    ),
    "double_counting_rule": (
        "Lane times exclude email triage. Combined mode sums email triage savings "
        "plus downstream lane savings without re-adding triage time inside invoice/"
        "sales/support manual baselines."
    ),
}


def _num(value: Any) -> float | None:
    if value is None:
        return None
    if isinstance(value, bool):
        return None
    if isinstance(value, (int, float)):
        return float(value)
    return None


def _field(block: dict | None, key: str) -> tuple[float | None, str | None]:
    if not isinstance(block, dict):
        return None, None
    item = block.get(key)
    if item is None:
        return None, None
    if isinstance(item, (int, float)):
        return float(item), "bare_number"
    if isinstance(item, dict):
        return _num(item.get("value")), item.get("provenance")
    return None, None


def _require_pair(a: float | None, b: float | None) -> bool:
    return a is not None and b is not None


def _hours_from_minutes(volume: float | None, minutes: float | None) -> float | None:
    if not _require_pair(volume, minutes):
        return None
    return (volume * minutes) / 60.0


def _sum_nullable(values: list[float | None]) -> float | None:
    present = [v for v in values if v is not None]
    if not present:
        return None
    return float(sum(present))


def _lane_email(inputs: dict) -> dict:
    volume, _ = _field(inputs, "monthly_email_volume")
    manual_m, _ = _field(inputs, "manual_triage_minutes")
    auto_cov, _ = _field(inputs, "automatic_routing_coverage")
    review_rate, _ = _field(inputs, "human_review_rate")
    incorrect_rate, _ = _field(inputs, "incorrect_routing_rate")
    auto_residual_m, _ = _field(inputs, "auto_route_residual_minutes")
    review_m, _ = _field(inputs, "human_review_minutes")
    remediation_m, _ = _field(inputs, "incorrect_routing_remediation_minutes")

    # Defaults for residual assisted time on auto routes: 0 when coverage known
    # but residual minutes omitted — only when auto_cov is present.
    if auto_residual_m is None and auto_cov is not None:
        auto_residual_m = 0.0
    if incorrect_rate is None and auto_cov is not None:
        incorrect_rate = 0.0
    if remediation_m is None and incorrect_rate == 0.0:
        remediation_m = 0.0

    assisted_m = None
    if all(v is not None for v in (auto_cov, review_rate, incorrect_rate, auto_residual_m, review_m, remediation_m)):
        assisted_m = (
            auto_cov * auto_residual_m
            + review_rate * review_m
            + incorrect_rate * remediation_m
        )

    manual_h = _hours_from_minutes(volume, manual_m)
    assisted_h = _hours_from_minutes(volume, assisted_m)
    saved_h = None
    if _require_pair(manual_h, assisted_h):
        saved_h = manual_h - assisted_h

    return {
        "lane": "email_triage",
        "monthly_volume": volume,
        "manual_hours": manual_h,
        "assisted_hours": assisted_h,
        "hours_saved": saved_h,
        "assisted_minutes_per_item": assisted_m,
        "inputs_used": {
            "monthly_email_volume": volume,
            "manual_triage_minutes": manual_m,
            "automatic_routing_coverage": auto_cov,
            "human_review_rate": review_rate,
            "incorrect_routing_rate": incorrect_rate,
            "auto_route_residual_minutes": auto_residual_m,
            "human_review_minutes": review_m,
            "incorrect_routing_remediation_minutes": remediation_m,
        },
    }


def _lane_invoice(inputs: dict) -> dict:
    volume, _ = _field(inputs, "monthly_invoice_volume")
    manual_m, _ = _field(inputs, "manual_processing_minutes")
    native_share, _ = _field(inputs, "native_text_share")
    scanned_share, _ = _field(inputs, "scanned_share")
    assist_native_m, _ = _field(inputs, "assisted_minutes_native")
    assist_scanned_m, _ = _field(inputs, "assisted_minutes_scanned")
    verify_m, _ = _field(inputs, "human_verification_minutes")
    correction_rate, _ = _field(inputs, "correction_rate")
    correction_m, _ = _field(inputs, "correction_minutes")
    recon_m, _ = _field(inputs, "reconciliation_assist_minutes")

    if native_share is not None and scanned_share is None:
        scanned_share = max(0.0, 1.0 - native_share)
    if scanned_share is not None and native_share is None:
        native_share = max(0.0, 1.0 - scanned_share)
    if correction_rate is None and verify_m is not None:
        correction_rate = 0.0
    if correction_m is None and correction_rate == 0.0:
        correction_m = 0.0
    if recon_m is None and verify_m is not None:
        recon_m = 0.0

    assisted_m = None
    needed = (
        native_share,
        scanned_share,
        assist_native_m,
        assist_scanned_m,
        verify_m,
        correction_rate,
        correction_m,
        recon_m,
    )
    if all(v is not None for v in needed):
        assisted_m = (
            native_share * assist_native_m
            + scanned_share * assist_scanned_m
            + verify_m
            + correction_rate * correction_m
            + recon_m
        )

    manual_h = _hours_from_minutes(volume, manual_m)
    assisted_h = _hours_from_minutes(volume, assisted_m)
    saved_h = None
    if _require_pair(manual_h, assisted_h):
        saved_h = manual_h - assisted_h

    return {
        "lane": "invoice_processing",
        "monthly_volume": volume,
        "manual_hours": manual_h,
        "assisted_hours": assisted_h,
        "hours_saved": saved_h,
        "assisted_minutes_per_item": assisted_m,
        "safety_note": (
            "Document exact-match rate is not treated as safe autonomous "
            "invoice processing. This lane always models human verification time."
        ),
        "inputs_used": {
            "monthly_invoice_volume": volume,
            "manual_processing_minutes": manual_m,
            "native_text_share": native_share,
            "scanned_share": scanned_share,
            "assisted_minutes_native": assist_native_m,
            "assisted_minutes_scanned": assist_scanned_m,
            "human_verification_minutes": verify_m,
            "correction_rate": correction_rate,
            "correction_minutes": correction_m,
            "reconciliation_assist_minutes": recon_m,
        },
    }


def _lane_sales(inputs: dict) -> dict:
    volume, _ = _field(inputs, "monthly_inquiry_volume")
    manual_m, _ = _field(inputs, "manual_qualification_crm_minutes")
    assist_m, _ = _field(inputs, "assisted_qualification_crm_minutes")
    correction_rate, _ = _field(inputs, "correction_rate")
    correction_m, _ = _field(inputs, "correction_minutes")

    if correction_rate is None and assist_m is not None:
        correction_rate = 0.0
    if correction_m is None and correction_rate == 0.0:
        correction_m = 0.0

    assisted_m = None
    if all(v is not None for v in (assist_m, correction_rate, correction_m)):
        assisted_m = assist_m + correction_rate * correction_m

    manual_h = _hours_from_minutes(volume, manual_m)
    assisted_h = _hours_from_minutes(volume, assisted_m)
    saved_h = None
    if _require_pair(manual_h, assisted_h):
        saved_h = manual_h - assisted_h

    return {
        "lane": "sales_operations",
        "monthly_volume": volume,
        "manual_hours": manual_h,
        "assisted_hours": assisted_h,
        "hours_saved": saved_h,
        "assisted_minutes_per_item": assisted_m,
        "inputs_used": {
            "monthly_inquiry_volume": volume,
            "manual_qualification_crm_minutes": manual_m,
            "assisted_qualification_crm_minutes": assist_m,
            "correction_rate": correction_rate,
            "correction_minutes": correction_m,
        },
    }


def _lane_support(inputs: dict) -> dict:
    volume, _ = _field(inputs, "monthly_ticket_volume")
    manual_m, _ = _field(inputs, "manual_categorize_prioritize_minutes")
    cat_assist_m, _ = _field(inputs, "assisted_categorize_prioritize_minutes")
    draft_assist_m, _ = _field(inputs, "assisted_draft_minutes")
    review_m, _ = _field(inputs, "human_draft_review_minutes")

    if draft_assist_m is None and cat_assist_m is not None:
        draft_assist_m = 0.0
    if review_m is None and cat_assist_m is not None:
        review_m = 0.0

    assisted_m = None
    if all(v is not None for v in (cat_assist_m, draft_assist_m, review_m)):
        assisted_m = cat_assist_m + draft_assist_m + review_m

    manual_h = _hours_from_minutes(volume, manual_m)
    assisted_h = _hours_from_minutes(volume, assisted_m)
    saved_h = None
    if _require_pair(manual_h, assisted_h):
        saved_h = manual_h - assisted_h

    return {
        "lane": "customer_support",
        "monthly_volume": volume,
        "manual_hours": manual_h,
        "assisted_hours": assisted_h,
        "hours_saved": saved_h,
        "assisted_minutes_per_item": assisted_m,
        "inputs_used": {
            "monthly_ticket_volume": volume,
            "manual_categorize_prioritize_minutes": manual_m,
            "assisted_categorize_prioritize_minutes": cat_assist_m,
            "assisted_draft_minutes": draft_assist_m,
            "human_draft_review_minutes": review_m,
        },
    }


def _opex(cost: dict, labor_rate: float | None) -> dict:
    active_w, _ = _field(cost, "active_power_watts")
    idle_w, _ = _field(cost, "idle_power_watts")
    active_h, _ = _field(cost, "monthly_active_hours")
    idle_h, _ = _field(cost, "monthly_idle_hours")
    kwh_price, _ = _field(cost, "electricity_price_per_kwh")
    # Optional direct kWh override when wattage is unmeasured
    kwh_direct, _ = _field(cost, "monthly_electricity_kwh")

    electricity_kwh = None
    if kwh_direct is not None:
        electricity_kwh = kwh_direct
    elif all(v is not None for v in (active_w, idle_w, active_h, idle_h)):
        electricity_kwh = (active_w * active_h + idle_w * idle_h) / 1000.0

    electricity_cost = None
    if _require_pair(electricity_kwh, kwh_price):
        electricity_cost = electricity_kwh * kwh_price

    hardware_cost, _ = _field(cost, "hardware_acquisition_cost")
    dep_months, _ = _field(cost, "depreciation_months")
    hardware_monthly = None
    if _require_pair(hardware_cost, dep_months) and dep_months not in (0, 0.0):
        hardware_monthly = hardware_cost / dep_months

    hosting, _ = _field(cost, "monthly_hosting_cost")
    other, _ = _field(cost, "monthly_other_infrastructure_cost")
    paid_api, _ = _field(cost, "paid_ai_api_monthly_cost")
    if paid_api is None:
        # Local inference architecture: API cost is explicitly zero when omitted
        # only if scenario sets paid_ai_api_known_zero; otherwise remain null.
        known_zero = cost.get("paid_ai_api_monthly_cost")
        if isinstance(known_zero, dict) and known_zero.get("value") == 0:
            paid_api = 0.0
        elif known_zero == 0:
            paid_api = 0.0

    maint_h, _ = _field(cost, "monthly_maintenance_hours")
    qa_h, _ = _field(cost, "monthly_qa_review_hours")
    rem_h, _ = _field(cost, "monthly_error_remediation_hours")
    backup_h, _ = _field(cost, "monthly_backup_overhead_hours")

    def labor_cost(hours: float | None) -> float | None:
        if not _require_pair(hours, labor_rate):
            return None
        return hours * labor_rate

    maint_cost = labor_cost(maint_h)
    qa_cost = labor_cost(qa_h)
    rem_cost = labor_cost(rem_h)
    backup_cost = labor_cost(backup_h)

    opex_parts = [
        electricity_cost,
        hardware_monthly,
        hosting,
        other,
        paid_api,
        maint_cost,
        qa_cost,
        rem_cost,
        backup_cost,
    ]
    # A lone architecture fact that paid API == 0 must not imply total opex is $0
    # when every other cost input remains unmeasured.
    non_api_present = any(
        v is not None
        for v in (
            electricity_cost,
            hardware_monthly,
            hosting,
            other,
            maint_cost,
            qa_cost,
            rem_cost,
            backup_cost,
        )
    )
    if non_api_present:
        recurring = _sum_nullable(opex_parts)
    else:
        recurring = None

    # If some opex components exist but electricity is intentionally null,
    # still report partial recurring opex from known components.
    return {
        "electricity_kwh": electricity_kwh,
        "electricity_cost": electricity_cost,
        "hardware_monthly": hardware_monthly,
        "hosting_monthly": hosting,
        "other_monthly": other,
        "paid_ai_api_monthly": paid_api,
        "maintenance_labor_cost": maint_cost,
        "qa_labor_cost": qa_cost,
        "error_remediation_labor_cost": rem_cost,
        "backup_overhead_labor_cost": backup_cost,
        "recurring_operational_cost": recurring,
        "unmeasured_note": (
            "Null wattage/kWh means electricity was not measured and is excluded "
            "from recurring opex rather than invented."
        ),
    }


def _aggregate(lanes: dict[str, dict], mode: str) -> dict:
    """Aggregate lane hours. Combined mode sums non-overlapping lane definitions."""
    selected: list[str]
    if mode == "email_only":
        selected = ["email_triage"]
    elif mode == "invoice_only":
        selected = ["invoice_processing"]
    elif mode == "sales_only":
        selected = ["sales_operations"]
    elif mode == "support_only":
        selected = ["customer_support"]
    else:
        # combined: email triage + downstream lanes (no double-count of triage)
        selected = [
            "email_triage",
            "invoice_processing",
            "sales_operations",
            "customer_support",
        ]

    manual = _sum_nullable([lanes[k]["manual_hours"] for k in selected if k in lanes])
    assisted = _sum_nullable([lanes[k]["assisted_hours"] for k in selected if k in lanes])
    saved = _sum_nullable([lanes[k]["hours_saved"] for k in selected if k in lanes])
    volume = _sum_nullable([lanes[k]["monthly_volume"] for k in selected if k in lanes])

    return {
        "aggregation_mode": mode,
        "lanes_included": selected,
        "manual_hours": manual,
        "assisted_hours": assisted,
        "hours_saved": saved,
        "total_monthly_transactions": volume,
        "double_counting_guard": (
            "Downstream lane manual baselines exclude email triage time; "
            "combined mode therefore does not double-count routing labor."
        ),
    }


def _break_even_volume(
    *,
    hours_saved: float | None,
    volume: float | None,
    labor_rate: float | None,
    recurring: float | None,
    fixed_opex: float | None,
) -> float | None:
    """Break-even total transaction volume assuming linear savings with volume.

    Uses average hours saved per transaction from the base scenario, and treats
    recurring opex as fixed with respect to volume for this illustrative solve.
    """
    if hours_saved is None or volume in (None, 0, 0.0) or labor_rate is None:
        return None
    opex = recurring if recurring is not None else fixed_opex
    if opex is None:
        return None
    hours_per_txn = hours_saved / volume
    value_per_txn = hours_per_txn * labor_rate
    if value_per_txn <= 0:
        return None
    return opex / value_per_txn


def _sensitivity(base_scenario: dict, base_result: dict) -> dict:
    cfg = base_scenario.get("sensitivity") or {}
    if not cfg.get("enabled"):
        return {"enabled": False, "runs": []}

    axes = cfg.get("axes") or {}
    runs = []
    for axis_name, values in axes.items():
        for value in values:
            scenario = deepcopy(base_scenario)
            # Map axis to input location
            if axis_name == "automatic_routing_coverage":
                scenario.setdefault("email", {})["automatic_routing_coverage"] = {
                    "value": value,
                    "provenance": "sensitivity",
                }
                # Keep review rate complementary when both were complementary
                review = scenario["email"].get("human_review_rate")
                if isinstance(review, dict) and review.get("value") is not None:
                    scenario["email"]["human_review_rate"] = {
                        "value": max(0.0, 1.0 - float(value)),
                        "provenance": "sensitivity_complement",
                    }
            elif axis_name == "human_review_minutes":
                scenario.setdefault("email", {})["human_review_minutes"] = {
                    "value": value,
                    "provenance": "sensitivity",
                }
            elif axis_name == "loaded_labor_rate_per_hour":
                scenario.setdefault("labor", {})["loaded_labor_rate_per_hour"] = {
                    "value": value,
                    "provenance": "sensitivity",
                }
            elif axis_name == "monthly_email_volume":
                scenario.setdefault("email", {})["monthly_email_volume"] = {
                    "value": value,
                    "provenance": "sensitivity",
                }
            elif axis_name == "monthly_transaction_scale":
                # Scale all lane volumes
                for lane_key, vol_key in (
                    ("email", "monthly_email_volume"),
                    ("invoice", "monthly_invoice_volume"),
                    ("sales", "monthly_inquiry_volume"),
                    ("support", "monthly_ticket_volume"),
                ):
                    block = scenario.get(lane_key) or {}
                    current, _ = _field(block, vol_key)
                    if current is not None:
                        scenario.setdefault(lane_key, {})[vol_key] = {
                            "value": current * float(value),
                            "provenance": "sensitivity_scale",
                        }
            else:
                continue

            scenario["sensitivity"] = {"enabled": False}
            result = calculate_scenario(scenario, include_sensitivity=False)
            summary = result.get("summary") or {}
            runs.append(
                {
                    "axis": axis_name,
                    "value": value,
                    "hours_saved": summary.get("hours_saved"),
                    "gross_labor_savings": summary.get("gross_labor_savings"),
                    "monthly_net_benefit": summary.get("monthly_net_benefit"),
                    "annual_net_benefit": summary.get("annual_net_benefit"),
                    "roi_annual_on_setup": summary.get("roi_annual_on_setup"),
                }
            )

    return {"enabled": True, "base_scenario_id": base_scenario.get("scenario_id"), "runs": runs}


def calculate_scenario(scenario: dict, include_sensitivity: bool = True) -> dict:
    """Compute commercial outputs for one scenario configuration."""
    labor_block = scenario.get("labor") or {}
    labor_rate, labor_prov = _field(labor_block, "loaded_labor_rate_per_hour")
    currency = scenario.get("currency") or "USD"
    aggregation = scenario.get("aggregation_mode") or "combined"

    email = _lane_email(scenario.get("email") or {})
    invoice = _lane_invoice(scenario.get("invoice") or {})
    sales = _lane_sales(scenario.get("sales") or {})
    support = _lane_support(scenario.get("support") or {})
    lanes = {
        "email_triage": email,
        "invoice_processing": invoice,
        "sales_operations": sales,
        "customer_support": support,
    }
    agg = _aggregate(lanes, aggregation)
    opex = _opex(scenario.get("cost") or {}, labor_rate)

    hours_saved = agg.get("hours_saved")
    gross = None
    if _require_pair(hours_saved, labor_rate):
        gross = hours_saved * labor_rate

    recurring = opex.get("recurring_operational_cost")
    monthly_net = None
    if _require_pair(gross, recurring):
        monthly_net = gross - recurring
    elif gross is not None and recurring is None:
        # Labor savings known but opex incomplete
        monthly_net = None

    annual_net = None if monthly_net is None else monthly_net * 12.0

    setup, setup_prov = _field(scenario.get("cost") or {}, "one_time_setup_cost")
    install, _ = _field(scenario.get("cost") or {}, "installation_onboarding_cost")
    setup_total = _sum_nullable([setup, install])

    payback = None
    if _require_pair(setup_total, monthly_net) and monthly_net > 0 and setup_total is not None:
        payback = setup_total / monthly_net

    roi = None
    if (
        annual_net is not None
        and setup_total is not None
        and setup_total > 0
    ):
        roi = (annual_net - setup_total) / setup_total

    cost_per_txn = None
    volume = agg.get("total_monthly_transactions")
    if _require_pair(recurring, volume) and volume not in (0, 0.0):
        cost_per_txn = recurring / volume

    break_even = _break_even_volume(
        hours_saved=hours_saved,
        volume=volume,
        labor_rate=labor_rate,
        recurring=recurring,
        fixed_opex=recurring,
    )

    missing = []
    for label, value in (
        ("loaded_labor_rate_per_hour", labor_rate),
        ("hours_saved", hours_saved),
        ("recurring_operational_cost", recurring),
        ("one_time_setup_cost_total", setup_total),
    ):
        if value is None:
            missing.append(label)

    status = "modeled_estimate"
    if hours_saved is None and recurring is None:
        status = "insufficient_assumptions"
    elif scenario.get("kind") == "illustrative":
        status = "illustrative_modeled_estimate"
    elif scenario.get("kind") == "unmeasured_template":
        status = "insufficient_assumptions"

    result = {
        "scenario_id": scenario.get("scenario_id"),
        "kind": scenario.get("kind"),
        "label": scenario.get("label"),
        "currency": currency,
        "status": status,
        "formulas": FORMULAS,
        "labor_rate_per_hour": labor_rate,
        "labor_rate_provenance": labor_prov,
        "lanes": lanes,
        "aggregate": agg,
        "operating_cost": opex,
        "summary": {
            "manual_hours": agg.get("manual_hours"),
            "assisted_hours": agg.get("assisted_hours"),
            "hours_saved": hours_saved,
            "gross_labor_savings": gross,
            "recurring_operational_cost": recurring,
            "monthly_net_benefit": monthly_net,
            "annual_net_benefit": annual_net,
            "cost_per_transaction": cost_per_txn,
            "break_even_monthly_volume": break_even,
            "setup_cost_total": setup_total,
            "setup_payback_months": payback,
            "roi_annual_on_setup": roi,
            "paid_ai_api_monthly": opex.get("paid_ai_api_monthly"),
        },
        "missing_or_null_inputs": missing,
        "assumptions_disclaimer": scenario.get("assumptions_disclaimer"),
        "measured_evidence_refs": scenario.get("measured_evidence_refs") or [],
    }

    if include_sensitivity:
        result["sensitivity"] = _sensitivity(scenario, result)
    else:
        result["sensitivity"] = {"enabled": False, "runs": []}

    return result
