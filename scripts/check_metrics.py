"""CI drift checker ensuring docs/metrics.json matches docs/ml-rigor.json and Yosys stats."""
from __future__ import annotations

import json
import math
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def main() -> None:
    metrics = json.loads((ROOT / "docs/metrics.json").read_text(encoding="utf-8"))
    rigor = json.loads((ROOT / "docs/ml-rigor.json").read_text(encoding="utf-8"))

    checks = [
        ("ptq_int8_accuracy", rigor["ablation"]["ptq_global"]["accuracy"]),
        ("ptq_int8_macro_f1", rigor["ablation"]["ptq_global"]["macro_f1"]),
        ("float32_accuracy", rigor["ablation"]["float32"]["accuracy"]),
        ("group_kfold_acc_mean", rigor["group_kfold_5"]["acc_mean"]),
        ("vote3_accuracy", rigor["ablation"]["vote3_causal"]["accuracy"]),
    ]
    for key, exp in checks:
        got = metrics[key]
        if not math.isclose(got, exp, abs_tol=1e-9):
            raise AssertionError(f"Metrics drift on {key}: {got} != {exp}")

    area_path = ROOT / "build/features_area.json"
    if area_path.exists():
        area = json.loads(area_path.read_text(encoding="utf-8"))
        if metrics["imu_features_legacy_bits"] != area["legacy"]["num_memory_bits"]:
            raise AssertionError("imu_features_legacy_bits drifted")
        if metrics["imu_features_zbram_bits"] != area["algebraic"]["num_memory_bits"]:
            raise AssertionError("imu_features_zbram_bits drifted")

    for name in (
        "confusion-matrix.svg",
        "subject-accuracy.svg",
        "quantization-ablation.svg",
        "memory-reduction.svg",
        "dot4-overlap-wave.svg",
        "i2c-recovery-wave.svg",
        "scl-stretch.svg",
    ):
        p = ROOT / "docs/images" / name
        if not p.exists() or p.stat().st_size < 500:
            raise AssertionError(f"Missing or empty SVG artifact: {p}")

    print("METRICS DRIFT CHECK PASS: checked metrics and presence of 7 SVGs")


if __name__ == "__main__":
    main()
