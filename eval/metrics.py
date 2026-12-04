"""Classification and latency metrics for NEXUS OPS evaluation."""
from __future__ import annotations

from collections import Counter
from math import ceil
from typing import Iterable


def confusion_from_pairs(pairs: Iterable[tuple[str, str]], labels: list[str]) -> dict[str, dict[str, int]]:
    matrix = {actual: {pred: 0 for pred in labels} for actual in labels}
    for actual, pred in pairs:
        if actual not in matrix or pred not in matrix[actual]:
            continue
        matrix[actual][pred] += 1
    return matrix


def per_class_from_confusion(matrix: dict[str, dict[str, int]]) -> dict[str, dict[str, float]]:
    actuals = list(matrix)
    scores = {}
    for label in actuals:
        pred_labels = list(matrix[label])
        tp = matrix[label].get(label, 0)
        fp = sum(matrix[other].get(label, 0) for other in actuals if other != label)
        fn = sum(matrix[label].get(other, 0) for other in pred_labels if other != label)
        support = sum(matrix[label].values())
        precision = tp / (tp + fp) if (tp + fp) else 0.0
        recall = tp / (tp + fn) if (tp + fn) else 0.0
        f1 = (2 * precision * recall / (precision + recall)) if (precision + recall) else 0.0
        scores[label] = {
            "precision": precision,
            "recall": recall,
            "f1": f1,
            "support": support,
        }
    return scores


def summary_from_confusion(matrix: dict[str, dict[str, int]]) -> dict[str, float]:
    labels = list(matrix)
    total = sum(sum(row.values()) for row in matrix.values())
    correct = sum(matrix[label][label] for label in labels)
    per_class = per_class_from_confusion(matrix)
    macro = {
        key: sum(per_class[label][key] for label in labels) / len(labels)
        for key in ("precision", "recall", "f1")
    }
    weighted_f1 = 0.0
    if total:
        weighted_f1 = sum(per_class[label]["f1"] * per_class[label]["support"] for label in labels) / total
    return {
        "accuracy": (correct / total) if total else 0.0,
        "micro_f1": (correct / total) if total else 0.0,
        "macro_precision": macro["precision"],
        "macro_recall": macro["recall"],
        "macro_f1": macro["f1"],
        "weighted_f1": weighted_f1,
        "n": total,
    }


def wilson_interval(successes: int, n: int, z: float = 1.96) -> dict[str, float | int | None]:
    if n <= 0:
        return {"n": 0, "p": None, "low": None, "high": None, "z": z}
    p = successes / n
    denom = 1 + z * z / n
    centre = p + z * z / (2 * n)
    spread = z * ((p * (1 - p) / n + z * z / (4 * n * n)) ** 0.5)
    return {
        "n": n,
        "p": p,
        "low": max(0.0, (centre - spread) / denom),
        "high": min(1.0, (centre + spread) / denom),
        "z": z,
    }


def percentile(values: list[float], p: float, min_n: int) -> float | None:
    if len(values) < min_n:
        return None
    ordered = sorted(values)
    index = min(len(ordered) - 1, max(0, ceil((p / 100) * len(ordered)) - 1))
    return ordered[index]


def commercial_model(assumptions: dict) -> dict:
    def num(name: str) -> float | None:
        item = (assumptions.get("assumptions") or {}).get(name) or {}
        value = item.get("value")
        return float(value) if isinstance(value, (int, float)) else None

    manual = num("manual_minutes_per_email")
    assisted = num("assisted_minutes_per_email")
    review_minutes = num("human_review_minutes_per_reviewed_item")
    review_rate = num("review_rate")
    labor = num("loaded_labor_rate_per_hour")
    kwh = num("monthly_electricity_kwh")
    kwh_price = num("electricity_price_per_kwh")
    other = num("monthly_infrastructure_other_cost")
    volume = num("monthly_transaction_volume")

    saved_minutes = None
    if manual is not None and assisted is not None:
        saved_minutes = manual - assisted
        if review_minutes is not None and review_rate is not None:
            saved_minutes -= review_minutes * review_rate

    hours_saved = None
    if saved_minutes is not None and volume is not None:
        hours_saved = (saved_minutes * volume) / 60.0

    infra = None
    if kwh is not None and kwh_price is not None:
        infra = kwh * kwh_price
    if other is not None:
        infra = other if infra is None else infra + other

    labor_saved = None
    if hours_saved is not None and labor is not None:
        labor_saved = hours_saved * labor

    cost_per_txn = None
    if infra is not None and volume not in (None, 0):
        cost_per_txn = infra / volume

    break_even = None
    if saved_minutes not in (None, 0) and labor is not None and infra is not None:
        hours_per_txn = saved_minutes / 60.0
        value_per_txn = hours_per_txn * labor
        if value_per_txn > 0:
            break_even = infra / value_per_txn

    roi = None
    if labor_saved is not None and infra is not None and infra != 0:
        roi = (labor_saved - infra) / infra

    return {
        "status": "modeled_estimate" if any(v is not None for v in (hours_saved, cost_per_txn, roi)) else "insufficient_assumptions",
        "hours_saved_monthly": hours_saved,
        "labor_value_saved_monthly": labor_saved,
        "infrastructure_cost_monthly": infra,
        "cost_per_transaction": cost_per_txn,
        "break_even_monthly_volume": break_even,
        "monthly_roi": roi,
        "observed": False,
    }


def label_counts(rows: list[dict], field: str = "label") -> dict[str, int]:
    return dict(Counter(str(row.get(field)) for row in rows))
