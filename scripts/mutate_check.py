"""Run targeted RTL mutation tests in an isolated copy under build/mutants."""
from __future__ import annotations

import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
WORK = ROOT / "build" / "mutants"

MUTANTS = [
    (
        "regfile_read_x0_unmasked",
        "rtl/rv32_regfile.sv",
        "assign a = rs1 == 0 ? 32'b0 : regs[rs1];",
        "assign a = regs[rs1];",
        "diff_pipe5_overlap",
    ),
    (
        "alu_sra_logical",
        "rtl/rv32_alu.sv",
        "4'hD: result = $signed(a) >>> b[4:0];",
        "4'hD: result = a >> b[4:0];",
        "diff_pipe5_overlap",
    ),
    (
        "dot4_narrow_sum",
        "rtl/dot4_pipe.sv",
        "assign y = {{14{sum[17]}}, sum};",
        "assign y = {{15{sum[16]}}, sum[16:0]};",
        "dot4_equiv",
    ),
    (
        "lbu_sign_extend",
        "rtl/rv32_pipe5.sv",
        "4: loaded = {24'b0,shifted[7:0]};",
        "4: loaded = {{24{shifted[7]}},shifted[7:0]};",
        "diff_pipe5_overlap",
    ),
    (
        "dvalid_during_reset",
        "rtl/rv32_pipe5.sv",
        "assign d_valid = !reset && mem_v && (mem_load || mem_store);",
        "assign d_valid = mem_v && (mem_load || mem_store);",
        "diff_pipe5_overlap",
    ),
    (
        "bgeu_signed",
        "rtl/rv32_pipe5.sv",
        "default: taken = ex_a >= ex_b;",
        "default: taken = $signed(ex_a) >= $signed(ex_b);",
        "diff_pipe5_overlap",
    ),
    (
        "overlap_hazard_drop_mem",
        "rtl/rv32_pipe5.sv",
        "(mem_v && mem_we && ((src1 && mem_rd == rs1) || (src2 && mem_rd == rs2)));",
        "1'b0;",
        "diff_pipe5_overlap",
    ),
    (
        "i2c_stuck_budget",
        "rtl/imu_i2c.sv",
        "budget <= budget - 1'b1;",
        "budget <= budget;",
        "i2c_formal",
    ),
    (
        "i2c_late_release",
        "rtl/imu_i2c.sv",
        "wire high_ready = scl && (QUARTER < 4 || high_seen);",
        "wire high_ready = scl;",
        "i2c_timing",
    ),
    (
        "i2c_free_early_start",
        "rtl/imu_i2c.sv",
        "FREE: if (scl) state <= FREE_GUARD;",
        "FREE: if (scl) state <= FREE_SETUP;",
        "i2c_timing",
    ),
]


def run_check(kind: str, cwd: Path) -> bool:
    rtl = sorted(str(p.relative_to(cwd)) for p in (cwd / "rtl").glob("*.sv"))
    if kind == "i2c_timing":
        subprocess.run(["iverilog", "-g2012", "-s", "imu_i2c_timing_tb", "-o", "build/timing",
                        "rtl/imu_i2c.sv", "tb/imu_i2c_timing_tb.sv"], cwd=cwd,
                       timeout=30, check=True)
        result = subprocess.run(["vvp", "build/timing"], cwd=cwd, capture_output=True,
                                text=True, timeout=120)
        if result.returncode and "I2C timing violation" not in result.stdout + result.stderr:
            raise RuntimeError(result.stdout + result.stderr)
        return result.returncode == 0
    if kind == "diff_pipe5_overlap":
        bin_path = cwd / "build" / "mut_diff"
        c1 = subprocess.run(
            ["iverilog", "-g2012", "-s", "diff_tb", "-Pdiff_tb.PIPE5=1",
             "-Pdiff_tb.OVERLAP_DOT4=1", "-o", str(bin_path), *rtl, "tb/diff_tb.sv"],
            cwd=cwd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=30,
        )
        if c1.returncode != 0:
            return False
        c2 = subprocess.run(["vvp", str(bin_path)], cwd=cwd,
                            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=30)
        return c2.returncode == 0
    if kind == "dot4_equiv":
        r = subprocess.run(["yosys", "-q", "-c", "scripts/check_dot4_equiv.tcl"],
                           cwd=cwd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=60)
        return r.returncode == 0
    if kind == "i2c_formal":
        r = subprocess.run(["yosys", "-q", "-c", "scripts/check_i2c.tcl"],
                           cwd=cwd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=60)
        return r.returncode == 0
    raise ValueError(kind)


def stage_workspace(dst: Path) -> None:
    if dst.exists():
        shutil.rmtree(dst)
    dst.mkdir(parents=True)
    for folder in ("rtl", "tb", "scripts"):
        shutil.copytree(ROOT / folder, dst / folder)
    (dst / "build").mkdir()
    shutil.copytree(ROOT / "build" / "diff", dst / "build" / "diff")


def main() -> None:
    # Ensure diff vectors exist
    subprocess.run([sys.executable, str(ROOT / "scripts" / "rv32_iss.py"),
                    "--out", str(ROOT / "build" / "diff")], check=True, stdout=subprocess.DEVNULL)
    killed = 0
    for name, rel_path, old, new, kind in MUTANTS:
        dst = WORK / name
        stage_workspace(dst)
        target = dst / rel_path
        src = target.read_text(encoding="utf-8")
        if src.count(old) != 1:
            raise RuntimeError(f"Mutant {name}: expected exactly 1 match in {rel_path}, got {src.count(old)}")
        target.write_text(src.replace(old, new, 1), encoding="utf-8")
        passed = run_check(kind, dst)
        if passed:
            print(f"SURVIVED: {name} ({kind})")
        else:
            print(f"KILLED:   {name} ({kind})")
            killed += 1
    shutil.rmtree(WORK, ignore_errors=True)
    print(f"Mutation score: {killed}/{len(MUTANTS)} killed")
    if killed != len(MUTANTS):
        sys.exit(1)


if __name__ == "__main__":
    main()
