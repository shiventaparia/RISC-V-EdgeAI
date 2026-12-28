"""Compare Yosys technology-independent memory bits & cell counts for imu_features."""
from __future__ import annotations

import json
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def yosys_stat(use_cut_rom: int) -> dict:
    sim_dir = ROOT / "build" / "live" / "fixture"
    out_json = ROOT / "build" / f"feat_stat_{use_cut_rom}.json"
    out_json.parent.mkdir(parents=True, exist_ok=True)
    script = (
        f"read_verilog -sv {ROOT / 'rtl/imu_features.sv'}; "
        f"chparam -set USE_CUT_ROM {use_cut_rom} imu_features; "
        f"hierarchy -check -top imu_features; "
        f"proc; opt; tee -q -o {out_json} stat -json"
    )
    subprocess.run(["yosys", "-q", "-p", script], cwd=sim_dir, capture_output=True, text=True, check=True)
    data = json.loads(out_json.read_text(encoding="utf-8"))
    mod = data["design"]
    return {
        "use_cut_rom": use_cut_rom,
        "num_cells": mod.get("num_cells", 0),
        "num_memories": mod.get("num_memories", 0),
        "num_memory_bits": mod.get("num_memory_bits", 0),
        "num_processes": mod.get("num_processes", 0),
        "cells_by_type": mod.get("num_cells_by_type", {}),
    }


def main() -> None:
    legacy = yosys_stat(1)
    algebraic = yosys_stat(0)
    print(f"USE_CUT_ROM=1 (legacy BRAM cuts):  memories={legacy['num_memories']} "
          f"memory_bits={legacy['num_memory_bits']} cells={legacy['num_cells']}")
    print(f"USE_CUT_ROM=0 (zero-BRAM affine):  memories={algebraic['num_memories']} "
          f"memory_bits={algebraic['num_memory_bits']} cells={algebraic['num_cells']}")
    # Ensure parameter table shrunk dramatically (24x112=2688 vs 6144x41=251904!)
    if algebraic["num_memory_bits"] >= legacy["num_memory_bits"]:
        raise AssertionError("Expected algebraic quantizer to reduce memory bits")
    reduction = 100.0 * (1.0 - algebraic["num_memory_bits"] / legacy["num_memory_bits"])
    print(f"Memory-bit reduction: {reduction:.1f}% "
          f"({legacy['num_memory_bits']} -> {algebraic['num_memory_bits']} bits)")
    out = ROOT / "build" / "features_area.json"
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(json.dumps({"legacy": legacy, "algebraic": algebraic, "reduction_pct": reduction}, indent=2), encoding="ascii")


if __name__ == "__main__":
    main()
