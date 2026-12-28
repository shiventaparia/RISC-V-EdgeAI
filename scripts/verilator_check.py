"""Run Verilator lint-all and line/toggle coverage on rv32_pipe5."""
from __future__ import annotations

import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
COV_DIR = ROOT / "build" / "coverage"
OBJ_DIR = ROOT / "build" / "obj_verilator"

PIPE5_RTL = [
    "rtl/rv32_alu.sv",
    "rtl/rv32_decode.sv",
    "rtl/rv32_regfile.sv",
    "rtl/dot4_pipe.sv",
    "rtl/rv32_pipe5.sv",
]


def run(cmd: list[str]) -> None:
    print("+", " ".join(cmd), flush=True)
    subprocess.run(cmd, cwd=ROOT, check=True)


def lint() -> None:
    all_rtl = sorted(str(p.relative_to(ROOT)) for p in (ROOT / "rtl").glob("*.sv"))
    fpga = [
        "fpga/har_system.sv",
        "fpga/live_classifier.sv",
        "fpga/live_system.sv",
        "fpga/imu_check.sv",
    ]
    run(["verilator", "--lint-only", "-Wall", "scripts/verilator.vlt",
         "--top-module", "rv32_pipe5", *PIPE5_RTL])
    run(["verilator", "--lint-only", "-Wall", "scripts/verilator.vlt",
         "--top-module", "live_system", *all_rtl, *fpga])
    print("VERILATOR LINT PASS")


def coverage(min_line_pct: float = 80.0) -> None:
    COV_DIR.mkdir(parents=True, exist_ok=True)
    OBJ_DIR.mkdir(parents=True, exist_ok=True)
    run([sys.executable, "scripts/rv32_iss.py", "--out", "build/diff"])
    run([
        "verilator", "--cc", "--exe", "--build", "-Wall", "scripts/verilator.vlt",
        "--coverage-line", "--coverage-toggle",
        "-GOVERLAP_DOT4=1'b1", "-GUSE_DSP=1'b0",
        "--top-module", "rv32_pipe5",
        "--Mdir", str(OBJ_DIR),
        *[str(ROOT / p) for p in PIPE5_RTL],
        str(ROOT / "tb/verilator_pipe5.cpp"),
    ])
    run([str(OBJ_DIR / "Vrv32_pipe5")])
    dat = COV_DIR / "coverage.dat"
    if not dat.exists():
        raise FileNotFoundError(f"Missing {dat}")
    # Parse Verilator coverage.dat directly (no external lcov dependency required).
    line_total = line_hit = toggle_total = toggle_hit = 0
    for row in dat.read_text(encoding="utf-8", errors="replace").splitlines():
        if not row.startswith("C "):
            continue
        m_page = re.search(r"\x01page\x02([^\x01\x02]+)", row)
        m_count = re.search(r" (\d+)$", row)
        if not m_page or not m_count:
            continue
        page = m_page.group(1)
        hit = int(m_count.group(1)) > 0
        if page.startswith("v_line"):
            line_total += 1
            line_hit += int(hit)
        elif page.startswith("v_toggle"):
            toggle_total += 1
            toggle_hit += int(hit)
    if line_total == 0:
        raise RuntimeError("No line coverage points recorded")
    line_pct = 100.0 * line_hit / line_total
    tog_pct = (100.0 * toggle_hit / toggle_total) if toggle_total else 0.0
    print(f"COVERAGE: line {line_hit}/{line_total} ({line_pct:.1f}%), "
          f"toggle {toggle_hit}/{toggle_total} ({tog_pct:.1f}%)")
    # Write machine-readable summary
    (COV_DIR / "summary.txt").write_text(
        f"line_hit={line_hit}\nline_total={line_total}\nline_pct={line_pct:.2f}\n"
        f"toggle_hit={toggle_hit}\ntoggle_total={toggle_total}\ntoggle_pct={tog_pct:.2f}\n",
        encoding="ascii",
    )
    if line_pct < min_line_pct:
        raise AssertionError(f"Line coverage {line_pct:.1f}% below threshold {min_line_pct:.1f}%")


def main() -> None:
    mode = sys.argv[1] if len(sys.argv) > 1 else "all"
    if mode in ("lint", "all"):
        lint()
    if mode in ("coverage", "all"):
        coverage()


if __name__ == "__main__":
    main()
