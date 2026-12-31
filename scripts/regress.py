"""Run all Icarus checks from a clean or incremental checkout."""
import argparse
import json
from pathlib import Path
import subprocess
import sys


ROOT = Path(__file__).resolve().parents[1]
RTL = sorted(str(f.relative_to(ROOT)) for f in (ROOT / "rtl").glob("*.sv"))
RTL.append("fpga/har_system.sv")
RTL.append("fpga/live_classifier.sv")
RTL.append("fpga/live_system.sv")
RTL.append("fpga/imu_check.sv")
RTL.append("fpga/energy.sv")


def run(*args, cwd=ROOT, timeout=60):
    subprocess.run(args, cwd=cwd, check=True, timeout=timeout)


def simulate(top, *plusargs, cwd=ROOT, timeout=60, **params):
    output = f"build/{top}"
    overrides = [f"-P{top}.{name}={value}" for name, value in params.items()]
    run("iverilog", "-g2012", "-s", top, *overrides, "-o", output, *RTL, f"tb/{top}.sv")
    run("vvp", ROOT / output, *plusargs, cwd=cwd, timeout=timeout)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--bandx", action="store_true", help="Run the 12 recorded examples")
    parser.add_argument("--full-bandx", action="store_true", help="Also test every held-out window")
    args = parser.parse_args()
    real = args.bandx or args.full_bandx
    run(sys.executable, "scripts/test_capture.py")
    run(sys.executable, "scripts/gen_trace.py")
    simulate("rv32_alu_tb")
    simulate("dot4_pipe_tb")
    simulate("dot4_dual_tb")
    simulate("perf_tb")
    simulate("imu_status_tb")
    simulate("imu_i2c_timing_tb", timeout=120)
    simulate("mpu_hardening_tb")
    simulate("mpu_hardening_tb", STUCK_LIMIT=4)
    for mode in ("baseline", "lut", "dsp", "perf"):
        print(f"Testing {mode}", flush=True)
        for bench in ("core_tb", "trace_tb", "bus_tb"):
            simulate(bench, PIPELINED_DOT4=int(mode != "baseline"),
                     USE_DSP=int(mode in ("dsp", "perf")), PERF_COUNTERS=int(mode == "perf"))
    print("Testing pipe5", flush=True)
    simulate("core_tb", PIPE5=1, USE_DSP=1)
    simulate("pipe5_tb")
    print("Testing pipe5 with overlapping DOT4", flush=True)
    simulate("core_tb", PIPE5=1, USE_DSP=1, OVERLAP_DOT4=1)
    simulate("pipe5_tb", OVERLAP_DOT4=1)
    for dsp in (0, 1):
        simulate("overlap_tb", USE_DSP=dsp)
        simulate("overlap_tb", USE_DSP=dsp, DOT_ACC=1)
    run(sys.executable, "scripts/har_image.py")
    for mode in (0, 1):
        simulate("har_tb", PIPE5=mode)
        if real:
            simulate("har_tb", "+IMAGE=build/bandx", PIPE5=mode)
    simulate("har_system_tb", cwd=ROOT / "build/fixture")
    if real:
        simulate("har_system_tb", cwd=ROOT / "build/bandx")
    if args.full_bandx:
        results = json.loads((ROOT / "build/bandx/results.json").read_text())
        count = results["test_windows"]
        if count < 1:
            raise ValueError("Empty test set")
        simulate("har_tb", "+IMAGE=build/bandx/full", PIPE5=1, VECTORS=count, timeout=600)
