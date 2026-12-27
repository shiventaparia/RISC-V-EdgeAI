"""Run all Icarus checks from a clean or incremental checkout."""
from pathlib import Path
import subprocess
import sys


ROOT = Path(__file__).resolve().parents[1]
RTL = sorted(str(f.relative_to(ROOT)) for f in (ROOT / "rtl").glob("*.sv"))
RTL.append("fpga/har_system.sv")


def run(*args, cwd=ROOT):
    subprocess.run(args, cwd=cwd, check=True, timeout=60)


def simulate(top, *plusargs, cwd=ROOT, **params):
    output = f"build/{top}"
    overrides = [f"-P{top}.{name}={value}" for name, value in params.items()]
    run("iverilog", "-g2012", "-s", top, *overrides, "-o", output, *RTL, f"tb/{top}.sv")
    run("vvp", ROOT / output, *plusargs, cwd=cwd)


if __name__ == "__main__":
    run(sys.executable, "scripts/gen_trace.py")
    simulate("rv32_alu_tb")
    simulate("dot4_pipe_tb")
    simulate("perf_tb")
    for mode in ("baseline", "lut", "dsp", "perf"):
        print(f"Testing {mode}", flush=True)
        for bench in ("core_tb", "trace_tb", "bus_tb"):
            simulate(bench, PIPELINED_DOT4=int(mode != "baseline"),
                     USE_DSP=int(mode in ("dsp", "perf")), PERF_COUNTERS=int(mode == "perf"))
    print("Testing pipe5", flush=True)
    simulate("core_tb", PIPE5=1, USE_DSP=1)
    simulate("pipe5_tb")
    run(sys.executable, "scripts/har_image.py")
    for mode in (0, 1):
        simulate("har_tb", PIPE5=mode)
        if "--bandx" in sys.argv:
            simulate("har_tb", "+IMAGE=build/bandx", PIPE5=mode)
    simulate("har_system_tb", cwd=ROOT / "build/fixture")
    if "--bandx" in sys.argv:
        simulate("har_system_tb", cwd=ROOT / "build/bandx")
