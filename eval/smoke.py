"""Phase 7B.1 evaluation-framework smoke test. Does not call Ollama or mutate CRM."""
from __future__ import annotations

import hashlib
import json
import platform
import subprocess
import sys
from datetime import datetime, timezone
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from metrics import commercial_model, percentile, summary_from_confusion

ROOT = Path(__file__).resolve().parents[1]
EVAL = ROOT / "eval"


def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def load_jsonl(path: Path) -> list[dict]:
    rows = []
    for line in path.read_text(encoding="utf-8-sig").splitlines():
        if line.strip():
            rows.append(json.loads(line))
    return rows


def git_head() -> str | None:
    try:
        return subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=ROOT, text=True).strip()
    except (OSError, subprocess.CalledProcessError):
        return None


def main() -> int:
    catalog = json.loads((EVAL / "datasets" / "catalog.json").read_text(encoding="utf-8"))
    suites = json.loads((EVAL / "configs" / "suites.json").read_text(encoding="utf-8"))
    failures: list[str] = []
    checked = []
    for asset in catalog["assets"]:
        path = ROOT / asset["path"]
        if not path.is_file():
            failures.append(f"missing {asset['id']}")
            continue
        digest = sha256(path)
        expected = asset.get("sha256")
        if expected and digest != expected:
            failures.append(f"hash mismatch {asset['id']}")
        if asset.get("format") == "jsonl" and asset.get("rows"):
            rows = load_jsonl(path)
            if len(rows) != asset["rows"]:
                failures.append(f"row count {asset['id']} {len(rows)}!={asset['rows']}")
        checked.append({"id": asset["id"], "kind": asset["kind"], "path": asset["path"]})

    eval_rows = load_jsonl(ROOT / "benchmarks/data/phase-2.3b-evaluation.jsonl")
    dev_ids = {row.get("id") for row in load_jsonl(ROOT / "benchmarks/data/phase-2.3b-prompt-development.jsonl")}
    eval_ids = {row.get("id") for row in eval_rows}
    if eval_ids & dev_ids:
        failures.append("evaluation/dev id leakage")
    injection = sum(1 for row in eval_rows if row.get("prompt_injection") is True)
    if injection != 6:
        failures.append(f"expected 6 injection eval rows, found {injection}")

    historical = json.loads((ROOT / "benchmarks/results/phase-2.3b-benchmark.json").read_text(encoding="utf-8"))
    recomputed = summary_from_confusion(historical["baseline"]["confusionMatrix"])
    if abs(recomputed["macro_f1"] - historical["baseline"]["macroF1"]) > 1e-9:
        failures.append("baseline macro F1 recompute mismatch")
    llm = summary_from_confusion(historical["localLlm"]["confusionMatrix"])
    if abs(llm["macro_f1"] - historical["localLlm"]["macroF1"]) > 1e-9:
        failures.append("localLlm macro F1 recompute mismatch")

    rules = suites["latency_sample_rules"]
    if percentile([1, 2, 3], 50, rules["p50_min_n"]) is None:
        failures.append("p50 should compute at n=3")
    if percentile(list(range(19)), 95, rules["p95_min_n"]) is not None:
        failures.append("p95 must stay null below 20 samples")
    if percentile(list(range(20)), 95, rules["p95_min_n"]) is None:
        failures.append("p95 should compute at n=20")

    commercial = commercial_model(json.loads((EVAL / "datasets/commercial-assumptions.example.json").read_text(encoding="utf-8")))
    if commercial["status"] != "insufficient_assumptions":
        failures.append("empty commercial assumptions must not invent ROI")

    report = {
        "phase": "7B.1",
        "kind": "framework_smoke",
        "observed_model_run": False,
        "crm_writes": False,
        "gmail": False,
        "telegram": False,
        "generated_at": datetime.now(timezone.utc).isoformat(),
        "git_head": git_head(),
        "environment": {
            "os": platform.platform(),
            "python": sys.version.split()[0],
            "cpu": "AMD Ryzen 7 9800X3D 8-Core Processor",
            "logical_processors": 16,
            "ram_bytes": 33446481920,
            "gpu": "NVIDIA GeForce RTX 5070",
            "gpu_memory_mib": 12227,
            "nvidia_driver": "616.92",
            "model": suites["inference"]["model"],
            "quantization": suites["inference"]["quantization"],
            "request_num_ctx": suites["inference"]["num_ctx"],
            "request_temperature": suites["inference"]["temperature"],
            "think": suites["inference"]["think"],
        },
        "assets_checked": checked,
        "email_eval_rows": len(eval_rows),
        "email_injection_rows": injection,
        "recomputed_baseline_macro_f1": recomputed["macro_f1"],
        "recomputed_local_llm_macro_f1": llm["macro_f1"],
        "commercial": commercial,
        "failures": failures,
        "ok": not failures,
    }
    out_dir = EVAL / "results" / "smoke"
    out_dir.mkdir(parents=True, exist_ok=True)
    out_path = out_dir / "phase-7b-1-smoke.json"
    out_path.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    print(json.dumps({"ok": report["ok"], "path": str(out_path.relative_to(ROOT)), "failures": failures}, indent=2))
    return 0 if report["ok"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
