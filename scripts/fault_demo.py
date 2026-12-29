"""Run the real controller with a stuck line and reproduce the slave timing bug."""
import argparse
import subprocess
from live_imu import prepare
from regress import ROOT, RTL, run


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--reproduce-bug", action="store_true")
    args = p.parse_args()
    out, count = prepare("fixture")
    sim = ROOT/"build/fault_demo"
    run("iverilog","-g2012","-s","live_system_tb",f"-Plive_system_tb.VECTORS={count}",
        "-o",sim,*RTL,"tb/live_system_tb.sv")
    if args.reproduce_bug:
        failed = subprocess.run(["vvp",sim,"+LATE_SDA","+TRACE_STRETCH"],cwd=out,
                                capture_output=True, text=True, timeout=120)
        log = failed.stdout+failed.stderr
        if failed.returncode==0 or "read contention" not in log:
            raise AssertionError(log)
        print("Expected failure of the old slave timing",log.strip(),flush=True)
        (out/"stretch.csv").replace(out/"late.csv")
    run("vvp",sim,"+TRACE_STRETCH",cwd=out,timeout=120)


if __name__=="__main__":
    main()
